# Upload the web build (release/web) to the R2 bucket veloscape-web that the Worker serves.
#   powershell -ExecutionPolicy Bypass -File tools\cloudflare\upload_web.ps1
# Copies release/web to a snapshot first, so a re-export during the upload can't mix two builds,
# then puts every file into the bucket: the data pack FIRST, its version note (vdata.json) LAST, so a big
# upload that fails leaves the live site exactly as it was (4 Dec 2026: a 304 MB pack failed twice with
# "fetch failed"; 272 MB went up. Keep the pack well under 300 MB). Needs `npx wrangler login`.
# --remote matters: without it Wrangler 4 writes to a local test bucket instead.
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$snap = Join-Path $env:TEMP 'veloscape_web_upload'
if (Test-Path $snap) { Remove-Item -Recurse -Force $snap }
New-Item -ItemType Directory -Force $snap | Out-Null
Copy-Item "$root\release\web\*" $snap
Get-ChildItem $snap | Select-Object Name, Length | Format-Table -AutoSize | Out-String | Write-Output
Set-Location "$root\tools\cloudflare"
$all = Get-ChildItem $snap -File
$files = @()
$files += $all | Where-Object { $_.Name -eq 'vdata.zip' }
$files += $all | Where-Object { $_.Name -ne 'vdata.zip' -and $_.Name -ne 'vdata.json' } | Sort-Object Length -Descending
$files += $all | Where-Object { $_.Name -eq 'vdata.json' }
foreach ($f in $files) {
    $t0 = Get-Date
    Write-Output ("PUT {0} ({1:N1} MB)" -f $f.Name, ($f.Length / 1MB))
    $out = & npx wrangler r2 object put "veloscape-web/$($f.Name)" --file $f.FullName --remote 2>&1
    if ($LASTEXITCODE -ne 0) { $out | Select-Object -Last 12 | Write-Output; throw "upload failed: $($f.Name)" }
    Write-Output ("  done in {0:N0} s" -f ((Get-Date) - $t0).TotalSeconds)
}
Remove-Item -Recurse -Force $snap
Write-Output "ALL UPLOADED"
