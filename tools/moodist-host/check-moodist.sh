#!/usr/bin/env bash
# Run on millitop-host (or anywhere) after changing the proxy. Changes nothing.
#   bash check-moodist.sh [https://sleep.millitop.net]
URL="${1:-https://sleep.millitop.net}"
BRIDGE="https://tvadmin.millitop.net/moodist-bridge.js"
fail=0
say() { printf '%s\n' "$*"; }

headers=$(curl -sSI --max-time 20 "$URL/") || { say "FAIL: cannot reach $URL"; exit 1; }
if printf '%s' "$headers" | grep -qi '^x-frame-options'; then say "FAIL: X-Frame-Options is still sent (Moodist cannot be shown inside the app)"; fail=1; else say "ok:   no X-Frame-Options"; fi
csp=$(printf '%s' "$headers" | grep -i '^content-security-policy' | tr -d '\r')
if printf '%s' "$csp" | grep -qi 'frame-ancestors[^;]*tvadmin.millitop.net'; then say "ok:   frame-ancestors allows tvadmin.millitop.net"; else say "FAIL: no frame-ancestors for tvadmin.millitop.net (got: ${csp:-none})"; fail=1; fi

body=$(curl -sS --max-time 20 --compressed -H 'Accept-Encoding: gzip, deflate' "$URL/")
if printf '%s' "$body" | grep -q 'moodist-bridge.js'; then say "ok:   bridge script is added to the Moodist page"; else say "FAIL: bridge script tag not found in the Moodist page (is Accept-Encoding cleared and sub_filter in the \"/\" location?)"; fail=1; fi

code=$(curl -sS -o /dev/null -w '%{http_code} %{content_type}' --max-time 20 "$BRIDGE")
case "$code" in 200*javascript*) say "ok:   $BRIDGE is served";; *) say "FAIL: $BRIDGE returned: $code (deploy the dashboard first)"; fail=1;; esac

[ "$fail" = 0 ] && say "ALL GOOD" || say "Some checks failed."
exit "$fail"
