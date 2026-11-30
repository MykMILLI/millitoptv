# Gives Mavae her ears: installs the listening service (wake word,
# speech-to-text, voiceprints) on the AI server and connects it to the
# MILLITOP dashboard.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-mavae-ears.ps1 -AiServer <ssh name of the AI server>
#
# - Builds container `mavae-ears` from the mavae-ears folder on the AI server.
#   Works with a Linux server (Docker) or a Windows server (Docker Desktop,
#   with Windows' OpenSSH Server turned on). The first run downloads the
#   speech and voice models (about 1 GB) and can take 10-20 minutes.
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

# Windows AI server: commands run in PowerShell there; the key goes over stdin.
# A tiny starter reads the key (first line) and then the script from stdin,
# which keeps the command line short (Windows caps it near 8,000 characters).
function Invoke-RemoteWindows([string]$HostAlias, [string]$Script, [string]$Stdin) {
  $starter = '$ProgressPreference = ''SilentlyContinue''; $key = [Console]::In.ReadLine().Trim(); $script = [Console]::In.ReadToEnd(); . ([scriptblock]::Create($script))'
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($starter))
  $psi = New-Object Diagnostics.ProcessStartInfo 'ssh', "-oBatchMode=yes $HostAlias powershell -NoProfile -NonInteractive -EncodedCommand $encoded"
  $psi.UseShellExecute = $false
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $proc = [Diagnostics.Process]::Start($psi)
  $proc.StandardInput.WriteLine($Stdin)
  $proc.StandardInput.Write($Script)
  $proc.StandardInput.Close()
  $lines = @()
  while (-not $proc.StandardOutput.EndOfStream) {
    $line = $proc.StandardOutput.ReadLine()
    $lines += $line
    if ($line -notmatch '^EARS_IP=') { Write-Host $line }
  }
  $proc.WaitForExit()
  return @{ Code = $proc.ExitCode; Lines = $lines }
}

# Windows or Linux? (Relax error handling: PowerShell 5 treats a remote
# command's stderr as a terminating error under 'Stop'.)
$ErrorActionPreference = 'Continue'
$os = (ssh -oBatchMode=yes $AiServer ver 2>$null) -join ' '
$windows = $os -match 'Windows'
if (-not $windows) {
  $null = ssh -oBatchMode=yes $AiServer uname 2>$null
  if ($LASTEXITCODE -ne 0) { throw "Can't connect to $AiServer over SSH. Check Windows' OpenSSH Server is on and your key is set up (see the steps Claude gave you)." }
}
$ErrorActionPreference = 'Stop'

$bytes = New-Object byte[] 36
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$key = [Convert]::ToBase64String($bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=')

Write-Host "==> Copying Mavae's ears to $AiServer ($(if ($windows) { 'Windows' } else { 'Linux' }))" -ForegroundColor Cyan
$tgz = Join-Path $env:TEMP 'mavae-ears.tgz'
tar -czf $tgz -C $source --exclude=__pycache__ --exclude=.pytest_cache .
if ($LASTEXITCODE -ne 0) { throw 'Packing failed.' }
$remoteTgz = if ($windows) { 'mavae-ears.tgz' } else { '/tmp/mavae-ears.tgz' }
scp -oBatchMode=yes $tgz "${AiServer}:$remoteTgz"
if ($LASTEXITCODE -ne 0) { throw "Could not copy to $AiServer." }
Remove-Item $tgz -ErrorAction SilentlyContinue

if ($windows) {
  Write-Host "==> Building and starting the ears with Docker Desktop on $AiServer (first time: 10-20 minutes)" -ForegroundColor Cyan
  $win = @'
$ErrorActionPreference = 'Stop'
$d = Join-Path $HOME 'mavae-ears'
New-Item -ItemType Directory -Force (Join-Path $d 'src') | Out-Null
Get-ChildItem (Join-Path $d 'src') | Remove-Item -Recurse -Force
tar -xzf (Join-Path $HOME 'mavae-ears.tgz') -C (Join-Path $d 'src')
Remove-Item (Join-Path $HOME 'mavae-ears.tgz') -Force
# Docker Desktop keeps Docker Hub sign-ins in Windows Credential Manager,
# which an SSH session can't open ("A specified logon session does not
# exist"). Public images need no sign-in, so use a copy of Docker's settings
# without the credential store (engine/context settings are kept).
$dockerHome = Join-Path $HOME '.docker'
$cfgDir = Join-Path $d 'docker-config'
New-Item -ItemType Directory -Force $cfgDir | Out-Null
$settings = [ordered]@{}
$original = Join-Path $dockerHome 'config.json'
if (Test-Path $original) {
  try {
    $o = Get-Content $original -Raw | ConvertFrom-Json
    foreach ($p in $o.PSObject.Properties) { if ($p.Name -notin @('credsStore', 'credHelpers', 'auths')) { $settings[$p.Name] = $p.Value } }
  } catch { }
}
# With no credential store named, Docker looks for one by itself (and finds
# Docker Desktop's). It skips that when the settings already hold an "auths"
# entry, so add a placeholder for a registry that doesn't exist.
$settings['auths'] = @{ 'mavae-ears.invalid' = @{} }
if (Test-Path (Join-Path $dockerHome 'contexts')) { Copy-Item (Join-Path $dockerHome 'contexts') $cfgDir -Recurse -Force }
($settings | ConvertTo-Json -Depth 10) | Set-Content (Join-Path $cfgDir 'config.json') -Encoding ascii
$env:DOCKER_CONFIG = $cfgDir
$ErrorActionPreference = 'Continue'
docker version *> $null
if ($LASTEXITCODE -ne 0) { Write-Output 'Docker Desktop is not running on this server. Start it (and set it to start when you sign in), then run the setup again.'; exit 3 }
docker build -q -t mavae-ears:latest (Join-Path $d 'src') | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Output 'Building the ears failed.'; exit 4 }
docker rm -f mavae-ears *> $null
# Docker Desktop runs as the signed-in Windows user, who may not be allowed
# into this account's folders, so the key goes into the ears' own data volume
# (over stdin; never on a command line).
$key | docker run --rm -i -v mavae-ears-data:/data --entrypoint python mavae-ears:latest -c "import os,sys; os.makedirs('/data/secrets', exist_ok=True); open('/data/secrets/ears_key','w').write(sys.stdin.read().strip()); os.chmod('/data/secrets/ears_key', 0o600)"
if ($LASTEXITCODE -ne 0) { Write-Output 'Saving the key for the ears failed.'; exit 5 }
Remove-Item (Join-Path $d 'secrets') -Recurse -Force -ErrorAction SilentlyContinue
docker run -d --name mavae-ears --restart unless-stopped -p __PORT__:8790 -v mavae-ears-data:/data mavae-ears:latest | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Output 'Starting the ears failed.'; exit 5 }
for ($i = 0; $i -lt 60; $i++) {
  docker exec mavae-ears python -c "import urllib.request;urllib.request.urlopen('http://127.0.0.1:8790/health',timeout=3)" *> $null
  if ($LASTEXITCODE -eq 0) { break }
  Start-Sleep -Seconds 2
}
Write-Output '==> Downloading the speech and voice models (first time only)'
docker exec mavae-ears python -c "import numpy as np; from app import models; s=np.zeros(32000,dtype=np.int16); models.transcribe(s,True); models.transcribe(s,False); models.embed(s); print('OK: the ears are ready')"
if ($LASTEXITCODE -ne 0) { Write-Output 'Loading the models failed.'; exit 6 }
if (-not (Get-NetFirewallRule -DisplayName 'Mavae ears' -ErrorAction SilentlyContinue)) {
  try { New-NetFirewallRule -DisplayName 'Mavae ears' -Direction Inbound -Protocol TCP -LocalPort __PORT__ -Action Allow -ErrorAction Stop | Out-Null; Write-Output 'OK: opened port __PORT__ in Windows Firewall' }
  catch { Write-Output 'Note: could not open port __PORT__ in Windows Firewall (sign in over SSH as an administrator, or add an inbound rule for TCP __PORT__).' }
}
$ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and $_.InterfaceAlias -notmatch 'vEthernet|WSL|Docker|Loopback|Bluetooth' } | Select-Object -First 1).IPAddress
Write-Output "EARS_IP=$ip"
'@
  $result = Invoke-RemoteWindows $AiServer $win.Replace('__PORT__', "$Port") $key
  if ($result.Code -ne 0) { throw "Setting up the ears on $AiServer failed (exit $($result.Code))." }
  $ip = (($result.Lines | Where-Object { $_ -match '^EARS_IP=' }) -replace '^EARS_IP=', '') | Select-Object -First 1
} else {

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
}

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
