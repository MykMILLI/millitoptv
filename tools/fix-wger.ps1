# Repairs the wger_web container on millitop-host, which crash-loops with
# "Set the DJANGO_DB_DATABASE environment variable" (its database settings are missing).
#
#   Look only (changes nothing):  powershell -ExecutionPolicy Bypass -File tools\fix-wger.ps1
#   Repair:                       powershell -ExecutionPolicy Bypass -File tools\fix-wger.ps1 -Apply
#
# Passwords are never printed. Paste everything it prints back to Claude.
param(
  [string]$ServerAlias = 'millitop-host',
  [switch]$Apply,
  [switch]$WithNginx
)
if ($ServerAlias -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected SSH alias.' }

$remote = @'
set -u
MODE="__MODE__"
NGINX="__NGINX__"
mask() { sed -E 's/^([[:space:]-]*"?[A-Za-z0-9_]*(PASS|SECRET|KEY|TOKEN)[A-Za-z0-9_]*"?[[:space:]]*[:=][[:space:]]*).*/\1***/I'; }
lab() { docker inspect -f "{{index .Config.Labels \"$2\"}}" "$1" 2>/dev/null; }

WEB=$(docker ps -a --format '{{.Names}}' | grep -i -E '^wger_?web$|wger.*web' | head -n1)
DB=$(docker ps -a --format '{{.Names}}' | grep -i -E 'wger.*db$|wger.*postgres' | head -n1)
REDIS=$(docker ps -a --format '{{.Names}}' | grep -i -E 'wger.*redis' | head -n1)
echo "web=$WEB db=$DB redis=$REDIS"
[ -n "$WEB" ] || { echo "No wger web container found."; exit 1; }

PROJECT=$(lab "$WEB" com.docker.compose.project)
WORKDIR=$(lab "$WEB" com.docker.compose.project.working_dir)
FILES=$(lab "$WEB" com.docker.compose.project.config_files)
WEBSVC=$(lab "$WEB" com.docker.compose.service)
DBSVC=$(lab "$DB" com.docker.compose.service)
REDISSVC=$(lab "$REDIS" com.docker.compose.service)
echo "project=$PROJECT service=$WEBSVC dbservice=$DBSVC redisservice=$REDISSVC"
echo "workdir=$WORKDIR files=$FILES"
echo "created=$(docker inspect -f '{{.Created}}' "$WEB")"

# Portainer keeps stacks at /data/compose/N inside its own container; find that folder on the host.
HOSTDIR="$WORKDIR"
if [ ! -d "$WORKDIR" ]; then
  for p in $(docker ps -a --format '{{.Names}}' | grep -i portainer); do
    src=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/data"}}{{.Source}}{{end}}{{end}}' "$p")
    [ -n "$src" ] && HOSTDIR="$src${WORKDIR#/data}" && echo "portainer=$p hostdir=$HOSTDIR"
  done
fi
echo "hostdir exists: $([ -d "$HOSTDIR" ] && echo yes || echo no)"
echo
echo "=== stack folder ==="
sudo -n ls -la "$HOSTDIR" 2>/dev/null || ls -la "$HOSTDIR" 2>&1 | head -n 30
echo
for f in $(echo "$FILES" | tr ',' ' '); do
  hf="$f"; [ -f "$hf" ] || hf="$HOSTDIR/$(basename "$f")"
  echo "=== $hf (secrets hidden) ==="
  (cat "$hf" 2>/dev/null || sudo -n cat "$hf" 2>/dev/null || echo "(cannot read)") | mask
  echo
done
for envf in "$HOSTDIR"/*.env "$HOSTDIR"/.env "$HOSTDIR"/config/*.env; do
  [ -e "$envf" ] || continue
  echo "=== $envf (names only) ==="
  (cat "$envf" 2>/dev/null || sudo -n cat "$envf") | grep -E '^[A-Za-z_]+=' | cut -d= -f1 | tr '\n' ' '; echo
done
echo
echo "=== settings the containers have (names only) ==="
for c in "$WEB" "$DB" "$REDIS"; do
  [ -n "$c" ] || continue
  echo "$c: $(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$c" | cut -d= -f1 | grep -v -E '^(PATH|LANG|GPG_KEY|PYTHON.*|PG_.*|REDIS_DOWNLOAD.*|HOME|TERM)$' | tr '\n' ' ')"
done
echo
echo "=== web container mounts and ports ==="
docker inspect -f '{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}}{{println}}{{end}}' "$WEB"
docker inspect -f '{{range $p,$b := .HostConfig.PortBindings}}{{$p}} -> {{range $b}}{{.HostPort}} {{end}}{{println}}{{end}}' "$WEB"
echo "compose command: $(docker compose version 2>/dev/null || docker-compose version --short 2>/dev/null || echo none)"

if [ "$MODE" != "apply" ]; then echo; echo "Look-only run finished. Nothing was changed."; exit 0; fi

echo
echo "=== repairing ==="
command -v python3 >/dev/null || { echo "STOP: python3 is not installed on this server."; exit 1; }
mkdir -p "$HOME/wger-backups"; chmod 700 "$HOME/wger-backups"
BK="$HOME/wger-backups/wger-db-$(date +%Y%m%d-%H%M%S).sql.gz"
echo "backing up the wger database to $BK ..."
docker exec "$DB" sh -c 'pg_dump -U "$POSTGRES_USER" "${POSTGRES_DB:-$POSTGRES_USER}"' | gzip > "$BK"
if [ "${PIPESTATUS[0]}" != "0" ] || [ ! -s "$BK" ]; then echo "STOP: the backup failed, nothing was changed."; exit 1; fi
chmod 600 "$BK"; echo "backup ok ($(du -h "$BK" | cut -f1))"

umask 077
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
docker inspect "$WEB" > "$WORK/web.json"
docker image inspect "$(docker inspect -f '{{.Image}}' "$WEB")" > "$WORK/img.json"
docker inspect "$DB" > "$WORK/db.json"
cat > "$WORK/build.py" <<'PY'
import json, os, secrets, shlex, sys
w = sys.argv[1]
c = json.load(open(f'{w}/web.json'))[0]
img = json.load(open(f'{w}/img.json'))[0]['Config']
db = json.load(open(f'{w}/db.json'))[0]['Config']
cfg, hc = c['Config'], c['HostConfig']
def envmap(lst): return dict(e.split('=', 1) for e in (lst or []) if '=' in e)
env, ienv, denv = envmap(cfg.get('Env')), envmap(img.get('Env')), envmap(db.get('Env'))
mine = {k: v for k, v in env.items() if ienv.get(k) != v}
added = []
def add(k, v):
    if k not in env:
        mine[k] = v; added.append(k)
add('DJANGO_DB_DATABASE', env.get('DJANGO_DB_NAME') or denv.get('POSTGRES_DB') or denv.get('POSTGRES_USER', 'wger'))
port = '8000'
for b in (hc.get('PortBindings') or {}).values():
    for x in b or []:
        port = x.get('HostPort') or port
add('SECRET_KEY', secrets.token_urlsafe(50))
port = port if port != '8000' else '8088'
add('SITE_URL', f'http://192.168.1.36:{port}')
add('CSRF_TRUSTED_ORIGINS', f'http://192.168.1.36:{port},http://millitop-host:{port},http://localhost:{port}')
add('TIME_ZONE', 'America/New_York')
add('DJANGO_PERFORM_MIGRATIONS', 'True')
if env.get('DJANGO_CACHE_BACKEND', '').startswith('django_redis'):
    add('DJANGO_CACHE_CLIENT_CLASS', 'django_redis.client.DefaultClient')
    add('DJANGO_CACHE_TIMEOUT', '1296000')
with open(f'{w}/env', 'w') as f:
    for k, v in mine.items():
        f.write(f'{k}={v}\n')
a = ['docker', 'run', '-d', '--name', c['Name'].lstrip('/'), '--env-file', f'{w}/env']
for k, v in (cfg.get('Labels') or {}).items():
    if (img.get('Labels') or {}).get(k) != v:
        a += ['--label', f'{k}={v}']
nets = c['NetworkSettings']['Networks']
first = True
for n, d in nets.items():
    if not first: break
    a += ['--network', n]
    for al in d.get('Aliases') or []:
        if al != c['Id'][:12] and al != c['Config']['Hostname']:
            a += ['--network-alias', al]
    first = False
ports = []
for p, b in (hc.get('PortBindings') or {}).items():
    for x in b or []:
        hip = x.get('HostIp') or ''
        ports += ['-p', (hip + ':' if hip else '') + f"{x['HostPort']}:{p}"]
if not ports:
    ports = ['-p', '8088:8000/tcp']
PORTS_AT = len(a)
for m in c.get('Mounts') or []:
    src = m['Name'] if m['Type'] == 'volume' else m['Source']
    a += ['-v', f"{src}:{m['Destination']}" + ('' if m.get('RW', True) else ':ro')]
rp = hc.get('RestartPolicy') or {}
if rp.get('Name'):
    a += ['--restart', rp['Name'] + (f":{rp['MaximumRetryCount']}" if rp['Name'] == 'on-failure' and rp.get('MaximumRetryCount') else '')]
h = cfg.get('Healthcheck')
if h and h != img.get('Healthcheck') and h.get('Test'):
    t = h['Test']
    cmd = t[1] if t[0] == 'CMD-SHELL' else ' '.join(shlex.quote(x) for x in t[1:])
    a += ['--health-cmd', cmd]
    for k, flag in (('Interval', '--health-interval'), ('Timeout', '--health-timeout'), ('StartPeriod', '--health-start-period')):
        if h.get(k): a += [flag, f"{h[k] // 1_000_000_000}s"]
    if h.get('Retries'): a += ['--health-retries', str(h['Retries'])]
if cfg.get('User') and cfg.get('User') != img.get('User'): a += ['--user', cfg['User']]
if cfg.get('WorkingDir') and cfg.get('WorkingDir') != img.get('WorkingDir'): a += ['--workdir', cfg['WorkingDir']]
ep, cm = cfg.get('Entrypoint'), cfg.get('Cmd')
tail = []
if ep and ep != img.get('Entrypoint'):
    a += ['--entrypoint', ep[0]]; tail = ep[1:] + (cm or [])
elif cm and cm != img.get('Cmd'):
    tail = cm
a += [cfg['Image']] + tail
json.dump(a[:PORTS_AT] + ports + a[PORTS_AT:], open(f'{w}/run.json', 'w'))
json.dump(a, open(f'{w}/run_noports.json', 'w'))
print('adding settings: ' + ' '.join(added))
for k in ('DJANGO_DEBUG', 'DJANGO_SECURE_SSL_REDIRECT', 'DJANGO_CSRF_COOKIE_SECURE', 'DJANGO_SESSION_COOKIE_SECURE', 'DJANGO_DB_HOST', 'DJANGO_DB_PORT', 'DJANGO_CACHE_LOCATION', 'DJANGO_ALLOWED_HOSTS'):
    if k in env: print(f'  {k}={env[k]}')
PY
python3 "$WORK/build.py" "$WORK" || { echo "STOP: could not read the container settings."; exit 1; }

# A stopped copy left by an earlier run is the original broken container; the backup above covers the data.
if docker inspect "${WEB}_old" >/dev/null 2>&1; then
  if [ "$(docker inspect -f '{{.State.Running}}' "${WEB}_old")" = "true" ]; then echo "STOP: ${WEB}_old is running."; exit 1; fi
  docker rm "${WEB}_old" >/dev/null && echo "removed the stopped ${WEB}_old from the earlier run"
fi
RESTART=$(docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' "$WEB")
echo "setting the broken container aside as ${WEB}_old ..."
docker update --restart=no "$WEB" >/dev/null
docker stop "$WEB" >/dev/null 2>&1
docker rename "$WEB" "${WEB}_old"
RUNJSON="$WORK/run.json"; [ "$NGINX" = "1" ] && RUNJSON="$WORK/run_noports.json"
startweb() { python3 -c 'import json,subprocess,sys; sys.exit(subprocess.call(json.load(open(sys.argv[1]))))' "$1"; }
echo "starting the repaired container ..."
startweb "$RUNJSON"
RC=$?
ok=no
if [ "$RC" = "0" ]; then
  echo "waiting up to 8 minutes for wger to start (it updates its database the first time) ..."
  for i in $(seq 1 96); do
    sleep 5
    st=$(docker inspect -f '{{.State.Status}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.RestartCount}}' "$WEB" 2>/dev/null)
    case "$st" in running\|healthy\|*) ok=yes; break;; esac
    case "$st" in *\|*\|[3-9]|*\|*\|[1-9][0-9]*) echo "it keeps crashing"; break;; esac
    if [ "$i" -ge 18 ] && case "$st" in *unhealthy*) true;; *) false;; esac && docker logs --tail 3 "$WEB" 2>&1 | grep -q -E 'Error|Exception'; then echo "it started but wger is failing"; break; fi
  done
fi
echo "state: $(docker inspect -f '{{.State.Status}} {{if .State.Health}}{{.State.Health.Status}}{{end}} restarts={{.RestartCount}}' "$WEB" 2>/dev/null)"
echo "-- last log lines:"
docker logs --tail 12 "$WEB" 2>&1 | mask
if [ "$ok" != "yes" ]; then
  echo "Did not start - putting the old container back exactly as it was."
  docker rm -f "$WEB" >/dev/null 2>&1
  docker rename "${WEB}_old" "$WEB"
  docker update --restart="${RESTART:-unless-stopped}" "$WEB" >/dev/null
  docker start "$WEB" >/dev/null
  echo "NOT REPAIRED - paste this output to Claude. Database backup kept at $BK"
  exit 1
fi
docker rm "${WEB}_old" >/dev/null && echo "removed the old container"
PORT=8088
if [ "$NGINX" = "1" ]; then
  echo
  echo "=== adding nginx for wger's pictures and styling ==="
  docker exec -w /home/wger/src "$WEB" python3 manage.py collectstatic --no-input --verbosity 0 && echo "static files collected"
  NET=$(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$WEB" | awk '{print $1}')
  CONF="$HOME/wger-nginx/default.conf"; mkdir -p "$HOME/wger-nginx"; chmod 755 "$HOME/wger-nginx"
  cat > "$CONF" <<NGX
server {
  listen 80;
  client_max_body_size 100M;
  resolver 127.0.0.11 valid=10s;
  set \$wger http://$WEB:8000;
  location /static/ { alias /wger/static/; expires 7d; }
  location /media/  { alias /wger/media/; }
  location / {
    proxy_pass \$wger;
    proxy_set_header Host \$http_host;
    proxy_set_header X-Real-IP \$remote_addr;
    proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto \$scheme;
    proxy_redirect off;
    proxy_read_timeout 240s;
  }
}
NGX
  chmod 644 "$CONF"
  SVOL=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/home/wger/static"}}{{.Name}}{{end}}{{end}}' "$WEB")
  MVOL=$(docker inspect -f '{{range .Mounts}}{{if eq .Destination "/home/wger/media"}}{{.Name}}{{end}}{{end}}' "$WEB")
  docker rm -f wger_nginx >/dev/null 2>&1
  docker run -d --name wger_nginx --restart unless-stopped --network "$NET" -p 8088:80 \
    --label com.docker.compose.project="$PROJECT" --label com.docker.compose.service=nginx \
    -v "$SVOL":/wger/static:ro -v "$MVOL":/wger/media:ro -v "$CONF":/etc/nginx/conf.d/default.conf:ro \
    nginx:stable-alpine >/dev/null
  sleep 4
  CSS=$(curl -s -m 10 "http://127.0.0.1:8088/en/software/features" | grep -o -E '/static/[^"]+\.css' | head -n1)
  CODE=$(curl -s -o /dev/null -w '%{http_code}' -m 10 "http://127.0.0.1:8088$CSS")
  echo "styling file ${CSS:-(none found)}: $CODE"
  if [ "$(docker inspect -f '{{.State.Running}}' wger_nginx 2>/dev/null)" != "true" ] || [ -z "$CSS" ] || [ "$CODE" != "200" ]; then
    echo "nginx did not work - putting wger back on port 8088 directly."
    docker logs --tail 10 wger_nginx 2>&1
    docker rm -f wger_nginx >/dev/null 2>&1
    docker rm -f "$WEB" >/dev/null 2>&1
    startweb "$WORK/run.json" >/dev/null
    echo "NGINX NOT ADDED - wger still works without styling. Paste this output to Claude."
  else
    echo "nginx is serving wger on port 8088"
  fi
fi
printf 'API on port %s: ' "$PORT"; sleep 2; curl -s -o /dev/null -w '%{http_code}\n' -m 20 "http://127.0.0.1:$PORT/api/v2/exercise/?limit=1" || echo "no answer"
echo
echo "=== wger accounts ==="
docker exec -w /home/wger/src "$WEB" python3 manage.py shell -c "
from django.contrib.auth.models import User
for u in User.objects.order_by('id')[:30]:
    print(' ', u.username, '(admin)' if u.is_superuser else '', '<-- STILL HAS THE DEFAULT PASSWORD adminadmin, change it' if u.check_password('adminadmin') else '')
" 2>/dev/null || echo "(could not list accounts)"
echo "REPAIRED. Database backup kept at $BK"
'@
$remote = $remote -replace '__NGINX__', $(if ($WithNginx) { '1' } else { '0' })
if ($Apply) { $remote = $remote -replace '__MODE__', 'apply' } else { $remote = $remote -replace '__MODE__', 'look' }
$remote = $remote -replace "`r", ''
# Send the script as base64 so Windows can't mangle quotes or line endings on the way.
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($remote))
ssh $ServerAlias "echo $b64 | base64 -d | bash"
