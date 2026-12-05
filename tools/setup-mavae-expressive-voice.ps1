# Gives Mavae her expressive voice: installs Chatterbox (emotion + voice
# cloning) on the AI server's GPU and connects the MILLITOP dashboard to it.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-mavae-expressive-voice.ps1
#
# - Windows AI server (Docker's disk is on a nearly full C:), so it installs
#   natively on a roomy drive (-Drive, default G:): its own Python 3.11, a
#   virtual environment, the models and the service all live in <Drive>\mavae-voice.
# - Runs as a scheduled task at startup (SYSTEM), port -Port (default 8795).
# - Creates a new shared key and saves it on both machines (never printed).
# - Re-run any time to update the code; voices and models are kept.
# - Then run tools\make-mavae-reference-voices.ps1 to clone her voices.
param(
  [string]$AiServer = 'ai-server',
  [string]$Drive = 'G:',
  [int]$Port = 8795,
  # standard = the emotional model the owner chose (richest feeling); turbo = faster, imitates an emotion bank.
  [ValidateSet('standard', 'turbo')][string]$Model = 'standard',
  # Decoder steps for the standard model: 10 = as released (approved sound); 5 is ~20% faster.
  [ValidateRange(2, 10)][int]$Steps = 10,
  [string]$DashboardAlias = 'millitop-host',
  [string]$Container = 'millitop-tv-dashboard-dashboard-1'
)
$ErrorActionPreference = 'Stop'
foreach ($name in @($AiServer, $DashboardAlias, $Container)) {
  if ($name -notmatch '^[a-zA-Z0-9._@-]+$') { throw "Unexpected name: $name" }
}
if ($Drive -notmatch '^[D-Zd-z]:$') { throw 'Drive looks like G:' }
$root = (Get-Location).Path
$source = Join-Path $root 'mavae-voice-expressive'
if (-not (Test-Path (Join-Path $source 'app.py'))) { throw 'Run this from the MILLITOPTV repo folder (mavae-voice-expressive\app.py not found).' }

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
    if ($line -notmatch '^VOICE_IP=') { Write-Host $line }
  }
  $proc.WaitForExit()
  return @{ Code = $proc.ExitCode; Lines = $lines }
}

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

Write-Host "==> Copying Mavae's expressive voice to $AiServer" -ForegroundColor Cyan
$tgz = Join-Path $env:TEMP 'mavae-voice-expressive.tgz'
tar -czf $tgz -C $source --exclude=__pycache__ --exclude=.pytest_cache --exclude=data .
if ($LASTEXITCODE -ne 0) { throw 'Packing failed.' }
scp -oBatchMode=yes $tgz "${AiServer}:mavae-voice-expressive.tgz"
if ($LASTEXITCODE -ne 0) { throw "Could not copy to $AiServer." }
Remove-Item $tgz -ErrorAction SilentlyContinue

Write-Host "==> Installing on $AiServer ($Drive\mavae-voice). First time: downloads ~4 GB, 15-30 minutes." -ForegroundColor Cyan
$win = @'
$ErrorActionPreference = 'Stop'
$r = '__DRIVE__\mavae-voice'
foreach ($sub in 'app', 'tmp', 'hf', 'data\voices', 'data\secrets') { New-Item -ItemType Directory -Force (Join-Path $r $sub) | Out-Null }
# Everything (downloads, pip's cache, temp files, models) stays off C:.
$env:TEMP = "$r\tmp"; $env:TMP = "$r\tmp"; $env:PIP_CACHE_DIR = "$r\tmp\pip"; $env:HF_HOME = "$r\hf"
Get-ChildItem "$r\app" | Remove-Item -Recurse -Force
tar -xzf (Join-Path $HOME 'mavae-voice-expressive.tgz') -C "$r\app"
Remove-Item (Join-Path $HOME 'mavae-voice-expressive.tgz') -Force
$py = "$r\python\python.exe"
if (-not (Test-Path $py)) {
  Write-Output '==> Installing Python 3.11 (only for Mavae''s voice)'
  $installer = "$r\tmp\python-3.11.9-amd64.exe"
  Invoke-WebRequest 'https://www.python.org/ftp/python/3.11.9/python-3.11.9-amd64.exe' -OutFile $installer -UseBasicParsing
  $p = Start-Process $installer -ArgumentList "/quiet InstallAllUsers=0 TargetDir=$r\python Include_launcher=0 Include_test=0 Include_doc=0 PrependPath=0 Shortcuts=0 AssociateFiles=0" -Wait -PassThru
  if (-not (Test-Path $py)) { Write-Output "Installing Python failed (exit $($p.ExitCode))."; exit 3 }
  Remove-Item $installer -Force
}
$venv = "$r\venv\Scripts\python.exe"
if (-not (Test-Path $venv)) { & $py -m venv "$r\venv"; if ($LASTEXITCODE -ne 0) { Write-Output 'Making the virtual environment failed.'; exit 3 } }
Write-Output '==> Installing the voice engine (PyTorch for CUDA, Chatterbox)'
$ErrorActionPreference = 'Continue'
& $venv -m pip install --upgrade pip -q 2>&1 | Out-Null
& $venv -m pip install -q -r "$r\app\requirements.txt" 2>&1 | Select-Object -Last 5
if ($LASTEXITCODE -ne 0) { Write-Output 'Installing the requirements failed.'; exit 4 }
& $venv -m pip install -q --no-deps 'chatterbox-tts @ https://github.com/resemble-ai/chatterbox/archive/ab55923c27757c90cfcc407baa57dc25a7d25217.zip' 2>&1 | Select-Object -Last 5
if ($LASTEXITCODE -ne 0) { Write-Output 'Installing Chatterbox failed.'; exit 4 }
# Listening (Whisper) gets its own environment: its FFmpeg/CTranslate2 libraries crash PyTorch in one process on Windows.
$ears = "$r\ears-venv\Scripts\python.exe"
if (-not (Test-Path $ears)) { & $py -m venv "$r\ears-venv" }
& $ears -m pip install -q --upgrade pip 2>&1 | Out-Null
& $ears -m pip install -q faster-whisper==1.1.1 requests 2>&1 | Select-Object -Last 3
& $venv -m pip uninstall -y -q faster-whisper ctranslate2 av 2>&1 | Out-Null
Push-Location "$r\app"; & $venv -m pytest -q test_voice_core.py -p no:cacheprovider --rootdir . 2>&1 | Select-Object -Last 1; Pop-Location
& $venv -c "import torch; print('CUDA:', torch.cuda.is_available(), torch.cuda.get_device_name(0) if torch.cuda.is_available() else '')"
$ErrorActionPreference = 'Stop'

# The key: readable by SYSTEM and administrators only.
$keyFile = "$r\data\secrets\voice_key"
[IO.File]::WriteAllText($keyFile, $key)
icacls "$r\data\secrets" /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'Administrators:(OI)(CI)F' | Out-Null

$run = "@echo off`r`nset MAVAE_VOICE_HOME=$r\data`r`nset MAVAE_VOICE_MODEL=__MODEL__`r`nset MAVAE_VOICE_STEPS=__STEPS__`r`nset MAVAE_EARS_PYTHON=$r\ears-venv\Scripts\python.exe`r`nset HF_HOME=$r\hf`r`nset TEMP=$r\tmp`r`nset TMP=$r\tmp`r`ncd /d $r\app`r`n`"$r\venv\Scripts\python.exe`" -m uvicorn app:app --host 0.0.0.0 --port __PORT__ >> `"$r\data\voice.log`" 2>&1`r`n"
[IO.File]::WriteAllText("$r\run.cmd", $run)
$task = 'Mavae expressive voice'
Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='python.exe'" | Where-Object { $_.CommandLine -like "*$r*uvicorn*" } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }
$action = New-ScheduledTaskAction -Execute 'cmd.exe' -Argument "/c `"$r\run.cmd`""
$trigger = New-ScheduledTaskTrigger -AtStartup
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -RestartCount 999 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName $task -Action $action -Trigger $trigger -Settings $settings -User 'SYSTEM' -RunLevel Highest -Force | Out-Null
Start-ScheduledTask -TaskName $task
if (-not (Get-NetFirewallRule -DisplayName 'Mavae expressive voice' -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -DisplayName 'Mavae expressive voice' -Direction Inbound -Protocol TCP -LocalPort __PORT__ -Action Allow | Out-Null
  Write-Output 'OK: opened port __PORT__ in Windows Firewall'
}
Write-Output '==> Waiting for the voice to load (first time downloads the model, ~3 GB)'
$ready = $false
for ($i = 0; $i -lt 180; $i++) {
  try { $h = Invoke-RestMethod 'http://127.0.0.1:__PORT__/health' -TimeoutSec 5; if ($h.loaded) { $ready = $true; break } } catch { }
  Start-Sleep -Seconds 5
}
if (-not $ready) { Write-Output "The voice did not finish loading. See $r\data\voice.log"; Get-Content "$r\data\voice.log" -Tail 20; exit 6 }
Write-Output "OK: the expressive voice is running on $($h.device)"
$ip = (Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -notmatch '^(127\.|169\.254\.)' -and $_.InterfaceAlias -notmatch 'vEthernet|WSL|Docker|Loopback|Bluetooth' } | Select-Object -First 1).IPAddress
Write-Output "VOICE_IP=$ip"
'@
$result = Invoke-RemoteWindows $AiServer $win.Replace('__DRIVE__', $Drive).Replace('__PORT__', "$Port").Replace('__MODEL__', $Model).Replace('__STEPS__', "$Steps") $key
if ($result.Code -ne 0) { throw "Installing the expressive voice on $AiServer failed (exit $($result.Code))." }
$ip = (($result.Lines | Where-Object { $_ -match '^VOICE_IP=' }) -replace '^VOICE_IP=', '') | Select-Object -First 1
if ($ip -notmatch '^\d+\.\d+\.\d+\.\d+$') { throw "Could not read $AiServer's address." }
$url = "http://${ip}:$Port"

Write-Host "==> Connecting the dashboard ($DashboardAlias) to $url" -ForegroundColor Cyan
$dash = @'
set -e
d="$HOME/millitop-tv-dashboard/secrets"
[ -d "$d" ] || { echo "No $d folder" >&2; exit 3; }
umask 077
printf '%s' '__URL__' > "$d/mavae_expressive_voice_url"
printf '%s' '__KEY__' > "$d/mavae_expressive_voice_key"
chmod --reference="$d/supabase_public_key" "$d/mavae_expressive_voice_url" "$d/mavae_expressive_voice_key" 2>/dev/null || true
docker exec "__CONTAINER__" node -e "
const fs=require('fs');const u=fs.readFileSync('/run/secrets/mavae_expressive_voice_url','utf8').trim();
fetch(u+'/health',{signal:AbortSignal.timeout(8000)}).then(r=>r.json()).then(h=>{console.log('OK: the dashboard reaches the expressive voice ('+h.model+' on '+h.device+', voices: '+h.voices.length+')')})
.catch(e=>{console.error('The dashboard cannot reach '+u+': '+e.message+'. Check the AI server firewall allows port __PORT__.');process.exit(5)})"
'@
$code = Invoke-Remote $DashboardAlias $dash.Replace('__URL__', $url).Replace('__KEY__', $key).Replace('__CONTAINER__', $Container).Replace('__PORT__', "$Port")
$key = $null
if ($code -ne 0) { throw "Connecting the dashboard failed (exit $code)." }
Write-Host 'Done. Next: tools\make-mavae-reference-voices.ps1 clones her voices.' -ForegroundColor Green
