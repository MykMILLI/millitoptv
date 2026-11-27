# Run from the repo root on Windows AFTER `flutter build web` + copy to tmp_remote_dashboard\web-app.
# Stages the web app + stream proxy and installs them on the host via SSH.
param([string]$ServerAlias = 'millitop-host', [string]$BaseRef = 'master')
$ErrorActionPreference = 'Stop'
if ($ServerAlias -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected SSH alias.' }
$root = (Get-Location).Path
$dash = Join-Path $root 'tmp_remote_dashboard'
if (-not (Test-Path (Join-Path $dash 'web-app\index.html'))) { throw 'web-app\index.html missing - build and copy build\web first.' }
$stage = Join-Path $env:TEMP ('mtv-web-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path "$stage\server" | Out-Null
function Write-Lf($path, $text) { [IO.File]::WriteAllText($path, ($text -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false))) }
function Read-Utf8($path) { [IO.File]::ReadAllText($path, (New-Object Text.UTF8Encoding($false))) }
function Git-Raw($ref, $dest) { cmd /c "git show ${ref} > `"$dest`""; if ($LASTEXITCODE -ne 0) { throw "git show $ref failed" } }
Write-Lf "$stage\install-web-app.sh" (Read-Utf8 (Join-Path $root 'tools\web-deploy\install-web-app.sh'))
foreach ($f in 'stream-proxy.mjs', 'stream-proxy.test.mjs') { Write-Lf "$stage\server\$f" (Read-Utf8 (Join-Path $dash "server\$f")) }
Write-Lf "$stage\server\index.mjs.new" (Read-Utf8 (Join-Path $dash 'server\index.mjs'))
Write-Lf "$stage\Dockerfile.new" (Read-Utf8 (Join-Path $dash 'Dockerfile'))
Git-Raw "${BaseRef}:tmp_remote_dashboard/server/index.mjs" "$stage\server\index.mjs.orig"
Git-Raw "${BaseRef}:tmp_remote_dashboard/Dockerfile" "$stage\Dockerfile.orig"
Write-Lf "$stage\server\dvr-routes.mjs.new" (Read-Utf8 (Join-Path $dash 'server\dvr-routes.mjs'))
Git-Raw "${BaseRef}:tmp_remote_dashboard/server/dvr-routes.mjs" "$stage\server\dvr-routes.mjs.orig"
Copy-Item -Recurse (Join-Path $dash 'web-app') "$stage\web-app"
Remove-Item "$stage\web-app\README.md" -ErrorAction SilentlyContinue
$tar = Join-Path $env:TEMP 'mtv-web-app.tgz'
tar -czf $tar -C $stage .
if ($LASTEXITCODE -ne 0) { throw 'tar failed' }
scp -oBatchMode=yes -oStrictHostKeyChecking=yes $tar "${ServerAlias}:/tmp/mtv-web-app.tgz"
if ($LASTEXITCODE -ne 0) { throw 'scp failed' }
ssh -oBatchMode=yes -oStrictHostKeyChecking=yes $ServerAlias 'set -e; d=$(mktemp -d); tar xzf /tmp/mtv-web-app.tgz -C "$d"; bash "$d/install-web-app.sh" "$d"; rm -rf "$d" /tmp/mtv-web-app.tgz'
if ($LASTEXITCODE -ne 0) { throw "Remote install failed (exit $LASTEXITCODE). Nothing was left half-installed if the message above says it rolled back." }
Remove-Item -Recurse -Force $stage, $tar
Write-Host 'Done. Open https://tvadmin.millitop.net/app/'
