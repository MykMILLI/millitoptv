# Copies Home Hub's working email (SMTP) settings to the MILLITOP TV
# dashboard so household invites and password resets go out the same way.
#
#   powershell -ExecutionPolicy Bypass -File tools\copy-homehub-email.ps1
#
# Reads them from the running Home Hub (its saved Settings > Email, or its
# .env if those are empty) and writes secrets/smtp.json on the dashboard
# server. The password is never printed or saved on this PC.
param(
  [string]$HomeHubHost = 'mfin-225',
  [string]$HomeHubContainer = 'homehub-prod',
  [string]$ServerAlias = 'millitop-host'
)
$ErrorActionPreference = 'Stop'
foreach ($name in @($HomeHubHost, $HomeHubContainer, $ServerAlias)) {
  if ($name -notmatch '^[a-zA-Z0-9._-]+$') { throw "Unexpected name: $name" }
}
$utf8 = New-Object Text.UTF8Encoding($false)
$OutputEncoding = $utf8
[Console]::OutputEncoding = $utf8

$reader = @'
import json, os, re, sqlite3, sys
s = None
try:
    c = sqlite3.connect('file:/app/data/app.db?mode=ro', uri=True)
    r = c.execute('select enabled, host, port, secure, username, password, sender from smtp_settings order by id limit 1').fetchone()
    if r and (r[1] or '').strip():
        s = dict(enabled=bool(r[0]), host=r[1], port=r[2], secure=bool(r[3]), username=r[4], password=r[5], sender=r[6])
except Exception:
    pass
if not s:
    b = lambda v: str(v or '').strip().lower() in ('1', 'true', 'yes', 'on')
    cfg = {}
    try:
        import yaml
        cfg = (yaml.safe_load(open('/app/config.yml')) or {}).get('smtp') or {}
    except Exception:
        pass
    env = os.environ.get
    s = dict(
        enabled=b(env('SMTP_ENABLED')) if env('SMTP_ENABLED') is not None else bool(cfg.get('enabled')),
        host=(env('SMTP_HOST') or cfg.get('host') or '').strip(),
        port=env('SMTP_PORT') or cfg.get('port') or 587,
        secure=b(env('SMTP_SECURE')) if env('SMTP_SECURE') is not None else bool(cfg.get('secure')),
        username=(env('SMTP_USER') or cfg.get('username') or '').strip(),
        password=env('SMTP_PASS') or cfg.get('password') or '',
        sender=(env('SMTP_FROM') or cfg.get('sender') or cfg.get('sender_email') or '').strip(),
    )
if not s['host']:
    sys.stderr.write('Home Hub has no SMTP server saved.\n')
    sys.exit(2)
port = int(s['port'] or 587)
sender = (s['sender'] or s['username'] or '').strip()
m = re.match(r'^\s*"?([^"<]*?)"?\s*<([^>]+)>\s*$', sender)
name, address = (m.group(1).strip(), m.group(2).strip()) if m else ('', sender)
print(json.dumps({
    'enabled': True,
    'host': s['host'].strip(),
    'port': port,
    # Home Hub uses SSL on 465 and STARTTLS otherwise.
    'security': 'ssl' if (s['secure'] and port == 465) else 'starttls',
    'username': (s['username'] or '').strip(),
    'password': s['password'] or '',
    'fromEmail': address,
    'fromName': 'MILLITOP TV',
    'homeHubFromName': name,
    'homeHubEnabled': bool(s['enabled']),
    'source': 'Home Hub',
}))
'@

Write-Host "==> Reading Home Hub email settings from $HomeHubHost" -ForegroundColor Cyan
$json = ($reader | ssh -oBatchMode=yes $HomeHubHost "docker exec -i $HomeHubContainer python -") -join ''
if ($LASTEXITCODE -ne 0 -or -not $json) { throw "Could not read Home Hub's email settings (exit $LASTEXITCODE). Is $HomeHubContainer running on $HomeHubHost?" }
$settings = $json | ConvertFrom-Json
if (-not $settings.fromEmail -or $settings.fromEmail -notmatch '@') { throw "Home Hub's sender address is missing; check Home Hub > Settings > Email." }
if (-not $settings.homeHubEnabled) { Write-Host 'Note: email is switched off in Home Hub, but the settings will still be used for MILLITOP.' -ForegroundColor Yellow }
Write-Host "OK: $($settings.fromEmail) through $($settings.host):$($settings.port) ($($settings.security))" -ForegroundColor Green

Write-Host "==> Saving them on $ServerAlias" -ForegroundColor Cyan
$json | ssh -oBatchMode=yes $ServerAlias 'set -e; d="$HOME/millitop-tv-dashboard/secrets"; [ -d "$d" ] || { echo "No $d folder" >&2; exit 3; }; umask 077; cat > "$d/smtp.json.tmp"; chmod --reference="$d/supabase_public_key" "$d/smtp.json.tmp" 2>/dev/null || true; mv "$d/smtp.json.tmp" "$d/smtp.json"'
if ($LASTEXITCODE -ne 0) { throw "Could not save the settings on $ServerAlias (exit $LASTEXITCODE)." }
$json = $null; $settings = $null
Write-Host 'Done. In the dashboard, open Household logins and press "Send test email".' -ForegroundColor Green
