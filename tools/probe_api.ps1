# Shmoney - Battle.net Game Data API probe
# Checks which API namespaces respond, to see whether WoW Forever data is served.
# Reads credentials from ..\secret\battlenet.ini. Never prints the secret.
# Data source: Blizzard Entertainment Game Data API. Not endorsed by Blizzard.
#
# Usage:  powershell -ExecutionPolicy Bypass -File tools\probe_api.ps1

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$iniPath = Join-Path $root 'secret\battlenet.ini'

function Read-Ini($path) {
    $cfg = @{}
    foreach ($line in Get-Content $path) {
        if ($line -match '^\s*([A-Za-z_]+)\s*=\s*(.*?)\s*$') { $cfg[$matches[1]] = $matches[2] }
    }
    return $cfg
}

$cfg = Read-Ini $iniPath
if (-not $cfg.client_id -or -not $cfg.client_secret) { throw "client_id/client_secret missing in $iniPath" }
$region = if ($cfg.region) { $cfg.region } else { 'us' }

# --- OAuth client-credentials token ---
$pair = "$($cfg.client_id):$($cfg.client_secret)"
$basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($pair))
$tok = Invoke-RestMethod -Method Post -Uri "https://oauth.battle.net/token" `
    -Headers @{ Authorization = "Basic $basic" } `
    -Body @{ grant_type = 'client_credentials' }
$token = $tok.access_token
Write-Host "Token OK (expires in $($tok.expires_in)s)"

$api = "https://$region.api.blizzard.com"
function Get-Api($path, $ns) {
    try {
        $r = Invoke-WebRequest -UseBasicParsing -Uri "$api$path" `
            -Headers @{ Authorization = "Bearer $token"; 'Battlenet-Namespace' = $ns; 'Accept-Language' = 'en_US' }
        return @{ ok = $true; status = [int]$r.StatusCode; json = ($r.Content | ConvertFrom-Json) }
    } catch {
        $code = $null
        if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
        return @{ ok = $false; status = $code }
    }
}

$suffixes = @('', 'classic-', 'classic1x-', 'classicann-', 'forever-', 'forever1x-', 'camelot-', 'wowf-', 'classicforever-')

Write-Host "`n== Realm index per dynamic namespace =="
foreach ($s in $suffixes) {
    $ns = "dynamic-$s$region"
    Start-Sleep -Milliseconds 150
    $r = Get-Api '/data/wow/realm/index' $ns
    if ($r.ok) {
        $names = ($r.json.realms | ForEach-Object { $_.name } | Sort-Object)
        $sample = ($names | Select-Object -First 12) -join ', '
        Write-Host ("{0,-28} OK  {1} realms: {2}" -f $ns, $names.Count, $sample)
    } else {
        Write-Host ("{0,-28} {1}" -f $ns, $r.status)
    }
}

Write-Host "`n== Item 2589 (Linen Cloth) per static namespace =="
foreach ($s in $suffixes) {
    $ns = "static-$s$region"
    Start-Sleep -Milliseconds 150
    $r = Get-Api '/data/wow/item/2589' $ns
    if ($r.ok) {
        Write-Host ("{0,-28} OK  name={1} sell_price={2}c" -f $ns, $r.json.name, $r.json.sell_price)
    } else {
        Write-Host ("{0,-28} {1}" -f $ns, $r.status)
    }
}

Write-Host "`n== Item search 'Unstable Mote' per static namespace =="
foreach ($s in $suffixes) {
    $ns = "static-$s$region"
    Start-Sleep -Milliseconds 150
    $r = Get-Api '/data/wow/search/item?name.en_US=Unstable%20Mote&orderby=id&_pageSize=20' $ns
    if ($r.ok -and $r.json.results) {
        foreach ($res in $r.json.results) {
            Write-Host ("{0,-28} id={1} name={2}" -f $ns, $res.data.id, $res.data.name.en_US)
        }
    } elseif ($r.ok) {
        Write-Host ("{0,-28} OK, no matches" -f $ns)
    } else {
        Write-Host ("{0,-28} {1}" -f $ns, $r.status)
    }
}
