# Creates the shared key that lets Home Hub talk to Mavae (MILLITOP's
# assistant) and saves it on both servers. The key is never printed or kept
# on this PC.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-homehub-bridge.ps1
#
# - MILLITOP dashboard (millitop-host): ~/millitop-tv-dashboard/secrets/homehub_bridge_key
# - Home Hub (mfin-225): MILLITOP_BRIDGE_KEY in /opt/homehub/.env
# Both are restarted so they pick it up. Re-running replaces the key on both.
param(
  [string]$ServerAlias = 'millitop-host',
  [string]$HomeHubHost = 'mfin-225',
  [string]$HomeHubDir = '/opt/homehub'
)
$ErrorActionPreference = 'Stop'
foreach ($name in @($ServerAlias, $HomeHubHost)) {
  if ($name -notmatch '^[a-zA-Z0-9._-]+$') { throw "Unexpected name: $name" }
}
if ($HomeHubDir -notmatch '^/[A-Za-z0-9/_.-]+$') { throw 'Unexpected Home Hub folder.' }
$utf8 = New-Object Text.UTF8Encoding($false)
$OutputEncoding = $utf8

$bytes = New-Object byte[] 36
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$key = [Convert]::ToBase64String($bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=')

Write-Host "==> Saving the key on the MILLITOP dashboard ($ServerAlias)" -ForegroundColor Cyan
$key | ssh -oBatchMode=yes $ServerAlias 'set -e; d="$HOME/millitop-tv-dashboard/secrets"; [ -d "$d" ] || { echo "No $d folder" >&2; exit 3; }; umask 077; tr -d "\r\n" > "$d/homehub_bridge_key.tmp"; chmod --reference="$d/supabase_public_key" "$d/homehub_bridge_key.tmp" 2>/dev/null || true; mv "$d/homehub_bridge_key.tmp" "$d/homehub_bridge_key"; docker restart millitop-tv-dashboard-dashboard-1 >/dev/null'
if ($LASTEXITCODE -ne 0) { throw "Could not save the key on $ServerAlias (exit $LASTEXITCODE)." }
Write-Host 'OK: dashboard has the key and restarted' -ForegroundColor Green

Write-Host "==> Saving the key in Home Hub's .env ($HomeHubHost)" -ForegroundColor Cyan
$remote = "set -e; cd '$HomeHubDir'; [ -f .env ] || { echo 'No .env in $HomeHubDir' >&2; exit 3; }; " +
  'IFS= read -r k; umask 077; grep -v "^MILLITOP_BRIDGE_KEY=" .env > .env.bridge.tmp || true; ' +
  'printf "MILLITOP_BRIDGE_KEY=%s\n" "$k" >> .env.bridge.tmp; chmod --reference=.env .env.bridge.tmp 2>/dev/null || true; mv .env.bridge.tmp .env; ' +
  'docker compose -f docker-compose.prod.yml --env-file .env up -d >/dev/null'
$key | ssh -oBatchMode=yes $HomeHubHost $remote
if ($LASTEXITCODE -ne 0) { throw "Could not save the key on $HomeHubHost (exit $LASTEXITCODE)." }
$key = $null
Write-Host 'OK: Home Hub has the key and restarted' -ForegroundColor Green
Write-Host 'Done. Mavae in Home Hub can now reach MILLITOP.' -ForegroundColor Green
