# Connects Drive's Study section to Mavae: creates a new shared key and saves it
# on the MILLITOP dashboard (secret drive_bridge_key) and in Drive's config
# volume (/config/mavae/drive_bridge_key), plus the LAN address Drive uses to
# reach the dashboard (long lessons outlast a proxy's timeout). The key is
# never printed. Re-run to rotate the key.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-drive-study-key.ps1
param(
  [string]$HostAlias = 'millitop-host',
  [string]$DriveContainer = 'millitop-drive',
  [string]$DashboardContainer = 'millitop-tv-dashboard-dashboard-1',
  [string]$DashboardLanUrl = 'http://192.168.1.36:8185'
)
$ErrorActionPreference = 'Stop'
foreach ($name in @($HostAlias, $DriveContainer, $DashboardContainer)) {
  if ($name -notmatch '^[a-zA-Z0-9._@-]+$') { throw "Unexpected name: $name" }
}
if ($DashboardLanUrl -notmatch '^https?://[A-Za-z0-9.:-]+$') { throw 'Unexpected dashboard URL.' }

$bytes = New-Object byte[] 36
[System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
$key = [Convert]::ToBase64String($bytes).Replace('+', '-').Replace('/', '_').TrimEnd('=')

$script = @'
set -e
d="$HOME/millitop-tv-dashboard/secrets"
[ -d "$d" ] || { echo "No $d folder" >&2; exit 3; }
umask 077
printf '%s' '__KEY__' > "$d/drive_bridge_key"
chmod --reference="$d/supabase_public_key" "$d/drive_bridge_key" 2>/dev/null || true
docker exec -i __DRIVE__ sh -c 'mkdir -p /config/mavae && umask 077 && cat > /config/mavae/drive_bridge_key' <<'KEY'
__KEY__
KEY
docker exec __DRIVE__ sh -c "printf '%s' '__URL__' > /config/mavae/millitop_url"
# Reachability check from Drive (the key is checked by the dashboard: 400 = key accepted, user missing).
code=$(docker exec __DRIVE__ sh -c "wget -q -S -O /dev/null --header='Content-Type: application/json' --header=\"x-drive-key: \$(cat /config/mavae/drive_bridge_key)\" --post-data='{}' __URL__/api/drive/mavae/study 2>&1 | awk '/^ +HTTP\//{print \$2; exit}'")
echo "Dashboard answered Drive with HTTP $code (400 means the key works)."
[ "$code" = "400" ]
'@
$body = $script.Replace('__KEY__', $key).Replace('__DRIVE__', $DriveContainer).Replace('__URL__', $DashboardLanUrl).Replace("`r", '')
$bytesOut = (New-Object Text.UTF8Encoding($false)).GetBytes($body)
$psi = New-Object Diagnostics.ProcessStartInfo 'ssh', "-oBatchMode=yes $HostAlias bash -s"
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true
$proc = [Diagnostics.Process]::Start($psi)
$proc.StandardInput.BaseStream.Write($bytesOut, 0, $bytesOut.Length)
$proc.StandardInput.Close()
$proc.WaitForExit()
$key = $null
[Array]::Clear($bytesOut, 0, $bytesOut.Length)
if ($proc.ExitCode -ne 0) { throw "Setting the Study key failed (exit $($proc.ExitCode))." }
Write-Host 'Done. Drive Study is connected to Mavae.' -ForegroundColor Green
