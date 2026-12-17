# Removes Veloscape. Your routes, rides and workouts are moved to a folder on the desktop first, not deleted.
$dst = Join-Path $env:LOCALAPPDATA 'Programs\Veloscape'
if (Get-Process -Name 'Veloscape' -ErrorAction SilentlyContinue) { Write-Host 'Close Veloscape first.'; pause; exit 1 }
$keep = Join-Path ([Environment]::GetFolderPath('Desktop')) ('Veloscape routes and rides ' + (Get-Date -Format 'yyyy-MM-dd'))
foreach ($d in 'worlds', 'rides', 'workouts') { if (Test-Path (Join-Path $dst $d)) {
    New-Item -ItemType Directory -Force $keep | Out-Null; Move-Item (Join-Path $dst $d) $keep } }
foreach ($dir in @([Environment]::GetFolderPath('Programs'), [Environment]::GetFolderPath('Desktop'))) {
    Remove-Item (Join-Path $dir 'Veloscape.lnk') -ErrorAction SilentlyContinue }
Remove-Item 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Veloscape' -ErrorAction SilentlyContinue
Set-Location $env:TEMP
Remove-Item $dst -Recurse -Force
Write-Host "Veloscape removed. Your routes and rides are in: $keep"
pause
