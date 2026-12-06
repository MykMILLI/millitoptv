# Lets the family's wger admin account create accounts for everyone else, so Home Hub's
# "Connect everyone" button works. Changes one wger setting for one user
# ("can add users via the API"); nothing else.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-wger-family.ps1 -WgerUser yourwgername
param(
  [Parameter(Mandatory = $true)][string]$WgerUser,
  [string]$ServerAlias = 'millitop-host'
)
$ErrorActionPreference = 'Stop'
if ($ServerAlias -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected SSH alias.' }
if ($WgerUser -notmatch '^[A-Za-z0-9@.+_-]{1,150}$') { throw 'That does not look like a wger username.' }
$remote = @'
set -e
c=$(docker ps --format '{{.Names}}' | grep -i wger | grep -i -E 'web|server|wger$' | head -n1)
[ -n "$c" ] || { echo "No running wger web container found."; exit 1; }
echo "wger container: $c"
docker exec "$c" sh -c 'cd /home/wger/src 2>/dev/null || true; python3 manage.py add-user-rest "$0"' "__USER__" \
  && echo "OK: __USER__ can now add family accounts through the API."
'@
$remote = ($remote -replace "`r", '') -replace '__USER__', $WgerUser
$remote | ssh $ServerAlias 'bash -s'
