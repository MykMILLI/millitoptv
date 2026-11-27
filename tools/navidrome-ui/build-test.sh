#!/usr/bin/env bash
# Runs ON millitop-host. Builds stock Navidrome v0.62.0 + the MILLITOP UI patch
# into a NEW image and starts it as a TEST container on port 4546 against a COPY
# of the 4533 data. The running Runtipi Navidrome is not touched.
# Usage: bash build-test.sh /tmp/mtv-ui.patch
set -euo pipefail
PATCH="${1:?path to mtv-ui.patch}"
SRC=/home/mykal/navidrome-mtv
DATA_SRC=/home/mykal/runtipi/app-data/migrated/navidrome/navidrome/data
DATA_TEST=/home/mykal/navidrome-mtv-data
IMAGE=navidrome-mtv:0.62.0
NAME=navidrome-mtv-test

[[ -d "$SRC/.git" ]] || git clone --depth 1 --branch v0.62.0 https://github.com/navidrome/navidrome "$SRC"
cd "$SRC"
git checkout -q -- . && git clean -fdq ui
git apply --ignore-whitespace "$PATCH"
echo "== building $IMAGE (first build takes several minutes)"
docker build -t "$IMAGE" --build-arg GIT_TAG=v0.62.0 --build-arg GIT_SHA=1b46b97 .

if [[ ! -d "$DATA_TEST" ]]; then
  echo "== copying data (test copy only)"
  cp -a "$DATA_SRC" "$DATA_TEST"
fi
docker rm -f "$NAME" >/dev/null 2>&1 || true
docker run -d --name "$NAME" --restart no -p 4546:4533 \
  -v "$DATA_TEST":/data \
  -v /home/mykal/Music/master-library:/music:ro \
  -v /home/mykal/Music/master-library/playlists:/playlists:ro \
  -e ND_SCANSCHEDULE=0 -e ND_LOGLEVEL=info -e ND_SESSIONTIMEOUT=24h \
  -e ND_ENABLESHARING=true -e ND_ENABLEWEBPENCODING=true -e ND_PLAYLISTSPATH=/playlists \
  -e "ND_DEFAULTTHEME=GPM Glass Dark" \
  "$IMAGE"
sleep 6
docker logs --tail 15 "$NAME"
curl -fsS http://127.0.0.1:4546/ping && echo && echo "OK: test instance at http://192.168.1.36:4546"
