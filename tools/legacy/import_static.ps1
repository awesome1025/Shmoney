# Shmoney - offline importer for WoW Forever static game data.
#
# Pulls item names/vendor prices, profession recipes (reagents + outputs) and
# repeatable reputation quests from the Blizzard Game Data API (static-forever-us)
# and writes data\legacy\Data_API.lua (used by the legacy profession-cost tools).
#
# Data source: Blizzard Entertainment Game Data API. Shmoney is not endorsed by
# or affiliated with Blizzard. Per the API terms the generated file is stamped
# and the addon stops using it after 30 days - re-run this script to refresh.
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File tools\import_static.ps1
#   powershell -ExecutionPolicy Bypass -File tools\import_static.ps1 -AllQuests   (slow: every quest area)
param(
    [switch]$AllQuests,
    [int]$DelayMs = 110          # ~8 req/s, far below the 36,000/hour limit
)
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'bnet_common.ps1')

$NS = 'static-forever-us'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$outPath = Join-Path $root 'data\legacy\Data_API.lua'
$cachePath = Join-Path $root 'tools\.cache'
New-Item -ItemType Directory -Force $cachePath | Out-Null

$session = New-BnetSession
$script:calls = 0

# Response cache so an interrupted run resumes instead of starting over.
# Entries older than 30 days are deleted (Blizzard API terms: max 30-day retention).
Get-ChildItem $cachePath -Filter *.json -ErrorAction SilentlyContinue |
    Where-Object { $_.LastWriteTime -lt (Get-Date).AddDays(-30) } | Remove-Item -Force
$sha = [Security.Cryptography.SHA1]::Create()
function CacheFile($path) {
    $h = ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("$NS|$path")) | ForEach-Object { $_.ToString('x2') }) -join ''
    return Join-Path $cachePath "$h.json"
}

function Get-Json($path) {
    $cf = CacheFile $path
    if (Test-Path $cf) {
        $txt = [IO.File]::ReadAllText($cf, [Text.Encoding]::UTF8)
        if ($txt -eq 'null') { return $null }
        return ($txt | ConvertFrom-Json)
    }
    for ($attempt = 1; $attempt -le 4; $attempt++) {
        Start-Sleep -Milliseconds $DelayMs
        $script:calls++
        $r = Invoke-Bnet $session $path $NS
        if ($r.ok) { [IO.File]::WriteAllText($cf, $r.raw, (New-Object Text.UTF8Encoding($false))); return $r.json }
        if ($r.status -eq 404 -or $r.status -eq 403) { [IO.File]::WriteAllText($cf, 'null'); return $null }
        if ($r.status -eq 401) { $script:session = New-BnetSession; $session = $script:session; continue }
        Start-Sleep -Seconds ([Math]::Pow(2, $attempt))   # 429 / 5xx backoff
    }
    Write-Warning "Giving up on $path"
    return $null
}

function LuaStr($s) {
    if ($null -eq $s) { return 'nil' }
    $e = ([string]$s).Replace('\', '\\').Replace('"', '\"').Replace("`r", '').Replace("`n", '\n')
    return '"' + $e + '"'
}

# ---------------------------------------------------------------- recipes
Write-Host "Fetching professions..."
$recipeIds = New-Object System.Collections.Generic.List[int]
$recipeProf = @{}
$profIndex = Get-Json '/data/wow/profession/index'
foreach ($p in $profIndex.professions) {
    $prof = Get-Json "/data/wow/profession/$($p.id)"
    if (-not $prof -or -not $prof.skill_tiers) { continue }
    foreach ($tier in $prof.skill_tiers) {
        $t = Get-Json "/data/wow/profession/$($p.id)/skill-tier/$($tier.id)"
        if (-not $t) { continue }
        foreach ($cat in $t.categories) {
            foreach ($rc in $cat.recipes) {
                if (-not $recipeProf.ContainsKey([int]$rc.id)) {
                    $recipeIds.Add([int]$rc.id)
                    $recipeProf[[int]$rc.id] = @{ prof = $p.name; category = $cat.name }
                }
            }
        }
    }
    Write-Host ("  {0}: {1} recipes so far" -f $p.name, $recipeIds.Count)
}

Write-Host "Fetching $($recipeIds.Count) recipe details..."
$recipes = @()
$itemIds = New-Object 'System.Collections.Generic.HashSet[int]'
$i = 0
foreach ($rid in $recipeIds) {
    $i++
    if ($i % 100 -eq 0) { Write-Host "  recipe $i / $($recipeIds.Count)" }
    $r = Get-Json "/data/wow/recipe/$rid"
    if (-not $r) { continue }
    $out = $r.crafted_item
    if (-not $out) { $out = $r.alliance_crafted_item }
    if (-not $out) { $out = $r.horde_crafted_item }
    $mats = @()
    foreach ($rg in $r.reagents) {
        $mats += @{ id = [int]$rg.reagent.id; qty = [int]$rg.quantity }
        [void]$itemIds.Add([int]$rg.reagent.id)
    }
    if ($mats.Count -eq 0) { continue }
    $outQty = 1
    if ($r.crafted_quantity) {
        if ($r.crafted_quantity.value) { $outQty = [double]$r.crafted_quantity.value }
        elseif ($r.crafted_quantity.minimum) { $outQty = ([double]$r.crafted_quantity.minimum + [double]$r.crafted_quantity.maximum) / 2 }
    }
    $rec = @{ id = $rid; name = $r.name; prof = $recipeProf[$rid].prof; cat = $recipeProf[$rid].category; mats = $mats; outQty = $outQty }
    if ($out) { $rec.out = [int]$out.id; [void]$itemIds.Add([int]$out.id) }
    $recipes += $rec
}

# ---------------------------------------------------------------- quests
Write-Host "Fetching quests..."
$questIds = New-Object 'System.Collections.Generic.HashSet[int]'
foreach ($q in @(96602, 96603)) { [void]$questIds.Add($q) }   # Kirin Tor mote quests (starter data)
$areaIdx = Get-Json '/data/wow/quest/area/index'
$areas = $areaIdx.areas
if (-not $AllQuests) { $areas = $areas | Where-Object { $_.name -match 'Dalaran' } }
foreach ($a in $areas) {
    $qa = Get-Json "/data/wow/quest/area/$($a.id)"
    foreach ($q in $qa.quests) { [void]$questIds.Add([int]$q.id) }
}
$rep = Get-Json '/data/wow/quest/category/367'      # "Reputation" category
foreach ($q in $rep.quests) { [void]$questIds.Add([int]$q.id) }
Write-Host "  $($questIds.Count) candidate quests"

$quests = @()
foreach ($qid in $questIds) {
    $q = Get-Json "/data/wow/quest/$qid"
    if (-not $q) { continue }
    $money = 0
    if ($q.rewards -and $q.rewards.money) { $money = [int]$q.rewards.money.value }
    $repRewards = @()
    if ($q.rewards -and $q.rewards.reputations) {
        foreach ($rr in $q.rewards.reputations) { $repRewards += @{ id = [int]$rr.reward.id; name = $rr.reward.name; value = [int]$rr.value } }
    }
    $faction = $null
    if ($q.requirements -and $q.requirements.faction) { $faction = $q.requirements.faction.type }
    $xp = 0
    if ($q.rewards -and $q.rewards.experience) { $xp = [int]$q.rewards.experience }
    $quests += @{ id = $qid; title = $q.title; area = $q.area.name; money = $money; xp = $xp; rep = $repRewards
                  repeatable = [bool]$q.is_repeatable; faction = $faction
                  minLevel = $(if ($q.requirements -and $q.requirements.min_character_level) { [int]$q.requirements.min_character_level } else { $null }) }
}
foreach ($id in 274964, 247786) { [void]$itemIds.Add($id) }

# ---------------------------------------------------------------- items
Write-Host "Fetching $($itemIds.Count) items..."
$items = @{}
$i = 0
foreach ($iid in $itemIds) {
    $i++
    if ($i % 200 -eq 0) { Write-Host "  item $i / $($itemIds.Count)" }
    $it = Get-Json "/data/wow/item/$iid"
    if (-not $it) { continue }
    $vendorSold = $false
    if ($it.description -and $it.description -match '(?i)available from .*vendor|sold by') { $vendorSold = $true }
    $items[$iid] = @{ name = $it.name; sell = [int]$it.sell_price; buy = [int]$it.purchase_price; quality = $it.quality.type
                      stack = [bool]$it.is_stackable; vendorSold = $vendorSold }
}

# ---------------------------------------------------------------- write Lua
$epoch = [int][double]::Parse((Get-Date -UFormat %s))
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine('-- GENERATED by tools/import_static.ps1 - do not edit by hand (edit Data_Default.lua instead).')
[void]$sb.AppendLine('-- Source: Blizzard Entertainment Game Data API (static-forever-us). Not endorsed by Blizzard.')
[void]$sb.AppendLine('-- Per the API terms this data expires 30 days after generatedAt; the addon ignores it after that.')
[void]$sb.AppendLine('ShmoneyAPIData = {')
[void]$sb.AppendLine("  generatedAt = $epoch,")
[void]$sb.AppendLine("  namespace = $(LuaStr $NS),")
[void]$sb.AppendLine('  source = "Blizzard Entertainment Game Data API",')
[void]$sb.AppendLine('  items = {')
foreach ($k in ($items.Keys | Sort-Object)) {
    $v = $items[$k]
    [void]$sb.AppendLine(("    [{0}]={{name={1},sell={2},buy={3},q={4},vendorSold={5}}}," -f $k, (LuaStr $v.name), $v.sell, $v.buy, (LuaStr $v.quality), $v.vendorSold.ToString().ToLower()))
}
[void]$sb.AppendLine('  },')
[void]$sb.AppendLine('  recipes = {')
foreach ($r in ($recipes | Sort-Object { $_.id })) {
    $mats = ($r.mats | ForEach-Object { "{$($_.id),$($_.qty)}" }) -join ','
    $outPart = if ($r.out) { "out=$($r.out),outQty=$([string]::Format([Globalization.CultureInfo]::InvariantCulture, '{0}', $r.outQty))," } else { '' }
    [void]$sb.AppendLine(("    {{id={0},name={1},prof={2},cat={3},{4}mats={{{5}}}}}," -f $r.id, (LuaStr $r.name), (LuaStr $r.prof), (LuaStr $r.cat), $outPart, $mats))
}
[void]$sb.AppendLine('  },')
[void]$sb.AppendLine('  quests = {')
foreach ($q in ($quests | Sort-Object { $_.id })) {
    $reps = ($q.rep | ForEach-Object { "{id=$($_.id),name=$(LuaStr $_.name),value=$($_.value)}" }) -join ','
    $ml = if ($q.minLevel) { "minLevel=$($q.minLevel)," } else { '' }
    $fa = if ($q.faction) { "faction=$(LuaStr $q.faction)," } else { '' }
    [void]$sb.AppendLine(("    [{0}]={{title={1},area={2},money={3},xp={4},repeatable={5},{6}{7}rep={{{8}}}}}," -f $q.id, (LuaStr $q.title), (LuaStr $q.area), $q.money, $q.xp, $q.repeatable.ToString().ToLower(), $ml, $fa, $reps))
}
[void]$sb.AppendLine('  },')
[void]$sb.AppendLine('}')

$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText($outPath, $sb.ToString(), $utf8)
Write-Host ("Done. {0} items, {1} recipes, {2} quests, {3} API calls -> {4}" -f $items.Count, $recipes.Count, $quests.Count, $script:calls, $outPath)
