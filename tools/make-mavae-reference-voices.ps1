# Clones Mavae's voices into her expressive voice: for her own voice (af_heart)
# and every story character voice, Kokoro (her usual voice server) reads a short
# warm passage, and the expressive voice on the AI server learns it from that clip.
# So she still sounds like Mavae, and each character keeps their voice, now with feeling.
#
#   powershell -ExecutionPolicy Bypass -File tools\make-mavae-reference-voices.ps1
#
# Runs inside the dashboard container (it can reach both voice servers and holds the key).
param(
  [string]$DashboardAlias = 'millitop-host',
  [string]$Container = 'millitop-tv-dashboard-dashboard-1'
)
$ErrorActionPreference = 'Stop'
foreach ($name in @($DashboardAlias, $Container)) { if ($name -notmatch '^[a-zA-Z0-9._@-]+$') { throw "Unexpected name: $name" } }

$script = @'
import { readFileSync } from 'node:fs';
import { VOICE_POOLS, NARRATOR_VOICE } from './server/mavae-stories.mjs';
const url = readFileSync('/run/secrets/mavae_expressive_voice_url', 'utf8').trim().replace(/\/+$/, '');
const key = readFileSync('/run/secrets/mavae_expressive_voice_key', 'utf8').trim();
const kokoro = (process.env.MAVAE_TTS_URL || 'http://mavae-voice:8880').replace(/\/+$/, '');
// Warm, unhurried storytelling with a question and a smile in it: the clone copies the delivery, too.
const passage = 'Come closer, and I will tell you a story. Once upon a time, in a cozy little house at the edge of the woods, ' +
  'there lived someone very curious. Do you know what they wanted most of all? To find out what was hiding behind the old blue door!';
const voices = [NARRATOR_VOICE, ...Object.values(VOICE_POOLS).flat()];
let failed = 0;
for (const voice of [...new Set(voices)]) {
  const r = await fetch(`${kokoro}/v1/audio/speech`, { method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ model: 'kokoro', input: passage, voice, response_format: 'wav', speed: 1.0, stream: false }) });
  if (!r.ok) { console.log(`SKIP ${voice}: Kokoro answered ${r.status}`); failed++; continue; }
  const wav = Buffer.from(await r.arrayBuffer());
  const put = await fetch(`${url}/v1/voices/${voice}`, { method: 'PUT', headers: { 'x-voice-key': key, 'Content-Type': 'audio/wav' }, body: wav });
  const body = await put.json().catch(() => ({}));
  if (put.ok) console.log(`OK ${voice} (${body.seconds}s)`); else { console.log(`FAIL ${voice}: ${put.status} ${body.detail ?? ''}`); failed++; }
}
process.exit(failed ? 1 : 0);
'@
$tmp = Join-Path $env:TEMP 'mavae-reference-voices.mjs'
[IO.File]::WriteAllText($tmp, $script.Replace("`r", ''))
scp -q -oBatchMode=yes $tmp "${DashboardAlias}:/tmp/mavae-reference-voices.mjs"
Remove-Item $tmp
if ($LASTEXITCODE -ne 0) { throw 'Copying to the dashboard host failed.' }
ssh -oBatchMode=yes $DashboardAlias "docker exec -i -w /app $Container node --input-type=module - < /tmp/mavae-reference-voices.mjs; code=`$?; rm -f /tmp/mavae-reference-voices.mjs; exit `$code"
if ($LASTEXITCODE -ne 0) { throw 'Some voices could not be cloned (see above).' }
Write-Host 'Done. Mavae and every story voice can now speak with feeling.' -ForegroundColor Green
