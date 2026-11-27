#!/usr/bin/env bash
# Runs ON the host. Read-only. Finds where navidrome-custom:gpm-glass was built.
set -uo pipefail
OUT="$(mktemp -d)"
{
  echo "== image"; docker image inspect navidrome-custom:gpm-glass --format 'created={{.Created}} id={{.Id}} cmd={{json .Config.Cmd}} entrypoint={{json .Config.Entrypoint}}'
  echo "== history"; docker history --no-trunc --format '{{.CreatedAt}} | {{.CreatedBy}}' navidrome-custom:gpm-glass | head -40
  echo "== other navidrome-custom tags"; docker images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.CreatedSince}}' | grep -i navidrome
  echo "== container"; docker inspect millitop-music-server --format 'mounts={{range .Mounts}}{{.Source}}->{{.Destination}} {{end}} restart={{.HostConfig.RestartPolicy.Name}}'
  echo "== cmdline that started it (if recorded)"; docker inspect millitop-music-server --format '{{json .Config.Labels}}'
} > "$OUT/image.txt" 2>&1
{
  echo "== candidate source dirs"
  find /home/mykal /opt /data -maxdepth 4 \( -iname '*navidrome*' -o -iname '*gpm*' -o -iname '*glass*' \) -not -path '*/node_modules/*' -not -path '/data/apps/*/data/*' 2>/dev/null | head -60
} > "$OUT/dirs.txt" 2>&1
# For each candidate dir with a Dockerfile or .git, show how it was built (no file contents beyond Dockerfile/git summary).
while read -r d; do
  [[ -d "$d" ]] || continue
  if [[ -f "$d/Dockerfile" || -d "$d/.git" ]]; then
    {
      echo "######## $d"
      ls -la "$d" | head -30
      [[ -f "$d/Dockerfile" ]] && { echo "-- Dockerfile"; sed -E 's/((PASS(WORD)?|SECRET|TOKEN|KEY)[A-Za-z0-9_]*[= ]).*/\1<redacted>/I' "$d/Dockerfile"; }
      if [[ -d "$d/.git" ]]; then
        echo "-- git log"; git -C "$d" log --oneline -n 15 2>&1
        echo "-- git status"; git -C "$d" status --short 2>&1 | head -40
        echo "-- git diff --stat"; git -C "$d" diff --stat 2>&1 | tail -30
        echo "-- remotes"; git -C "$d" remote -v 2>&1 | sed -E 's#//[^@/]*@#//<redacted>@#'
      fi
    } >> "$OUT/builds.txt" 2>&1
  fi
done < <(grep -E '^/' "$OUT/dirs.txt")
tar czf /tmp/nd-find.tgz -C "$OUT" . && echo "OK /tmp/nd-find.tgz"
