# Handoff: MILLITOP TV UX/UI redesign (Live TV, Movies & Series, Music)

Written for an AI/engineer picking this up cold. Repo: `C:\clones\MILLITOPTV` (Flutter app `millitop_tv`, v2.1.0+50, Dart ^3.9.2, media_kit player, audio_service).
Last updated: 2026-12-01 (session in progress; see "Session log" at the bottom, newest last).

## 0. Ground rules (from the owner, do not violate)
- **Home screen design stays exactly as it is** (welcome bar, "What do you want to play?", search pill + **Ask Mavae**, Continue watching, Picked for you, Your apps, original sidebar). Source: `lib/main.dart` ~L2170-2260, `lib/screens/home/*`, `lib/widgets/launcher_sidebar.dart`. The redesign applies to the *other* pages only.
- **MUST KEEP: the spinning vinyl now-playing deck** (owner: "of the utmost importance"). Implemented in `lib/screens/music_screen.dart`: `_vinylDeck()` (~L4894), `_NowPlayingVinylGroovesPainter`, `_NowPlayingTonearmPainter`, `vinylController` (5200 ms/rev, `repeat()` when `playing`, `stop()` when paused, see ~L791 and ~L1008). Behaviour contract: record spins only while playing and rests when paused/idle; cover art sits on the centre label (42% of record); the **tonearm is the playhead**: angle -18 deg to +16 deg linearly with playback progress, parked at -28 deg when not playing (140 ms ease). Panes: Vinyl (default), Artwork, Lyrics, Visualizer, Vinyl+Vis, Art+Vis (`_NowPlayingPane`). The mini-player art also rotates (`lib/main.dart` ~L2386). Any shell/player refactor must preserve all of this; the Music mockup and Phone mini-player show it (Music board has a `playing` tweak that stops the spin and parks the arm).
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

## 2b. Corrections found while reading more code (read before planning)
- **`lib/widgets/redesign/media_library_shell.dart` ALREADY EXISTS** and is used by `live_tv_media_screen.dart` (~L7170). It is presentation-only: `LibrarySection {home, movies, series, collections}`, search, library/genre/sort choosers, **shuffle** (`onShuffle`, label switches to "Shuffle collections"), filters drawer, collection chips, alphabet rail. `_MediaTab {movies, series, collections, adult}` drives content. So Movies & Series already has a Collections tab and shuffle; the redesign should evolve this shell (add seasonal banner, per-source status strip, genre-shuffle chips, metadata lines) instead of replacing it. Also `MediaPlayerChrome` is used at `live_tv_media_screen.dart` ~L11999.
- **A catalog cache ALREADY EXISTS**: `lib/services/media_catalog_cache.dart` (`MediaCatalogCache`, `freshFor` = 30 min, per-profile JSON document, `source()/saveSource()`, `managedCatalog()/saveManagedCatalog()` with a `version`, `retainSources()`), plus `lib/services/media_catalog_warmup.dart` (`MediaCatalogWarmupService.warmProfile`). `_managedSources(profileId, preferCache: ...)` (~L962) opens from the cached dashboard catalog; `_loadCatalog({forceRefresh})` (~L1522) shows phase text "Checking configured and dashboard sources...". Owner still reports "no cache, reloads every time": **unverified cause** (candidates: non-dashboard sources such as Jellyfin/M3U not cached, cache invalidated by `retainSources`/version change, 30-min freshness, warm-up not running, or a first-paint that waits on the network). Needs measurement (`AppLog` events `tv.catalog.first_available`, `openWatch` timing) before redesigning.
- Local storage deps: `sqflite_common_ffi` in pubspec; the cache is JSON files, not SQL.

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
3. Catalog layer for Movies & Series: per-source loaders with independent status, metadata normalisation, queries for collections/genre shuffle (unwatched filter). **A cache already exists** (see section 2b): the work is to find why the owner still sees reloads on every open (coverage gaps / invalidation) and to surface per-source status in the UI, not to build a cache from scratch.
4. Split the 12.8k-line `live_tv_media_screen.dart` incrementally (Movies & Series out first), behind the new shell, keeping tests green.
5. Only then polish per-platform (desktop keyboard/mouse, phone touch).

## 4b. Flutter code added so far (UNCOMPILED: run `flutter analyze` and `flutter test test/redesign_catalog_widgets_test.dart`)
All additive and presentation-only; nothing existing is modified or wired in yet.
- `lib/library/shuffle_pick.dart`: `pickShuffle<T>()` prefers unwatched, avoids repeating `exclude`, falls back to watched.
- `lib/library/seasonal_themes.dart`: `SeasonalTheme` / `SeasonalThemes.active(now)` (Christmas 11/15-1/5, Halloween Oct, Romance 2/1-2/14, Summer 6/1-8/31: **placeholder ranges**), keyword matcher.
- `lib/widgets/redesign/catalog_status.dart`: `CatalogSourceStatus`, `SourceStatusStrip` (Ready / Updating / Can't reach + Retry), `formatUpdatedAgo()`.
- `lib/widgets/redesign/seasonal_banner.dart`: `SeasonalBanner` (Shuffle / Open collection / Change theme).
- `lib/widgets/redesign/genre_shuffle_chips.dart`: `GenreShuffleChips`.
- `test/redesign_catalog_widgets_test.dart`: unit + widget tests for the above (pure logic was cross-checked in Python only).
Verified 2026-12-01 on the owner's PC: `flutter analyze` clean, full `flutter test` green (787 pass), redesign tests 13/13.

## 4c. Evidence from real logs (owner's Windows PC, `%APPDATA%\com.millitop\millitop_tv\logs\millitop-*.log`, cache in `...\media_catalog_cache\profile-4.json`)
- **Crash fixed:** 2026-11-29 Movies & Series "failed to start" / "catalog failed to load" with `Illegal percent encoding in URI` from `_managedPathToStreamUrl` (double decode: `Uri.pathSegments` is already decoded, then `Uri.decodeComponent` again). One SMB filename with `%` killed the WHOLE screen, including Jellyfin/Xtream. Moved to `lib/library/managed_stream_url.dart` (`managedPathToStreamUrl`, never throws), test `test/managed_stream_url_test.dart`.
- Cache is per source and does work: two Xtream sources cached (~32k movies/8k series and ~20k movies/50k series), dashboard catalog 3,466 SMB items. Jellyfin cache key excludes the token (`JellyfinAccount.sources`), so it should cache too; no Jellyfin activity in this PC's logs (owner's Jellyfin timings come from another device).
- Slowness even when cached: the single profile JSON is **~33 MB** and costs 0.47-1.15 s just to read/decode (`Catalog cache read`) before anything paints, plus building ~110k items. Candidate fixes: split cache per source file, paint first rows from a small "head" snapshot, lazy-decode big sources.
- Owner on speed (2026-12-01): Jellyfin series slower than Jellyfin movies; SMB out of scope for the redesign (keep code). Owner's statements on Xtream vs Jellyfin conflict; awaiting clarification.
- **Jellyfin slowness root cause (fixed 2026-12-01 23:40):** measured with the app's token against the real server (Jellyfin 12.1 on 192.168.1.208). Every `/Items` page with `IncludeItemTypes=Movie,Series` cost **~16-17 s server-side** regardless of route/page size (LAN 0.011 s ping vs Cloudflare 0.17 s did not matter). Single type: Movie ~0.5-1.7 s per 500, Series 0.9 s. `JellyfinApi.libraryItems` now queries one type per request (`movies` -> Movie, `tvshows` -> Series, other -> both separately) and fetches remaining pages 4 at a time. Real result: Movies 3,182 items **122 s -> 4.0 s** (Cloudflare) / 2.8 s (LAN); Shows **18 s -> 0.9 s**. LAN-first URL is now a minor optimisation, not the fix.
- Jellyfin network path (measured 2026-12-01 23:10 from the owner's PC 192.168.1.195): the app's Jellyfin account uses `https://stream.millitop.net` (Cloudflare, even on the LAN), not the LAN host. Jellyfin host is **192.168.1.208** (Windows: only 445/3389 open; 8096/8920 closed or firewalled from the LAN). Cloudflare TLS completes in ~0.15 s, but `/System/Info/Public` got **no response in 20 s** (same for `photos.millitop.net`; `tvadmin.millitop.net` answers in 0.2 s). So at that moment the Jellyfin origin or its tunnel was not answering: an ops problem, not app code. Suggested app change: try a LAN URL first with a short timeout, then fall back to the public URL.

Wiring plan (next): in `live_tv_media_screen.dart`'s `MediaLibraryShell` usage (~L7170) add the banner above `content` when `SeasonalThemes.active(DateTime.now())` is non-null and the user has not turned it off; feed `SourceStatusStrip` from per-source load state in `_loadCatalog` (~L1522); route `onShuffle` through `pickShuffle` using the profile's watched history.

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
- 2026-12-01 22:05 Vinyl deck rule added (section 0). Music mockup now shows the spinning record + tonearm playhead + pane switcher; Player (music mode) and Phone mini-player rotate too. Next: Flutter shell.
- 2026-12-01 22:15 Found that MediaLibraryShell and MediaCatalogCache already exist (section 2b). Plan changed: evolve them, and first measure why the owner sees reloads. No Flutter code written yet.
- 2026-12-01 22:40 Added shuffle/seasonal/status widgets + tests (section 4b). Next: wire into MediaLibraryShell usage; confirm Jellyfin/M3U cache coverage.
- 2026-12-01 23:05 (new session, Flutter available locally) Owner pushed master + feat/mavae-drive (`18f2086`). Read real app logs: fixed SMB `%` double-decode crash that broke all of Movies & Series (section 4c). Found the 33 MB single-file cache costs ~0.5-1.1 s per open. Next: split/stream the cache so first paint does not wait on the whole file, then wire the banner/status strip.
- 2026-12-01 23:40 Jellyfin was down earlier, owner restarted it. Found and fixed the real Jellyfin slowness (combined Movie,Series query, section 4c): Movies 122 s -> 4 s. `photos.millitop.net` (Immich) still times out at origin (ops). Next: split the 33 MB cache, then wire the banner/status strip.
