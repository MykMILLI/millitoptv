#!/usr/bin/env bash
# Runs ON millitop-host. Replaces the live Navidrome container with one running the
# MILLITOP UI image, copying name, network, mounts, ports, env and labels from the old one.
#   bash swap.sh            -> swap to the new UI (old container kept, stopped, renamed)
#   bash swap.sh rollback   -> put the old container back
# No compose involved. Your data folder is only mounted, never modified.
set -uo pipefail
NAME="${ND_CONTAINER:-navidrome_migrated-navidrome-1}"
OLD="${NAME}-old"
IMAGE=navidrome-mtv:0.62.0
THEME="MILLITOP Spotify"

if [[ "${1:-}" == "rollback" ]]; then
  docker inspect "$OLD" >/dev/null 2>&1 || { echo "no $OLD container to restore"; exit 1; }
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker rename "$OLD" "$NAME"
  docker update --restart=unless-stopped "$NAME" >/dev/null
  docker start "$NAME"
  echo "== rolled back to the original container"
  docker ps --filter "name=$NAME" --format '{{.Names}}  {{.Status}}  {{.Image}}'
  exit 0
fi

docker image inspect "$IMAGE" >/dev/null 2>&1 || { echo "build $IMAGE first (build-test.sh)"; exit 1; }
docker inspect "$NAME" >/dev/null 2>&1 || { echo "container $NAME not found"; exit 1; }
if docker inspect "$OLD" >/dev/null 2>&1; then
  echo "$OLD already exists. If a previous swap is live, run: bash swap.sh rollback (or docker rm $OLD)"; exit 1
fi

fmt() { docker inspect -f "$1" "$NAME"; }
NET=$(fmt '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{end}}')
RESTART=$(fmt '{{.HostConfig.RestartPolicy.Name}}'); RESTART=${RESTART:-unless-stopped}
USERNAME=$(fmt '{{.Config.User}}')

args=(-d --name "$NAME" --restart "$RESTART" --network "$NET")
[[ -n "$USERNAME" ]] && args+=(--user "$USERNAME")
while IFS= read -r b; do [[ -n "$b" ]] && args+=(-v "$b"); done < <(fmt '{{range .HostConfig.Binds}}{{println .}}{{end}}')
while IFS= read -r e; do
  [[ "$e" == ND_* ]] && args+=(-e "$e")
done < <(fmt '{{range .Config.Env}}{{println .}}{{end}}')
args+=(-e "ND_DEFAULTTHEME=$THEME")
while IFS= read -r l; do [[ -n "$l" ]] && args+=(--label "$l"); done < <(fmt '{{range $k,$v := .Config.Labels}}{{println $k "=" $v}}{{end}}' | sed 's/ = /=/')
while IFS='|' read -r ip port cport; do
  [[ -z "$port" ]] && continue
  if [[ -n "$ip" ]]; then args+=(-p "$ip:$port:$cport"); else args+=(-p "$port:$cport"); fi
done < <(fmt '{{range $p,$bs := .HostConfig.PortBindings}}{{range $bs}}{{.HostIp}}|{{.HostPort}}|{{$p}}{{println}}{{end}}{{end}}')

echo "== network=$NET restart=$RESTART"
echo "== mounts / ports:"; printf '   %s\n' "${args[@]}" | grep -E -- '^\s+(-v|-p|/)' | head -20
echo "== stopping old container and starting the new one"
docker stop "$NAME" >/dev/null
docker rename "$NAME" "$OLD"
docker update --restart=no "$OLD" >/dev/null
if ! docker run "${args[@]}" "$IMAGE" >/dev/null; then
  echo "!! new container failed to start - restoring the old one"
  docker rm -f "$NAME" >/dev/null 2>&1 || true
  docker rename "$OLD" "$NAME"; docker update --restart="$RESTART" "$NAME" >/dev/null; docker start "$NAME"
  exit 1
fi
sleep 6
if [[ "$(docker inspect -f '{{.State.Running}}' "$NAME")" != "true" ]]; then
  echo "!! new container is not running - restoring the old one"; docker logs --tail 20 "$NAME"
  docker rm -f "$NAME" >/dev/null 2>&1; docker rename "$OLD" "$NAME"
  docker update --restart="$RESTART" "$NAME" >/dev/null; docker start "$NAME"; exit 1
fi
docker ps --filter "name=$NAME" --format '{{.Names}}  {{.Status}}  {{.Image}}  {{.Ports}}'
echo "== done. Hard-refresh the browser (Ctrl+F5). Undo any time:  bash swap.sh rollback"
