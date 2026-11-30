# Creates the shared key that lets Home Hub talk to Mavae (MILLITOP's
# assistant) and saves it on both servers. The key is never printed or kept
# on this PC. Re-running replaces the key on both (use this to rotate it).
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-homehub-bridge.ps1
#
# - MILLITOP dashboard (millitop-host): ~/millitop-tv-dashboard/secrets/homehub_bridge_key
# - Home Hub (mfin-225): MILLITOP_BRIDGE_KEY in /opt/homehub/.env
#
# The remote commands are sent over stdin ("bash -s"), never as an ssh
# argument: Windows PowerShell 5 strips double quotes from native-command
# arguments, which corrupted the key in the first version of this script.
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

$bytes = New-Object byte[] 36
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$key = [Convert]::ToBase64String($bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=')
if ($key -notmatch '^[A-Za-z0-9_-]{48}$') { throw 'Key generation failed.' }

function Invoke-Remote([string]$HostAlias, [string]$Script) {
  # LF line endings and UTF-8 without BOM so bash reads it exactly.
  $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes(($Script -replace "`r`n", "`n"))
  $psi = New-Object Diagnostics.ProcessStartInfo 'ssh', "-oBatchMode=yes $HostAlias bash -s"
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $proc = [Diagnostics.Process]::Start($psi)
  $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
  $proc.StandardInput.Close()
  $proc.WaitForExit()
  return $proc.ExitCode
}

Write-Host "==> Saving the key on the MILLITOP dashboard ($ServerAlias)" -ForegroundColor Cyan
$dashboard = @'
set -e
d="$HOME/millitop-tv-dashboard/secrets"
[ -d "$d" ] || { echo "No $d folder" >&2; exit 3; }
umask 077
printf '%s' '__KEY__' > "$d/homehub_bridge_key.tmp"
chmod --reference="$d/supabase_public_key" "$d/homehub_bridge_key.tmp" 2>/dev/null || true
mv "$d/homehub_bridge_key.tmp" "$d/homehub_bridge_key"
[ "$(wc -c < "$d/homehub_bridge_key")" -eq 48 ] || { echo "Saved key has the wrong length" >&2; exit 4; }
docker restart millitop-tv-dashboard-dashboard-1 >/dev/null
'@
$code = Invoke-Remote $ServerAlias $dashboard.Replace('__KEY__', $key)
if ($code -ne 0) { throw "Could not save the key on $ServerAlias (exit $code)." }
Write-Host 'OK: dashboard has the key and restarted' -ForegroundColor Green

Write-Host "==> Saving the key in Home Hub's .env ($HomeHubHost)" -ForegroundColor Cyan
$homehub = @'
set -e
cd '__DIR__'
[ -f .env ] || { echo 'No .env in __DIR__' >&2; exit 3; }
umask 077
# Drop any old (possibly damaged) key line, keep everything else, end with a newline.
grep -v '^MILLITOP_BRIDGE_KEY=' .env | tr -d '\r' > .env.bridge.tmp || true
[ -z "$(tail -c1 .env.bridge.tmp)" ] || echo >> .env.bridge.tmp
echo 'MILLITOP_BRIDGE_KEY=__KEY__' >> .env.bridge.tmp
chmod --reference=.env .env.bridge.tmp 2>/dev/null || true
cp .env ".env.before-bridge-$(date +%Y%m%d-%H%M%S)"
mv .env.bridge.tmp .env
grep -qx 'MILLITOP_BRIDGE_KEY=[A-Za-z0-9_-]\{48\}' .env || { echo 'Key line looks wrong after saving' >&2; exit 4; }
docker compose -f docker-compose.prod.yml --env-file .env up -d >/dev/null
'@
$code = Invoke-Remote $HomeHubHost $homehub.Replace('__DIR__', $HomeHubDir).Replace('__KEY__', $key)
$key = $null
if ($code -ne 0) { throw "Could not save the key on $HomeHubHost (exit $code)." }
Write-Host 'OK: Home Hub has the key and restarted' -ForegroundColor Green
Write-Host 'Done. Mavae in Home Hub can now reach MILLITOP. (Any older key no longer works.)' -ForegroundColor Green
