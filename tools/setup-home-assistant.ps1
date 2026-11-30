# Connects Mavae to Home Assistant (lights, the Samsung TV, locks, cameras...).
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-home-assistant.ps1
#
# Before running: in Home Assistant open your profile (bottom left) ->
# Security -> Long-lived access tokens -> Create token, name it "Mavae", and
# copy it. Paste it here when asked; it's hidden as you type, sent straight to
# the server and never shown, logged or kept on this PC.
#
# It saves the token and Home Assistant's address in the dashboard's secrets
# folder on millitop-host, then checks the dashboard can talk to Home
# Assistant. Re-run any time to replace the token.
param(
  [string]$ServerAlias = 'millitop-host',
  # Leave empty to find Home Assistant on the server automatically.
  [string]$HaUrl = '',
  [string]$Container = 'millitop-tv-dashboard-dashboard-1'
)
$ErrorActionPreference = 'Stop'
if ($ServerAlias -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected SSH alias.' }
if ($Container -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected container name.' }
if ($HaUrl -and $HaUrl -notmatch '^https?://[A-Za-z0-9.-]+(:\d+)?/?$') { throw 'HaUrl should look like http://192.168.1.10:8123' }

$secure = Read-Host 'Paste the Home Assistant long-lived access token (hidden)' -AsSecureString
$ptr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try { $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($ptr).Trim() } finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($ptr) }
if ($token -notmatch '^[A-Za-z0-9._-]{40,1000}$') { throw "That doesn't look like a Home Assistant token (it should be one long line of letters, numbers, dots and dashes)." }

$script = @'
set -e
c="__CONTAINER__"
d="$HOME/millitop-tv-dashboard/secrets"
[ -d "$d" ] || { echo "No $d folder" >&2; exit 3; }
url='__URL__'
if [ -z "$url" ]; then
  ha=$(docker ps --format '{{.Names}} {{.Image}}' | awk 'tolower($0) ~ /home-?assistant/ {print $1; exit}')
  [ -n "$ha" ] || { echo "Couldn't find a Home Assistant container. Run again with -HaUrl http://<address>:8123" >&2; exit 4; }
  ip=$(hostname -I | awk '{print $1}')
  url="http://$ip:8123"
  echo "==> Found Home Assistant ($ha) at $url"
fi
umask 077
printf '%s' "$url" > "$d/home_assistant_url"
printf '%s' '__TOKEN__' > "$d/home_assistant_token.tmp"
chmod --reference="$d/supabase_public_key" "$d/home_assistant_token.tmp" "$d/home_assistant_url" 2>/dev/null || true
mv "$d/home_assistant_token.tmp" "$d/home_assistant_token"
echo "==> Checking the dashboard can reach Home Assistant"
docker exec "$c" node -e "
const fs=require('fs');const u=fs.readFileSync('/run/secrets/home_assistant_url','utf8').trim();const t=fs.readFileSync('/run/secrets/home_assistant_token','utf8').trim();
fetch(u+'/api/states',{headers:{Authorization:'Bearer '+t},signal:AbortSignal.timeout(10000)}).then(async r=>{
 if(r.status===401){console.error('Home Assistant refused the token. Create a new one and run this again.');process.exit(6)}
 if(!r.ok){console.error('Home Assistant answered '+r.status);process.exit(7)}
 const s=await r.json();const n={};for(const x of s){const k=x.entity_id.split('.')[0];n[k]=(n[k]||0)+1}
 const show=['light','switch','media_player','camera','lock','cover','fan','climate'].filter(k=>n[k]).map(k=>n[k]+' '+k.replace('_',' ')+(n[k]>1?'s':''));
 console.log('OK: Mavae can see Home Assistant ('+(show.join(', ')||'no lights or devices yet')+')');
}).catch(e=>{console.error('Could not reach Home Assistant at '+u+': '+e.message+'. If it is somewhere else, run again with -HaUrl.');process.exit(5)})"
'@
$script = $script.Replace('__CONTAINER__', $Container).Replace('__URL__', $HaUrl.TrimEnd('/')).Replace('__TOKEN__', $token)
$token = $null

$bytes = (New-Object Text.UTF8Encoding($false)).GetBytes(($script -replace "`r`n", "`n"))
$script = $null
$psi = New-Object Diagnostics.ProcessStartInfo 'ssh', "-oBatchMode=yes $ServerAlias bash -s"
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$proc = [Diagnostics.Process]::Start($psi)
$proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length)
$proc.StandardInput.Close()
$proc.WaitForExit()
[Array]::Clear($bytes, 0, $bytes.Length)
if ($proc.ExitCode -ne 0) { throw "Home Assistant setup failed on $ServerAlias (exit $($proc.ExitCode))." }
Write-Host 'Done. Ask Mavae in Home Hub: "turn on the living room lights" (use the names from Home Assistant).' -ForegroundColor Green
