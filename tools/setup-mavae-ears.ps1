# Gives Mavae her ears: installs the listening service (wake word,
# speech-to-text, voiceprints) on the AI server and connects it to the
# MILLITOP dashboard.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-mavae-ears.ps1 -AiServer <ssh name of the AI server>
#
# - Builds container `mavae-ears` from the mavae-ears folder on the AI server
#   (Docker required there). The first run downloads the speech and voice
#   models (about 1 GB) and can take 10-20 minutes.
# - Creates a new shared key and saves it on both servers (never printed).
# - Re-run any time to update the ears; voiceprints are kept.
param(
  [Parameter(Mandatory = $true)][string]$AiServer,
  [string]$DashboardAlias = 'millitop-host',
  [int]$Port = 8790,
  [string]$Container = 'millitop-tv-dashboard-dashboard-1'
)
$ErrorActionPreference = 'Stop'
foreach ($name in @($AiServer, $DashboardAlias, $Container)) {
  if ($name -notmatch '^[a-zA-Z0-9._@-]+$') { throw "Unexpected name: $name" }
}
$root = (Get-Location).Path
$source = Join-Path $root 'mavae-ears'
if (-not (Test-Path (Join-Path $source 'app.py'))) { throw 'Run this from the MILLITOPTV repo folder (mavae-ears\app.py not found).' }

function Invoke-Remote([string]$HostAlias, [string]$Script) {
  $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes(($Script -replace "`r`n", "`n"))
  $psi = New-Object Diagnostics.ProcessStartInfo 'ssh', "-oBatchMode=yes $HostAlias bash -s"
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $proc = [Diagnostics.Process]::Start($psi)
  $proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
  $proc.StandardInput.Close()
  $proc.WaitForExit()
  [Array]::Clear($bytes, 0, $bytes.Length)
  return $proc.ExitCode
}

$bytes = New-Object byte[] 36
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$key = [Convert]::ToBase64String($bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=')

Write-Host "==> Copying Mavae's ears to $AiServer" -ForegroundColor Cyan
$tgz = Join-Path $env:TEMP 'mavae-ears.tgz'
tar -czf $tgz -C $source --exclude=__pycache__ --exclude=.pytest_cache .
if ($LASTEXITCODE -ne 0) { throw 'Packing failed.' }
scp -oBatchMode=yes $tgz "${AiServer}:/tmp/mavae-ears.tgz"
if ($LASTEXITCODE -ne 0) { throw "Could not copy to $AiServer." }
Remove-Item $tgz -ErrorAction SilentlyContinue

Write-Host "==> Building and starting the ears on $AiServer (first time: 10-20 minutes)" -ForegroundColor Cyan
$ai = @'
set -e
command -v docker >/dev/null || { echo "Docker is not installed on this server." >&2; exit 3; }
d="$HOME/mavae-ears"
mkdir -p "$d/src" "$d/secrets"
rm -rf "$d/src"/*
tar -xzf /tmp/mavae-ears.tgz -C "$d/src"
rm -f /tmp/mavae-ears.tgz
umask 077
printf '%s' '__KEY__' > "$d/secrets/ears_key"
chmod 755 "$d/secrets"; chmod 644 "$d/secrets/ears_key"
docker build -q -t mavae-ears:latest "$d/src" >/dev/null
docker rm -f mavae-ears >/dev/null 2>&1 || true
docker run -d --name mavae-ears --restart unless-stopped -p __PORT__:8790 \
  -v mavae-ears-data:/data -v "$d/secrets:/run/secrets:ro" mavae-ears:latest >/dev/null
for i in $(seq 1 60); do
  docker exec mavae-ears python -c "import urllib.request;urllib.request.urlopen('http://127.0.0.1:8790/health',timeout=3)" 2>/dev/null && break
  sleep 2
done
echo "==> Downloading the speech and voice models (first time only)"
docker exec mavae-ears python -c "
import numpy as np
from app import models
silence = np.zeros(32000, dtype=np.int16)
models.transcribe(silence, True); models.transcribe(silence, False); models.embed(silence)
print('OK: the ears are ready')"
'@
$code = Invoke-Remote $AiServer $ai.Replace('__KEY__', $key).Replace('__PORT__', "$Port")
if ($code -ne 0) { throw "Setting up the ears on $AiServer failed (exit $code)." }

$ip = (ssh -oBatchMode=yes $AiServer hostname -I).Split(' ')[0].Trim()
if ($ip -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Could not read $AiServer's address." }
$url = "http://${ip}:$Port"

Write-Host "==> Connecting the dashboard ($DashboardAlias) to the ears at $url" -ForegroundColor Cyan
$dash = @'
set -e
d="$HOME/millitop-tv-dashboard/secrets"
[ -d "$d" ] || { echo "No $d folder" >&2; exit 3; }
umask 077
printf '%s' '__URL__' > "$d/mavae_ears_url"
printf '%s' '__KEY__' > "$d/mavae_ears_key"
chmod --reference="$d/supabase_public_key" "$d/mavae_ears_url" "$d/mavae_ears_key" 2>/dev/null || true
docker exec "__CONTAINER__" node -e "
const fs=require('fs');const u=fs.readFileSync('/run/secrets/mavae_ears_url','utf8').trim();
fetch(u+'/health',{signal:AbortSignal.timeout(8000)}).then(r=>r.json()).then(h=>{console.log('OK: the dashboard can hear the ears (wake word: '+h.wake+', keyed: '+h.keyed+')')})
.catch(e=>{console.error('The dashboard cannot reach '+u+': '+e.message+'. Check the AI server firewall allows port __PORT__ from millitop-host.');process.exit(5)})"
'@
$code = Invoke-Remote $DashboardAlias $dash.Replace('__URL__', $url).Replace('__KEY__', $key).Replace('__CONTAINER__', $Container).Replace('__PORT__', "$Port")
$key = $null
if ($code -ne 0) { throw "Connecting the dashboard failed (exit $code)." }
Write-Host "Done. Mavae has her ears. Next: record voice profiles in Home Hub (Settings -> Teach Mavae my voice)." -ForegroundColor Green
