# Shmoney - deeper probe of the Forever namespaces. Never prints the secret.
# Usage:  powershell -ExecutionPolicy Bypass -File tools\probe_forever.ps1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'bnet_common.ps1')
$s = New-BnetSession

function Show($label, $path, $ns) {
    Start-Sleep -Milliseconds 150
    $r = Invoke-Bnet $s $path $ns
    if ($r.ok) {
        $txt = ($r.json | ConvertTo-Json -Depth 6 -Compress)
        if ($txt.Length -gt 900) { $txt = $txt.Substring(0, 900) + '...' }
        Write-Host ("[{0}] {1} OK`n  {2}" -f $ns, $label, $txt)
    } else {
        Write-Host ("[{0}] {1} -> {2}" -f $ns, $label, $r.status)
    }
}

Write-Host "== Item details =="
Show 'item 274964' '/data/wow/item/274964' 'static-forever-us'
Show 'item 247786' '/data/wow/item/247786' 'static-forever-us'

Write-Host "`n== Dynamic namespace endpoints =="
foreach ($ns in @('dynamic-forever-us')) {
    Show 'connected-realm index' '/data/wow/connected-realm/index' $ns
    Show 'realm index'          '/data/wow/realm/index' $ns
    Show 'commodities'          '/data/wow/auctions/commodities' $ns
    Show 'token'                '/data/wow/token/index' $ns
    Show 'region index'         '/data/wow/region/index' $ns
}

Write-Host "`n== Static Forever endpoints =="
Show 'quest search Dalaran' '/data/wow/quest/index' 'static-forever-us'
Show 'profession index'     '/data/wow/profession/index' 'static-forever-us'
Show 'reputation factions'  '/data/wow/reputation-faction/index' 'static-forever-us'
Show 'item media 274964'    '/data/wow/media/item/274964' 'static-forever-us'
