#!/usr/bin/env bash
# Runs ON millitop-host. Swaps the live Navidrome (4533) over to the MILLITOP UI build.
#   bash cutover.sh            -> backup + switch
#   bash cutover.sh rollback   -> restore the previous image
# Safe: data folder is backed up first, the old image is kept under a backup tag,
# and the compose project is recreated with the SAME settings (only the image changes).
set -euo pipefail
NAME="${ND_CONTAINER:-navidrome_migrated-navidrome-1}"
NEW=navidrome-mtv:0.62.0
THEME="MILLITOP Spotify"
DATA=/home/mykal/runtipi/app-data/migrated/navidrome/navidrome/data
BK=/home/mykal/navidrome-backups
STATE="$BK/last-cutover.env"
mkdir -p "$BK"

recreate() {
  # The host's compose is too old for this Runtipi project (gw_priority) and the
  # runtipi container has no docker CLI. Run a recent compose from the official
  # docker:cli image, with Runtipi's folders mounted at the paths the project's
  # labels use (/data, /app-data), so it recreates the project exactly as Runtipi would.
  local proj wd files svc envf f out
  proj=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project"}}' "$NAME")
  wd=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$NAME")
  files=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.config_files"}}' "$NAME")
  envf=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.environment_file"}}' "$NAME")
  svc=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.service"}}' "$NAME")
  local args=(-p "$proj" --project-directory "$wd")
  IFS=',' read -ra F <<< "$files"
  for f in "${F[@]}"; do args+=(-f "$f"); done
  args+=(--env-file "$envf")
  dc() {
    docker run --rm -v /var/run/docker.sock:/var/run/docker.sock \
      -v /home/mykal/runtipi:/data -v /home/mykal/runtipi/app-data:/app-data \
      docker:cli docker compose "${args[@]}" "$@"
  }
  echo "== compose project=$proj (docker:cli)"
  out=$(dc config 2>&1) || { echo "!! compose config failed:"; echo "$out" | head -20; return 1; }
  if ! grep -q "$DATA" <<< "$out"; then
    echo "!! resolved compose does not mount $DATA - refusing to recreate"
    echo "$out" | grep -n "volumes" -A6 | head -20
    return 1
  fi
  dc up -d --force-recreate --no-deps "$svc"
}

if [[ "${1:-}" == "recreate" ]]; then
  # Only recreate the container from the image currently tagged for it
  # (use after a failed cutover step; no backup/retag).
  recreate
  sleep 5
  docker ps --filter "name=$NAME" --format '{{.Names}}  {{.Status}}  {{.Image}}'
  exit 0
fi

if [[ "${1:-}" == "rollback" ]]; then
  source "$STATE"
  echo "== rolling back $IMG to $BACKUP_TAG"
  docker tag "$BACKUP_TAG" "$IMG"
  recreate
  echo "== rolled back. Data backup (if you need it): $BK/$TARBALL"
  exit 0
fi

docker image inspect "$NEW" >/dev/null 2>&1 || { echo "build $NEW first (build-test.sh)"; exit 1; }
IMG=$(docker inspect -f '{{.Config.Image}}' "$NAME")
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP_TAG="navidrome-orig-backup:$STAMP"
TARBALL="navidrome-data-$STAMP.tgz"
echo "== live container: $NAME  image: $IMG"

echo "== stopping $NAME for a consistent backup"
docker stop "$NAME"
trap 'echo "!! failed - restarting old container"; docker start "$NAME"' ERR
docker run --rm --entrypoint sh -v "$DATA":/d:ro -v "$BK":/b "$NEW" -c "tar czf /b/$TARBALL --exclude=cache -C /d ." 
echo "== backup: $BK/$TARBALL ($(du -h "$BK/$TARBALL" | cut -f1))"

docker tag "$IMG" "$BACKUP_TAG"
printf 'IMG=%q\nBACKUP_TAG=%q\nTARBALL=%q\n' "$IMG" "$BACKUP_TAG" "$TARBALL" > "$STATE"

TMP=$(mktemp -d)
printf 'FROM %s\nENV ND_DEFAULTTHEME="%s"\n' "$NEW" "$THEME" > "$TMP/Dockerfile"
docker build -q -t "$IMG" "$TMP"
rm -rf "$TMP"

echo "== recreating with the new image"
recreate
trap - ERR
sleep 5
docker ps --filter "name=$NAME" --format '{{.Names}}  {{.Status}}  {{.Image}}'
echo "== done. Hard-refresh the browser (Ctrl+F5). Undo any time:  bash cutover.sh rollback"
