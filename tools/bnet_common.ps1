# Shared Battle.net API helpers for Shmoney offline tools.
# Reads ..\secret\battlenet.ini. Never prints or logs the client secret.
# Data source: Blizzard Entertainment Game Data API. Not endorsed by Blizzard.

function Read-BnetIni {
    $root = Split-Path -Parent $PSScriptRoot
    $iniPath = Join-Path $root 'secret\battlenet.ini'
    if (-not (Test-Path $iniPath)) { throw "Missing $iniPath" }
    $cfg = @{}
    foreach ($line in Get-Content $iniPath) {
        if ($line -match '^\s*([A-Za-z_]+)\s*=\s*(.*?)\s*$') { $cfg[$matches[1]] = $matches[2] }
    }
    if (-not $cfg.client_id -or -not $cfg.client_secret) { throw "client_id/client_secret missing in $iniPath" }
    if (-not $cfg.region) { $cfg.region = 'us' }
    return $cfg
}

function New-BnetSession {
    $cfg = Read-BnetIni
    $basic = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("$($cfg.client_id):$($cfg.client_secret)"))
    $tok = Invoke-RestMethod -Method Post -Uri 'https://oauth.battle.net/token' `
        -Headers @{ Authorization = "Basic $basic" } -Body @{ grant_type = 'client_credentials' }
    return @{ token = $tok.access_token; region = $cfg.region; api = "https://$($cfg.region).api.blizzard.com" }
}

# Returns @{ok; status; json}. Uses en_US locale so names come back as plain strings.
function Invoke-Bnet($session, $path, $ns) {
    $sep = if ($path.Contains('?')) { '&' } else { '?' }
    $uri = "$($session.api)$path${sep}locale=en_US"
    try {
        $r = Invoke-WebRequest -UseBasicParsing -Uri $uri -TimeoutSec 120 `
            -Headers @{ Authorization = "Bearer $($session.token)"; 'Battlenet-Namespace' = $ns }
        $content = [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
        return @{ ok = $true; status = [int]$r.StatusCode; json = ($content | ConvertFrom-Json); raw = $content }
    } catch {
        $code = $null
        if ($_.Exception.Response) { $code = [int]$_.Exception.Response.StatusCode }
        return @{ ok = $false; status = $code }
    }
}
