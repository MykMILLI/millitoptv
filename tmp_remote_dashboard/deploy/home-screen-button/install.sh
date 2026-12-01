#!/usr/bin/env bash
# Adds the "Home Screen" button (back to the family Home Hub) to the tvadmin
# dashboard on millitop-host, then rebuilds it.
#
#   bash install.sh <commit-sha> [home-screen-url]
#
# Safe to re-run. Backs up web/, patches the files that are on this server
# (it does not overwrite them with the repo copy), rebuilds, health-checks,
# and restores the backup automatically if anything fails.
set -Eeuo pipefail

SHA="${1:-}"
URL="${2:-https://hub.millitop.net/home-screen}"
DASH="${DASH:-$HOME/millitop-tv-dashboard}"
REPO="MykMILLI/millitoptv"
NODE_IMAGE="node:24-bookworm-slim"

say()  { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m OK\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mFAIL\033[0m %s\n' "$*" >&2; exit 1; }

[[ "$SHA" =~ ^[0-9a-f]{40}$ ]] || die "Pass the full 40-character commit SHA: bash install.sh <sha>"

say "Preflight"
command -v docker >/dev/null || die "docker not found"
command -v curl >/dev/null || die "curl not found"
docker compose version >/dev/null 2>&1 || die "docker compose plugin not found"
cd "$DASH" 2>/dev/null || die "Dashboard folder $DASH not found (set DASH=/path)"
for f in web/main.jsx web/style.css package.json; do [[ -f "$f" ]] || die "$DASH/$f is missing"; done

CONTAINER=""
for c in $(docker ps --format '{{.Names}}'); do
  wd="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.working_dir" }}' "$c" 2>/dev/null || true)"
  if [[ -n "$wd" && "$(realpath -m "$wd")" == "$(realpath -m "$DASH")" ]] && docker exec "$c" test -f /app/server/index.mjs 2>/dev/null; then CONTAINER="$c"; break; fi
done
[[ -n "$CONTAINER" ]] || die "Could not find the running dashboard container built from $DASH. Nothing changed."
PROJECT="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project" }}' "$CONTAINER")"
SERVICE="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.service" }}' "$CONTAINER")"
CONFIGS="$(docker inspect -f '{{ index .Config.Labels "com.docker.compose.project.config_files" }}' "$CONTAINER")"
COMPOSE=(docker compose -p "$PROJECT" --project-directory "$DASH")
IFS=',' read -ra cfgs <<< "$CONFIGS"
for cfg in "${cfgs[@]}"; do [[ -f "$cfg" ]] && COMPOSE+=(-f "$cfg"); done
ok "dashboard container: $CONTAINER (project $PROJECT, service $SERVICE)"

say "Downloading the patch at ${SHA:0:12}"
STAGE="$(mktemp -d)"
curl -fsSL "https://raw.githubusercontent.com/$REPO/$SHA/tmp_remote_dashboard/deploy/home-screen-button/patch-home-button.mjs" -o "$STAGE/patch-home-button.mjs" \
  || { rm -rf "$STAGE"; die "Could not download the patch for $SHA. Nothing changed."; }
ok "patch downloaded"

STAMP="$(date +%Y%m%d-%H%M%S)"
mkdir -p backups
BACKUP="backups/pre-home-button-$STAMP.tgz"
tar czf "$BACKUP" web
ok "backup: $DASH/$BACKUP"

ROLLED_BACK=0
rollback() {
  [[ $ROLLED_BACK == 1 ]] && return; ROLLED_BACK=1
  warn "Restoring $BACKUP and restarting the previous build"
  rm -rf web && tar xzf "$BACKUP"
  "${COMPOSE[@]}" build "$SERVICE" >/dev/null 2>&1 && "${COMPOSE[@]}" up -d "$SERVICE" >/dev/null 2>&1 \
    && warn "Previous version restored and running." || warn "Restore rebuild failed; run: ${COMPOSE[*]} up -d --build $SERVICE"
}
trap 'code=$?; if [[ $code != 0 ]]; then rollback; fi; rm -rf "$STAGE"' EXIT

say "Patching the dashboard"
docker run --rm --user "$(id -u):$(id -g)" -v "$DASH:/app" -v "$STAGE:/patch:ro" -w /app "$NODE_IMAGE" \
  node /patch/patch-home-button.mjs /app "$URL"

say "Building and restarting $SERVICE (takes a few minutes)"
"${COMPOSE[@]}" build "$SERVICE"
"${COMPOSE[@]}" up -d "$SERVICE"
NEW="$("${COMPOSE[@]}" ps -q "$SERVICE" | head -1)"
[[ -n "$NEW" ]] || die "Container did not start"

say "Health check"
for i in $(seq 1 30); do
  if docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" 2>/dev/null; then break; fi
  sleep 2
  [[ $i == 30 ]] && { docker logs --tail 40 "$NEW" >&2 || true; die "Dashboard did not become healthy"; }
done
docker exec "$NEW" sh -c "grep -rqs 'home-screen' /app/dist" || die "The new build does not contain the Home Screen button"

trap 'rm -rf "$STAGE"' EXIT
echo
ok "Home Screen button deployed to the MILLITOP TV dashboard."
echo "   It opens: $URL"
echo "   Backup:   $DASH/$BACKUP"
