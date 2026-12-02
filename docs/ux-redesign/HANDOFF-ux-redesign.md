# Handoff: MILLITOP TV UX/UI redesign (Live TV, Movies & Series, Music)

Written for an AI/engineer picking this up cold. Repo: `C:\clones\MILLITOPTV` (Flutter app `millitop_tv`, v2.1.0+50, Dart ^3.9.2, media_kit player, audio_service).
Last updated: 2026-12-01 (session in progress; see "Session log" at the bottom, newest last).

## 0. Ground rules (from the owner, do not violate)
- **Home screen design stays exactly as it is** (welcome bar, "What do you want to play?", search pill + **Ask Mavae**, Continue watching, Picked for you, Your apps, original sidebar). Source: `lib/main.dart` ~L2170-2260, `lib/screens/home/*`, `lib/widgets/launcher_sidebar.dart`. The redesign applies to the *other* pages only.
- Do **not** work on Samsung (Tizen) / LG (webOS) apps for now. `smart_tv_app/` is an untouched Flutter template.
- Target platforms for the redesign: **Windows/macOS desktop and phone/tablet (iOS/Android)**.
- Goal: enterprise-grade, sellable-as-subscription UX. Unified, simplified, not "pieced together".
- Repo conventions: Conventional Commits; never commit to `master` directly (use a branch); keep CRLF files CRLF; never expose secrets; do not touch `C:\clones\mavae_agent`. Verify with `flutter analyze` / `flutter test` (the cloud sandbox this was authored in has **no Flutter/Go/network**, so nothing in Dart has been compiled by the author).

## 1. What the owner said is wrong today (verbatim intent)
Movies & Series: no consistent screen layouts; not all sources load correctly; no metadata; slow to load; **no cache** (sources reload every time the section opens); no authentic/enterprise feel; "buttons are there most of the time but in the wrong spot"; things feel pieced together. Viewing habit: **shuffles by genre and watches by theme/season** (Christmas/holiday now, horror in October).
Live TV: wants search plus a way to search channels and categories. Player: channel zap buttons belong on the bottom row; add rewind (RW), fast-forward (FF) and a **DVR Record** button below the progress bar.

## 2. Audit of current code (read-only findings, not yet changed)
- `lib/screens/live_tv_media_screen.dart` is **12.8k lines** and holds Live TV *and* Movies/Series (`_SeriesDetailsScreen` at ~L12122). `lib/screens/live_tv_screen.dart` (6.3k lines) is a second Live TV screen that runs up to four players. Library screens: `library_media_screen.dart`, `media_library_home.dart`, `media_home_view.dart`. Unclear which are live vs legacy: **confirm before refactoring.**
- `lib/screens/music_screen.dart` 8.4k lines, `lib/services/music_service.dart` 3.8k.
- **Players are created in 5+ places**: shared family player (`lib/main.dart` ~L853), `library_media_screen.dart` L188, `live_tv_media_screen.dart` L8073, `live_tv_screen.dart` (4 players), Mavae voice. Each has its own controls/resume/error handling.
- Navigation is ad hoc: ~40 `MaterialPageRoute` pushes (12 in `live_tv_media_screen.dart`, 9 in `home_app_tiles.dart`), `main.dart` is 3.6k lines.
- Focus handling is per-screen (37 handlers in live_tv_media_screen, 4 in music, 1 in library_media, 0 in media_home_view). Shared bases exist: `lib/widgets/millitop_focusable.dart`, `tv_input_scope.dart`.
- Design-system seeds: `lib/theme/millitop_visual_theme.dart` (413 lines; themes incl. ocean bg `#0A1426`, surface `#101D31`, accent `#6EEDE0`, muted `#A9BCD3`; font family `Segoe UI`), `lib/widgets/redesign/` (media_library_shell, media_player_chrome, media_side_panels, ~1.1k lines, partially adopted). Screens still hard-code colours.
- Sidebar entries (main.dart ~L1723-1805): Search, Live TV, Movies & Series, Music; MORE: Go to Home Hub, Get help, Stop playback; bottom: Themes, Settings.

## 3. Design decisions made (mockups)
Mockups are static HTML "Design Component" boards in `docs/ux-redesign/mockups/` (open `*.dc.html` in a browser; Inter font via Google Fonts). Also published as a private claude.ai Design artifact (owner has the link; not durable for you). Boards:
1. `Main` Foundations: colours (ocean palette + Live red `#FF5A6A`), Inter type scale, 4-pt spacing, radii (10/14/24), focus ring (2px accent, 3px offset), buttons/chips/progress, four shared states (loading skeleton, empty, error, offline).
2. `Home`: the ORIGINAL design reproduced (do not redesign).
3. `Browse`: Movies & Series landing: scoped search, "Updated N min ago" refresh, tabs (For you / Movies / Series / Collections / My list), **per-source status pills** (Ready / Updating / Can't reach + Retry), pinned **seasonal banner** with "Shuffle a holiday movie", **Shuffle by genre** chips, Continue watching, rows with metadata (year · rating · runtime · source tag), and a row showing skeletons for a still-updating source while cached titles remain visible.
4. `Collections`: shuffle result card (unwatched only, Play / Shuffle again), seasonal themes with an auto-feature toggle (date ranges are placeholders: Christmas Nov-early Jan, Halloween Oct, Romance Feb, Summer Jun-Aug), genre shuffle tiles, "New collection".
5. `Detail`: title detail: hero + resume, collections chips, ratings, full metadata panel (director, cast, audio, subtitles, quality, source), episodes, "More like this".
6. `LiveTv`: preview player + guide (EPG grid, now-line) + search with grouped results (Categories / Channels / On now) + category chips + "All categories".
7. `Music`: now playing, queue, recently played, tabs (Listen now / Library / Playlists / Podcasts: owner has not confirmed this split).
8. `Player`: ONE control layer for movie / live / music. Live: RW and FF flank pause; bottom row = Record (DVR), CH down/up, Guide, Audio, fullscreen; Go live pill on the buffered window.
9. `Phone`: bottom tabs Home / Live TV / Movies / Music / More, persistent mini-player, Live TV with search.
All desktop boards use the **original sidebar** (280px, light logo tile, accent-gradient selected pill).

## 4. Architecture plan (not started in code)
1. Shared shell + tokens: extend `millitop_visual_theme.dart`/`widgets/redesign/`; one responsive scaffold (sidebar >= desktop width, bottom tabs on phone) used by Live TV, Movies & Series, Music. Replace hard-coded colours.
2. One playback service + one controls widget (`redesign/media_player_chrome.dart` is the seed) for live/VOD/music; unified resume, errors, mini-player, DVR/record hook, channel zap.
3. Catalog layer for Movies & Series: per-source loaders with independent status, **persistent cache (stale-while-revalidate)**, metadata normalisation, and queries for collections/genre shuffle (unwatched filter). This is the biggest functional gap and is a prerequisite for the mocked "instant open" behaviour.
4. Split the 12.8k-line `live_tv_media_screen.dart` incrementally (Movies & Series out first), behind the new shell, keeping tests green.
5. Only then polish per-platform (desktop keyboard/mouse, phone touch).

## 5. Open questions for the owner
- Confirm which of the three library screens / two Live TV screens are live vs legacy.
- Music tab split; season date ranges; whether shuffle should exclude watched titles by default (assumed yes).
- Where DVR recording is implemented today (button is mocked only).

## 6. Parallel workstream (Mavae <-> Drive integration), status
Branch `feat/mavae-drive` == local `master` (nothing pushed; the authoring sandbox has no network, **owner must `git push origin master feat/mavae-drive`**). Mavae-in-Drive code lives in `tmp_remote_dashboard/server/mavae-drive*.mjs`, `hub-mavae-routes.mjs`, `ai-routes.mjs`, `ai-planner.mjs`, Flutter `lib/features/millitop_ai/mavae_drive.dart` (**never compiled; run `flutter analyze && flutter test`**). Details: `HANDOFF-mavae.md`. Deploy: `tools/web-deploy/deploy-web-app.ps1` (fixed to accept any historical repo version of host files); owner still needs to re-run it, deploy Drive (`scripts/deploy-drive.ps1` in the Drive repo `MykMILLI/drive`) and the Home Hub, and run `node tools/diagnose-install.mjs`.

## 7. Session log (append newest at the bottom)
- 2026-12-01 20:30 owner pivoted from Mavae/Drive to Live TV / Movies & Series / Music UX. Audit done, design-system mockup built (9 boards), Home kept original at owner's request.
- 2026-12-01 21:12 Live TV search added (desktop + phone). 21:25 Live player reworked (RW/FF, bottom-row zap + Record). Movies & Series rebuilt with seasonal/shuffle/source status; Collections board added; sidebar unified to the original.
- 2026-12-01 21:30 this handoff written; mockups copied into `docs/ux-redesign/mockups/`. Next: Title detail metadata + "More like this", then Music review, then start the shared shell in Flutter.
- 2026-12-01 21:40 Title detail enriched (metadata panel, collections, ratings, More like this). Next: Music review, then begin the shared shell in Flutter (section 4, step 1).
