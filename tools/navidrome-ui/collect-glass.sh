#!/usr/bin/env bash
# Runs ON the host. Read-only. Finds how navidrome-custom:gpm-glass was built and
# copies small glass-related source files. Output: /tmp/nd-glass.tgz
set -uo pipefail
OUT="$(mktemp -d)"
red(){ sed -E 's/((PASS(WORD)?|SECRET|TOKEN|KEY|SALT|AUTH)[A-Za-z0-9_]*[=:] *).*/\1<redacted>/I'; }
docker history --no-trunc --format '{{.CreatedBy}}' navidrome-custom:gpm-glass 2>&1 | cut -c1-400 > "$OUT/glass-history.txt"
docker image inspect navidrome-custom:gpm-glass --format 'created={{.Created}} labels={{json .Config.Labels}} entry={{json .Config.Entrypoint}} cmd={{json .Config.Cmd}}' > "$OUT/glass-image.txt" 2>&1
docker inspect millitop-music-server --format '{{json .HostConfig.Binds}} {{json .Config.Env}}' 2>/dev/null | red > "$OUT/glass-run.txt"
cat /home/mykal/navidrome-data/navidrome.toml 2>/dev/null | red > "$OUT/glass-navidrome.toml"
echo "== navidrome-related paths" > "$OUT/paths.txt"
find /home/mykal /data /opt /srv /root -maxdepth 4 \( -iname '*navidrome*' -o -iname '*gpm*' -o -iname '*glass*' \) \
  -not -path '*/node_modules/*' -not -path '/home/mykal/Music/*' -not -path '*/master-library/*' 2>/dev/null | head -80 >> "$OUT/paths.txt"
mkdir -p "$OUT/src"
# Dockerfiles / small glass-related sources near any hit
while read -r p; do
  d="$p"; [[ -f "$d" ]] && d="$(dirname "$d")"
  for f in "$d"/Dockerfile* "$d"/*.patch "$d"/*.diff; do [[ -f "$f" && $(stat -c %s "$f") -lt 300000 ]] && cp "$f" "$OUT/src/$(echo "$f" | tr '/' '_')"; done
done < <(grep -v '^==' "$OUT/paths.txt" | head -40)
grep -rIl --include='*.css' --include='*.js' --include='*.jsx' --include='*.patch' -i 'glass' $(grep -v '^==' "$OUT/paths.txt" | head -40) 2>/dev/null \
  | grep -v node_modules | head -40 | while read -r f; do [[ $(stat -c %s "$f") -lt 800000 ]] && cp "$f" "$OUT/src/$(echo "$f" | tr '/' '_')"; done
tar czf /tmp/nd-glass.tgz -C "$OUT" . && echo "OK /tmp/nd-glass.tgz"
