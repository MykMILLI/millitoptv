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
3. `Browse`: Movies & Series landing: scoped search, "Updated N min ago" refresh, tabs (For you / Movies / Series / Collections / My list), **per-source status pills** (Ready / Updating / Can't reach + Retry), pinned **seasonal banner** with "Shuffle a holiday movie", **Shuffle by genre** chips, Continue watching, rows with metadata (year Â· rating Â· runtime Â· source tag), and a row showing skeletons for a still-updating source while cached titles remain visible.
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
- Slowness even when cached: the single profile JSON is **~33 MB** and costs 0.47-1.15 s just to read/decode (`Catalog cache read`) before anything paints, plus building ~110k items. Benchmarked 2026-12-01 on the real file: read 154 ms, jsonDecode 226 ms, item build ~32 ms warm (872 ms only on JIT warm-up). **Splitting the file would save only ~0.3-0.5 s, so it is deferred.**
- **Bigger cause, fixed 2026-12-01 23:55:** on desktop/phone `_loadCatalog` showed nothing until EVERY source finished (progressive publish was TV-only), so one uncached/slow source (Jellyfin: 2+ min before the fix above) blocked the whole screen. Progressive publish now runs on all platforms, and source discovery is parallel everywhere. New AppLog events `catalog.first_available` / `catalog.discovery` (TV keeps the `tv.` names) measure this on desktop/phone. Test: `live_tv_media_loading_test.dart` "a slow source does not hide titles that are already loaded".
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
- 2026-12-01 23:55 Benchmarked the cache (split saves <0.5 s, deferred). Fixed the real blocker instead: titles now appear per source on desktop/phone, not after the slowest source. Full suite 792 pass, analyze clean. Nothing has been released/deployed from this branch (master is at `18f2086`). Redesigned screens are still mockups only; widgets in 4b are not wired. Next: wire seasonal banner + source status strip into Movies & Series.
- 2026-12-02 00:15 Owner: 'complete the visual redesign now'. Slice 1 DONE (Movies & Series 'For you' home, `live_tv_media_screen.dart`): header = tabs ('Home' renamed 'For you') + search + 'Updated N min ago' refresh chip + per-source SourceStatusStrip (Retry reloads only that source via `_loadCatalog(refreshSourceIds:)`, no modal). Home leading sections (`MediaHomeView.leading`): SeasonalBanner from the screen's existing `_SeasonalCollection` list (visuals via `SeasonalThemes.lookFor`; replaces only the generic Featured hero, never a Jellyfin resume hero), 'Shuffle by genre' chips (top 8 genres), seasonal row with See all. Shuffles prefer unwatched (`_unwatchedFirst` using history). Change theme -> Auto / pinned collection / Off, saved in SharedPreferences `media.seasonal_theme.<profileId>`. Cards show first genre. Tests: `test/media_home_redesign_test.dart`. NOTE: never run `dart format lib` (reformats ~70 unrelated files); format only touched files. Next slices: Live TV search+guide, Player controls, Detail metadata, Music, Phone shell.
- 2026-12-02 00:35 Slice 2 DONE (Live TV player, `lib/widgets/live_tv_osd.dart` used by `live_tv_screen.dart`): top bar = channel + 'Programme · times · Next HH:MM Title' (Up next moved here) + LIVE chip + clock + close; centre = RW / big play-pause / FF (RW/FF only with a timeshift window); progress bar with GO LIVE beside it; bottom row = Record (menu: Record now / Schedule) + CH down/CH up on the left, Favourite / Split / Guide / Audio / Full screen on the right (scrolls on <600 px). New optional `onAudio` -> `_pickAudioTrack()` in live_tv_screen. Tests in `test/live_tv_osd_test.dart`. Next: Movies & Series player chrome to the same layout, then Detail, Live TV search/guide, Music, Phone.
- 2026-12-02 00:50 Slice 3 DONE (Movies & Series player, `lib/widgets/redesign/media_player_chrome.dart`; API unchanged): video edge to edge with top/bottom gradient shades instead of a solid card; top = back, poster, title/metadata, info, sleep, watch party; centre = prev episode/queue, RW, big play/pause, FF, next (key `player-transport`); bottom (key `player-bottom-bar`) = scrubber, then volume (+ queue position) left and Episodes/Queue/favourite/playlist/Subtitles/speed/settings/PiP/Fullscreen right. Test `test/redesign/media_player_chrome_test.dart`. Next: Title detail, Live TV search/guide, Music, Phone.
- 2026-12-02 01:10 Slice 4 DONE (title detail sheet, `_showMediaDetails` in live_tv_media_screen): backdrop hero (key `media-detail-hero`) with poster, title, meta line (year · rating · runtime · Series · quality · Watched), actions Play/Resume/Browse episodes, My list, Trailer, Restart, Mark watched, More (Add to playlist, Identify); two columns (stack <820 px): synopsis (3 lines + More), 'In collections' chips (seasonal collections; tap opens the collection), Rated line; metadata panel (`media-detail-metadata`: Director/Crew, Cast, Genres, Audio, Subtitles, Quality, Runtime, Source + added date); 'More like this' poster row (`_moreLikeThis`: same group then most shared genres, unwatched first, from the user's own catalog); then Cast avatars, Play from, Extras, related-not-in-library. Fixed: year now falls back to the catalog's item.year. Next: Live TV search/guide, Music, Phone.
- 2026-12-02 01:30 Slice 5 DONE (Live TV browse, `live_tv_screen.dart` + new `lib/widgets/redesign/live_tv_browse.dart`): panel titled 'Live TV'; search hint 'Channels, categories, programmes'; while typing, grouped results (`LiveTvSearchResults`: Categories chips -> select category and clear search, Channels (first 5, count) -> open, On now programmes -> open channel). The Channel Filter + Category dropdowns are replaced by `LiveTvQuickFilters` chips (All / Favourites / Continue watching / US focus, top 8 categories by recency, 'All categories' searchable picker `showLiveTvCategoryPicker`). Existing filter logic (filterMode, selectedGroup, _recomputeChannelViews) unchanged. Tests `test/redesign/live_tv_browse_test.dart`. The EPG grid itself (_showEpgGuide) was not restyled. Next: Music, Phone shell.
- 2026-12-02 01:40 Slice 6 DONE (Music, `music_screen.dart`, light touch by design): vinyl deck/tonearm/panes untouched (rule in section 0). Home renamed 'Listen now' (sidebar + phone bottom nav); 'Keep listening' list became a 'Recently played' cover row (key `music-recently-played`). Already matching the board before this: now-playing panel with 6 panes + Up next queue + bottom player bar. NOT done (owner unconfirmed): Library/Playlists/Podcasts top tabs. Next: Phone shell (bottom tabs + mini-player) review.
- 2026-12-02 01:55 Slice 7 DONE (phone shell, `lib/main.dart`): phone bottom tabs are now Home / Live TV / Movies / Music / More (Search moved to the top of More > Watch & listen; Home keeps its own search pill). On phones the music mini-player docks full-width above the tab bar (key `music-mini-docked`: spinning cover via the same `musicMiniSpinController`, title/artist, play-pause, next, close; tap opens Music); desktop/tablet keep the floating card. `main.dart` is NOT dart-formatted upstream; do not format the whole file. Test added in `test/mobile_layout_test.dart`. ALL 7 SLICES DONE; remaining polish ideas: restyle the EPG guide grid, Music top tabs (owner to confirm), Collections tab shuffle-result card.
- 2026-12-02 02:05 Visual check: rendered Movies home, title detail, Live TV player and movie player to PNG with real Segoe UI fonts (temporary test, deleted). Fixes from that: detail sheet now uses `constraints: BoxConstraints(maxWidth: 1180)` (Material caps bottom sheets at 640 px, which forced the stacked layout on desktop); theme tokens captured before opening the sheet (avoids unmounted-context errors); genres de-duplicated; movie player uses replay_10/forward_10 icons like Live TV. Nothing released or deployed; all work is on `feat/mavae-drive`.
- 2026-12-02 01:05 SHIPPED 2.1.0+74 (paired): Android via new `tools/release-android.ps1` (APK `Millitop-TV-2.1.0-build-74-universal-2d1e947216ba.apk`, dev-key signer pinned as `androidSignerSha256` in release.config.json, source ZIP, public SHA-256 verified, Quick downloads entry), Windows via `release.cmd` (release id 5ea62229-..., registered PAUSED, no devices assigned), web app via `tools/web-deploy/build-and-deploy-web.ps1` (dashboard rebuilt; `release-android.ps1 -VerifyDashboard` confirmed the APK card). Built from `feat/mavae-drive`; `master` not updated. Owner still needs to enable a pilot release/device in the dashboard.
- 2026-12-02 01:50 One-command release: `ship.cmd` (tools/ship.ps1) = release-android -> release.cmd -> web deploy (-SkipTests, Windows already tested) -> -VerifyDashboard; refuses mismatched builds; resumable. Android Auto rebuilt as an app-independent car layer: `lib/car/` (CarLibrary browse/search, CarController routing music/podcasts/Mavae, car_refresh), AudioBackgroundService delegates to it, MusicMiniPlayerService can own a player, MediaButtonReceiver added, audio service starts first in main(). Mavae in the car via search/voice + Mavae tab (spoken 2-sentence answers, plays her music picks). Docs: `docs/android-auto.md` (sideloaded APK needs Android Auto developer settings > Unknown sources). Tests `test/car_android_auto_test.dart`. Not yet shipped; next `ship.cmd` release carries it (notes already written).
- 2026-12-02 19:42 Owner's commute bug list (music unstable, search, Symfonium conflict, freezes, silence, Jellyfin video/resume on Android, web resume). Evidence from dashboard telemetry (`GET /api/admin/telemetry/events`) and code reading; fixes are commits `e70bb85`..HEAD on `feat/mavae-drive`. ROOT CAUSES FIXED: (1) web Jellyfin: the server answers 401 on `/Videos/{id}/master.m3u8` when the token is sent only as `api_key`; player URLs now send `ApiKey` + `api_key` (verified live: master, variant and first segment load). (2) The Music screen never re-attached its player listeners after being reopened (the player is static, the subscriptions are not), giving a frozen title/position and Play restarting the previous song; `_ensurePlayer` now re-attaches and `_adoptLivePlayback` takes the mini player/car state as the truth. (3) `_playTrack` race: generation token, state committed before open, bookkeeping after (`_recordTrackStarted`). (4) The mini player and the screen both advanced on `completed`; the mini only advances when `screenOwner == null`. (5) No audio focus, media-session Play wired to a toggle, bare Play shuffling favourites: `lib/services/music_audio_focus.dart`, `_playFromMediaSession`, `_stopFromMediaSession` (keeps the queue), `CarController.play()` ignores a bare Play with nothing queued. (6) Freezes: song list re-sorted inside `build`, full repaint per position tick, queue pushed to the media session every second, state pushed per tick; now `_sortedSongs` cache, 2 repaints/s, change-only pushes. (7) Search: `lib/services/music_search.dart` (`MusicSearchIndex`), results on every tab with one-tap Play next / Add to queue, server results merged after; global search shows each source as it answers and Mavae after ("Thinking..."). (8) Shuffle + Play next reshuffled the queue: `lib/services/music_queue_order.dart`. (9) Music had no reconnect settings (5 s timeout), so a mobile-data stall "completed" the song: `applyMusicPlaybackSetup`, ended-early resume, stall watchdog `_recoverStalledPlayback`. (10) Every mpv error-level log line was treated as a failure (video reopen loop, music "playback failed"): `lib/services/native_play_errors.dart`. (11) Video: Resume/Restart asked before opening on all platforms, native opens with `Media(start:)`, recoveries capped (3 in a row, 8 per title), `_watchForStall`. (12) Music `_load` is local-first (`_refreshFromServer`); the full library re-download is skipped within 30 min. Android audio output is now `audiotrack,opensles` (was opensles only). NOT VERIFIED ON A DEVICE: nothing here was run on a phone or in a car; the cause of the silence is not proven (the AudioTrack switch, the watchdog and the logging are the response). Telemetry to read if something still fails: `music.audio_focus.*`, `music.player.attached`, `music.playback.start_superseded`, `music.playback.recovery`, `music.playback.recovery_gave_up`, `music.playback.ended_early`, `music.playback.adopted_live`, `music.playback.completed_ignored`, `music.audio_output`, `music.media_session.*`, `car.play_ignored`, `music.search`, `music.search.no_results`, `playback.resume_choice`, and the warnings "Reopening ... after a playback problem" and "Playback stalled during ...". Known gaps: with the Music screen closed the mini player still advances in order (no shuffle/repeat); the web `/api/device/service/access` "route not found" spam and the `quick_actions` MissingPluginException are not addressed; the hwdec probe order is unchanged (its messages are now ignored). Tests: 851 pass, analyze clean. PROCESS NOTE: this file is not valid UTF-8 throughout (some middle-dot bytes are Windows-1252); append to it as raw bytes, never read-modify-write it as UTF-8, and never build entries in a double-quoted PowerShell string (backticks are escapes).
- 2026-12-02 21:20 SHIPPED 2.1.0+77 (paired, all registered PAUSED, no devices assigned): Windows `Millitop-TV-2.1.0-build-77-7a1b87e11103-windows-x64.exe`, Android `Millitop-TV-2.1.0-build-77-universal-ae6f3dede85f.apk` (dev-key signer `ef800f70...c56f`), source `Millitop-TV-2.1.0-build-77-source.zip`; public SHA-256 verified for all three; web app deployed; `-VerifyDashboard` passed. PIPELINE DEFECT FOUND AND FIXED: the first `ship.cmd` run stopped with "Paired release mismatch: Android 2.1.0+76, Windows 2.1.0+77" because `release-android.ps1` registered Android in the release registry before `release.cmd` chose its build, and Windows numbers its build after the highest registered one. Recovered by publishing Android 77 with `release-android.ps1 -Build 77`, then web deploy and verify. Android-only 2.1.0+76 (APK + source) remains published and registered paused; it is the same code as 77 and was left alone (published files and registry rows are immutable). Fix: `release-android.ps1` registers by itself only when the paired Windows build already exists; `ship.ps1` runs `-RegisterOnly` right after Windows; README updated. The next `ship.cmd` will be build 78 on both platforms. Registry note: `2.1.0+75 android-universal` shows enabled=True (set in the dashboard by the owner, not by the pipeline). NEXT: owner tests 77 on the phone (music title/vinyl after leaving and returning, Symfonium hand-over, search, Play next under shuffle, Jellyfin resume on phone and web) and reports; read the telemetry events listed in the previous entry.

## 8. State as of 2026-12-12 (read this first if you are picking up cold)
**Working branch:** `claude/cast-and-android-auto` on `MykMILLI/millitoptv` (the owner merges it into their local `master` with `git merge origin/claude/cast-and-android-auto`, then runs `.\ship.cmd -NewRelease`). Never push to `master`. The sandbox has **no Flutter/Dart SDK, no `node_modules`, no network from Bash**: nothing Dart can be compiled or run here, so every Dart change is untested until the owner runs `flutter analyze` and `flutter test`. Server `.mjs` code can be tested with `node --test` using a tiny express stand-in. The owner works on Windows/PowerShell, so always give complete copy-paste PowerShell commands including the `cd`, and use `curl.exe`.

**Release workflow (do not change):** `.\ship.cmd` (Android, then Windows via `tools/release.ps1`, then Android registry, then web deploy `tools/web-deploy/deploy-web-app.ps1`, then a downloads check). Use `-NewRelease` when source changed since the last attempt. `tools/release-helpers/manifest.json` pins SHA-256 of `build.ps1`, `sign.ps1`, `publish.ps1`; if `build.ps1` changes, the owner must approve updating the pin (done once for 2026-12-12, pin `5057dbde...`). The owner has `core.autocrlf=true`, so `build.ps1` can be rewritten with CRLF and fail the pin; normalize it to LF (see git history of this file's session log). New server files must be added to the `$added` list in `deploy-web-app.ps1` AND to test lines in `tmp_remote_dashboard/Dockerfile`; that list conflicts on merge when the owner and the branch both edit it. The deploy packs the owner's working tree, including their uncommitted edits (Mavae files etc.); their tests run during the Docker build and a failure rolls the deploy back.

**Done on the branch (all unverified by compile, owner runs checks):** Cast (Chromecast) in players and music, Android Auto browse layout; PiP on Android TV closes with Back; Shield crash exit reporting; watch-history and theme sync (newest wins, `profile-state-merge.mjs`); YouTube failover/subscriptions/channel pages; one-tap Continue Watching, synced up-next queue; Live TV channel cache and warm-up; server-side catalog cache (`catalog-cache.mjs`); subtitle library with hash matching and auto fetch, stored in Postgres (`media-cache-stores.mjs`, `media-cache-schema.sql`, settings table `millitop_tv.subtitle_settings`), scheduled Jellyfin subtitle import (`jellyfin-subtitle-import.mjs`); removed the big Continue Watching bar from Movies & Series (compact Home rows instead); responsive Home hero; lenient percent-decoding (`decodeLeniently`); installer Firefox step made optional/non-blocking (build.ps1 embedded Inno template).

**Owner constraints:** everything must travel through the API/database, never local or container disk; subtitle/provider keys are app-wide (DB settings), not per user; keep the ship workflow; do not commit the owner's unrelated local edits (Mavae files, `standalone-downloads.json`, telemetry edits, `perf_monitor.dart`, etc.); never use Jellyfin's plugin API key; always update this handoff at the end of each task.

**Owner's open list (2026-12-12 21:58), status tracked in the session log below:** Key and Peele (Jellyfin) shows no episodes; more Movies & Series categories (genres, in theatres...), watchlist, long-press menus, A-Z letter rail; music Discover redesign + Home Discover cleanup; unified search results (Home vs Movies & Series); Square bills/invoices API error in Account; Podcasts UI; phone/tablet/TV device-to-device playback handoff; web agent screen-off; watch party "stream disconnected".

**Known open items from before:** Moodist sleep sounds exist only in the web app (native needs an embedded WebView, untested); Windows PC was stuck on 2.1.0+50 because the installer's Firefox step aborted updates (fixed in source, needs a release); watch parties: no client/server mismatch found earlier, root cause pending; Shield crash cause unknown; EPG not persisted to disk; stray branch `claude/policies-and-groups` in `MykMILLI/cdmalert` needs the owner to delete it.

- 2026-12-12 22:00 Owner posted the large list above. Handoff section 8 written first. Work proceeds item by item; entries below are appended as each lands.
- 2026-12-12 22:30 Open-list progress (branch `claude/cast-and-android-auto`, all UNCOMPILED, owner must run `flutter analyze` + tests):
  - **Key and Peele / Jellyfin "no episodes":** `JellyfinApi.episodes` (lib/services/jellyfin_client.dart) now tries 4 routes in order: `/Items?ParentId`, `/Shows/{id}/Episodes`, `/Items?AncestorIds`, then `/Shows/{id}/Seasons` + per-season. Real cause on the owner's server NOT confirmed (no access to their Jellyfin). Tests: `test/jellyfin_episodes_fallback_test.dart`. If still empty, get the Jellyfin item JSON for the show from the owner.
  - **Square bills/invoices "API error":** real error unknown (no server logs from the sandbox). `square-accounts.mjs` now returns Square's error code in the message, logs `[square] METHOD path -> status code` to `docker logs`, and retries once without the pinned `Square-Version` (`2026-09-16`) if Square rejects the version. Optional `version` key in `/run/secrets/square_config.json` pins a version. Test: `server/square-accounts-errors.test.mjs` (added to Dockerfile + deploy list). Owner should open Account, then check `docker logs` for `[square]` lines or send the new on-screen message.
  - **Watch parties "stream disconnected":** relay/SSE code reviewed, no bug found by reading. Relay refusals are now logged (`Watch party relay refused ...`). The web guest shows "The host disconnected." only on `host-timeout` (host silent 10 min). Need the owner's server log lines to go further.
  - **Movies & Series:** visible category row (All / My list / Recently added / In theatres / top-30 genres) via new `genreChips` param on `MediaLibraryShell`; A-Z rail now always shown (tap switches the list to A-Z, previously only appeared when sorted by title); long-press on a poster opens quick actions (Play/Open, Details, My list, Add to playlist); "favorites" renamed "My list" and a My list filter chip added. Genres only exist where metadata has them (Jellyfin, TMDB-enriched).
  - **Search:** new shared `mediaSearchScore()` in `lib/features/millitop_ai/mavae_catalog_service.dart` (whole-word, word-prefix, fragment). Home search (`GlobalSearchSources.fromAgent` -> `catalog.search(keyword: true, limit: 60)`) and the Movies & Series filter both use it. Test: `test/media_search_score_test.dart`. Mavae's own conversational matching is unchanged (`keyword:false`).
  - **Still to do from the list:** music Discover redesign, Home Discover cleanup, Podcasts layout, phone/tablet/TV device-to-device playback handoff (Spotify Connect style; Cast exists, device-to-device does not), web agent "screen off".
- 2026-12-12 23:30 Open-list progress, part 2 (branch `claude/cast-and-android-auto`, all Dart UNCOMPILED; owner runs `flutter analyze` + tests):
  - **Music Discover:** new `_MusicSection.discover` in `lib/screens/music_screen.dart` (`_discoverBody`): mood mixes (`_moods`, `_playMood`, "Save as playlist"), New in your library, Curated by Mavae shelf, Your playlists cards, You may have missed, Your listening. Sidebar and phone tabs point to it; Songs/Albums/Artists/Playlists are quick chips.
  - **Home Discover:** `lib/screens/playlists_screen.dart` `PlaylistHubView.discover` now shows shelves (Your trends, Jump back in, For you, Your collections) via `_discoverSections`/`_HubArtCard`. Header (search, source, type chips) is still heavy and unchanged.
  - **Podcasts:** `lib/screens/podcasts_screen.dart` shows are a responsive grid of `_showCard`s, episodes are grouped under month headings with 12px gaps (`_groupedEpisodes`), the show sheet has a proper header with Follow/Following. Existing `test/podcasts_test.dart` was not re-run; it taps episode buttons in a lazily built ListView and could need `scrollUntilVisible` if the taller layout pushes them off-screen.
  - **Device handoff ("Play onâ€¦"):** answer to the owner: Chromecast casting exists; music handoff between signed-in devices already existed as the Rooms feature (`sound-hub.mjs`, `SoundHubClient.playIn/transfer`) but was only reachable from Settings. New `lib/widgets/play_on_button.dart` (`PlayOnButton`, `showPlayOnSheet`) sits next to each of the 4 `CastButton`s in the music player and sends the current song + next 99 + position to another device or room. Hidden until the device is linked (`DeviceConnection.isConnected`). NOT built: handoff for video, Live TV, podcasts (needs a new server command bus and receivers; a design is needed first).
  - **Web screen-off / PC agent:** agent code (`tools/pc-agent/*.go`, listens on 127.0.0.1:47831, allows only `https://tvadmin.millitop.net` plus `origins.txt`) reads correctly. Likely causes are the agent not running or Chrome/Edge's Local Network Access permission blocking the request. `PcAgentCard` now has a "Installed it but still not found?" panel (health URL, the permission step, the page's own origin, last failure from `PcAgent.lastFailure`). Not verified on a real PC.
  - **Watch parties:** root cause still unknown. `tmp_remote_dashboard/server/watch-party-web/watch.js` (web guest) now caps HLS network retries at 3 and, when the stream fails, asks the relay directly and shows the real reason ("The server said 502: ..."). Ask the owner for that text or the `Watch party relay refused` log lines.
- Run list for the owner: `git fetch origin`, `git merge origin/claude/cast-and-android-auto` (the `$added` list in `tools/web-deploy/deploy-web-app.ps1` may conflict: paste it, do not hand-edit), `flutter analyze`, `flutter test`, `node --test` in `tmp_remote_dashboard`, then `.\ship.cmd -NewRelease`.
- 2026-12-12 22:50 Full `flutter test` run by the owner: 961 passed, 2 failed, both in `test/live_tv_media_filters_test.dart` ("genre filter narrows visible items", "genre shuffle uses filtered set and label"). Cause: the new page-level genre row has its own `FilterChip` per genre (key `media-genre-<name>`), so `find.widgetWithText(FilterChip, 'Horror').first` picked the page chip behind the modal and the tap dismissed the dialog. Tests now scope the lookup to `find.byType(AlertDialog)`. Not re-run yet (no Flutter in the sandbox). Tip for next agent: ask the owner to run `flutter test --reporter expanded 2>&1 | Out-File -Encoding utf8 .release\full-test-output.txt`; the file is UTF-16 and can be read through the device bridge.
- 2026-12-12 23:10 Web deploy failed in the Docker test stage: `square-accounts-errors.test.mjs` ran against the OLD `square-accounts.mjs` on the host ("Square temporarily could not complete..."). Cause: the deploy only ships files listed in `$managed`/`$optional`/`$added` in `tools/web-deploy/deploy-web-app.ps1`; `server/square-accounts.mjs` (changed in 122f553) was in none, so the host kept its old copy. Added it to `$added`. RULE for any agent: every server/web file you change under `tmp_remote_dashboard/` must be in one of those three lists or it never reaches the host; check with `git diff --name-only <base> HEAD -- tmp_remote_dashboard`.
- 2026-12-13 09:30 Android TV production-readiness pass started (owner wants a rollout today). Evidence so far (owner's Diagnostics screenshot, Shield, build 2.1.0+119): (1) one `Previous run ended unexpectedly: ANR` (ended 2026-12-10 23:26Z, importance 100 = foreground, description "user request after error", PSS 767 MB / RSS 869 MB) - the main thread froze and the user force-closed; (2) repeated `Dashboard request /api/device/service/access (get) failed` every ~45 s per device: the client (`main.dart _refreshServiceAccess`, `LiveTvControl.serviceAccess`) polls it but NO server route for it exists in `tmp_remote_dashboard/server` (failure is swallowed, `serviceLocked` stays false) - decide: add a server route or stop polling; (3) `Cast is not available on this device` warning on the TV (Cast sender is not meant for TV; hide the Cast button on Android TV). Added: ANR exit reports now include the main-thread stack (`mainThread1..4` detail keys, from `ApplicationExitInfo.traceInputStream`; Kotlin `mainThreadTrace`, Dart `ExitReport.traceDetails`). The old ANR was already marked reported so its trace is lost; the next ANR will carry the stack. tvadmin admin API URLs cannot be opened by the agent (needs the owner's sign-in); the bridge VM can reach the LAN Supabase gateway (192.168.1.161:8100, 403 without a key) but no key is available to the agent.
- 2026-12-13 11:30 Owner's 5-item list (Mavae circle, feature toggles, Account/lockdown, TV keyboard, TV sizing). All UNCOMPILED; owner runs `flutter analyze` + tests. Nothing here changes the ship workflow.
  - **Payment lockdown + feature toggles (server):** new `tmp_remote_dashboard/server/household-controls.mjs` (+ `.test.mjs`, 9 tests pass, + `household-controls-schema.sql`). Table `millitop_tv.household_controls` (locked, lock_reason, features jsonb) and `household_control_events` (history). Device route `POST /api/device/service/access` (the app polls it every 45 s; it had NO server route before, so every device logged `service/access failed`) returns `{locked, reason, features}`; it fails open (a database error means unlocked). Admin routes `GET /api/admin/household-controls`, `GET|PUT /api/admin/households/:id/controls`. Features are `music`, `youtube`, `podcasts`, default OFF for every household until switched on (the owner's own household needs them switched on in the dashboard). Registered in `index.mjs` after billing. Schema is applied by `install-web-app.sh` (new block after media-cache); files are in the `$added` list in `deploy-web-app.ps1` and the Dockerfile test stage. Dashboard page "Service controls" is `web/HouseholdControlsPanel.jsx`, with a nav entry in `web/main.jsx`.
  - **App side:** `lib/services/service_features.dart` (ChangeNotifier, caches the last answer in SharedPreferences; missing or old server means everything on; disconnected means everything on). `main.dart` `_refreshServiceAccess` applies `response['features']`; Home tiles (`home_app_tiles.dart`, `tiles.removeWhere`) and the Music sidebar entry honour it. Not gated yet: music/podcast rows inside Home, Mavae "open music", car/Android Auto, deep links. The existing lock overlay in `main.dart` (`serviceLocked`; page 3 = Account stays reachable) now actually receives `locked`.
  - **Account "API route not found":** exact request NOT identified. The catch-all in `index.mjs` is the only source of that text. A client-vs-server route diff now shows only `/api/device/live-tv/favorites` and `/history` as unregistered (client sync code, silently ignored). `device_connection.dart` now appends the route and host to that message (`postBilling` and `_accountPost`), so the next screenshot names it. Likely cause if all billing routes exist in the repo: the host runs an older build than the repo.
  - **Mavae circle removed:** `mavae_host.dart` no longer draws the floating button (and the `mavae_mark.dart` import is gone). Mavae still opens from the hero button, F2/search key and voice.
  - **TV keyboard:** `lib/widgets/tv_input_scope.dart` `_focusChanged` now calls `TextInput.hide` (immediately and after the frame) when D-pad focus lands on an editable field that is not being edited; Select, typing and tapping still open it. Test added in `test/tv_input_scope_test.dart`. No pencil icon or help text.
  - **TV sizing:** new `lib/widgets/tv_density_scale.dart` wraps the whole app in `main.dart` (`MaterialApp.builder`). Only when `AndroidTvPlatform.instance.isTv`: lays out at 1280 to 1920 logical width and scales to the screen (the Shield reports 1080p as 960x540, so the UI was about 2x too big; scale is 0.75). Tests in `test/tv_density_scale_test.dart`. If the TV looks too small, lower `defaultMinLayoutWidth` (1280).
- 2026-12-13 12:00 Feature gating widened (owner: "if a feature is off it must not be shown"). Still UNCOMPILED. With a feature off (`ServiceFeatures`): Home tiles, Music sidebar entry, Home "continue" music/podcast cards, music mini-player, podcast player bar, Android Auto root folders (`car_library.dart` loads the saved answer first), Discover hub items and playlists (`playlist_hub.dart` post-filter by `HubMediaType`), and Music results in global search are hidden. The Music, Podcasts and YouTube screens return `FeatureOffScreen` (`lib/widgets/feature_off_screen.dart`) as a safety net for links, shortcuts and Mavae. Toggles are changed in tvadmin, "Service controls". Not gated: Mavae still may offer to play music in chat; deep links and NFC tags open the safety-net screen.
- 2026-12-13 10:45 Owner: Android TV (Shield) no longer offered updates; manual "check for updates" returns 403. Findings, no code changed: (1) `POST /api/device/updates/check` (`update-routes.mjs`) cannot return 403 itself: a bad token returns 401 `Device authentication failed.`; the only 403 on `/api` is `Origin not permitted.` in `index.mjs` and applies only when a request carries an `Origin` header (the native app sends none). A bare 403 (no JSON message) therefore points at something in front of the app (Nginx Proxy Manager at 192.168.1.212:81, an access list, a WAF/ban list). (2) Hypothesis, unverified: the Shield polled the missing `/api/device/service/access` every 45 s and got 404s (route added in the 11:30 entry above), which a probe/ban rule on the proxy can treat as scanning and then block that IP. (3) "Not offered" is also by design: `tools/release-android.ps1` and `tools/release.ps1` register releases PAUSED and assign no devices; Release Center must enable the newest Android release and assign the Shield. Asked owner to (a) run `curl.exe -i -X POST https://tvadmin.millitop.net/api/device/updates/check -H "Content-Type: application/json" --data "{}"` (expect 401 JSON from the app; a 403 means the proxy blocks first) and (b) enable and assign in Releases. Next step depends on those answers.
- 2026-12-13 10:40 Owner opened tvadmin Service controls and got `Could not load household controls.` (the generic failure from `GET /api/admin/household-controls`). Most likely the `millitop_tv.household_controls` table does not exist on the live database (the deploy's schema step in `install-web-app.sh` may not have run or warned). Gave the owner `server/household-controls-schema.sql` to paste into the Supabase SQL editor, plus a check query. If it still fails after the tables exist, read the dashboard container log for `Request failed:` lines (the route swallows the error text).
- 2026-12-13 11:00 Android TV update offer was a corner card outside the app's focus scope, so a remote could not reach it. `lib/screens/app_update_overlay.dart` now shows a centered dialog on TV (`AppUpdateOverlay(tv:)` defaults to `AndroidTvPlatform.instance.isTv`): dimming barrier, its own `FocusScope`, focus goes to Download (or Close for notices), D-pad moves to Later, focus returns to the previous control when closed, refocuses when buttons enable after a download. Phones, tablets and desktop keep the corner card. UNCOMPILED; tests in `test/app_update_overlay_tv_test.dart`. The Back key is not intercepted (it still pops the page underneath); the dialog stays until Later/Close.
- 2026-12-13 11:10 Fix: in `app_update_overlay.dart` `_focusBest` tried the Install focus node even when no Install button existed (plain notices), so the Close button never got focus on TV. It now only uses a node a button is attached to. Found by `test/app_update_overlay_tv_test.dart` (the notice test failed, the offer test passed).

## 2026-12-13 12:30 - TV mini player, TV lag/crash mitigations, Android applicationId rename

User report (Android TV, build 2.1.0+127, Android 14, 2.9 GB, 32-bit ARM process): mini player unreachable by remote, app crashes, very laggy.

**Android applicationId is now `com.technxit.millitoptv`** (was `com.example.millitop_tv`).
- Only `applicationId` changed in `android/app/build.gradle.kts`. `namespace` and the Kotlin package stay `com.example.millitop_tv` on purpose (moving sources/R class gains nothing).
- Also updated `lib/car/car_library.dart` (`iconPackage`, builds `android.resource://<id>/drawable/...`) and `test/car_android_auto_test.dart`.
- CONSEQUENCE: Android treats this as a different app. It installs next to the old one, does not inherit its data, and every device must be paired/signed in again. The in-app updater on old installs will download the new APK, but the user then installs it as a second app and removes the old one. "Install unknown apps" is per app, so it is asked again. Same signing key is still required (`androidSignerSha256` pin in release.config.json is unchanged and release tooling does not pin the package id).

**Mini player on TV** (`lib/main.dart`): floating overlay is not in the D-pad traversal path. Added `miniPlayerEntryNode` / `focusMiniPlayer()`; the TV play/pause button owns the node. Entry points: Menu (contextMenu), Info, gamepad Y, and pressing Down at the bottom edge of any `TvButton` row. Test: `test/mini_player_focus_test.dart`. Podcast bar not changed. Media keys deliberately not bound (media session already handles them; binding would double-toggle).

**Lag/ANR mitigations** (cause NOT proven; no profile available):
- Evidence: ANR "Input dispatching timed out" ~35 s after launch, main thread running (state=R) in frames inside one library in base.apk whose pcs reach ~16 MB (larger than libflutter on arm32, so probably libapp = Dart code on the UI isolate). 10-33% late frames every minute. A separate CRASH_NATIVE 5 s after `live_tv.open.success` + `playback.diag.mpv` (PSS 505 MB).
- Suspect 1: startup warm-ups (`MediaCatalogWarmupService.warmProfile` movies+series for every source in parallel, plus my `warmChannels`) parsing big lists on the UI isolate. `lib/services/media_catalog_warmup.dart` now has a low-power mode (TV by default): waits 60 s after start, runs one job at a time, yields 250 ms between steps. Constructor params `lowPower`, `startupDelay`. Test: `test/media_catalog_warmup_pacing_test.dart`.
- Suspect 2: mpv cache. `playerConfigurationFor(settings, {tv})` caps the cache at `tvBufferCapMb` (48 MB) on TV (was 96 MB on Android). Test: `test/tv_buffer_cap_test.dart`.
- Not done / open: parsing is still on the UI isolate (move M3U/Xtream parsing to an isolate if lag persists). The native crash is not symbolized.
- OPEN, cause unknown: `Dashboard request /api/device/live-tv/config (set) failed` every 20-90 s on the TV (ERROR/SYNC). Server route exists. The expanded log row (status / timeout text) was not provided. Hypotheses: 413 because `profileState` carries the profile avatar as base64 (client cap 32 MB, route JSON limit 1 MB; `liveTvProfileSyncState` re-reads and re-encodes the avatar on every push), or 15 s client timeout on a slow device. ASK THE USER to expand one of these rows in tvadmin Diagnostics and send the text.

## 2026-12-13 13:05 - Kids profile for Avery and Harley (design mock-up only, no code yet)

User asked for a kids profile for their two young children (parents navigate; it is the kids' account): own kid theme, animated/kid shows and movies, simplified but functional, an auto picker, and a "whose turn is it to pick" feature so the kids do not fight.

- Mock-up (private design canvas, 4 artboards): https://claude.ai/artifact/2XpkqCHt8NMfzPrcKsJ3R8
  - Kids home (TV 1280x720): hero card with whose turn + "Pick for us"; Movies and Shows shelves. Playable: "Pick for us" opens the picker.
  - Whose turn and auto picker (playable): turn card, Swap turn, recent picks, Everything/Movies/Shows chips, "Pick for <name>" spins a highlight across tiles and lands on one, "Play it" records the pick and flips the turn.
  - Who is watching: ONE shared profile "Avery & Harley" with a Kids badge and kid theme.
  - Parent settings (PIN): rating cap, family/animated only, which sections show (Live TV, YouTube, Podcasts, Account off), alternate picks, who picks first, auto picker source (Favorites/New/All), time limit, PIN to leave.
- Design decisions to confirm with the user before building: a single shared profile (not one per child); turn alternates automatically after a pick with a parent "Swap turn"; auto picker is random within the allowed shelves.
- Titles in the mock are samples. Code check: no kids mode or parental-control code was found in `lib` (grep on kid/child/parental only hit unrelated words). Building it will need: a profile flag (kids) in `HouseholdStore`; a kid theme in `lib/theme/millitop_visual_theme.dart` (`MillitopThemeId`); a rating/genre filter (TMDB certification via the existing tmdb key, or Jellyfin OfficialRating); turn state and pick history synced through profile sync (merge by timestamp like the other profile state); hiding sections reuses `ServiceFeatures` ideas but per profile, not per household.
- Nothing is implemented. Next step is the user's feedback on the mock-up.

## 2026-12-19 Watch progress: cross-device resume, Continue Watching rules

User report: Continue Watching differed between laptop and TV for the same
profile; a title watched past 3% did not appear on Home; titles past 97% still
showed. Goal: pause on one device, open another, resume at the exact spot.

Root causes found (all in the app, none in the release tooling):
- `ProfileSync.push` shared one in-flight upload, so a position saved while an
  upload was running was never uploaded (the final position was lost).
- Finished = last 8 s only (6 s in the library player); no 3% minimum anywhere.
- Home (`home_app_tiles.dart`) never reloaded Continue Watching after leaving
  `LiveTvMediaScreen`, and only pulled from the server in `_load()`.
- Jellyfin titles were excluded from the local list and shown only from
  Jellyfin's resume row (its own 5%/90% thresholds, snapshot taken at load).
- Resume start: "Jellyfin's resume point wins" even when the synced local
  position was newer.

Changes:
- New `lib/services/playback_progress_rules.dart`: `minResumeFraction` 0.03,
  `completeFraction` 0.97, `isStarted/isComplete/isResumable`, and
  `pickResumeMs` (most recently updated of local synced vs server position).
- `ContinueWatching.build`: movies under 3% hidden, 97%+ finished (series keep
  an up-next entry; a barely started series shows with no bar), ordered by the
  later of history time and saved-position time.
- Player `_saveProgressSnapshot` and the library player use the shared rule.
- `ProfileSync.push` reruns when changed during an upload; new
  `ProfileSync.pullWatchState` + `HomePreferences.mergeWatchState` pull and
  merge only watch state (history, positions, removals, library playback).
- Home refreshes Continue Watching every 45 s while visible, on app resume,
  and after leaving the library screen (local first, then after the pull).
- Library Home (`live_tv_media_screen.dart`): pulls watch state with its
  15 s refresh; Jellyfin resume entries filtered by the same rules; Jellyfin
  titles that Jellyfin's own row omits are listed from local history.
- Player start pulls the newest position (3 s cap) and uses `pickResumeMs`;
  `JellyfinPlaybackReporter` has a new `resumeAt` (Jellyfin lastPlayed).
- Tests: `test/playback_progress_rules_test.dart`, extended
  `test/continue_watching_test.dart`.

Not verified (no Flutter SDK in the sandbox): run `flutter analyze` and
`flutter test` first. Not changed: server routes, release tooling, SQL.
Known limits: positions are synced as part of the whole profile snapshot (a
lighter progress-only endpoint would be the next step); the YouTube, podcast
and music players keep their own progress code.

### 2026-12-19 note: merge with feat/mavae-school-import
The owner's branch already had its own 3%/97% Continue Watching, a 45 s Home
refresh (`_refreshContinue`) and `ContinueWatching.syncJellyfin`. On merge the
owner's versions of `continue_watching.dart`, `home_app_tiles.dart` and
`test/continue_watching_test.dart` were kept, plus: ordering by last-played
time, a Home refresh after leaving the library screen, and the rest of the
entry above (`ProfileSync` rerun-on-change and `pullWatchState`,
`PlaybackProgressRules.pickResumeMs`, library Jellyfin filtering).

## 2026-12-19 Mavae optional cloud model (server)
Owner reports Mavae takes ~20 s to answer (local qwen3:8b via Ollama) and wants
a cloud LLM. HANDOFF-mavae.md measured ~1.5 s on the GPU box in Dec, so 20 s may
also mean the local model was unloaded or the AI server is overloaded (check
Ollama first if cloud is not wanted).
- New `tmp_remote_dashboard/server/cloud-model.mjs` (+ test): `modelFetch` is a
  drop-in `fetch` for Mavae's Ollama `/api/chat` calls. If configured it answers
  from Anthropic (default `claude-haiku-5-5`) or an OpenAI-compatible endpoint
  and returns an Ollama-shaped response; on any cloud failure, or for requests
  using Ollama `tools`, it sends the original request to the local model.
- Wired as the default `fetchImpl` in `ai-provider.mjs` (TV chat),
  `ai-planner.mjs`, `hub-mavae-routes.mjs` (askModel, streamModel),
  `mavae-lessons.mjs` (ollamaAsk), `mavae-study-model.mjs`.
- Env (server container, off unless set): `MILLITOP_AI_CLOUD_PROVIDER`
  (anthropic|openai), `MILLITOP_AI_CLOUD_KEY_FILE` (file holding only the key,
  e.g. a docker secret), `MILLITOP_AI_CLOUD_MODEL`, optional
  `MILLITOP_AI_CLOUD_BASE_URL` (https only). Keep `MILLITOP_AI_OLLAMA_URL` set:
  callers still require it and it is the fallback.
- Added to the deploy list in `tools/web-deploy/deploy-web-app.ps1`.
- Limits: streaming callers get the answer as one chunk; Home Hub's web-search
  tool path (uses `tools`) stays local; only the TV/dashboard server is covered,
  Home Hub's own Python server is not touched.
- Not run against a real cloud API (no network/keys in the sandbox).
- Honcho/Hermes memory: discussed, not built. See the chat for the plan.

## 2026-12-19 Same person, different profile numbers (server)
Owner: two logins of ONE household (homeacct34@aimhinet.com owner, rroberts0831 and
mykal.mills members) saw different history for the "Mykal" profile. Diagnosis (DB):
household 664d46b2-... stores `live_tv_config:<id>:household` rows for ids 1 (8 history
items), 4 (8), 7 (1), 5 and 6 (0). Profile ids are device-local counters
(`HouseholdStore.createProfile` autoincrement), so one person gets different ids on
different devices and each id keeps its own history.
Fix (server only, no app change): `server/profile-identity.mjs` treats live profiles of a
household with the same name (case/space-insensitive) as one person. In
`/api/device/live-tv/config` `get` merges the stored config rows of all such ids
(`mergeConfigPayloads`, newest wins per title and position via `mergeProfileState`);
`set` merges the upload into that and writes to the LOWEST id. Old rows are left in
place (read-time merge, safe to repeat). Distinct people who share a name would be
merged; rename one to separate them.
Not changed: the app, other routes (collections, playback, Jellyfin accounts per id),
and no data was deleted. Tests: `profile-identity.test.mjs`. Deploy list updated.
Possible next step: make `createProfile` reuse an existing household profile of the
same name instead of creating a new id.

### 2026-12-19 later: profile numbers are now server-assigned (supersedes the name-merge above)
Owner's rule: one profile per person per household; the number is absolute and the same
on every device and every login of the household.
- Server (`/api/device/household/profiles`, `live-tv-routes.mjs`, helpers in
  `profile-identity.mjs`): new `create` action allocates `max(id, including deleted/merged)+1`
  under the household lock and returns the existing profile if the name is already live.
  Every call first consolidates duplicates (same name, case/space-insensitive): keeps the
  lowest number, folds all config rows of the others into it (`foldProfileConfigs`, newest
  wins per title/position), and leaves tombstones `{deleted:true, mergedInto:<kept>}`.
  `upsert` never revives a merged number and never adds a second live profile with an
  existing name (renaming onto an existing name is a 400). `/api/device/live-tv/config`
  get/set resolve any number to its canonical one (`resolveProfile`), read all of them
  and write to the canonical one, so older apps that still use a merged number keep working.
- App: `LiveTvControlService.createHouseholdProfile`; `profile_gate.dart` `_createProfileId`
  asks the server for the number (also for the Kids profile). An enrolled device that is
  offline cannot add a profile (error text explains). The existing pull already deletes
  tombstoned profiles locally (`deleteProfile` + `clearProfileData`) and upserts the kept one.
- Effect for the owner's household 664d46b2-...: Mykal ids 1/4/7 (if all named Mykal)
  become 1; 4 and 7 are removed from devices on next sync; their history is merged into 1.
  Local-only data on a device under a merged number that never synced is lost.
- Not covered: data keyed by profile number outside `profileState` (e.g. other server tables).
- Tests: `profile-identity.test.mjs` (pure logic). The route SQL is untested here.

### 2026-12-19 later still: profile sync investigation + Rooms log noise
- Real data (household 664d46b2-...): profile 1 = Rachel, 4 = Mykal, 7 = Avery & Harley; there was NO duplicate Mykal, so the
  profile-number consolidation did not explain the owner-vs-mykal.mills history difference. Server routes were tested end to end
  with a fake DB (`live-tv-profile-routes.test.mjs`) and work. The owner's web browser had history (Ted Lasso, Hijack, P-Valley,
  Reno 911) that never reached the server and had not pulled Mykal's server history. Cause NOT yet found; need that device's
  sync log lines (Area=sync, find "watch progress" / "config"). Do not clear that browser's site data (unsynced history).
- Device logs were flooded (21,853 errors in 7 days on one browser) by `/api/device/sound/state` timing out after ~12 s:
  the web build cuts requests at 12 s but the Rooms long poll is held ~25 s by the server. Fix: server accepts `waitMs`
  (1-25 s) in `sound-routes.mjs`; the web client asks for 8 s; `device_connection.dart` logs an expected long-poll timeout at
  debug level, not error.
- Web About page shows the pubspec version (2.1.0+50) on every deploy; a real release number needs the deploy to write a
  version file (release tooling; needs the owner's approval).

### 2026-12-19 12:30: web request timeouts + quick_actions start-up error
- Root cause of many web-only failures: `io_compat_web.dart` applies `HttpClient.connectionTimeout` to the WHOLE request, and
  `DeviceConnection._post` set it to 12 s, so any dashboard call slower than 12 s failed on web even though its own limit is
  15 s (config) or 90 s (media-library catalog). Now `connectionTimeout = kIsWeb ? requestTimeout : 12 s`.
  Other `connectionTimeout` uses in the app were not changed (billing 15 s etc.); check them if a web call times out early.
- `PlatformShortcutsService.start` returns early on web and awaits `initialize` (it threw an uncaught
  MissingPluginException `getLaunchAction` on every web start).
- Still open: the owner web browser's missing profile history (see the entry above); re-check its sync log after this ships.

### 2026-12-19 12:45: web About shows the deployed build id
- `lib/services/web_build_id*.dart` (conditional import like `web_reload`): on web reads the `main.dart.js?v=<hash>` that
  `tools/web-deploy/stamp-web-build.ps1` stamps into every deploy; About shows it as "Web build". No release tooling changed.
  A real release number (127/128 style) on web would still need the deploy to publish it (needs the owner's approval).

### 2026-12-19 13:00: Home uploads what it merged (owner browser never uploaded its own history)
- `home_app_tiles.dart` `_load` pulled the server profile and merged it locally but never pushed, and swallowed pull errors
  (`catch (_) {}`), so history that existed only in one browser (Ted Lasso, Hijack, P-Valley, Reno 911 on the owner's browser)
  never reached the server until something new was played there. Now `ProfileSync.schedulePush(profileId, delay: Duration.zero)`
  runs right after the merge and pull failures log a sync warning ("Could not download this profile from the server").
- The 12:46 PM 502s in the device log were the server restarting during `ship.cmd` (not a bug).

### 2026-12-19 13:30: ROOT CAUSE of the owner browser not syncing: profile upload over the size limit
- Device log: `/api/device/live-tv/config (set)` failed in ~350 ms ("The request could not be completed") on every upload from
  the owner's browser. Mykal's stored profile (id 4) is ~1.07 MB (music 425 KB, profileIdentity 404 KB = the profile PICTURE
  embedded in every upload, globalPlaylists 174 KB); the config route limit was 1 MB, so the upload was refused and nothing
  from that browser reached the server.
- Fix: the picture is embedded in the profile upload only if <= 64 KB (`_maxInlineSyncedAvatarBytes` in home_preferences.dart;
  larger pictures still sync through the household profile list); server `/api/device/live-tv/config` limit 1 MB -> 8 MB.
- Watch: music `playEvents` (cap 50000) and `sessionHistory` grow without bound and will make profile 4 big again. A reverse
  proxy (Nginx Proxy Manager) may also have its own 1 MB `client_max_body_size`; if uploads still fail with no HTTP status,
  set `client_max_body_size 16m;` in the proxy host's Advanced tab for tvadmin.millitop.net.

### 2026-12-19 14:15: Kids profile is now a HOUSEHOLD setting (was per-browser)
- Owner saw Avery & Harley as a Kids profile on one login and as a normal profile on another: `KidsStore` kept the Kids profile id,
  parent settings, source profile and turn in local SharedPreferences only.
- Server: new entity `live_tv_kids:household` (profile id, source profile id, config, turn, `updatedAtUtc`); `kids-state.mjs`
  (+ test) validates it, newest wins. `/api/device/household/profiles` `get` now also returns `kids`; new action `setkids`.
- App: every `KidsStore` write stamps `kids.updatedAt.v1` and uploads (`KidsSync.push`); `ProfileGate._pullHouseholdProfiles`
  calls `KidsSync.apply` (server newer -> replace local; local newer or server empty -> upload). The load-time "Kids profile
  not in local list" check no longer writes (it used to be able to erase the household's Kids profile on an unsynced device).
  A Kids profile created before this change uploads the first time that device syncs; the mykal.mills browser holds the original.
- Server now keeps a profile's saved TMDB key when an upload arrives with an empty key (an empty key used to wipe it).
- Kids POSTERS still missing: `KidsTitle.poster` = provider poster, else TMDB lookup (`kids_metadata.dart`). Title-only cards mean
  both are empty, i.e. the Kids profile has no TMDB key or lookups fail. Check `tmdbApiKey` in `live_tv_config:<kids id>:household`
  and the donor profiles. Not fixed yet.

### 2026-12-19 14:30: Kids posters on web - root cause was the web app CSP
- The web app (`/app`) is served with `webAppCsp` in `tmp_remote_dashboard/server/index.mjs`; its `connect-src` did not include
  `https://api.themoviedb.org`, so the browser blocked every TMDB lookup (`kids_metadata.dart`, `live_tv_playlist.dart`). Added that
  host. (`img-src` already allows https:, so poster images themselves were fine.)
- Data check (household 664d46b2-...): only profile 4 (Mykal) has a TMDB key on the server (32 chars); Kids profile 7 and Rachel (1)
  have none. The Kids screen borrows the key and the sources from a grown-up profile itself (`KidsLibrary.ensureSources/ensureTmdbKey`),
  so no grown-up profile has to be opened first; that borrowed key is only saved locally on the Kids profile.

### 2026-12-19 15:00: Kids own sources + parent exceptions (both stored in the household Kids setup)
- `KidsConfig` gained `ownSources` (bool) and `exceptions` (key -> title, max 300). They ride in the household Kids state
  (`live_tv_kids:household`, config part limit raised to 64 KB in `kids-state.mjs`), so they follow the profile to every device.
- Own sources: parent settings card "Movie and show sources" -> `_manageSources` in `kids_screens.dart`. First use confirms,
  empties the Kids profile's copied sources, sets `ownSources`, then opens `editProfileSources(context, profileId)` (new public
  function at the end of `live_tv_screen.dart`, same dialog as Live TV > Manage sources, saves and pushes the config).
  With `ownSources`, `KidsLibrary.ensureSources` never copies a grown-up's sources and `_loadTitles` reads only the Kids
  profile's catalog (no grown-up fallback). A borrowed TMDB key or copied sources are now pushed so they travel too.
- Parent search: Search tab > "Parents" (PIN, `_askParent`) shows every non-adult title for 5 minutes; tapping one offers
  Allow / Take off instead of playing (`_offerException`). Exceptions bypass the rating, tag and "verified" rules in
  `KidsPicker.allowed` and `_refilter`, but never adult material (`KidsPicker.excepted`). Listed and removable in parent
  settings > "Allowed exceptions". Parent settings layout now pairs any number of cards.
- Tests: `test/kids_exceptions_test.dart` (not run here, no Flutter in the sandbox).
