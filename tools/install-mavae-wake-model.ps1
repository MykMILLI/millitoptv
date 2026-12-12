# Installs a trained "Hey Mavae" wake-word model (an openWakeWord .onnx file) into Mavae's ears on the
# AI server, restarts them, and shows that they switched to it. See mavae-ears\TRAIN-WAKE-WORD.md for
# making the model (it's trained only on computer-generated voices, so nothing personal is used).
#
#   powershell -ExecutionPolicy Bypass -File tools\install-mavae-wake-model.ps1 -AiServer ai-server -Model "$HOME\Downloads\hey_mavae.onnx"
#
# -Remove goes back to Whisper wake words. Whisper also stays on as a backup while a model is installed.
param(
  [Parameter(Mandatory = $true)][string]$AiServer,
  [string]$Model = '',
  [switch]$Remove,
  [string]$Container = 'mavae-ears'
)
$ErrorActionPreference = 'Stop'

if ($Remove) {
  ssh -oBatchMode=yes $AiServer "docker exec $Container rm -f /data/models/hey_mavae.onnx && docker restart $Container"
  if ($LASTEXITCODE -ne 0) { throw "Couldn't remove the model on $AiServer." }
  Write-Host "Removed. Mavae's ears use Whisper wake words again."
  exit 0
}

if (-not $Model -or -not (Test-Path -LiteralPath $Model)) { throw "Give the trained model file with -Model (an .onnx file)." }
$file = Get-Item -LiteralPath $Model
if ($file.Extension -ne '.onnx') { throw "$($file.Name) isn't an .onnx model." }
if ($file.Length -lt 50KB -or $file.Length -gt 50MB) { throw "$($file.Name) doesn't look like a wake-word model ($([math]::Round($file.Length / 1KB)) KB)." }

Write-Host "Copying $($file.Name) to $AiServer..."
scp -oBatchMode=yes -q $file.FullName "${AiServer}:hey_mavae.onnx"
if ($LASTEXITCODE -ne 0) { throw "Couldn't copy the model to $AiServer." }

Write-Host "Installing it into the ears and restarting them..."
ssh -oBatchMode=yes $AiServer "docker exec $Container mkdir -p /data/models && docker cp hey_mavae.onnx ${Container}:/data/models/hey_mavae.onnx && docker restart $Container"
if ($LASTEXITCODE -ne 0) { throw "Couldn't install the model on $AiServer (is the $Container container running?)." }

Start-Sleep -Seconds 20
$log = (ssh -oBatchMode=yes $AiServer "docker logs --tail 40 $Container" 2>&1) -join "`n"
if ($log -match 'Wake-word model not usable') {
  Write-Host "The ears couldn't use that model, so they stay on Whisper wake words. From their log:" -ForegroundColor Yellow
  ($log -split "`n" | Select-String 'Wake-word model') | ForEach-Object { Write-Host "  $_" }
  exit 1
}
Write-Host "Done. Turn her ears off and on in the Mavae app (or reload the page): new connections use the model, with Whisper as a backup." -ForegroundColor Green
Write-Host "Too many false wakes? Raise WAKE_THRESHOLD on the ears (default 0.5). Missed wakes? Lower it a little."
