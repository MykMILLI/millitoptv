# Gives Mavae her voice: installs a local text-to-speech server (Kokoro) next to
# the MILLITOP dashboard, so she sounds the same in MILLITOP TV (Android,
# Windows, web) and Home Hub. Nothing she says leaves your network.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-mavae-voice.ps1
#
# - Runs container `mavae-voice` on the dashboard's Docker network (no ports are
#   opened to your LAN or the internet). The dashboard reaches it at
#   http://mavae-voice:8880.
# - Re-running updates it. First start downloads ~1-2 GB and can take a few minutes.
# - Her voice is "af_heart". To try another, set MAVAE_TTS_VOICE in the
#   dashboard's environment (for example af_bella) and restart the dashboard.
param(
  [string]$ServerAlias = 'millitop-host',
  [string]$Image = 'ghcr.io/remsky/kokoro-fastapi-cpu:latest',
  [string]$Container = 'millitop-tv-dashboard-dashboard-1'
)
$ErrorActionPreference = 'Stop'
if ($ServerAlias -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected SSH alias.' }
if ($Image -notmatch '^[a-z0-9./_-]+(:[A-Za-z0-9._-]+)?$') { throw 'Unexpected image name.' }
if ($Container -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected container name.' }

$remote = @'
set -e
c="__CONTAINER__"
net=$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$c" 2>/dev/null | awk '{print $1}')
[ -n "$net" ] || { echo "Can't find the dashboard container $c" >&2; exit 3; }
echo "==> Dashboard network: $net"
echo "==> Downloading the voice server (first time can take a few minutes)"
docker pull "__IMAGE__" >/dev/null
docker rm -f mavae-voice >/dev/null 2>&1 || true
docker run -d --name mavae-voice --restart unless-stopped --network "$net" --memory 3g "__IMAGE__" >/dev/null
echo "==> Waiting for Mavae's voice to warm up"
ready=0
for i in $(seq 1 72); do
  if docker exec "$c" node -e "fetch('http://mavae-voice:8880/v1/audio/voices').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" 2>/dev/null; then ready=1; break; fi
  sleep 5
done
[ "$ready" = 1 ] || { echo "The voice server didn't start. Logs:" >&2; docker logs --tail 40 mavae-voice >&2; exit 4; }
bytes=$(docker exec "$c" node -e "fetch('http://mavae-voice:8880/v1/audio/speech',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({model:'kokoro',input:'Hi! It is Mavae. Can you hear me?',voice:process.env.MAVAE_TTS_VOICE||'af_heart',response_format:'mp3'})}).then(r=>r.arrayBuffer()).then(b=>console.log(b.byteLength)).catch(()=>console.log(0))")
[ "${bytes:-0}" -gt 2000 ] || { echo "The voice server answered, but didn't make speech ($bytes bytes)." >&2; exit 5; }
echo "OK: Mavae spoke a test line ($bytes bytes of audio)"
'@
$remote = $remote.Replace('__CONTAINER__', $Container).Replace('__IMAGE__', $Image).Replace("`r`n", "`n")

Write-Host "==> Setting up Mavae's voice on $ServerAlias" -ForegroundColor Cyan
$remote | ssh -oBatchMode=yes $ServerAlias 'bash -s'
if ($LASTEXITCODE -ne 0) { throw "Voice setup failed on $ServerAlias (exit $LASTEXITCODE)." }
Write-Host "Done. Mavae now has one voice in MILLITOP TV and Home Hub." -ForegroundColor Green
Write-Host "Test: open Mavae in Home Hub and ask her something with the speaker on." -ForegroundColor Green
