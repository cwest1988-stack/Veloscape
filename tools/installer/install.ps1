# The zip version of the installer (use it if Windows blocks Veloscape-Setup.exe): copies this folder to
# %LOCALAPPDATA%\Programs\Veloscape, keeps any route records already there, makes shortcuts and a Settings > Apps entry.
param([string]$Dest = (Join-Path $env:LOCALAPPDATA 'Programs\Veloscape'), [switch]$NoShortcuts)
$src = $PSScriptRoot
if (Get-Process -Name 'Veloscape' -ErrorAction SilentlyContinue) { Write-Host 'Close Veloscape first.'; pause; exit 1 }
Write-Host "Installing Veloscape to $Dest ..."
robocopy $src $Dest /E /XF segments.json climb_bests.json "Install Veloscape.cmd" install.ps1 /NFL /NDL /NJH /NJS /NP | Out-Null
Get-ChildItem (Join-Path $src 'worlds') -Recurse -Include segments.json, climb_bests.json | ForEach-Object {
    $t = Join-Path $Dest $_.FullName.Substring($src.Length + 1); if (-not (Test-Path $t)) { Copy-Item $_.FullName $t } }
$exe = Join-Path $Dest 'Veloscape.exe'
if (-not $NoShortcuts) {
    $sh = New-Object -ComObject WScript.Shell
    foreach ($dir in @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))) {
        $l = $sh.CreateShortcut((Join-Path $dir 'Veloscape.lnk')); $l.TargetPath = $exe; $l.WorkingDirectory = $Dest; $l.Save() }
    $k = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Veloscape'
    New-Item $k -Force | Out-Null
    Set-ItemProperty $k DisplayName 'Veloscape'; Set-ItemProperty $k Publisher 'Veloscape'; Set-ItemProperty $k DisplayIcon $exe
    Set-ItemProperty $k InstallLocation $Dest; Set-ItemProperty $k NoModify 1; Set-ItemProperty $k NoRepair 1
    Set-ItemProperty $k UninstallString ('powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + (Join-Path $Dest 'uninstall.ps1') + '"')
}
Write-Host 'Done. Veloscape is on the desktop and in the Start menu.'
pause
