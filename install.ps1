# Copies the Shmoney addon (and ONLY the addon folder - never secret\ or tools\) into
# WoW Forever's AddOns folder. Re-run after every change, then /reload in game.
#
# Usage:  powershell -ExecutionPolicy Bypass -File install.ps1
#         powershell -ExecutionPolicy Bypass -File install.ps1 -WowPath "D:\Games\World of Warcraft"
param([string]$WowPath = "E:\World of Warcraft")

$ErrorActionPreference = 'Stop'
$src = Join-Path $PSScriptRoot 'Shmoney'
$addons = Join-Path $WowPath '_forever_\Interface\AddOns'
if (-not (Test-Path $addons)) { throw "WoW Forever AddOns folder not found: $addons  (pass -WowPath)" }
$dest = Join-Path $addons 'Shmoney'

if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force
Write-Host "Installed Shmoney -> $dest"
Get-ChildItem $dest | ForEach-Object { Write-Host ("  {0,-20} {1,8:N0} bytes" -f $_.Name, $_.Length) }
Write-Host "In game: /reload, then /shmoney"
