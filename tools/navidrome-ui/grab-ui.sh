#!/usr/bin/env bash
# Runs ON the host. Read-only: downloads the web UI files served by a Navidrome
# instance (no music, no database, no credentials) into /tmp/nd-ui.tgz.
set -uo pipefail
BASE="${1:-http://127.0.0.1:4546}"
OUT="$(mktemp -d)/app"; mkdir -p "$OUT"
fetch(){ # relative-path-under-/app/
  local rel="${1%%\?*}"; rel="${rel#./}"; rel="${rel#/app/}"
  [[ -z "$rel" || -e "$OUT/$rel" ]] && return 0
  mkdir -p "$OUT/$(dirname "$rel")"
  curl -fsS "$BASE/app/$rel" -o "$OUT/$rel" 2>/dev/null || { rm -f "$OUT/$rel"; echo "skip $rel"; }
}
curl -fsS "$BASE/app/" -o "$OUT/index.html" || { echo "cannot reach $BASE/app/"; exit 1; }
grep -oE '(src|href)="[^"]+"' "$OUT/index.html" | sed -E 's/^(src|href)="//; s/"$//' | grep -vE '^(https?:|data:|#)' | while read -r a; do fetch "$a"; done
# Files referenced from CSS (fonts, images) relative to the CSS file's folder.
find "$OUT" -name '*.css' | while read -r css; do
  dir="$(dirname "${css#$OUT/}")"
  grep -oE 'url\([^)]+\)' "$css" | sed -E "s/url\(['\"]?//; s/['\"]?\)$//" | grep -vE '^(data:|https?:|#)' | while read -r u; do
    fetch "$(realpath -m --relative-to=/ "/$dir/${u%%[?#]*}" | sed 's#^#./#')"
  done
done
tar czf /tmp/nd-ui.tgz -C "$(dirname "$OUT")" app && ls -la /tmp/nd-ui.tgz && echo "OK /tmp/nd-ui.tgz"
