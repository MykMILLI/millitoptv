# Gives Mavae web search: installs a private SearXNG search engine next to the
# MILLITOP dashboard. Mavae (Qwen) uses it when she needs current facts (news,
# weather, scores, prices, hours...). Searches aren't tied to a Google or
# Perplexity account, and there's no API key.
#
#   powershell -ExecutionPolicy Bypass -File tools\setup-mavae-search.ps1
#
# - Runs container `mavae-search` on the dashboard's Docker network (no ports are
#   opened to your LAN or the internet). The dashboard reaches it at
#   http://mavae-search:8080.
# - Settings live in ~/mavae-search/settings.yml on the server (JSON answers on,
#   safe search on, rate limiter off because only the dashboard can reach it).
# - Re-running updates it. To turn search off: set MAVAE_SEARCH=off for the dashboard.
param(
  [string]$ServerAlias = 'millitop-host',
  [string]$Image = 'searxng/searxng:latest',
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
dir="$HOME/mavae-search"
mkdir -p "$dir"
if [ ! -f "$dir/settings.yml" ]; then
  secret=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
  cat > "$dir/settings.yml" <<YML
use_default_settings: true
general:
  instance_name: "Mavae search"
server:
  secret_key: "$secret"
  limiter: false
  image_proxy: false
  public_instance: false
search:
  safe_search: 1
  autocomplete: ""
  formats:
    - html
    - json
YML
  chmod 600 "$dir/settings.yml"
fi
echo "==> Downloading the search engine"
docker pull "__IMAGE__" >/dev/null
docker rm -f mavae-search >/dev/null 2>&1 || true
docker run -d --name mavae-search --restart unless-stopped --network "$net" --memory 1g \
  -v "$dir:/etc/searxng" -e SEARXNG_BASE_URL=http://mavae-search:8080/ "__IMAGE__" >/dev/null
echo "==> Waiting for it to start"
ok=0
for i in $(seq 1 40); do
  n=$(docker exec "$c" node -e "fetch('http://mavae-search:8080/search?q=weather&format=json').then(r=>r.ok?r.json():{results:[]}).then(d=>console.log((d.results||[]).length)).catch(()=>console.log(-1))" 2>/dev/null || echo -1)
  if [ "${n:--1}" -gt 0 ] 2>/dev/null; then ok=1; break; fi
  sleep 3
done
[ "$ok" = 1 ] || { echo "Search didn't answer with results. Logs:" >&2; docker logs --tail 40 mavae-search >&2; exit 4; }
echo "OK: Mavae searched the web and found $n results for 'weather'"
'@
$remote = $remote.Replace('__CONTAINER__', $Container).Replace('__IMAGE__', $Image).Replace("`r`n", "`n")
Write-Host "==> Setting up Mavae's web search on $ServerAlias" -ForegroundColor Cyan
$remote | ssh -oBatchMode=yes $ServerAlias 'bash -s'
if ($LASTEXITCODE -ne 0) { throw "Search setup failed on $ServerAlias (exit $LASTEXITCODE)." }
Write-Host "Done. Ask Mavae something current, like 'what's the weather tomorrow?'" -ForegroundColor Green
