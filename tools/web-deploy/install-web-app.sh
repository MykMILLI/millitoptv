#!/usr/bin/env bash
# Runs ON the host. Installs the MILLITOP web app, stream proxy and household
# sign-in into the running dashboard compose project, applies the sign-in
# database tables (additive), rebuilds and health-checks it. Rolls back on
# any failure.
# Usage: bash install-web-app.sh <staging-dir>
set -euo pipefail
STAGE="${1:?staging dir}"
die(){ echo "ERROR: $*" >&2; exit 1; }
ok(){ echo "OK: $*"; }
warn(){ echo "WARN: $*" >&2; }
[[ -d "$STAGE/managed" && -d "$STAGE/added" && -f "$STAGE/web-app/index.html" ]] || die "staging is incomplete"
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

# Host copies of files we patch must be a version we shipped before.
norm(){ tr -d '\r' <"$1" | sed -e '$a\'; }
same(){ diff -q <(norm "$1") <(norm "$2") >/dev/null; }
while IFS= read -r -d '' new; do
  rel="${new#"$STAGE/managed/"}"
  [[ -f "$rel" ]] || die "host is missing $rel. Nothing changed."
  same "$rel" "$new" && continue
  matched=0
  for known in "$STAGE/known/$rel".*; do
    [[ -f "$known" ]] && same "$rel" "$known" && { matched=1; break; }
  done
  if [[ $matched == 0 ]]; then
    diff <(norm "$rel") <(norm "$new") | head -40 || true
    die "host $rel was changed by hand (it matches no version from the repo). Nothing changed. Send me the diff above."
  fi
done < <(find "$STAGE/managed" -type f -print0)
ok "host files match known versions"

# Optional files: updated only when the host copy is one we shipped before;
# a hand-edited host copy is kept as it is.
if [[ -d "$STAGE/optional" ]]; then
  while IFS= read -r -d '' new; do
    rel="${new#"$STAGE/optional/"}"
    keep=1
    if [[ ! -f "$rel" ]] || same "$rel" "$new"; then
      keep=0
    else
      for known in "$STAGE/known/$rel".*; do
        [[ -f "$known" ]] && same "$rel" "$known" && { keep=0; break; }
      done
    fi
    if [[ $keep == 1 ]]; then
      rm -f "$new"
      warn "kept the server's own $rel (it was changed on the server). Everything else still updates; Mavae's new personality just isn't added to that file."
    fi
  done < <(find "$STAGE/optional" -type f -print0)
fi

# .env: the browser Origin must be allowed.
PUBLIC="https://tvadmin.millitop.net"
if [[ -f .env ]] && ! grep -E '^ALLOWED_ORIGINS=' .env | grep -q "$PUBLIC"; then
  warn "ALLOWED_ORIGINS in .env does not include $PUBLIC - the web app's API calls would be rejected. Add it and re-run: ${COMPOSE[*]} up -d $SERVICE"
fi

BACKUP="$DASH/../millitop-dashboard-backup-web-$(date +%Y%m%d-%H%M%S).tgz"
tar czf "$BACKUP" server web Dockerfile package.json $( [[ -f package-lock.json ]] && echo package-lock.json ) $( [[ -d web-app ]] && echo web-app )
ok "backup: $BACKUP"

rollback(){
  echo "Rolling back..." >&2
  rm -rf server/account-web server/watch-party-web
  rm -f server/watch-party-*.mjs server/watch-party-schema.sql web/WatchPartyPanel.jsx
  rm -f server/mavae-import*.mjs server/mavae-study*.mjs server/mavae-study-schema.sql server/verify-mavae-study-schema.mjs server/mavae-books*.mjs server/mavae-stories*.mjs server/mavae-teacher*.mjs server/mavae-coach*.mjs server/mavae-food*.mjs server/hub-tv-routes*.mjs
  rm -f server/account-routes.mjs server/account-mailer.mjs server/account-routes.test.mjs server/account-schema.sql web/HouseholdLoginsPanel.jsx web/PlaybackDiagnosticsPanel.jsx web/DeviceLogsPanel.jsx server/playback-diagnostics-routes.mjs server/hub-mavae-routes.mjs server/hub-mavae-routes.test.mjs server/mavae-voice.mjs server/mavae-voice.test.mjs server/mavae-persona.mjs server/mavae-lessons.mjs server/mavae-lessons.test.mjs web/MavaeLessonsPanel.jsx server/home-assistant.mjs server/home-assistant.test.mjs server/ears.mjs server/ears.test.mjs server/mavae-journal.mjs server/mavae-journal.test.mjs web/MavaeJournalPanel.jsx server/mavae-search.mjs server/mavae-search.test.mjs server/mavae-math.mjs server/mavae-math.test.mjs server/mavae-expertise.mjs server/mavae-expertise.test.mjs server/mavae-drive.mjs server/mavae-drive.test.mjs server/hub-mavae-drive.test.mjs server/mavae-drive-schema.sql server/verify-mavae-drive-schema.mjs
  tar xzf "$BACKUP" -C "$DASH"
  "${COMPOSE[@]}" build "$SERVICE" >/dev/null 2>&1 && "${COMPOSE[@]}" up -d "$SERVICE" >/dev/null 2>&1 \
    && echo "Previous version restored." >&2 || echo "Restore rebuild failed; run: ${COMPOSE[*]} up -d --build $SERVICE" >&2
}

cp -r "$STAGE/added/." .
cp -r "$STAGE/managed/." .
[[ -d "$STAGE/optional" ]] && cp -r "$STAGE/optional/." .
# Mavae reads PDF books with pdfjs-dist. The server keeps its own package.json,
# so the package is added there (pinned), the same way watch parties added nodemailer.
if ! grep -q '"pdfjs-dist"' package.json; then
  if docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e npm_config_update_notifier=false -v "$DASH:/app" -w /app node:24-bookworm-slim \
      npm install --save-exact --no-audit --no-fund pdfjs-dist@6.5.438 >/tmp/mtv-pdfjs.log 2>&1; then
    ok "pdfjs-dist added (PDF books)"
  else
    cat /tmp/mtv-pdfjs.log >&2; rollback; die "could not add pdfjs-dist"
  fi
fi
rm -rf web-app && mkdir web-app && cp -r "$STAGE/web-app/." web-app/
ok "files installed"

# Household sign-in tables (new tables only; safe to re-run).
envval(){ [[ -f .env ]] && grep -E "^$1=" .env | tail -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'$//" || true; }
DB_HOST="$(envval DB_HOST)"; DB_NAME="$(envval DB_NAME)"; DB_NAME="${DB_NAME:-postgres}"
SCHEMA_OK=0
DB_CANDIDATES=()
[[ -n "$DB_HOST" ]] && docker ps --format '{{.Names}}' | grep -qx "$DB_HOST" && DB_CANDIDATES+=("$DB_HOST")
while read -r n; do [[ -n "$n" ]] && DB_CANDIDATES+=("$n"); done < <(docker ps --format '{{.Names}} {{.Image}}' | awk '/postgres|supabase\/postgres/ {print $1}')
for db in "${DB_CANDIDATES[@]}"; do
  for user in postgres supabase_admin; do
    has="$(docker exec -u postgres "$db" psql -U "$user" -d "$DB_NAME" -tAc "select to_regclass('millitop_tv.households') is not null" 2>/dev/null || true)"
    [[ "$has" == "t" ]] || continue
    owner="$(docker exec -u postgres "$db" psql -U "$user" -d "$DB_NAME" -tAc "select tableowner from pg_tables where schemaname='millitop_tv' and tablename='households'")"
    if { [[ -n "$owner" && "$owner" != "$user" ]] && echo "SET ROLE \"$owner\";"; cat server/account-schema.sql; } \
      | docker exec -i -u postgres "$db" psql -q -U "$user" -d "$DB_NAME" -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/mtv-account-psql.err; then
      ok "sign-in tables ready in $db (db $DB_NAME, as $user${owner:+, owner $owner})"
      # Mavae's Drive links (additive). If this fails the deploy still goes ahead; only
      # "link my Drive" stays off until the table exists.
      if [[ -f server/mavae-drive-schema.sql ]]; then
        if { [[ -n "$owner" && "$owner" != "$user" ]] && echo "SET ROLE \"$owner\";"; cat server/mavae-drive-schema.sql; } \
          | docker exec -i -u postgres "$db" psql -q -U "$user" -d "$DB_NAME" -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/mtv-mavae-drive-psql.err; then
          ok "Mavae Drive link table ready in $db"
        else
          cat /tmp/mtv-mavae-drive-psql.err >&2
          warn "Mavae Drive link table could not be created. Run server/mavae-drive-schema.sql as the database owner. Linking Drive stays off until then."
        fi
      fi
      # Watch party tables (additive, safe to re-run). Without them the watch party
      # API answers "migration pending"; the rest of the dashboard is unaffected.
      if [[ -f server/watch-party-schema.sql ]]; then
        if { [[ -n "$owner" && "$owner" != "$user" ]] && echo "SET ROLE \"$owner\";"; cat server/watch-party-schema.sql; } \
          | docker exec -i -u postgres "$db" psql -q -U "$user" -d "$DB_NAME" -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/mtv-watch-party-psql.err; then
          ok "watch party tables ready in $db"
        else
          cat /tmp/mtv-watch-party-psql.err >&2
          warn "Watch party tables could not be created. Run server/watch-party-schema.sql as the database owner."
        fi
      fi
      # Mavae's classes, books and stories (additive, safe to re-run).
      if [[ -f server/mavae-study-schema.sql ]]; then
        if { [[ -n "$owner" && "$owner" != "$user" ]] && echo "SET ROLE \"$owner\";"; cat server/mavae-study-schema.sql; } \
          | docker exec -i -u postgres "$db" psql -q -U "$user" -d "$DB_NAME" -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/mtv-study-psql.err; then
          ok "Mavae study tables ready in $db"
        else
          cat /tmp/mtv-study-psql.err >&2
          warn "Mavae study tables could not be created. Run server/mavae-study-schema.sql as the database owner."
        fi
      fi
      # Media caches: the subtitle library and saved provider lists are kept in
      # the database, not on the container's disk (additive, safe to re-run).
      # Without the tables the dashboard falls back to temporary files.
      if [[ -f server/media-cache-schema.sql ]]; then
        if { [[ -n "$owner" && "$owner" != "$user" ]] && echo "SET ROLE \"$owner\";"; cat server/media-cache-schema.sql; } \
          | docker exec -i -u postgres "$db" psql -q -U "$user" -d "$DB_NAME" -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/mtv-media-cache-psql.err; then
          ok "media cache tables ready in $db"
        else
          cat /tmp/mtv-media-cache-psql.err >&2
          warn "Media cache tables could not be created. Run server/media-cache-schema.sql as the database owner. Subtitles and saved lists use temporary files until then."
        fi
      fi
      # Household controls: payment lockdown and optional features (additive, safe to re-run).
      # Without the table every household stays unlocked and extras stay off.
      if [[ -f server/household-controls-schema.sql ]]; then
        if { [[ -n "$owner" && "$owner" != "$user" ]] && echo "SET ROLE \"$owner\";"; cat server/household-controls-schema.sql; } \
          | docker exec -i -u postgres "$db" psql -q -U "$user" -d "$DB_NAME" -v ON_ERROR_STOP=1 >/dev/null 2>/tmp/mtv-controls-psql.err; then
          ok "household controls table ready in $db"
        else
          cat /tmp/mtv-controls-psql.err >&2
          warn "Household controls table could not be created. Run server/household-controls-schema.sql as the database owner. Lockdown and feature toggles stay off until then."
        fi
      fi
      SCHEMA_OK=1
    else
      cat /tmp/mtv-account-psql.err >&2
      rollback; die "sign-in tables could not be created in $db"
    fi
    break 2
  done
done
if [[ $SCHEMA_OK == 0 ]]; then
  warn "No local Postgres container with millitop_tv was found. Run server/account-schema.sql as the database owner."
  warn "Until then the app keeps using pairing codes and shows no email sign-in errors."
fi

if ! { "${COMPOSE[@]}" build "$SERVICE" && "${COMPOSE[@]}" up -d "$SERVICE"; }; then rollback; die "build failed (tests run during the build)"; fi
NEW="$("${COMPOSE[@]}" ps -q "$SERVICE" | head -1)"
for i in $(seq 1 30); do
  if docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/api/health').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" 2>/dev/null; then ok "dashboard healthy"; break; fi
  [[ $i == 30 ]] && { docker logs --tail 40 "$NEW" >&2 || true; rollback; die "dashboard did not become healthy"; }
  sleep 2
done
docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/app/').then(r=>{console.log('/app/ status',r.status);process.exit(r.ok?0:1)})" || { rollback; die "/app/ not served"; }
docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/join/').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" || { rollback; die "/join/ not served"; }
docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/watch').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))" || { rollback; die "/watch not served"; }
if docker exec "$NEW" node -e "fetch('http://127.0.0.1:3000/api/watch/lookup/ABCDEFGH').then(r=>process.exit(r.status===503?1:0)).catch(()=>process.exit(1))"; then
  ok "watch party API ready at $PUBLIC/watch"
else
  warn "watch party API reports 'migration pending': run server/watch-party-schema.sql as the database owner."
fi
ok "web app live at $PUBLIC/app/ ; invite page at $PUBLIC/join"

# What people actually get goes through Cloudflare: make sure it is this build.
if command -v curl >/dev/null && command -v sha256sum >/dev/null; then
  want="$(sha256sum web-app/main.dart.js | cut -d' ' -f1)"
  got="$(curl -s --max-time 60 "$PUBLIC/app/main.dart.js?deploy-check=$(date +%s)" | sha256sum | cut -d' ' -f1)"
  plain="$(curl -s --max-time 60 "$PUBLIC/app/main.dart.js" | sha256sum | cut -d' ' -f1)"
  if [[ "$plain" == "$want" ]]; then
    ok "public site serves this build"
  elif [[ "$got" == "$want" ]]; then
    warn "Cloudflare is still handing out an OLD cached copy of the app."
    warn "Purge it: Cloudflare > Caching > Configuration > Purge Cache > Custom Purge > Prefix: ${PUBLIC#https://}/app/"
    warn "and add a Cache Rule: hostname ${PUBLIC#https://} and URI path starts with /app/ -> Bypass cache."
  else
    warn "Could not confirm what the public site serves (network or Cloudflare problem). Open $PUBLIC/app/ and check the version under Sign in."
  fi
fi

if docker exec "$NEW" sh -c 'test -s /run/secrets/homehub_bridge_key || test -n "$HOMEHUB_BRIDGE_KEY"'; then
  ok "Home Hub bridge key found (Mavae in Home Hub)"
else
  warn "Home Hub bridge key not found: Mavae in Home Hub will say she is not set up. Save the same key as secrets/homehub_bridge_key here and in Home Hub's .env (MILLITOP_BRIDGE_KEY)."
fi
if docker exec "$NEW" sh -c 'test -s /run/secrets/supabase_service_role_key || test -n "$SUPABASE_SERVICE_ROLE_KEY"'; then
  ok "Supabase service role key found"
else
  warn "Supabase service role key not found. Sign-in works, but invitees must confirm their email and password resets are off."
  warn "Add it as the compose secret supabase_service_role_key (see the deploy notes), then: ${COMPOSE[*]} up -d $SERVICE"
fi
