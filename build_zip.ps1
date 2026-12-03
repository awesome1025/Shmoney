# Builds dist\Shmoney-<version>.zip with a single Shmoney\ folder inside, ready to drop into
# _forever_\Interface\AddOns. Only the addon folder goes in - never secret\, tools\ or data\.
#
# Usage:  powershell -ExecutionPolicy Bypass -File build_zip.ps1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

$src = Join-Path $PSScriptRoot 'Shmoney'
$toc = Get-Content (Join-Path $src 'Shmoney.toc')
$version = ($toc | Where-Object { $_ -match '^## Version:\s*(.+)$' } | Select-Object -First 1) -replace '^## Version:\s*', ''
if (-not $version) { throw "No '## Version:' line in Shmoney.toc" }

$dist = Join-Path $PSScriptRoot 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null
$zipPath = Join-Path $dist "Shmoney-$version.zip"
if (Test-Path $zipPath) { Remove-Item -Force $zipPath }

# entries use forward slashes so every unzip tool keeps the Shmoney/ folder
$zip = [System.IO.Compression.ZipFile]::Open($zipPath, 'Create')
try {
    Get-ChildItem $src -Recurse -File | ForEach-Object {
        $rel = $_.FullName.Substring($src.Length + 1) -replace '\\', '/'
        [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $_.FullName, "Shmoney/$rel", 'Optimal')
        Write-Host "  Shmoney/$rel"
    }
} finally { $zip.Dispose() }
Write-Host ("Built {0} ({1:N0} KB)" -f $zipPath, ((Get-Item $zipPath).Length / 1KB))
