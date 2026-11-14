# Seven-request manual acceptance checklist

Use this checklist for a candidate validation run without deploying/publishing automatically.
This document focuses on runtime acceptance (especially Requests 2 and 6) and separates
local proof from live-backend/device proof.

## 0) Candidate setup (Windows device + paired Android build)

- [ ] Build or obtain the candidate with the existing workflow:
  - Local compile path (from [README.md](../README.md)):
    - `flutter pub get`
    - `flutter analyze`
    - `flutter test`
    - `flutter build windows --release --build-name=<version> --build-number=<build>`
    - `flutter build apk --release --build-name=<version> --build-number=<build>`
  - Paired release/publication path (from [README-release.md](./README-release.md)):
    - `.\tools\package-release-source.ps1 -Version <version> -Build <build>`
    - `.\release.cmd` (Windows release pipeline)
- [ ] Confirm Windows+Android use the same `<version>+<build>`.
- [ ] Confirm Android APK is treated as development-key-signed sideload/test build (not production signing).
- [ ] Confirm source ZIP is generated/published with binaries.
- [ ] Confirm app build identity on the device in **Settings > About** (`Version` shows `<version>+<build>`).

## 1) Request 2 — freezing/performance, metadata, Mavae

### 1.1 Responsiveness and large-catalog processing

- [ ] Open Movies & Series with representative large sources enabled.
- [ ] Reproduce original freezing path:
  - app launch -> Movies & Series -> switch tabs/filters rapidly -> open/close details repeatedly.
- [ ] Verify UI remains responsive (no long input lock, no watchdog-style stalls).
- [ ] Verify repeated navigation does not show obvious cumulative slowdown.
- [ ] Capture diagnostics:
  - open **Settings > Diagnostics & logs**
  - use **Export / share report**
  - use **Log files** to capture folder/file list.
- [ ] Record result:
  - dataset used (source count/items),
  - steps executed,
  - observed stutter/freeze behavior,
  - timestamps for any warnings/errors.

### 1.2 Remote-client metadata retrieval

- [ ] Ensure TMDB key is configured in **Settings > TV & Movies** for this profile.
- [ ] Open Movies & Series and confirm posters/backdrops/overview populate for eligible media.
- [ ] Validate fallback behavior:
  - if remote catalog refresh fails, previously cached metadata remains usable (no crash/lock).
- [ ] Record result:
  - source type tested (M3U/managed/other),
  - metadata fields observed,
  - any missing-media/error patterns from diagnostics.

### 1.3 Mavae initialization and real AI response

- [ ] Confirm dashboard server AI provider configuration is present:
  - `MILLITOP_AI_ENABLED` (`true` to enable requests)
  - `MILLITOP_AI_OLLAMA_URL` (required local AI endpoint when enabled)
  - `MILLITOP_AI_MODEL` (optional; defaults to `qwen3:8b`)
  - `MILLITOP_AI_KEY_FILE` is required only for the Perplexity provider path (not the default local provider path).
- [ ] Confirm `POST /api/device/ai/chat` is registered in the active server entrypoint path.
- [ ] Open Mavae UI and send a normal query (not only local-catalog wording).
- [ ] If AI is disabled or misconfigured, verify app receives bounded service-unavailable behavior while non-AI dashboard APIs remain available.
- [ ] Confirm a successful non-error reply path.
- [ ] Repeat with network disruption and confirm bounded error messaging/recovery.
- [ ] Record result:
  - request text(s),
  - whether backend reply succeeded,
  - fallback/error behavior and logs.

## 2) Request 6 — Guide usability and channel loading

- [ ] Open Live TV Guide with large channel/program data.
- [ ] Verify channels are selectable/playable before complete EPG processing is done.
- [ ] Verify source/category/search changes do not apply stale results after rapid switching.
- [ ] Verify missing/failed EPG data does not block channel selection/playback.
- [ ] Verify favorites filter and search behavior while data is still loading.
- [ ] Verify keyboard/remote navigation (focus movement, no focus trap).
- [ ] Verify large lists scroll/load without obvious freeze.
- [ ] Record result:
  - channel count/EPG size,
  - steps and elapsed time observations,
  - any stale-result or focus issues,
  - diagnostics log references.

## 3) Requests 1, 3, 4, 5, 7 runtime checks

### Request 1 (Requests in Updates)
- [ ] In Updates, create request -> list -> open detail -> reply.
- [ ] Verify status text updates and conversation thread loads.
- [ ] Verify only household-authorized requests are visible.

### Request 3 (Music exit/disconnect/hide)
- [ ] From Music login/setup, use **Back to home** without login trap.
- [ ] Use **Disconnect saved login** and confirm disconnect without hiding tile.
- [ ] Use **Disconnect and hide Music app** and confirm tile hidden for current profile.
- [ ] Go to **Settings > Websites** and use **Restore Music tile** when available.

### Request 4 (Per-profile themes)
- [ ] Set different themes on at least two profiles.
- [ ] Switch profiles repeatedly and confirm theme follows active profile.
- [ ] Verify profile with no saved theme uses fallback/default behavior (no stale carryover).

### Request 5 (Download progress readability)
- [ ] Verify progress readability (bar contrast + text) in:
  - update overlay,
  - account updates panel,
  - native app install screen.
- [ ] Check across supported themes in this candidate.

### Request 7 (New-bill modal)
- [ ] Verify new unpaid bill triggers from authenticated home lifecycle (login/reconnect/refresh) without first opening billing panel.
- [ ] Verify new unpaid bill triggers single modal with **Pay now / View bill / Later / Close**.
- [ ] Verify active media playback defers modal presentation until playback becomes idle.
- [ ] Verify **Close** acknowledges and suppresses duplicate re-prompt for same invoice.
- [ ] Verify account switch does not leak acknowledgement across accounts.
- [ ] Verify responses started before account switch do not show stale-account bill prompts.
- [ ] Verify multiple new bills present one at a time (no stacked dialogs).
- [ ] Verify dismissed unpaid bill remains visible in billing surfaces.

## 4) Evidence and sanitization

- [ ] Export diagnostics report from **Settings > Diagnostics & logs**.
- [ ] Capture log file list from **Diagnostics > Log files** dialog.
- [ ] Redact secrets/tokens before sharing externally.
- [ ] Save screenshots/video for:
  - Guide loading + playback before full EPG complete,
  - Requests flow,
  - Music hide/restore,
  - theme switch per profile,
  - progress readability,
  - billing modal actions.

## 5) Rollback and compatibility notes

- [ ] If candidate rejected, keep prior signed release assigned/active per existing dashboard flow.
- [ ] Do not rotate Android signing key for sideload continuity.
- [ ] Do not overwrite release metadata or auto-assign devices during rollback.
