# Copies the addon into the WoW Forever AddOns folder. Run again after each change, then /reload in game.
$source = Join-Path $PSScriptRoot "ProcTextForever"
$target = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\ProcTextForever"
New-Item -ItemType Directory -Force $target | Out-Null
Copy-Item -Path (Join-Path $source "*") -Destination $target -Recurse -Force
Write-Host "Copied to $target"
