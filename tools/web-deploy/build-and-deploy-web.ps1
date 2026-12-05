# Build the MILLITOP TV Flutter web app and deploy it to https://tvadmin.millitop.net/app/
#
#   powershell -ExecutionPolicy Bypass -File C:\clones\MILLITOPTV\tools\web-deploy\build-and-deploy-web.ps1
#
# Stops at the first real failure (tests, build, deploy). Every step's full
# output is saved in .web-port\<step>-<time>.txt. Flutter warnings printed to
# stderr (e.g. the screen_retriever plugin notice) no longer break logging,
# because each step runs through cmd.exe with its own redirect.
param(
  [switch]$SkipTests,
  [string]$ServerAlias = 'millitop-host'
)
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $root
$logs = Join-Path $root '.web-port'
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'

function Invoke-Step([string]$Name, [string]$Command, [switch]$NonBlocking) {
  $log = Join-Path $logs "$Name-$stamp.txt"
  Write-Host "==> $Name" -ForegroundColor Cyan
  cmd /c "$Command > `"$log`" 2>&1"
  $code = $LASTEXITCODE
  if ($code -ne 0) {
    Get-Content $log -Tail 30
    if ($NonBlocking) {
      Write-Host "WARN: $Name reported problems (exit $code); continuing. Full log: $log" -ForegroundColor Yellow
      return
    }
    Write-Host "FAILED: $Name (exit $code). Nothing after this step was run. Full log: $log" -ForegroundColor Red
    exit $code
  }
  Write-Host "OK: $Name  ($log)" -ForegroundColor Green
}

Invoke-Step 'pub-get' 'flutter pub get'
Invoke-Step 'analyze' 'flutter analyze' -NonBlocking
if (-not $SkipTests) { Invoke-Step 'test' 'flutter test' }
Invoke-Step 'build' 'flutter build web --release --base-href /app/ --no-web-resources-cdn'

$js = Join-Path $root 'build\web\main.dart.js'
if (-not (Test-Path $js)) { Write-Host 'FAILED: build\web\main.dart.js was not produced.' -ForegroundColor Red; exit 1 }
# Flutter leaves identical output untouched, so compare with the newest app source instead of the clock.
$newestSource = Get-ChildItem (Join-Path $root 'lib'), (Join-Path $root 'web') -Recurse -File -ErrorAction SilentlyContinue |
  Sort-Object LastWriteTime -Descending | Select-Object -First 1
$built = (Get-Item $js).LastWriteTime
if ($newestSource -and $built -lt $newestSource.LastWriteTime) {
  Write-Host "FAILED: build\web is older than $($newestSource.Name); the build did not refresh it." -ForegroundColor Red; exit 1
}

Write-Host '==> copy build\web -> tmp_remote_dashboard\web-app' -ForegroundColor Cyan
$dest = Join-Path $root 'tmp_remote_dashboard\web-app'
Get-ChildItem -Path $dest -Exclude 'README.md' -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force
Copy-Item -Recurse -Force (Join-Path $root 'build\web\*') $dest
Write-Host 'OK: copied' -ForegroundColor Green
& (Join-Path $PSScriptRoot 'stamp-web-build.ps1') -Dir $dest

Invoke-Step 'deploy' "powershell -NoProfile -ExecutionPolicy Bypass -File tools\web-deploy\deploy-web-app.ps1 -ServerAlias $ServerAlias"
Get-Content (Join-Path $logs "deploy-$stamp.txt") -Tail 5
Write-Host 'Done. Open https://tvadmin.millitop.net/app/ and press Ctrl+F5.' -ForegroundColor Green
