#!/usr/bin/env bash
# Runs ON the host. Installs the MILLITOP web app + stream proxy into the
# running dashboard compose project, rebuilds it and health-checks it.
# Usage: bash install-web-app.sh <staging-dir>
set -euo pipefail
STAGE="${1:?staging dir}"
die(){ echo "ERROR: $*" >&2; exit 1; }
ok(){ echo "OK: $*"; }
for f in server/stream-proxy.mjs server/stream-proxy.test.mjs server/index.mjs.orig server/index.mjs.new server/dvr-routes.mjs.orig server/dvr-routes.mjs.new Dockerfile.orig Dockerfile.new web-app/index.html; do
  [[ -e "$STAGE/$f" ]] || die "staging is missing $f"
done
command -v docker >/dev/null || die "docker not found"
docker compose version >/dev/null 2>&1 || die "docker compose plugin not found"

CONTAINER=""
for c in $(docker ps --format '{{.Names}}'); do
  if docker exec "$c" test -f /app/server/index.mjs 2>/dev/null; then CONTAINER="$c"; break; fi
done
[[ -n "$CONTAINER" ]] || die "no running container with /app/server/index.mjs"
DASH="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' "$CONTAINER")"
PROJECT="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project" }}' "$CONTAINER")"
SERVICE="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.service" }}' "$CONTAINER")"
CONFIGS="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.config_files" }}' "$CONTAINER")"
[[ -n "$DASH" && -d "$DASH" ]] || die "could not determine dashboard directory"
echo "Dashboard dir: $DASH  project: $PROJECT  service: $SERVICE"
COMPOSE=(docker compose -p "$PROJECT" --project-directory "$DASH")
IFS=',' read -ra cfgs <<<"$CONFIGS"
for cfg in "${cfgs[@]}"; do [[ -f "$cfg" ]] && COMPOSE+=(-f "$cfg"); done
cd "$DASH"

# The host copies must match either the base version (first deploy) or the
# version this script installed earlier (re-deploy).
norm(){ tr -d '\r' <"$1" | sed -e '$a\'; }
check_base(){ # host-file orig new
  if diff -q <(norm "$1") <(norm "$2") >/dev/null || diff -q <(norm "$1") <(norm "$3") >/dev/null; then return 0; fi
  diff <(norm "$1") <(norm "$2") | head -40 || true
  die "host $1 matches neither the expected base nor the previously installed version. Nothing changed. Send me the diff above."
}
check_base server/index.mjs "$STAGE/server/index.mjs.orig" "$STAGE/server/index.mjs.new"
check_base server/dvr-routes.mjs "$STAGE/server/dvr-routes.mjs.orig" "$STAGE/server/dvr-routes.mjs.new"
check_base Dockerfile "$STAGE/Dockerfile.orig" "$STAGE/Dockerfile.new"

# .env: the browser Origin must be allowed.
PUBLIC="https://tvadmin.millitop.net"
if [[ -f .env ]] && ! grep -E '^ALLOWED_ORIGINS=' .env | grep -q "$PUBLIC"; then
  echo "WARN: ALLOWED_ORIGINS in .env does not include $PUBLIC - the web app's API calls would be rejected. Add it and re-run: ${COMPOSE[*]} up -d $SERVICE"
fi

BACKUP="$DASH/../millitop-dashboard-backup-web-$(date +%Y%m%d-%H%M%S).tgz"
tar czf "$BACKUP" server Dockerfile $( [[ -d web-app ]] && echo web-app )
ok "backup: $BACKUP"

rollback(){
  echo "Rolling back..." >&2
  tar xzf "$BACKUP" -C "$DASH"
  "${COMPOSE[@]}" build "$SERVICE" >/dev/null 2>&1 && "${COMPOSE[@]}" up -d "$SERVICE" >/dev/null 2>&1 \
    && echo "Previous version restored." >&2 || echo "Restore rebuild failed; run: ${COMPOSE[*]} up -d --build $SERVICE" >&2
}

cp "$STAGE/server/stream-proxy.mjs" "$STAGE/server/stream-proxy.test.mjs" server/
cp "$STAGE/server/index.mjs.new" server/index.mjs
cp "$STAGE/server/dvr-routes.mjs.new" server/dvr-routes.mjs
cp "$STAGE/Dockerfile.new" Dockerfile
rm -rf web-app && mkdir web-app && cp -r "$STAGE/web-app/." web-app/
ok "files installed"

if ! { "${COMPOSE[@]}" build "$SERVICE" && "${COMPOSE[@]}" up -d "$SERVICE"; }; then rollback; die "build failed (proxy tests run during the build)"; fi
NEW="$("${COMPOSE[@]}" ps -q "$SERVICE" | head -1)"
for i in $(seq 1 30); do
  if docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" 2>/dev/null; then ok "dashboard healthy"; break; fi
  [[ $i == 30 ]] && { docker logs --tail 40 "$NEW" >&2 || true; rollback; die "dashboard did not become healthy"; }
  sleep 2
done
docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/app/').then(r=>{console.log('/app/ status',r.status);process.exit(r.ok?0:1)})" || { rollback; die "/app/ not served"; }
ok "web app live at $PUBLIC/app/"
