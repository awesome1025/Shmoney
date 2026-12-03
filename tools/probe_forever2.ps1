$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'bnet_common.ps1')
$s = New-BnetSession
$ns = 'static-forever-us'
function J($path) { Start-Sleep -Milliseconds 120; $r = Invoke-Bnet $s $path $ns; if ($r.ok) { return $r.json } else { Write-Host "$path -> $($r.status)"; return $null } }
function Dump($o, $n = 1500) { $t = $o | ConvertTo-Json -Depth 8 -Compress; if ($t.Length -gt $n) { $t = $t.Substring(0, $n) + '...' }; Write-Host $t }

$areas = J '/data/wow/quest/area/index'
$dal = $areas.areas | Where-Object { $_.name -match 'Dalaran|Alterac|Hillsbrad' }
Write-Host "Quest areas matching:"; $dal | ForEach-Object { Write-Host "  $($_.id) $($_.name)" }
Write-Host "Total areas: $($areas.areas.Count)"
foreach ($a in $dal) {
    $q = J "/data/wow/quest/area/$($a.id)"
    Write-Host "`nArea $($a.name): $($q.quests.Count) quests"
    $q.quests | ForEach-Object { Write-Host "  $($_.id) $($_.name)" }
}
$cats = J '/data/wow/quest/category/index'
Write-Host "`nCategories:"; $cats.categories | ForEach-Object { Write-Host "  $($_.id) $($_.name)" }

$fac = J '/data/wow/reputation-faction/index'
Write-Host "`nFactions matching:"; $fac.factions | Where-Object { $_.name -match 'Dalaran|Kirin|Magic' } | ForEach-Object { Write-Host "  $($_.id) $($_.name)" }

Write-Host "`nEnchanting profession:"; $p = J '/data/wow/profession/333'; Dump $p 800
if ($p.skill_tiers) {
    $t = J "/data/wow/profession/333/skill-tier/$($p.skill_tiers[0].id)"
    Write-Host "`nSkill tier: categories=$($t.categories.Count)"
    $rid = $t.categories[0].recipes[0].id
    Write-Host "`nRecipe ${rid}:"; Dump (J "/data/wow/recipe/$rid") 1500
}
