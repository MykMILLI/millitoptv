#!/usr/bin/env bash
# Runs ON the host. Read-only: gathers what is needed to restyle Navidrome's UI
# through the reverse proxy. Secrets are redacted. Output: /tmp/nd-info.tgz
set -uo pipefail
OUT="$(mktemp -d)"; mkdir -p "$OUT/ui"
red(){ sed -E 's/((PASS(WORD)?|SECRET|TOKEN|KEY|SALT|AUTH)[A-Za-z0-9_]*[=:] *).*/\1<redacted>/I'; }
{
  echo "== containers"; docker ps --format '{{.Names}}\t{{.Image}}\t{{.Ports}}\t{{.Label "com.docker.compose.project.working_dir"}}'
} > "$OUT/containers.txt" 2>&1
ND="${1:-navidrome_migrated-navidrome-1}"
echo "navidrome container: ${ND:-NOT FOUND}" > "$OUT/navidrome.txt"
if [[ -n "$ND" ]]; then
  docker inspect "$ND" --format 'image={{.Config.Image}}{{"\n"}}ports={{json .NetworkSettings.Ports}}{{"\n"}}networks={{json .NetworkSettings.Networks}}{{"\n"}}mounts={{range .Mounts}}{{.Source}}->{{.Destination}} {{end}}{{"\n"}}workdir={{index .Config.Labels "com.docker.compose.project.working_dir"}}' >> "$OUT/navidrome.txt" 2>&1
  echo "-- traefik labels" >> "$OUT/navidrome.txt"
  docker inspect "$ND" --format '{{range $k,$v := .Config.Labels}}{{println $k "=" $v}}{{end}}' | grep -iE 'traefik|runtipi' | red >> "$OUT/navidrome.txt"
  echo "-- env (ND_ only, redacted)" >> "$OUT/navidrome.txt"
  docker inspect "$ND" --format '{{range .Config.Env}}{{println .}}{{end}}' | grep '^ND_' | red >> "$OUT/navidrome.txt"
  WD="$(docker inspect "$ND" --format '{{index .Config.Labels "com.docker.compose.project.working_dir"}}')"
  if [[ -n "$WD" ]]; then for f in "$WD"/docker-compose*.y*ml "$WD"/compose*.y*ml; do [[ -f "$f" ]] && { echo "### $f"; red < "$f"; } >> "$OUT/compose-navidrome.txt"; done; fi
  PORT="$(docker port "$ND" 4533/tcp 2>/dev/null | head -1 | sed 's/.*://')"
  BASE=""
  if [[ -n "$PORT" ]]; then BASE="http://127.0.0.1:$PORT"; else
    IP="$(docker inspect "$ND" --format '{{range .NetworkSettings.Networks}}{{.IPAddress}} {{end}}' | awk '{print $1}')"; [[ -n "$IP" ]] && BASE="http://$IP:4533"
  fi
  echo "base=$BASE" >> "$OUT/navidrome.txt"
  if [[ -n "$BASE" ]]; then
    curl -fsS "$BASE/app/" -o "$OUT/ui/index.html" 2>>"$OUT/navidrome.txt" || curl -fsS "$BASE/" -o "$OUT/ui/index.html" 2>>"$OUT/navidrome.txt"
    grep -oE '(src|href)="[^"]+\.(js|css)"' "$OUT/ui/index.html" | sed -E 's/^(src|href)="//; s/"$//' | while read -r a; do
      case "$a" in http*) u="$a";; /*) u="$BASE$a";; *) u="$BASE/app/$a";; esac
      curl -fsS "$u" -o "$OUT/ui/$(basename "${a%%\?*}")" 2>>"$OUT/navidrome.txt" || echo "failed $u" >> "$OUT/navidrome.txt"
    done
    curl -fsS "$BASE/ping" >> "$OUT/navidrome.txt" 2>&1 || true
  fi
fi
# Which proxy fronts Navidrome? List candidates only; their configs are not copied.
ls /home/mykal/runtipi/traefik /home/mykal/runtipi/traefik/dynamic 2>/dev/null >> "$OUT/proxy-candidates.txt" || true
docker ps --format '{{.Names}} {{.Image}}' | grep -iE 'nginx|caddy|traefik|haproxy|proxy|npm' > "$OUT/proxy-candidates.txt" 2>&1 || true
ls /etc/nginx/conf.d /etc/nginx/sites-enabled /etc/caddy 2>/dev/null >> "$OUT/proxy-candidates.txt" || true
tar czf /tmp/nd-info.tgz -C "$OUT" . && echo "OK /tmp/nd-info.tgz"
