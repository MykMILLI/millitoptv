# Run from the repo root on Windows AFTER `flutter build web` + copy to tmp_remote_dashboard\web-app.
# Stages the web app, the dashboard server files it depends on (stream proxy,
# household sign-in) and installs them on the host via SSH.
param([string]$ServerAlias = 'millitop-host', [string]$BaseRef = 'master')
$ErrorActionPreference = 'Stop'
if ($ServerAlias -notmatch '^[a-zA-Z0-9._-]+$') { throw 'Unexpected SSH alias.' }
$root = (Get-Location).Path
$dash = Join-Path $root 'tmp_remote_dashboard'
if (-not (Test-Path (Join-Path $dash 'web-app\index.html'))) { throw 'web-app\index.html missing - build and copy build\web first.' }
$stage = Join-Path $env:TEMP ('mtv-web-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stage | Out-Null
function Write-Lf($path, $text) {
  New-Item -ItemType Directory -Force -Path (Split-Path $path) | Out-Null
  [IO.File]::WriteAllText($path, ($text -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding($false)))
}
function Read-Utf8($path) { [IO.File]::ReadAllText($path, (New-Object Text.UTF8Encoding($false))) }
function Git-Text($ref, $path) {
  $tmp = [IO.Path]::GetTempFileName()
  cmd /c "git show ${ref}:$path > `"$tmp`" 2>nul"
  $ok = $LASTEXITCODE -eq 0
  $text = if ($ok) { Read-Utf8 $tmp } else { $null }
  Remove-Item $tmp -ErrorAction SilentlyContinue
  return $text
}

# Files that already exist on the host: installed only when the host copy is
# one we shipped before (any version in this repo's history), never over
# someone's hand edits.
$managed = @('server/index.mjs', 'server/ai-routes.mjs', 'server/dvr-routes.mjs', 'server/device-routes.mjs', 'Dockerfile', 'web/main.jsx', 'web/DevicesPanel.jsx')
# Like managed, but a hand-edited host copy is kept (with a warning) instead of
# stopping the deploy. Used for Mavae's prompt files.
$optional = @('server/ai-provider.mjs', 'server/ai-planner.mjs')
# Files owned by this deploy: copied as they are.
$added = @(
  'server/media-cache-stores.mjs', 'server/media-cache-stores.test.mjs', 'server/media-cache-schema.sql',
  'server/catalog-cache.mjs', 'server/catalog-cache.test.mjs', 'server/subtitle-library.mjs', 'server/subtitle-library.test.mjs', 'server/jellyfin-subtitle-import.mjs', 'server/jellyfin-subtitle-import.test.mjs',
  'server/stream-proxy.mjs', 'server/stream-proxy.test.mjs',
  # Rooms (synced multi-room audio) and NFC tag automation.
  'server/sound-hub.mjs', 'server/sound-hub.test.mjs', 'server/sound-routes.mjs', 'server/sound-schema.sql',
  'server/square-accounts.mjs', 'server/square-accounts-errors.test.mjs',
  # Account page billing: the device route the app calls (a stale host copy answered "API route not found").
  'server/billing-routes.mjs', 'server/billing-security.mjs', 'server/billing-routes.test.mjs',
  # Web app "Download the app" button (newest installer by a stable address).
  'server/app-download-routes.mjs', 'server/app-download-routes.test.mjs',
  'server/household-controls.mjs', 'server/household-controls.test.mjs', 'server/household-controls-schema.sql', 'web/HouseholdControlsPanel.jsx',
  'server/account-routes.mjs', 'server/account-mailer.mjs', 'server/account-routes.test.mjs', 'server/account-schema.sql',
  'server/account-web/index.html', 'server/account-web/join.js', 'server/account-web/join.css',
  'web/HouseholdLoginsPanel.jsx', 'web/PlaybackDiagnosticsPanel.jsx', 'web/DeviceLogsPanel.jsx', 'server/telemetry-routes.mjs', 'server/telemetry-store.mjs', 'server/telemetry-routes.test.mjs', 'server/playback-diagnostics-routes.mjs',
  'server/hub-mavae-routes.mjs', 'server/hub-mavae-routes.test.mjs',
  'server/mavae-voice.mjs', 'server/mavae-voice.test.mjs', 'server/mavae-street.mjs', 'server/mavae-street.test.mjs', 'server/mavae-persona.mjs',
  'server/mavae-lessons.mjs', 'server/mavae-lessons.test.mjs', 'web/MavaeLessonsPanel.jsx',
  'server/home-assistant.mjs', 'server/home-assistant.test.mjs', 'server/ears.mjs', 'server/ears.test.mjs',
  'server/mavae-journal.mjs', 'server/mavae-journal.test.mjs', 'web/MavaeJournalPanel.jsx',
  'server/mavae-search.mjs', 'server/mavae-search.test.mjs',
  # Mavae in each person's own Drive (and the tests that go with the changed AI routes).
  'server/mavae-math.mjs', 'server/mavae-math.test.mjs', 'server/mavae-expertise.mjs', 'server/mavae-expertise.test.mjs', 'server/mavae-drive.mjs', 'server/mavae-drive.test.mjs', 'server/hub-mavae-drive.test.mjs',
  'server/mavae-drive-schema.sql', 'server/verify-mavae-drive-schema.mjs',
  'server/ai-routes.test.mjs', 'server/ai-planner.test.mjs', 'server/ai-registration.test.mjs',
  # Watch parties (routes, relay, browser join page) and their admin panel.
  'server/watch-party-routes.mjs', 'server/watch-party-routes.test.mjs', 'server/watch-party-relay.mjs',
  'server/watch-party-crypto.mjs', 'server/watch-party-mailer.mjs', 'server/watch-party-validation.mjs',
  'server/watch-party-schema.sql',
  'server/watch-party-web/index.html', 'server/watch-party-web/watch.js', 'server/watch-party-web/watch.css',
  'server/watch-party-web/voice.js', 'server/watch-party-web/icon.svg', 'server/watch-party-web/hls.min.js',
  'server/watch-party-web/mpegts.min.js', 'server/watch-party-web/THIRD_PARTY_NOTICES.txt',
  'web/WatchPartyPanel.jsx',
  # Mavae the teacher and storyteller (study service, books, stories).
  'server/mavae-study.mjs', 'server/mavae-study-routes.mjs', 'server/mavae-study-model.mjs', 'server/mavae-study.test.mjs',
  'server/mavae-books.mjs', 'server/mavae-books.test.mjs', 'server/mavae-stories.mjs', 'server/mavae-stories.test.mjs',
  'server/mavae-teacher.mjs', 'server/mavae-teacher.test.mjs', 'server/mavae-study-schema.sql', 'server/verify-mavae-study-schema.mjs',
  'server/mavae-study-hub.mjs', 'server/mavae-study-hub.test.mjs',
  # Coach Mavae (Home Hub Fitness page).
  'server/mavae-coach.mjs', 'server/mavae-coach.test.mjs', 'server/mavae-food.mjs', 'server/mavae-food.test.mjs', 'server/hub-tv-routes.mjs', 'server/hub-tv-routes.test.mjs', 'server/hub-tv-routes-vod.mjs', 'server/hub-tv-routes-vod.test.mjs', 'server/hub-tv-routes-sports.mjs', 'server/hub-tv-routes-sports.test.mjs', 'server/hub-tv-routes-calls.mjs', 'server/hub-tv-routes-calls.test.mjs', 'server/live-tv-routes.mjs', 'server/subtitle-routes.mjs', 'server/subtitle-routes.test.mjs', 'server/profile-state-merge.mjs', 'server/profile-state-merge.test.mjs',
  # Standards-aligned classes (Ohio K-12 / HLC college / professional) and the verified Ohio standards catalog.
  'server/mavae-curriculum.mjs', 'server/mavae-curriculum.test.mjs', 'server/ohio-standards.mjs',
  'server/mavae-import.mjs', 'server/mavae-import.test.mjs', 'server/mavae-school.mjs', 'server/mavae-school.test.mjs', 'server/mavae-standards.mjs', 'server/mavae-standards.test.mjs',
  'server/cloud-model.mjs', 'server/cloud-model.test.mjs', 'server/profile-identity.mjs', 'server/profile-identity.test.mjs', 'server/kids-state.mjs', 'server/kids-state.test.mjs', 'server/live-tv-profile-routes.test.mjs',
  'server/model-priority.mjs', 'server/model-priority.test.mjs', 'server/app-access.mjs', 'server/app-access.test.mjs', 'server/drive-calendar-routes.mjs', 'server/drive-calendar-routes.test.mjs', 'web/AppAccessPanel.jsx',
  'server/moodist-bridge.js', 'server/moodist-bridge-route.mjs', 'server/moodist-bridge-route.test.mjs', 'server/data/ohio-standards/math.json', 'server/data/ohio-standards/ela.json', 'server/data/ohio-standards/science.json', 'server/data/ohio-standards/social.json'
)

foreach ($f in $managed + $optional) {
  $kind = if ($optional -contains $f) { 'optional' } else { 'managed' }
  Write-Lf "$stage\$kind\$f" (Read-Utf8 (Join-Path $dash $f))
  $repoPath = "tmp_remote_dashboard/$f"
  $refs = @($BaseRef) + @(git log --all -n 60 --format=%H -- $repoPath)
  $seen = @{}
  $i = 0
  foreach ($ref in $refs) {
    $text = Git-Text $ref $repoPath
    if ($null -eq $text) { continue }
    $key = ($text -replace "`r`n", "`n")
    if ($seen.ContainsKey($key)) { continue }
    $seen[$key] = $true
    Write-Lf "$stage\known\$f.$i" $text
    $i++
  }
}
foreach ($f in $added) { Write-Lf "$stage\added\$f" (Read-Utf8 (Join-Path $dash $f)) }
Write-Lf "$stage\install-web-app.sh" (Read-Utf8 (Join-Path $root 'tools\web-deploy\install-web-app.sh'))
Copy-Item -Recurse (Join-Path $dash 'web-app') "$stage\web-app"
Remove-Item "$stage\web-app\README.md" -ErrorAction SilentlyContinue

$tar = Join-Path $env:TEMP 'mtv-web-app.tgz'
tar -czf $tar -C $stage .
if ($LASTEXITCODE -ne 0) { throw 'tar failed' }
scp -oBatchMode=yes -oStrictHostKeyChecking=yes $tar "${ServerAlias}:/tmp/mtv-web-app.tgz"
if ($LASTEXITCODE -ne 0) { throw 'scp failed' }
ssh -oBatchMode=yes -oStrictHostKeyChecking=yes $ServerAlias 'set -e; d=$(mktemp -d); tar xzf /tmp/mtv-web-app.tgz -C "$d"; bash "$d/install-web-app.sh" "$d"; rm -rf "$d" /tmp/mtv-web-app.tgz'
if ($LASTEXITCODE -ne 0) { throw "Remote install failed (exit $LASTEXITCODE). Nothing was left half-installed if the message above says it rolled back." }
Remove-Item -Recurse -Force $stage, $tar
Write-Host 'Done. Open https://tvadmin.millitop.net/app/'
