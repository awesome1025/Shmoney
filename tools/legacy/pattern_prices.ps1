# Looks up vendor prices of recipe items (Pattern:/Plans:/Formula:/Recipe:/Schematic:) for the
# vendor-learned steps in tools/routes.json. Writes tools/pattern_prices.json.
# Data source: Blizzard Entertainment Game Data API (static-forever-us).
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'bnet_common.ps1')
$s = New-BnetSession
$routes = Get-Content (Join-Path $PSScriptRoot 'routes.json') -Raw | ConvertFrom-Json
$prefix = @{ Tailoring = 'Pattern: '; Leatherworking = 'Pattern: '; Blacksmithing = 'Plans: '; Alchemy = 'Recipe: '; Enchanting = 'Formula: '; Engineering = 'Schematic: ' }
$out = @{}
foreach ($prof in $prefix.Keys) {
    $seen = @{}
    foreach ($step in $routes.$prof) {
        if ($step[4] -ne 'vendor' -or $seen[$step[2]]) { continue }
        $seen[$step[2]] = $true
        $want = $prefix[$prof] + $step[2]
        Start-Sleep -Milliseconds 120
        $q = [Uri]::EscapeDataString($want)
        $r = Invoke-Bnet $s "/data/wow/search/item?name.en_US=$q&_pageSize=20" 'static-forever-us'
        $hit = $null
        if ($r.ok) { $hit = $r.json.results | Where-Object { $_.data.name.en_US -eq $want } | Select-Object -First 1 }
        if ($hit) {
            $out[$step[2]] = @{ itemId = $hit.data.id; name = $want; buy = $hit.data.purchase_price; prof = $prof }
            Write-Host ("{0,-15} {1,-45} id={2} vendor={3}c" -f $prof, $want, $hit.data.id, $hit.data.purchase_price)
        } else {
            Write-Host ("{0,-15} {1,-45} NOT FOUND" -f $prof, $want)
        }
    }
}
$out | ConvertTo-Json -Depth 4 | Set-Content -Encoding utf8 (Join-Path $PSScriptRoot 'pattern_prices.json')
