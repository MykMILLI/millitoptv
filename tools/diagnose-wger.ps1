# Read-only check of the wger fitness server on millitop-host (changes nothing).
# Shows why a container is "unhealthy" so it can be fixed, and whether Home Hub can reach it.
#
#   powershell -ExecutionPolicy Bypass -File tools\diagnose-wger.ps1
#
# Paste everything it prints back to Claude.
param([string]$ServerAlias = 'millitop-host')
if ($ServerAlias -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected SSH alias.' }

$remote = @'
echo "=== wger containers ==="
docker ps -a --format '{{.Names}}|{{.Image}}|{{.Status}}|{{.Ports}}' | grep -i -E 'wger|nginx|celery|redis|postgres' || echo "(no wger containers found)"
echo
for c in $(docker ps -a --format '{{.Names}}' | grep -i wger); do
  echo "=== $c ==="
  docker inspect -f 'image={{.Config.Image}} state={{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} restarts={{.RestartCount}} started={{.State.StartedAt}}' "$c"
  echo "networks: $(docker inspect -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$c")"
  echo "compose: $(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$c" 2>/dev/null)"
  if [ "$(docker inspect -f '{{if .State.Health}}yes{{end}}' "$c")" = "yes" ]; then
    echo "-- health check: $(docker inspect -f '{{json .Config.Healthcheck.Test}}' "$c")"
    docker inspect -f '{{range .State.Health.Log}}{{.End}} exit={{.ExitCode}} {{printf "%.300s" .Output}}{{println}}{{end}}' "$c" | tail -n 3
  fi
  echo "-- last log lines:"
  docker logs --tail 25 "$c" 2>&1 | sed -E 's/(password|secret|token|key)=[^ ]*/\1=***/Ig'
  echo
done
echo "=== settings (secrets hidden) ==="
for c in $(docker ps -a --format '{{.Names}}' | grep -i -E 'wger.*(web|server)|^wger$'); do
  docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$c" | grep -E '^(SITE_URL|CSRF_TRUSTED_ORIGINS|ALLOWED_HOSTS|DJANGO_DEBUG|WGER_INSTANCE|ALLOW_REGISTRATION|ENABLE_EMAIL|DJANGO_DB_ENGINE|DJANGO_CACHE_BACKEND|EXERCISE_CACHE_TTL|SYNC_EXERCISES_ON_STARTUP|DOWNLOAD_EXERCISE_IMAGES_ON_STARTUP|USE_CELERY|TIME_ZONE)=' || true
done
echo
echo "=== disk and memory ==="
df -h / /var/lib/docker 2>/dev/null | sed -n '1,3p'
free -m | sed -n '1,2p'
echo
echo "=== can the API answer? ==="
for port in $(docker ps --format '{{.Names}} {{.Ports}}' | grep -i wger | grep -oE '0\.0\.0\.0:[0-9]+' | cut -d: -f2 | sort -u); do
  printf 'port %s: ' "$port"; curl -s -o /dev/null -w '%{http_code} in %{time_total}s\n' -m 10 "http://127.0.0.1:$port/api/v2/exercise/?limit=1" || echo "no answer"
done
'@
$remote = $remote -replace "`r", ''
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($remote))
ssh $ServerAlias "echo $b64 | base64 -d | bash"
