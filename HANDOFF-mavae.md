# Handoff: Home Hub + MILLITOP "Mavae" work

You are picking up where a previous AI coding session left off. This file tells you what the system is, how we've been working (please keep doing it this way), what is finished, and what's still open. Read it all before changing anything.

---

## 1. The two repos and how they fit together

| | Home Hub | MILLITOP TV |
|---|---|---|
| Repo | `github.com/MykMILLI/hub` | `github.com/MykMILLI/millitoptv` |
| Local clone (owner's Windows PC) | `C:\clones\homehub` | `C:\clones\MILLITOPTV` |
| Branches | Push to **both** `master` and `feature/gold-stars-preview-prototype` (they're kept identical) | Currently on `feat/mavae-drive` (it has some unfinished "mavae-drive" work from another session; see §6) |
| Stack | Flask, SQLAlchemy, SQLite, Jinja templates, vanilla JS | Flutter TV app plus a Node/Express dashboard in `tmp_remote_dashboard/server/`, plus the Python `mavae-ears/` service |
| Runs on | Host `mfin-225`, Docker container `homehub-prod`, database `/app/data/app.db`. Public URL `https://hub.millitop.net` | SSH alias `millitop-host`, container `millitop-tv-dashboard-dashboard-1` |
| Deploy | `./scripts/deploy-225.ps1` | `./tools/web-deploy/deploy-web-app.ps1` |

**Mavae** is the family's AI assistant (the Qwen model). Its parts:
- **Home Hub side** (`app/blueprints/mavae.py`, `mavae_home.py`, `mavae_conversations.py`, `app/services/mavae_actions.py`, `static/js/mavae.js`, `templates/_mavae.html`). It handles sign-in and permissions, runs actions (lists, chores, memos, gold stars, routines) and saves conversations. A `do` plan returned by the server is carried out in the browser by the "runners" in `mavae.js`, using the normal Hub endpoints.
- **MILLITOP side** (`tmp_remote_dashboard/server/hub-mavae-routes.mjs` and the `mavae-*.mjs` files). This is the brain:
  - It calls Ollama `qwen3:8b` through `MILLITOP_AI_OLLAMA_URL`. The persona lives in `mavae-persona.mjs`.
  - Web search goes through SearXNG (`mavae-search.mjs`, container `mavae-search`, at `http://mavae-search:8080`).
  - She learns lessons and shortcuts in `mavae-lessons.mjs`.
  - Her voice is Kokoro TTS (container `mavae-voice`), handled by `mavae-voice.mjs`.
  - The journal is in `mavae-journal.mjs`, stored in the Postgres table `millitop_tv.mavae_journal`.
- **The bridge between them:**
  - The Hub calls MILLITOP's `/api/hub/...` endpoints with the `x-hub-key` header. `_bridge()` in `mavae.py` returns the MILLITOP address and that key.
  - `_who(member)` sends the person along, plus every household email (admins first) in `admin_emails`. MILLITOP uses those emails to work out which household the Hub belongs to.
- **Ears** (`mavae-ears/`): faster-whisper speech-to-text, SpeechBrain ECAPA voiceprints and WebRTC VAD. It runs on `ai-server` (192.168.1.83).
  - A browser gets a one-time ticket from `/api/mavae/ears/ticket`, opens a WebSocket and streams 16 kHz PCM audio (`static/js/mavae_mic.js`).
  - Ears sends back events: `wake`, `listening`, `heard`, `timeout`.
  - The browser can send `{type:'ptt'}` (push-to-talk) or `{type:'ping'}`.
- **Mavae Home devices:** Surface Pros running the `/mavae` page as an always-on family screen. Records: `MavaeDevice` and `MavaeMessage`. Devices get Web Push even when the screen is closed.
- **Other services:** Moodist sleep sounds at `https://sleep.millitop.net`. Home Assistant is reached through MILLITOP's `/api/hub/home/*`.

**Permissions:**
- Family roles rank child 0, extended 1, grown-up 2, admin 3 (`_rank`).
- When Mavae recognises a voice, `_speaking(member, speaker)` can only **narrow** what that person may do, never widen it.
- Every new Hub route needs an entry in the module-permission maps in `app/__init__.py`: `exact_route_map`, or the prefix map. Mavae routes use the `home_screen` module.
- The built-in **Administrator** account is the shared home-device sign-in. It is hidden from the app (`is_system_account`) and works like a kiosk for gold stars.

---

## 2. How we worked (please keep this workflow)

This workflow is what made it possible to build a lot quickly without breaking the live house.

1. **The owner describes what they want in plain language**, often several features in one message. Restate them as a short task list, then build. Only ask questions when a wrong guess would be expensive or can't be undone.
2. **Every change comes with tests.**
   - Hub: pytest files in `tests/`, especially `test_mavae*.py`, `test_millitop_bridge.py` and `test_gold_stars_v1.py`.
   - MILLITOP: `node --test` files next to each `.mjs`.
   - Tests fake outside services by monkeypatching `requests.post` and `_bridge`, never by calling the real ones.
3. **Deploys go through PowerShell one-liners that test first and stop on failure.** The owner copies one command; it pulls, runs the tests, and deploys only if everything passes. If anything fails it prints "paste this to Claude/the agent". The owner pastes the output back, and you fix the problem. The Hub one is:
   ```powershell
   cd C:\clones\homehub; git pull --ff-only origin master; if ($LASTEXITCODE -ne 0) { Write-Host "STOP: git pull failed - paste this to the agent" } else { python -m pytest tests/test_mavae.py tests/test_mavae_conversations.py tests/test_mavae_home_actions.py tests/test_mavae_journal.py tests/test_millitop_bridge.py tests/test_gold_stars_v1.py tests/test_rewards_api.py tests/test_app_modules_api.py tests/test_home_surface_regressions.py -q; if ($LASTEXITCODE -ne 0) { Write-Host "Tests failed - paste the output to the agent" } else { ./scripts/deploy-225.ps1 } }
   ```
   When you add a new test file, add it to this list and tell the owner.
4. **Diagnose with read-only scripts before guessing.** When something fails in production, write a small script that only reads (for example `scripts/mavae/diagnose-emails.sh` or `tools/diagnose-homehub-household.sh`). The owner runs it and pastes the output. That's how we found that MILLITOP's database is missing the `household_features` table.
5. **Reply to the owner in plain language.** Say what changed, what to run and what to try afterwards. Don't recap every step. Write code comments and docstrings in plain English too; the existing files show the style.
6. **Small, focused commits** with clear messages. Push the Hub to both branches. MILLITOP changes are usually left for the owner to commit; give them the exact `git add …` list.
7. **Windows line endings:** files in `C:\clones\MILLITOPTV` that use CRLF must stay CRLF. An earlier edit accidentally converted `live_tv_screen.dart` to LF; don't let that happen again.
8. **Jinja gotcha:** `${{` in a template's JavaScript is read as a Jinja tag. Put the text in a JS constant instead. In `<style>` blocks, always keep a space after `{` because `{#` starts a Jinja comment.
9. **CSS gotcha:** the global `[hidden]{display:none!important}` is needed because `.panel.plain` overrode the `hidden` attribute.

### Security rules (must keep)
- Never put passwords, API keys or the bridge key in code, commits or chat. The owner sets secrets themselves, either in the Hub's Settings or as environment variables on the server.
- Don't create accounts or set passwords for the owner. Point them to the right screen instead. For example, they link the home-device email and set its password under **Settings → Home device sign-in**.
- When the owner pastes a secret into chat, suggest they change it.
- Child safety: the kids use this. Mavae's search has safe search on (`safesearch=1`). Kids can't change house devices or undo locks.

---

## 3. What was just finished (Dec 1, 2026)

**Home Hub, already pushed** (`f8ca128` and `5f22820`):
- **Saved conversations:**
  - Models `MavaeConversation` and `MavaeTurn`. `/api/mavae/chat` saves every exchange for the person speaking, or the signed-in person.
  - API: `GET /api/mavae/conversations?q=`, `GET /api/mavae/conversations/<id>`, `POST /api/mavae/conversations/<id>/delete`.
  - "Pick up where we left off" or "where were we?" reopens the last conversation without calling the model.
- **The Mavae app** at `/mavae/app` (`templates/mavae_app.html`):
  - An installable, Perplexity-style page that works on phones and tablets, with its own manifest at `/mavae/app/manifest.webmanifest`.
  - Features: conversation drawer, push-to-talk (ears first, the browser's own speech recognition as a fallback), spoken replies paced by her mood, source cards, "Send to a Mavae device", and Undo for actions.
- **Hub panel changes:** 🕘 past conversations, ＋ new chat, source links, mood sent along with speech requests, and `window.Mavae.run(plan, as)` / `window.Mavae.undo` for the app to use.
- **Install fix:** browsers fetch the manifest **without cookies**. With Supabase sign-in on, `/manifest.webmanifest` and `/sw.js` were redirecting to the login page, so "Install app" disappeared in Chrome, Edge and Comet. Those endpoints are now public in `public_endpoints` (`app/blueprints/auth.py`). A "Mavae App" link was added to the sidebar.

**MILLITOP, edited on the owner's PC and NOT yet committed** (21 of 21 node tests pass):
- `mavae-search.mjs` and its test (new): SearXNG client. `wantsSearch()` decides when to search before asking the model; there is also an Ollama `web_search` tool (at most 2 calls) and source handling.
- `hub-mavae-routes.mjs` and its test:
  - `systemPrompt(..., {surface, canSearch})`. Each reply ends with `MOOD: <warm|excited|playful|calm|gentle|sympathetic|serious>`.
  - `askModel` does the search and tool calling. Temperature is 0.75; `num_predict` is 600 for the app and 320 for voice.
  - Replies return `mood` and `sources`; history is capped at 12 messages.
- `mavae-persona.mjs`: a warmer, more conversational persona.
- `mavae-voice.mjs` and its test:
  - `MOOD_PACE` sets speaking speed per mood. `MAVAE_TTS_VOICE_<MOOD>` env vars can override the voice per mood.
  - The mood is included in the audio cache key.
- `tools/setup-mavae-search.ps1` (new): installs the `mavae-search` SearXNG container on the dashboard's network.
- `tools/web-deploy/deploy-web-app.ps1` and `install-web-app.sh` now include the search files.

---

## 4. Outstanding tasks (do these in order)

### A. Get the finished work live (owner runs these; you guide)
1. **Commit and deploy MILLITOP.** Don't include `mavae-drive-schema.sql` or `verify-mavae-drive-schema.mjs`; they belong to other work (see §6).
   ```powershell
   cd C:\clones\MILLITOPTV; git add tmp_remote_dashboard/server/hub-mavae-routes.mjs tmp_remote_dashboard/server/hub-mavae-routes.test.mjs tmp_remote_dashboard/server/mavae-persona.mjs tmp_remote_dashboard/server/mavae-voice.mjs tmp_remote_dashboard/server/mavae-voice.test.mjs tmp_remote_dashboard/server/mavae-search.mjs tmp_remote_dashboard/server/mavae-search.test.mjs tools/setup-mavae-search.ps1 tools/web-deploy/deploy-web-app.ps1 tools/web-deploy/install-web-app.sh; git commit -m "Mavae: web search, moods, warmer persona, app surface"; ./tools/web-deploy/deploy-web-app.ps1
   ```
2. **Install search** (only needed once): `powershell -ExecutionPolicy Bypass -File tools\setup-mavae-search.ps1`
3. **Deploy the Hub** with the one-liner in §2.3.
   - ⚠️ The new Hub tests (`tests/test_mavae_conversations.py`) were **never run**: the previous session's sandbox had no Python packages. If they fail, fix the code or the test. Likely trouble spots:
     - The fake `requests.post` URL matching `/api/hub/mavae`.
     - `mavae_actions.handle` grabbing a test message before it reaches the model.
     - The Supabase install test that changes `HOMEHUB_CONFIG`.
4. **Check by hand after deploying:**
   - Open `https://hub.millitop.net` signed out and confirm Chrome/Edge offers "Install". In Edge it's under ⋯ → Apps → Install; in Chrome, ⋮ → Cast, save and share → Install page as app.
   - Open `/mavae/app` on a phone and install it.
   - Ask "what's the weather this weekend?": the answer should have source cards.
   - Then say "pick up where we left off" on a Mavae Home screen.
   - Check that replies sound mood-paced and that the conversation list matches across devices.
   - Note: the Hub manifest and the Mavae app manifest share scope `/` but have different ids, so they install as two separate apps. If Chrome mixes them up, give the Hub manifest its own `"id": "/"`.

### B. Loose ends from earlier this session
5. **Home-device account:** no `Administrator` row is linked to an email yet. The owner links it and sets the password under **Settings → Home device sign-in** (use "Forgot password" if Supabase admin isn't set up). Don't set the password yourself.
6. **Voice training "couldn't tell which household":** fixed in MILLITOP `c53466a` (`householdFor` now handles the missing `household_features` table, error `42P01`). Confirm it's deployed and that recording voice samples works. If it still fails, run `tools/diagnose-homehub-household.sh` and read the output. The Hub's household emails at the time were Mykal (admin), Rachel (admin), Melody and Avery; Harley has none.

### C. Next phases (planned with the owner, not started)
7. **More human voice.**
   - Kokoro can't really do emotion; only speed and choice of voice change with mood.
   - Look into a self-hosted expressive TTS engine that runs on `ai-server`'s GPU and can take emotion or style cues. Check what's current and its licence before picking one.
   - Keep the `/api/mavae/speech` contract (`{text, mood}` → audio) so nothing else has to change, and keep Kokoro as the fallback.
8. **Learning routines (the "Jarvis level" goal).**
   - Once a few weeks of `mavae_journal` and `MavaeTurn` history exist, find each person's patterns: what they ask at what time and day, usual channels, chores, bedtime.
   - Save them as per-person "habits" with a confidence score.
   - Let Mavae offer them ("It's 7:30, want the morning briefing?") instead of acting on her own. Respect child and grown-up limits.
   - Let people see and delete what she has learned.
9. **Mavae app polish:**
   - Push notifications to the app. Reuse `WebPushSubscription` with a "person" target rather than a device key.
   - Simple offline handling.
   - Rename and pin conversations.
   - Optionally summarise long conversations into the history sent to the model instead of just the last 12 messages.
10. **Search quality:** if SearXNG results look thin, tune the engines in `~/mavae-search/settings.yml` on the server. `MAVAE_SEARCH=off` turns search off.

---

## 5. Key files cheat sheet

**Home Hub**
- `app/blueprints/mavae.py`: chat (`api_mavae_chat` saves the conversation, then calls `_mavae_chat_core`, which goes to MILLITOP), speech, ears ticket, `_bridge`, `_who`, `_speaking`, `_rank`, `_MOODS`, `_clean_sources`.
- `app/blueprints/mavae_conversations.py`: conversation memory, the app page and its manifest.
- `app/blueprints/mavae_home.py`: Mavae Home devices, messages, routines, locks, the House tab, weather and news.
- `app/blueprints/auth.py`: the sign-in guard (`public_endpoints`).
- `app/__init__.py`: `ensure_column` migrations and the module-permission maps. `db.create_all()` creates new tables at startup.
- `static/js/mavae.js`, `mavae_mic.js`, `mavae_voice.js`, `mavae_device_inbox.js`, `family_album_player.js`.
- `templates/_mavae.html` (panel on every page), `mavae.html` (the device screen), `mavae_app.html` (the app).

**MILLITOP**
- `tmp_remote_dashboard/server/hub-mavae-routes.mjs`, `mavae-search.mjs`, `mavae-persona.mjs`, `mavae-voice.mjs`, `mavae-lessons.mjs`, `mavae-journal.mjs`.
- `mavae-ears/app.py` and `ears_core.py`.
- `tools/web-deploy/*`, `tools/setup-mavae-search.ps1`.

## 6. Watch out for
- **Mavae in Drive is merged** (Dec 1, 2026): `feat/mavae-drive` and local `master` now carry it, together with the web-search work and `origin/master`'s Home Screen button commits. See §7. `mavae-drive-schema.sql` and `verify-mavae-drive-schema.mjs` are part of it now; they still have to be applied on the server.
- **Two sessions once worked on the Hub at the same time** and the histories split. If `git pull --ff-only` fails, don't force-push; merge carefully and keep both sets of work.
- **Settings changes need a commit:** `gs.set_setting` only stages a change, so call `db.session.commit()` after it.
- **Config values can be blank:** the weather latitude and longitude in config may be `''`, so parse them with `_num()`.
- **`admin_name` in config can be a real person:** the home-device account must always be the built-in Administrator.

---

## 7. Mavae in Drive (added Dec 1, 2026)

Mavae can find, read, play and save things in each person's own Drive (`github.com/MykMILLI/drive`, `docs/mavae.md` there). She can't delete or replace anything.

- **Drive side** (merged to its `master`): `/api/mavae/*` routes. Each person links once with Drive's pairing flow; the credential starts with `mv1.`.
- **MILLITOP brain** (`tmp_remote_dashboard/server/`): `mavae-drive.mjs` holds the links (sealed in `millitop_tv.mavae_drive_links`) and runs the tools as the asking person. `hub-mavae-routes.mjs` runs them for Home Hub; `POST /api/device/mavae/drive` (in `ai-routes.mjs`) runs them for the TV, one person per TV profile.
- **Home Hub:** no code changes. It already sends the member's email. Home Hub says "play it on the TV" rather than playing.
- **TV app:** `lib/features/millitop_ai/mavae_drive.dart`, with small hooks in `mavae_agent_service.dart`, `device_connection.dart` and `DriveStreamPlayerScreen` in `live_tv_media_screen.dart`. **Not compiled or run yet**: run `flutter analyze` and `flutter test test/features/millitop_ai/mavae_drive_test.dart`.
- **To switch it on:** `psql -v ON_ERROR_STOP=1 -f server/mavae-drive-schema.sql`, then `node server/verify-mavae-drive-schema.mjs`. Set `MAVAE_DRIVE_URL` (default `https://files.millitop.net`).
- **Still open:** one link per TV profile and per Home Hub member (no auto-matching, so a renamed profile can't reach someone else's Drive); the Drive Go build, `go vet` and frontend checks haven't been run against the real repo.


---

## 8. Mavae the teacher and storyteller (started Dec 4, 2026; IN PROGRESS)

> **Next agent: start here.** The owner asked for this on Dec 4, 2026. Work through the
> phases in order and tick the checklist at the bottom of this section as each item lands
> (commit after each item, so nothing is lost if credits run out). Keep the §2 workflow:
> tests with every change, CRLF files stay CRLF, plain-language replies to the owner.

### 8.0 What was already shipped before this (Dec 3, 2026)
Paired release **2.1.0+79** (Windows + Android, registered paused, Quick downloads verified),
commit `9ea095c` on `feat/mavae-drive`: watch parties live (routes were never registered),
player controls auto-hide, fullscreen fix, PiP expands to the same player, password-manager
autofill on every login, sleep timer fixed, Sleep Sounds through one SoLoud mixer with
seamless FLAC loops, Jellyfin-style Movies & Series pages, Jellyfin subtitle files in the
picker, Mavae in the players/Live TV/Music (button or F2), and **Mavae the music curator**
(`lib/services/mavae_music_curator.dart`, "Curated by Mavae" playlists from each person's
Navidrome history). Release process: `.\ship.cmd` (see `tools/README-release.md`).

### 8.1 What the owner asked for (Dec 4)
1. Movies & Series detail page: move the **"Play from"** chips (same title from other
   sources) to the top, directly under the Play button.
2. **Mavae's chat box is too small**: the owner ran out of characters trying to give her
   context. Make the input big (multi-line, grows) and raise every length cap end to end.
3. New ability: **professional storyteller and teacher with 30+ years of experience.**
   - Specialties: children's books, children's learning, self-help; 30+ years teaching
     pre-K through Master's courses.
   - Teacher: plan syllabuses and classes, write quizzes and tests, tutor, ingest an
     **EPUB or PDF** and build a whole class around it, then teach it with curated lessons,
     Q&A sessions, progress tracking and report cards. Gauge how well the student is
     grasping each lesson and adjust (re-teach, slow down, or move ahead).
   - Assignments: students submit work to her; she grades it and returns it with feedback.
   - Storyteller: read books to kids (from ingested/uploaded EPUB/PDF), or tell an original
     in-depth story from a prompt or topic, **a few minutes up to about an hour**, with the
     ability to stop for questions and continue from the same place. She remembers her
     stories and can replay or re-read them. Different (updated) voices for different
     characters. She knows the common stories; niche ones can be given to her to read.
4. **Study section in the Drive app**, like a college course site (Springboard-style):
   courses, syllabus, lesson plans, books for the class, assignments with submissions and
   graded returns, progress and report cards per student.
5. **Home Hub**: children's books, stories and learning exercises reachable from the Hub,
   and a **"Read a story"** button next to Bedtime; she also reads stories on request.

### 8.2 Design decisions (keep these unless the owner says otherwise)
- **One brain, three front ends.** All teaching/story logic lives in the MILLITOP dashboard
  server (`tmp_remote_dashboard/server/`), next to her other skills, using the same Ollama
  model (`qwen3:8b` via `MILLITOP_AI_OLLAMA_URL`). Home Hub, the TV app and Drive only call it.
- **Postgres is the source of truth** for structured study data (courses, enrolments,
  lessons, quizzes, attempts, submissions, grades, mastery, report cards, stories and
  reading positions). Schema file: `server/mavae-study-schema.sql` (additive, `IF NOT
  EXISTS`, RLS on like the other millitop_tv tables), applied by `install-web-app.sh`.
  Rows are keyed by household + **person email** (the Hub already sends member emails;
  TV profiles map to a person the same way Mavae-in-Drive does).
- **Drive stores the files.** Uploaded books and readable copies of syllabuses, lesson
  plans, graded work and report cards are written to the person's Drive under
  `/Study/<Course>/...` through the existing Mavae-in-Drive link (`mavae-drive.mjs`,
  credential `mv1.`). If the person hasn't linked Drive, Study still works (data in
  Postgres); files are added once they link.
- **Book ingest without new native deps:** EPUB = zip of XHTML, read with Node's `zlib`
  (`inflateRawSync`) and a tiny zip directory reader, tags stripped, split by spine order
  into chapters. PDF = `pdfjs-dist` (pure JS, legacy build; add to `package.json`, the
  Docker build runs `npm ci`). Cap uploads (e.g. 40 MB) and extracted text (e.g. 2 M chars);
  scanned/image-only PDFs are reported as "no text found" (OCR is out of scope for now).
- **Long output is generated in pieces.** The 8B model can't write an hour-long story or a
  full course in one call. Course = outline call (JSON: units -> lessons -> objectives),
  then one call per lesson on demand. Story = a short "story bible" call (characters with
  voices, setting, beat outline sized to the requested length; ~150 spoken words/minute,
  so 60 min ≈ 9,000 words ≈ 15 parts of ~600 words), then one call per part, each given
  the bible + a running summary so it stays consistent. Every part is saved, so replay
  needs no model and "continue" resumes at the saved part/paragraph.
- **JSON from the model is always validated** (same pattern as `ai-planner.mjs`); invalid
  output is retried once, then a plain-language error.
- **Adaptive teaching:** each lesson has objectives; quiz/answer results update a per-
  objective mastery score (0-1, exponential moving average). Below 0.6 -> re-teach with a
  different explanation and easier questions; above 0.85 -> move on / stretch questions.
  Report cards summarise mastery, completed work, grades and teacher comments.
- **Grading:** rubric-based (from the assignment), returns score, per-criterion notes and
  overall feedback; the student sees it as "returned" and can review/resubmit if allowed.
- **Voices:** Kokoro (container `mavae-voice`). `mavae-voice.mjs` gains an explicit
  `voice` option (validated against `/v1/audio/voices`). Story parts are written with
  speaker tags (`[NARRATOR]`, `[Character Name]`); each character gets a distinct Kokoro
  voice from a pool (narrator `af_heart`; others e.g. `am_michael`, `bf_emma`, `bm_george`,
  `af_bella`, `am_adam`, `bf_isabella`, `af_sky`), chosen once per story and saved, so a
  replay sounds the same. Clips are spoken in order by the player.
- **Copyright:** she tells public-domain classics (Grimm, Andersen, Aesop, Peter Rabbit,
  Alice, etc.) and original stories freely. Copyrighted books are read **only from files
  the family uploads** (personal use); she does not recite copyrighted books from memory,
  she offers to read it if they upload it, or to tell a story "in the spirit of" it.
- **Child safety:** kids' stories and lessons stay age-appropriate (persona rules + the
  existing child limits); a child can't change grades or delete courses; grown-ups/admins
  manage courses and see every student's progress (Hub roles from §1 `_rank`).

### 8.3 Pieces to build (file map)
**MILLITOP dashboard (`tmp_remote_dashboard/`)**
- `server/mavae-study-schema.sql` + `server/verify-mavae-study-schema.mjs` (tables:
  `study_courses`, `study_enrolments`, `study_materials`, `study_lessons`,
  `study_quizzes`, `study_attempts`, `study_assignments`, `study_submissions`,
  `study_mastery`, `study_report_cards`, `mavae_stories`, `mavae_story_parts`,
  `mavae_reading_positions`).
- `server/mavae-books.mjs` (+ test): EPUB/PDF to chapters; chunking helpers.
- `server/mavae-teacher.mjs` (+ test): teacher persona block, course outline, lesson,
  quiz/test, tutoring reply, answer checking, assignment grading, mastery update,
  report card. Pure functions taking an injected `ask(model prompt)` so tests fake it.
- `server/mavae-stories.mjs` (+ test): story bible, parts, voice cast, speaker-tag parsing
  into `[{speaker, voice, text}]`, read-a-book segmentation, positions, library.
- `server/mavae-study-routes.mjs` (+ test): HTTP API for the three front ends:
  device credential (`/api/device/mavae/study/*`), Hub bridge with `x-hub-key` + member
  (`/api/hub/mavae/study/*`), Drive (`/api/drive/mavae/study/*`, authenticated with the
  person's `mv1.` link), and uploads (`multipart` is not available in Express 5 by default:
  accept the file as raw body `application/octet-stream` with `?name=`, size-limited).
- `server/mavae-voice.mjs`: optional `voice` per request; `voices()` list.
- `server/mavae-persona.mjs`: add the teacher/storyteller paragraph (like the curator one).
- `server/hub-mavae-routes.mjs`: route story/teaching intents to the new module; raise caps.
- Wire in `server/index.mjs`, `Dockerfile` (node --check + tests),
  `tools/web-deploy/deploy-web-app.ps1` `$added`, `install-web-app.sh` (schema apply +
  rollback list). **New files only reach production if listed in `$added`.**

**Home Hub (`C:\clones\homehub`)**
- Bigger chat: `templates/_mavae.html` input -> auto-growing `<textarea>` (Enter sends,
  Shift+Enter new line), `maxlength` 12000, an expand button for a tall/wide panel;
  `templates/mavae_app.html` same; `app/blueprints/mavae.py` caps 800 -> 12000 (message)
  and 800 -> 4000 (history items).
- `app/blueprints/mavae_study.py`: Hub routes proxying to MILLITOP's hub study API
  (register in `app/__init__.py` permission maps, `home_screen` module).
- `templates/mavae_stories.html` (Kids' corner: story library, "tell me a story", read a
  book, learning exercises) and a story player JS (`static/js/mavae_story_player.js`:
  text + per-character audio queue, Pause / Ask a question / Continue).
- "📖 Read a story" button beside Bedtime: `templates/index.html` bedtime card and the
  bedtime scene in `templates/mavae.html`.
- `static/js/mavae.js`: story/lesson replies open the player; attach EPUB/PDF in chat.
- Tests: `tests/test_mavae_study.py` (add to the deploy one-liner in §2.3).

**Drive (`C:\clones\drive`, Go + Vue frontend)**
- `http/study.go`: `/api/study/*` proxies to MILLITOP `/api/drive/mavae/study/*` as the
  signed-in user (reuse the Mavae link from `http/mavae.go`).
- Frontend: a **Study** section in the sidebar -> course list, course page (Syllabus,
  Lessons, Books, Assignments with Submit, Grades, Report card), and a roster view for
  grown-ups. Files shown are the ones in `/Study/`.

**TV app (`lib/`)**
- Bigger chat box: `mavae_host.dart` input (maxLength 4000 -> 12000, more lines);
  `ai-routes.mjs validateMessages` caps 4000/12000 -> 12000/40000.
- Story and lesson intents in `mavae_agent_service.dart` call the device study API; a
  `MavaeStoryPlayerScreen` (text + voices, pause/ask/continue).

### 8.4 Checklist (tick as you go; newest status at the bottom)
- [x] P0a Movies & Series: "Play from" chips under the Play button (TV app)
- [x] P0b Bigger chat + raised caps: Hub panel, Mavae app, `mavae.py`, `hub-mavae-routes.mjs`, TV app, `ai-routes.mjs`
- [x] P1a `mavae-study-schema.sql` + verify script + deploy wiring
- [x] P1b `mavae-books.mjs` (EPUB + PDF ingest) + tests
- [x] P1c `mavae-stories.mjs` (bible, parts, voices, replay, read-a-book) + tests
- [x] P1d `mavae-teacher.mjs` (course, lessons, quizzes, tutoring, grading, mastery, report cards) + tests
- [x] P1e `mavae-study-routes.mjs` (device, hub, drive, uploads) + tests; voice per character in `mavae-voice.mjs`; persona paragraph
- [x] P1f Deploy dashboard (web deploy) and apply schema
- [x] P2a Home Hub study proxy routes + tests
- [x] P2b Kids' corner page + story player + "Read a story" beside Bedtime
- [x] P2c Hub deploy (one-liner §2.3, with the new test file)
- [ ] P3a Drive `http/study.go` proxy
- [ ] P3b Drive Study section UI (courses, syllabus, lessons, books, assignments/submit, grades, report cards)
- [ ] P3c Drive build/test/deploy
- [ ] P4a TV app story/lesson intents + story player
- [x] P4b Paired release (`.\ship.cmd`) when TV app changes are done

Status log:
- Dec 4: plan written (this section). Starting P0a.
- Dec 4: P0a+P0b done. MILLITOP `594c1b6` (TV app + dashboard: 12,000 chars/message, 40,000/conversation, 256 KB body limit on `/api/hub/mavae` and `/api/device/ai`, `contextWindow()` in `ai-provider.mjs` picks 16k context for long chats). Home Hub `21ec9ff` pushed to both branches (textarea, Bigger chat button, caps 12,000/4,000, `tests/test_mavae_long_messages.py`).
  - **Hub NOT deployed yet:** `deploy-225.ps1` ships the working tree, and the Hub clone has someone else's uncommitted work (login lands on `/mavae`, house-bridge errors, mavae_app changes). 3 tests in `tests/test_mavae_home_actions.py` already fail with that work (agenda/meeting to-dos), not caused by this task. Ask the owner whether that work is ready before deploying the Hub.
  - MILLITOP dashboard part goes live with the next web deploy (P1f). TV app part ships with the next paired release (P4b).
  - Gotcha: piping non-ASCII text from PowerShell into `python -` turns it into '?'. Use the edit tool or a script file for anything with ·, …, emoji.
- Dec 4: P1a schema written (`mavae-study-schema.sql` + verify script; not applied yet, goes with P1f). P1b `mavae-books.mjs` (pdfjs-dist 6.5.438 added to package.json; the host keeps its own package.json, so install-web-app.sh must `npm install` it like the watch-party installer did nodemailer). P1c `mavae-stories.mjs`, P1d `mavae-teacher.mjs`, shared `mavae-study-model.mjs` (Ollama JSON with schema check + retry; `scriptedModel` for tests). All unit-tested. Next: P1e service + routes.
- Dec 4: P1e done (`de62228`). `mavae-study.mjs` = `StudyService.run(who, action, args)` + `PgStudyStore` (+ `MemoryStudyStore` for tests); verified against PGlite (real Postgres in WASM, scratch folder `%TEMP%\pgcheck`, not in repo). Actions: `library`, `book.add_text`, `course.create/get/enrol`, `lesson.start/ask/check`, `quiz.create/get/submit`, `assignment.create/submit`, `grades`, `report.card`, `story.start/next/ask/get/list`, `book.read`; uploads via `addBook`. Routes in `mavae-study-routes.mjs` (see its header). Speech takes `voice`. Drive routes need a new secret `drive_bridge_key` (or env `DRIVE_BRIDGE_KEY`) on the dashboard and the same key in Drive; until then they answer 503.
- Plan change: the **Drive server writes the readable copies** into each person's `/Study/<Course>/` itself when it proxies (it owns the files); MILLITOP does not write to Drive for Study.
- Dec 4: P1f done. Dashboard deployed (study routes live: hub 401 without key, drive 503 until `drive_bridge_key` exists, device 401). **The database is not on the dashboard host**: it is `supabase-db` on `lifeops-supabase-161` (192.168.1.161), tables owned by `postgres`. install-web-app.sh can't reach it, so schemas are applied by hand: `scp` the .sql there, then `docker exec -i supabase-db psql -q -U postgres -d postgres -v ON_ERROR_STOP=1 < file.sql`; check with `docker exec -w /app millitop-tv-dashboard-dashboard-1 node server/verify-mavae-study-schema.mjs` on `millitop-host` (prints MAVAE_STUDY_SCHEMA_RUNTIME_READY). Study schema applied this way. Tip: PowerShell mangles quotes in ssh args, so write a small .sh, scp it, run it. The dashboard container is read-only; run ad-hoc node with `docker exec -i -w /app <c> node --input-type=module - < script.mjs`.
- Live check (real Ollama + Kokoro): a 2-minute kids' story was planned+written in ~42 s with a 4-voice cast; speech with a character voice returned mp3. Fix from it: the model put `*actions*` inside character lines; `parseSegments` now narrates them (`Finn snorts loudly.`). That fix is committed but **not deployed yet** (goes out with the next web deploy). Test story was deleted from the DB.
- Dec 4: P2a+P2b done in Home Hub (`41d7a5d`, `119ac30`, `eb2bc61`): `app/blueprints/mavae_study.py` (`/api/mavae/study` action allow-list + long timeouts, `/api/mavae/study/upload`, `/api/mavae/study/speech` with Kokoro `voice`, page `/mavae/stories` and `/mavae/stories/<story|books|learn>`), `templates/mavae_stories.html`, `static/js/mavae_story_player.js`, `tests/test_mavae_study.py` (7 pass). Kids without an email get `hub-<id>-<name>@homehub.invalid` as their study identity; grown-ups/shared screen pick the listener (kids only). 'Read a story' added to index.html routines card, mavae.html mode bar and Bedtime scene (mavae.html staged by hunk; it also holds someone else's uncommitted work). Checked in a browser against canned replies: story play/auto-next part/ask/continue, lesson start/check. Dashboard `d1815ff`: `studyIntent()` in hub-mavae-routes.mjs opens the Kids' corner for 'tell me a story'/'teach me…' (Hub chat links must be plain paths, no query). Not deployed yet (dashboard redeploy needed for this + the stories fix).
- Dec 4: **Owner blocked the Hub deploy until Mavae's story voice is fixed** ("monotone robotic man... doesn't sound like Mavae"). Cause: the local preview couldn't reach her voice, so the player fell back to the browser's built-in voice (Windows 'David'). That fallback is removed from `mavae_story_player.js` (never any voice but hers/characters'; retries once then pauses). Real Kokoro samples were put on the owner's Desktop (`Mavae story voice samples`). Owner chose: **add an expressive voice engine on ai-server's GPU** (RTX A2000 12 GB, Windows host `ai-server` 192.168.1.83, Docker; `mavae-ears` already runs there), **cloned from her current voice (Kokoro `af_heart`)** so she still sounds like Mavae, with real emotion. Owner note: *"Make sure her emotion, tone, cadence, and speed is humanized and believable."* Stories first; **send new samples for approval before anything ships**.
  - Plan V1 pick engine (emotion control + zero-shot cloning + fits 12 GB beside Ollama), V2 run it on ai-server (Docker, GPU), reference clip = clean af_heart narration, V3 `mavae-voice.mjs`: optional expressive backend (env `MAVAE_EXPRESSIVE_TTS_URL`) used when a request carries a mood/style (stories), Kokoro stays the fallback (never the browser), V4 stories: writer tags each line with an emotion, parseSegments keeps it, speech gets it; V5 samples to owner -> approval -> deploy dashboard + Hub (Hub deploy method still to be chosen with the owner: targeted vs whole working tree).
  - V1 done: **Chatterbox** original English model (MIT; archived Aug 2026, pinned commit `ab55923`) — emotion via `exaggeration`, pacing via `cfg_weight`; Turbo selectable with `MAVAE_VOICE_MODEL=turbo` if speed is needed.
  - V2: `mavae-voice-expressive/` (`app.py` FastAPI, `voice_core.py` moods->delivery + phrase/pause splitting, tests). **Native install on ai-server `G:\mavae-voice`** (Docker's disk is on C: with ~4.6 GB free — do not use Docker there): own Python 3.11, venv, `HF_HOME`/TEMP on G:, scheduled task 'Mavae expressive voice' (SYSTEM, at startup), port 8795, log `G:\mavae-voice\data\voice.log`, key `G:\mavae-voice\data\secrets\voice_key`. Installer: `tools\setup-mavae-expressive-voice.ps1` (also writes dashboard secrets `mavae_expressive_voice_url`/`_key`). Then `tools\make-mavae-reference-voices.ps1` clones af_heart + all VOICE_POOLS voices from Kokoro clips.
  - V3+V4 done in code (`ee51765`, Hub `6b1c94a`): dashboard `MavaeVoice` uses the expressive voice when `style: 'story'` (Hub study speech sends it + line mood), falls back to Kokoro; stories tag `[Name|mood]` (`LINE_MOODS`), books get moods from said-verbs/punctuation (`spokenMood`). **Not deployed yet.**
  - V5 next: once installed + voices cloned, make samples (same 5 lines as the Kokoro ones) to the owner's Desktop for approval; tune `MOODS` in voice_core.py if needed; then deploy dashboard (web deploy) and Hub (ask method).
  - Dec 4 (later): installed and running. Measured on the A2000: the emotional (standard) model is ~0.6x real time (too slow for live stories); **Turbo is ~1.8x real time but has no emotion knob**. So the service is now hybrid: an **emotion bank** (`<home>\voices\<voice>.<feeling>.wav`, feelings warm/gentle/excited/playful/sad/suspense from `FAMILY_SCRIPTS`) recorded once per voice by the emotional model (`POST /v1/emotions/build`), and Turbo speaks live imitating the bank clip for the line's mood (`family_for(mood)`). Live: ~10 s of speech in ~9 s incl. pauses. All 23 base voices cloned; bank built for af_heart/am_puck/af_bella, rest building. Kokoro reference WAVs are streamed with a placeholder length; `voice_core.clean_wav` fixes that.
  - Samples on the owner's Desktop `Mavae story voice samples`: A = current Kokoro, B = emotional model (slow), C = live voice. **Waiting for owner approval (V5)** before deploying dashboard + Hub.
  - **Owner chose B (emotional standard model)** for stories: "this is good hopefully it doesnt take up to 15 mins". Service default is now `standard` (installer `-Model`/`-Steps`; turbo/emotion bank code kept as an option). Finished lines are cached on G: (`data\cache`), queued via `/v1/audio/prepare`; dashboard `StudyService` writes parts ahead (`partsAhead`) and queues them (`prepareAhead`); `story.audio` / `audio.ready` tell the Hub player when it can play through; the player shows "about N minutes" (Hub `34e375a`). Dashboard deployed (`9f28008` + web deploy guard fix `58b8e0b`, which also has the asterisk fix and rate 0.55 — **58b8e0b not deployed yet**).
  - Measured (A2000): B alone 0.83x real time (10 steps) / 0.92x (5 steps); two lines at once = no gain (Python-bound); bf16/fp16 slower. While Ollama writes the next parts at the same time: ~0.55x. Real 10-minute story: written in 44 s, ready to play through at 7.4 min; afterwards every line is instant from disk.
  - Open question to owner: accept wait times / add 'prepare for bedtime' / try a Linux (WSL on G:) build with compiled GPU kernels for 2-3x (unverified) / 5 steps. Then Hub deploy method (targeted vs whole working tree).
- Dec 4 (evening): owner picked 'Get it ready for bedtime' + **targeted Hub deploy**. Dashboard `8884f3b`: `story.start {later:true}` writes and voices the whole story; `story.list {voice:true}` gives readiness per recent story. Hub `7263c82`: 'Get it ready for bedtime' button, 'Ready to play' / 'Getting ready (N%)' badges, toasts via `window.globalToast` (the page had been using alert()).
- **P2c done (targeted)**: prod Hub `/opt/homehub` on `mfin-225` (runs as root; image built by `docker compose -f docker-compose.prod.yml --env-file .env up -d --build`) already carries part of someone else's uncommitted work, so only `git diff 6edd084 HEAD` (all my Hub commits) was applied onto prod's copies (applied cleanly), originals backed up to `/root/homehub-backups/pre-mavae-study-20261205-003856.tgz`, `SW_CACHE_VERSION` bumped to `20261205003856`. Verified inside `homehub-prod` (container /tmp is tmpfs: pipe scripts with `docker exec -i ... python - < file`): library 200, expressive speech 200 mp3, /mavae/stories and /learn 200, 'Read a story' on /. **Next Hub deploy: repeat the same targeted method** (diff from the last deployed commit `7263c82`), never `deploy-225.ps1` until the other work is committed.
- Dashboard deployed with everything up to `8884f3b`. Expressive voice: standard model, 10 steps, all 23 voices cloned.
- **Next: P3 Drive Study section** (Go `http/study.go` proxy + Vue UI; needs secret `drive_bridge_key` on dashboard + Drive), then **P4 TV app** story/lesson player (use `style: 'story'` speech + `story.audio` waiting like the Hub player) and paired release (`.\ship.cmd`).

## 9. Dec 4 evening request (plan; tick as done, newest status at the bottom)

Owner asked (verbatim summary): (1) finish **Study in the Drive app** incl. the shared key on dashboard + Drive; (2) **stories and lessons in the TV app**, then a **paired Android + Windows release**; (3) Mavae has a **3-5 s delay before she responds** to anything; make it near-instant like Perplexity/Gemini; owner thinks it is not the LLM itself; (4) **Music player screen is a song or two behind what is actually playing** - "not usable", must be enterprise grade; (5) **her new voice must apply whenever she speaks** (not only stories); (6) **Rachel's Live TV sources fail to load** (link is correct, works in other IPTV players; Mykal's works) - fix and make sure no other user hits it.

Order (quick, high-impact first; each item committed + logged here):
- [x] Q1 Latency: measure where the 3-5 s goes (app -> dashboard -> Ollama on ai-server; model load/keep_alive, num_ctx changes reloading the model, planner/extra model call before the reply, waiting for full reply before speaking, TTS of whole reply before audio). Fix: keep model warm (keep_alive), one num_ctx, stream tokens, speak first sentence as soon as it exists.
- [x] Q2 Music player sync: find how the now-playing screen gets its track (lib/... music screen vs audio handler queue/index streams); make the UI read from the player's current index/mediaItem stream only.
- [x] Q3 Rachel's Live TV: find her profile's provider config (dashboard DB / app logs), reproduce the failure, fix root cause generally (e.g. URL form, user agent, redirects, m3u parsing, credentials encoding).
- [x] Q4 Voice everywhere: chat/assistant speech uses her cloned expressive voice too. Latency matters there, so chat uses a fast path (Turbo + af_heart emotion bank, or first-sentence streaming) - decide after Q1 measurements; Kokoro stays the fallback, never a device/browser voice.
- [x] P3a Drive `http/study.go` proxy (signed-in user email, `x-drive-key`), writes readable copies to `/Study/<Course>/`; P3b Vue Study section; P3c create key (secret `drive_bridge_key` on dashboard `~/millitop-tv-dashboard/secrets`, same key in Drive's env), build, test, deploy Drive.
- [x] P4a TV app: story/lesson intents in `mavae_agent_service.dart` -> `/api/device/mavae/study`; `MavaeStoryPlayerScreen` (speech with `style:'story'`, waits on `story.audio` like the Hub player). P4b paired release `.\ship.cmd` (Android first, same build number, then Windows, web deploy, verify; APK dev-key labelled; releases paused, no auto rollout).
- Dec 4 night, Q1 done. Causes found: (a) **Ollama reloaded qwen3:8b (~8-12 s) whenever num_ctx changed** (4k/8k/16k were all in use) **or after 15 idle minutes**; (b) **feat/mavae-drive had missed master's 6877d93**, so the deployed dashboard lacked `/api/hub/mavae/stream` that Home Hub chat calls (Hub chat fell back to an apology!) - merged (`70c972e`); (c) **TV app made two model calls per message** (planner already writes the chat answer; app re-asked) - fixed in app. Fixes: `NUM_CTX`/`KEEP_ALIVE` in ai-provider.mjs used by every Ollama call (16k, -1), `keepModelWarm()` checks every 4 min. ai-server Ollama (runs in user mavae's session 2; user env in HKU\...-1001\Environment): OLLAMA_FLASH_ATTENTION=1, OLLAMA_KV_CACHE_TYPE=q8_0, OLLAMA_KEEP_ALIVE=-1, OLLAMA_CONTEXT_LENGTH=16384; restart it with scheduled task 'Restart Ollama (Mavae)' (interactive, user mavae). Measured after: Hub stream first words 137 ms warm (2.3 s right after a restart = one-time prompt processing), full answer ~1.5 s; qwen3 16k = 6.4 GB VRAM fully on GPU next to the voice service (11 GB of 12 used). TV: planner ~1.8 s then speech (sentence-pipelined). Possible next step: stream the planner for the TV (first words <0.5 s).
- Q4 note: chat voice options measured: Kokoro af_heart ~0.3 s/sentence (current chat voice, same timbre her clone came from); Chatterbox Nano on CPU with af_heart emotion-bank refs ~1x real time (2.3 s first sentence); standard on GPU ~1.3 s per audio second. Samples in Desktop folder E. **Ask owner** whether chat should trade speed for emotion.
- Q3 done: telemetry (`millitop_tv.app_telemetry` on supabase-db: occurred_at, profile_id, platform, message, error, details) showed profile 1 'Failed to load source L7-R: HTTP 403'. Rachel's Xtream `serverUrl` was `http://l7i.org` (device copy `http://layerseveny.com`): both 403; `cf.l7i.org` / `cf.layerseveny.com` accept her login (account Active to 2027-03-10). App fix: `LiveTvPlaylistService.resolveXtreamSource` (typed host -> EPG host -> cf. host, cached per session) used by every Xtream loader. DB entries for profile 1 corrected + sync revision bumped. Ships to devices with the next paired release.
- Q2 done (`music_screen.dart`, `main.dart`): screen anchors to the entry the player really loaded (`_playingEntryId`, `_entryByUri` static, `_anchorToPlayer`), one play order (`_playOrder`, `_neighbourIndex`, `_upcomingEntries`, `_reorderUpcoming`, `_remapShuffleOrder`) used by next/prev/auto-advance/Up next/clear/mini player/media session; normalize appends instead of reshuffling; cover art not gapless. Telemetry event `music.queue.reanchored` shows when the old drift would have happened. Ships with the paired release. Not yet verified on a device.
- Dec 4 (late): P3 done. Drive commit 30ba8a9 deployed (deploy-drive.ps1). Key created with `tools\setup-drive-study-key.ps1` (writes dashboard secret drive_bridge_key + Drive /config/mavae/drive_bridge_key and millitop_url=http://192.168.1.36:8185; re-run to rotate). Live check from inside millitop-drive with a real member email: story.list -> 200. The 4 vitest failures in upload-conflict-resolution.test.ts are pre-existing on master. Next: Q4 decision, P4a, P4b.
- Dec 4 (late): Q4 done. **Owner chose expressive everywhere** (accepting ~2-3 s before she speaks). Dashboard speech routes always ask the expressive voice; chat waits up to 45 s (story 120 s) then falls back to Kokoro (never a device voice unless the dashboard is down). TV app: one clip per sentence (no more lumping after 6), 60 s client timeout (ships with P4b). Hub speech proxy timeout (10, 60) - Hub feaf6f6, deployed targeted (Python replace on prod, CRLF; backup /root/homehub-backups/feaf6f6-*). Measured: standard model ~1.6x real time for short chat lines (A2000 sampling ~19 it/s; unloading Ollama barely helps), so long replies can have short pauses between sentences. Next Hub targeted diff starts from feaf6f6. Next: P4a, P4b.
- Dec 4 (late): P4a done (90b9eb8). lib/features/millitop_ai/mavae_study.dart (DeviceMavaeStudy -> /api/device/mavae/study, MavaeStoryReader waits on story.audio then plays line-by-line with style:'story' + voice/mood, MavaeReadAloud), lib/screens/mavae_stories_screen.dart (Stories/Learn tabs, story player with pause/ask/keep going, class + lesson screens with read-aloud, ask, check). Opened by Mavae intent (MavaeAgentService.studyReply, same cues as dashboard studyIntent), manual topic 'stories', and a 'Read a story' button beside Sleep on the Home footer. Tests: test/features/millitop_ai/mavae_study_test.dart; full suite 865 pass, analyze clean. Next: P4b paired release.
- Dec 4 (late): Found master had 5 commits never merged into this branch (Mavae meeting context/skills, Drive error logging, music radio - the app parts were already here). Merged (12f1afd), all 394 dashboard tests pass, dashboard redeployed so those server features are live again. **P4b done: paired release 2.1.0+80** - Android APK + source + Windows installer published, public SHA-256 verified, registered PAUSED (no devices assigned), web app redeployed, Quick downloads verified. Release pipeline fix fc64bf0: journals are read as UTF-8 (notes with an ellipsis/arrow used to stop the run at 'Published metadata differs'). Everything in section 9 is done; remaining is owner testing on devices (music sync, Rachel's Live TV, stories/lessons, expressive chat voice). Note: master is behind feat/mavae-drive; merge the branch to master when the owner is happy.
- Dec 4 (night): Owner hit 'Mavae couldn't finish that' planning a class from an uploaded EPUB (Python, 59 chapters). Cause: course plan JSON hit Ollama's num_predict (done_reason 'length' at 1256 tokens) because the model wrote a lesson per chapter. Fix (dashboard, deployed): exact lesson count with chapters grouped, budget 300+75/lesson words, and model.json retries a cut-off answer with double room. Verified live: 200 in 37 s, 12 lessons tied to chapters. Note: ModelError (502) responses are not logged by the dashboard; reproduce with curl to http://192.168.1.36:8185/api/drive/mavae/study using the drive_bridge_key secret.

## 10. Dec 4 night request: standards-aligned, authentic classes (plan; tick as done, status at the bottom)

Owner's words: lesson count must come from the context (bigger book/context = more, longer lessons; slower is fine, authentic matters). Plans follow Ohio + U.S. accreditation-style standards.
- K-12 (Ohio): every lesson aligned to a specific Ohio Learning Standard for the grade/subject, citing the code; course fits the 20-credit diploma (4 ELA, 4 math incl. Algebra 2/equiv, 3 science, 3 social studies, 0.5 health, 0.5 PE, 5 electives; financial literacy + fine arts where relevant); supports graduation competency (ELA/math) and readiness seals.
- College (HLC/ODHE): title, credit hours, prerequisites, measurable outcomes; fit to program curriculum/gen-ed/assessment; faculty qualifications; specialized accreditor for professional fields.
- Every lesson: 1 standards, 2 measurable objectives, 3 materials + instruction sequence with times, 4 differentiation/accommodations (IEP/ELL), 5 formative + summative assessment with rubric, 6 evidence of mastery tied to objectives, 7 original content, sources cited, no fabricated facts.

Owner's decisions (ask_user): verified Ohio standards **catalog** (Math, ELA, Science, Social Studies first; then Financial Literacy, Fine Arts, Health, PE, CS, World Languages); adult/self-study classes: **Mavae asks the learner** (college-style HLC vs professional/CEU); lesson plans written **in the background** after the syllabus (progress shown; a lesson opened early is written first); **web research allowed** for sources when no book.

Design (dashboard `tmp_remote_dashboard/server`):
- S1 `ohio-standards.mjs` + `data/ohio-standards/<subject>.json` ({code, grade, subject, strand, text}, with the official document title/URL/year). Built from official Ohio DEW documents by `tools/build-ohio-standards.mjs` (or hand-checked extraction). The model only picks codes from the list given for the grade/subject; any code not in the catalog is dropped. Subjects without catalog data say "no Ohio standard catalogued" rather than inventing one.
- S2 Framework: `k12-ohio` (grade K-12), `college` (college/master's, or adult choosing it), `professional` (adult choosing it). course.create with an adult level and no `framework` returns `{ask:'framework', options}`; UIs show the choice.
- S3 Scope from context: book -> lessons from its size (words per lesson by level; long chapters split, short ones grouped); K-12 -> enough lessons to teach every standard picked for the course; college -> credit hours x 15 weeks contact time; stated duration/goals respected. No fixed 12.
- S4 Multi-step generation (never one giant JSON): A course frame (framework fields, outcomes, credit/diploma fit, units); B one call per unit -> lessons (title, objectives, standard codes, chapter span); C background queue -> one full lesson plan per lesson (the 7 parts) stored in study_lessons.content.plan; resumes after restarts; course shows plans ready/total. lesson.start teaches from the plan.
- S5 Sources: book chapters cited by title/chapter; web via mavae-search results given to the model with ids; only provided ids may be cited (others dropped); standards validated against S1.
- S6 UIs: Drive Study.vue (framework choice, syllabus details, lesson plan sections, progress), Drive copies (`Lesson plans/`), Home Hub Learn page, TV lesson screen shows the plan parts. syllabusText includes the framework details.
- S7 tests, deploy dashboard, Drive, Hub (targeted from feaf6f6); TV app changes ship in the next paired release (ask owner).

Checklist:
- [x] S1 Ohio standards catalog (core four)
- [x] S2 framework + ask
- [x] S3 scope sizing
- [x] S4 multi-step generation + background plan queue
- [x] S5 sources + validation
- [x] S6 UIs (Drive, Hub, TV)
- [x] S7 tests + deploys (TV part ships with the next paired release)
- S2-S5 engine committed (NOT deployed - UIs must handle new replies first): server/mavae-curriculum.mjs (frameworkFor/FRAMEWORK_QUESTION, bookSpans/unitsOfSpans/collegeLessons sizing, planFrame A, planUnit B, writeLessonPlan C + normalizePlan, lessonPlanText, frameworkText), server/ohio-standards.mjs (OhioStandards catalog loader reading server/data/ohio-standards/*.json - EMPTY until S1; gradeOf/subjectOf; OHIO_DIPLOMA). StudyService: queueBuild/build/resumeBuilds (background, one at a time), ensurePlan, lessonSources (B1 book span, O1 standards doc, W1..W4 web), research(); actions course.create (may return {ask:'framework', options}), course.get (+build {state, lessons_planned, lessons_written, plans_ready}, lessons[].standards/has_plan), course.rebuild, lesson.plan ({preparing:true, retry_after} until written, then plan + plan_text); lesson.start returns {preparing:true} until the plan exists (Cloudflare cuts browser->Drive requests at 100 s). Stores: addLessons, setLessonPlan, updateSyllabus, listBuilding; setLessonContent now merges. Drive study.go: lesson.plan + course.rebuild actions, saves Lesson plans/NN Title.md (uncommitted in C:\clones\drive). Tests: mavae-curriculum.test.mjs. Next: S1 data (research agent running), S6 UIs (Drive Study.vue, Hub Learn, TV), S7 deploy.
- Dec 5 (early): Section 10 done and deployed (dashboard, Drive fd85aff+251f16e, Hub 00ec824 + planning-stage commit, targeted with backups /root/homehub-backups/learn-*). Details:
  - S1 catalog: `tools/build-ohio-standards.py` (needs `pip install openpyxl pdfplumber`; cache .ohio-standards-cache/ is git-excluded) extracts from official DEW files into server/data/ohio-standards/{math,ela,science,social}.json: Math 2017 Excel (387, HS course grid -> courses[]; modeling flag), ELA 2026 Excel (572), Science 2018 PDF (189: K-8 statements + HS course topics), Social Studies K-8 2026 + HS 2018 PDFs (287; no official codes -> SS.<grade>.<n> / SS.<AH|AG|MWH|WG|CWI|EFL>.<n>, documented in the JSON note). Bonus subjects (financial literacy, arts, health, PE, CS, world languages) NOT catalogued yet - lessons say "none catalogued"; financial literacy uses Social Studies EFL for HS.
  - course.create now returns at once (build.state 'planning'); the background builder runs planSyllabus (A), units (B), plans (C); resumes after restarts (verified live). Clients send args.v=2 to get {ask:'framework'} and {preparing:true}; older TV builds (<=80) get a professional course and blocking waits.
  - Book sizing: bookSpans(chapters, level, subjectKey) - units follow chapter/part/project/appendix headings, ~2,500 words/lesson for adults (x0.5 for cs/math/science), front/back matter skipped. Python book -> 19 lessons in 10 units; professional contact hours = lessons x 60 min.
  - Live E2E (Python book, professional): create 139 ms, syllabus ~15 s, 19 lessons ~75 s, each full plan ~45-60 s, all 7 parts, citations [B1] to the book. That course (db662fde-...) was left for the owner; earlier test courses archived (status 'archived').
  - TV app changes (framework dialog, build progress, Lesson plan screen, waits) are committed but NOT released: they ship with the next paired release (.\ship.cmd).
## 11. Dec 5 early: Rachel's glitchy Live TV + Mavae response time audit (done)
- Rachel (profile 1, web app) vs Mykal (profile 4): same provider, both accounts max_connections 1, both web-relay HLS. Her telemetry showed one real error (DEMUXER_ERROR_COULD_NOT_PARSE) then 6 reconnects in 15 s: Live TV reconnected on EVERY player error, including the browser's "play() interrupted by a new load request / media removed from the document" that each reconnect itself causes (self-feeding loop -> "reconnect gave up"). Fix 'fix(live-tv): only real stream failures reconnect': live_tv_screen error listener now uses classifyWebPlayError / classifyNativePlayError like the movie player; 'Empty src attribute' added as harmless. Web app deployed (verified in main.dart.js); native apps get it in the next paired release.
- Her household source (live_tv_config:1:household) set back to Mykal's hosts: serverUrl http://cf.layerseveny.com, EPG cf.layersevenx.com (both hosts accept her login; streamed cleanly in a 25 s test from each). Sync revision bumped. NOTE: entity_key 'live_tv_config:1:household' exists in 3 households - always filter by household_id (664d46b2-... is ours); I briefly gave the other two a wrong revision and corrected it (their content unchanged).
- Mavae latency: measured 28-49 s and a timeout on the Hub stream. Cause: Ollama runs one request at a time and the new background class builder (lesson plans ~1 min each) was in front of chat. New server/model-priority.mjs: chat routes (MAVAE_CHAT_PATHS in index.mjs) mark "someone is talking"; background study work (inBackground: builds, early plans, story parts ahead) waits for 8 s of quiet and a running background call is aborted and redone. Under load: first words 1.3 s (was 28-49 s).
- Weather: web search returned some other city's forecast. Home Hub now adds "Weather now in <place> (from the Weather page): ... Tomorrow: ..." to today's facts (app/services/mavae_home_facts.py weather_fact, 10 min cache); dashboard answeredAtHome() skips the web search for weather talk when that fact is present.
- Prompt caching: today's facts (with the clock, changing every minute) moved from the top of the Hub system prompt to the end, so the long fixed part stays cached. Realistic Hub chats: first words ~0.2 s, full answer 1.5-2 s. TV planner prompt was already cache-friendly.
- Checked OK: think:false everywhere, keep_alive -1 + warmer (model never unloads), one model pass per answer, streaming. Remaining delay before she SPEAKS is the expressive voice the owner chose (~2-3 s for the first sentence on the A2000).
- Hub: 3 failing tests in tests/test_mavae_home_actions.py are pre-existing (someone else's uncommitted test edits), not from this work.
- Dec 5 02:30: **Paired release 2.1.0+81** shipped with .\ship.cmd (Android APK + source + Windows installer, registered PAUSED, no devices assigned; web app + dashboard rebuilt; Quick downloads verified; public SHA-256 of APK, source ZIP and installer re-verified). Contains: Live TV reconnect fix, standards-aligned classes UI (framework choice, build progress, lesson plan screen). Nothing TV-side is pending release now.

## 12. Dec 5: Mavae's live virtual classroom in Drive Study (plan; tick as done, status at the bottom)

Owner's words: there is no "Start lesson" button. Pressing it, Mavae should know the time (class starts on time), conduct a virtual lesson from a digital whiteboard / slides, answer questions then continue, run labs and examples (interactive, especially for Python), then test the material like a real class, lesson after lesson until the course is complete.
Owner's decisions (ask_user): surface **Drive → Study** first; **scheduled meeting days/times** but flexible (start early/late any time) and **attendance can be turned off** per class; **labs run Python in the browser** (sandboxed, on the student's device, nothing on our servers); **Mavae speaks the lesson aloud** (expressive voice), slides advance as she talks.

Design:
- C1 Schedule + attendance (dashboard): `course.schedule` {days:['mon','wed'], time:'19:00', tz:'America/New_York', attendance:true}; stored in syllabus.schedule. `next_meeting` computed in course.get. Sessions table `millitop_tv.study_sessions` (id, course_id, lesson_id, student_email, scheduled_for, started_at, ended_at, late_minutes, status, state jsonb) in mavae-study-schema.sql (apply by hand on supabase-db, see section 8 notes). Attendance only recorded when on; shown in grades and report cards.
- C2 Slides (dashboard): `writeSlides` from the lesson plan (timed sequence + teaching notes + sources): slides [{kind: teach|example|lab|check|summary, title, board (whiteboard text/code), say (what she says), minutes, lab?{language, instructions, starter, expected, hints}, check?{question}}] + exit_ticket questions. Stored in study_lessons.content.slides; written in the background after each plan (priority rules apply) and on demand ("preparing" reply).
- C3 Class actions: class.start {lessonId} -> session (greeting knows the time: early/on time/late vs schedule), slides (or preparing), resume position; class.ask {sessionId, slide, question} -> answer, then continue; class.lab {sessionId, slide, code, output, error} -> {passed, feedback, hint}; class.progress {sessionId, slide}; class.check {sessionId, answers} -> exit ticket graded with mastery + next lesson/reteach (like lesson.check); class.end. After the last lesson: final exam (existing quiz.create kind 'test').
- C4 Voice in Drive: dashboard `/api/drive/mavae/speech` (drive key) + Drive `/api/study/speech` proxy returning audio; slides prepared ahead with audio.prepare.
- C5 Drive UI: "Start lesson" on each lesson and a "Next class" card (join button, starts-in countdown, late notice), schedule + attendance settings, Classroom view (slide/whiteboard, her words, voice, pause/back/next, lesson clock vs plan, raise hand -> answer -> continue, lab editor with Run (Pyodide in a Web Worker, time limit, self-hosted assets) + "Check with Mavae", inline checks, exit ticket, next lesson), final exam when all lessons are done.
- C6 Tests, deploy dashboard + schema, Drive deploy; handoff. TV/Hub classroom later (owner chose Drive first).

Checklist:
- [x] C1 schedule + attendance + sessions table
- [x] C2 slides
- [x] C3 class actions
- [x] C4 voice in Drive
- [x] C5 Drive classroom UI (+ Pyodide labs)
- [x] C6 tests + deploys

Status:
- Dec 5: **Section 12 done and deployed.** MILLITOP `cbe063c`, `fceca0a`, `9b3d34f`, `fc57eb2` (dashboard deployed; `study_sessions` applied on supabase-db). Drive `9990239` deployed with `deploy-drive.ps1`.
  - Server (`mavae-study.mjs`, `mavae-curriculum.mjs`): `course.schedule`; `course.get` returns `next_class` {lesson, at, started (class on now), schedule, complete} and `has_slides` per lesson; `class.start/ask/lab/progress/check`; attendance in `grades` and report cards (only when on). Slides are written after the plans in a build, on demand at `class.start` (v:2 "preparing"), and the NEXT lesson's slides are prepared in the background when a class starts. A slide failure never fails the course build.
  - Slide schema is FLAT and all-required (`question, answer, instructions, starter, expected, hints` on every slide, empty when unused): qwen3:8b skipped optional nested `lab`/`check` objects. `repairSlide` turns "Q: ... A: ..." boards into hidden checks, gives labs missing details their board as instructions, and strips a check's answer from what she says. `class.ask` on a check slide is told the hidden answer so she can say if the student is right.
  - Voice: dashboard `POST /api/drive/mavae/speech` (x-drive-key) -> Drive `POST /api/study/speech` (90 s timeout, returns MP3). First clip can take ~15 s (expressive voice); the classroom prefetches the next 2 slides.
  - Drive UI: `frontend/src/components/study/StudyClassroom.vue` (whiteboard, her words + voice, "Keep going" auto-advance after teach/example slides, Back/Next, clock vs planned minutes, late/on-time badge, raise hand, quick checks, labs, exit ticket -> next lesson / re-teach / final exam), `python.ts` + `python.worker.ts` (Pyodide 0.29.5 self-hosted at `static/pyodide/`, copied by the `copy-pyodide` Vite plugin; one run at a time, input() lines, 10 s run limit, tidy tracebacks). Study.vue: Next class card (Join class while it's on), Class times editor, Start lesson on every lesson row, attendance in Grades.
  - Drive server: CSP now `script-src 'self' 'wasm-unsafe-eval'; worker-src 'self' blob:; media-src 'self' blob:` (note: the index page itself never had the CSP header, the mux middleware only covers matched routes like /static and /api); `http/static.go` serves a plain `.js` when no `.gz` twin exists. Verified Pyodide under that exact CSP in a browser (input/print/traceback OK, ~1.3 s load locally).
  - Live check on the owner's Python course (`db662fde-...`, 19 lessons, built before slides existed so slides are made per lesson on first start, ~60-75 s): greeting, 12 slides with real checks and a lab, exit ticket, lab coaching ~4-5 s, voice OK.
  - Deploy tip: from an agent shell run `cmd /c "powershell -NoProfile -ExecutionPolicy Bypass -File tools\web-deploy\deploy-web-app.ps1 > %TEMP%\deploy.log 2>&1"` (Windows PowerShell 5.1 treats the remote ssh WARN on stderr as fatal otherwise). Same pattern for `scripts\deploy-drive.ps1 -Message "..."`.
  - Not done / ideas: classroom in the TV app and Home Hub (owner chose Drive first); no TV change, so no paired release was needed. Slides for old courses are made lesson by lesson (not backfilled).
## 13. Dec 5 morning: talk back to Mavae in class, no waiting on her voice, Rachel's Live TV (plan; status at the bottom)
Owner asked (Dec 5, 8:17 AM):
- In the classroom she talks, so the student must be able to TALK back (not only type): answers, questions, quick checks, written labs.
- Pre-load lessons so there is no wait while she gets ready to speak on a slide. Make the virtual classroom as realistic as possible.
- Rachel's Live TV is still not as smooth as Mykal's. Owner: NOT the source (stop checking it); something in how the app treats streams (feels like one long download, like Mykal's did before an earlier change). Check the admin dashboard logs.

Plan:
- L1 Live TV: read dashboard logs + app_telemetry for profile 1 (Rachel) vs 4 (Mykal); compare how each stream URL is built/played (HLS m3u8 vs MPEG-TS .ts, proxy vs direct, per-profile settings). Fix so every user gets the same path as Mykal.
- V1 Talk back: mic button in StudyClassroom (raise hand by voice, answer checks, dictate written labs) using browser speech recognition where available; fallback: record audio -> dashboard transcription (Whisper/faster-whisper if present) via Drive proxy. Hands-free "Mavae is listening" after she asks a check question.
- V2 Pre-voice: when slides are written, voice ALL slide lines in the background (audio.prepare cache), and the classroom fetches every slide's clip on class start, not just the next 2; start class only once the first slides' voice is ready.
- V3 Realism: she pauses for the student after questions, reacts to answers, transitions between slides out loud.
Status:
- Dec 5 midday: **L1 done.** Rachel's glitchy Live TV was NOT her source or profile: telemetry (`playback.diag.*`, same browser tab for both profiles) showed the browser still ran the OLD web build, which reconnected on the harmless "play() ... media was removed from the document" error in a loop (Mykal hit it once per channel; Rachel's stream hiccups made it loop 6x then "reconnect gave up"). The fix was already deployed, but `main.dart.js`/`flutter_bootstrap.js` keep fixed names and Cloudflare adds a ~11 h browser cache to .js (origin sends no-cache; CF Browser Cache TTL overrides). Fix: `tools/web-deploy/stamp-web-build.ps1` (run by build-and-deploy-web.ps1) stamps `?v=<hash>` on both URLs; deployed (MILLITOP `c7aa070`). index.html is not cached, so one reload picks up new builds.
- **V1 done (talk back).** Whisper `small.en` (CPU int8) on the AI server, in its OWN process (`mavae-voice-expressive/ears_worker.py`) and OWN venv (`G:\mavae-voice\ears-venv`, `MAVAE_EARS_PYTHON` in run.cmd): faster-whisper's FFmpeg/CTranslate2 libs crashed PyTorch (0xC0000005) when installed in the voice venv, and loading both at once crashed too, so listening starts after the voice has loaded. Endpoint `/v1/audio/transcriptions`; dashboard `listen()` + `POST /api/drive/mavae/listen`; Drive `POST /api/study/listen`. ~1.5-3.5 s per answer. Browser speech recognition is the fallback when the server returns 503.
- AI server memory: was OUT of commit (0.2 GB free of 83 GB: WSL 15.6, llama-server 15.3, voice 7.3, Emby 5.3, WSA 4.5 GB). Owner approved: Windows Subsystem for Android REMOVED; page file added on T: (internal SATA, 32-64 GB) -> commit limit 116 GB. Owner: no WSL cap; keep small.en; ASK before any reboot. Her expressive voice still takes ~25 s for a NEW sentence (GPU, standard model, 10 steps), hence everything scripted is voiced ahead.
- **V2/V3 done.** Server: `prepareClassVoice` voices every slide line + `CLASS_LINES` when slides are written and at class.start (greeting too); new `class.prepare {lessonId}` (Drive calls it for the next lesson when a course opens). Drive `StudyClassroom.vue`: waiting room until greeting + first slides are voiced (max 25 s, "Start class now"), background preloading of every line (current slide first), live answers voiced sentence by sentence after an instant pre-voiced "Good question. Let me think about that.", Raise hand (she stops, "Yes? Go ahead, I'm listening.", records with silence detection), "Talk with her" hands-free (listens after a quick-check question and after answers for follow-ups, then "Alright, let's keep going."), dictation for written labs, board written line by line while she speaks. `ears.ts` = mic helper (keeps the mic open for the class). Drive `959e1d7` deployed; MILLITOP `71288a8` + filler-lines commit deployed.
- Client `LINES` in StudyClassroom.vue must match server `CLASS_LINES` in mavae-study.mjs exactly (same text = same voice cache).
- Not done / ideas: classroom in TV app/Home Hub; barge-in while she talks (needs echo handling) - use Raise hand.
## 14. Dec 5 afternoon: Drive as a business suite + per-person app access (plan; status at the bottom)
Owner asked (Dec 5, 12:19 PM): meetings in Drive (Jitsi, hardened, scheduled + on-the-spot), a calendar in Drive linked to other calendars (default: the user's Home Hub calendar via SSO), Word/Excel/PowerPoint create/edit (LibreOffice-style), per-person access: a new user in the Mills-Roberts household gets Home Hub (Basic), MILLITOP TV, Drive and Mavae automatically; anyone else gets only what tvadmin switches on (a MILLITOP tenant does NOT imply other apps); SSO across allowed apps; data in Drive's default admin account belongs to mykal.mills@millitop.net, not everyone.

Found (Dec 5): Drive users = `admin` (scope ".") and `mykal.mills@millitop.net` (scope "/"), both admin, both see all of /srv. Drive auth method `supabase`, Create User Dir = false (any Supabase user signing in would get "/"!). Rachel/Melody have no Drive accounts. Dashboard entitlements: only `household_features.homehub_enabled` (household-wide). Hub roles admin/standard; Hub calendar = `FamilyCalendarEvent`, events API needs a Hub session, tokenized ICS feed `/api/calendar/ics/<token>.ics`. Drive already has a Meetings section (Meeting Runner: agenda/follow-ups, no video). millitop-host: 143 GB RAM, 14 cores, 420 GB free.

Owner decisions: office = **Collabora Online** (LibreOffice, WOPI); guests may join via expiring invite link (lobby); kids get NO Drive by default (manual switch); Drive's built-in `admin` login = **disable** (keep, locked); meeting address `meet.millitop.net`; router UDP 10000 forward: owner wants a walkthrough.

Plan (phases, each deployable on its own):
- A1 Dashboard access model: table `millitop_tv.app_access` (household_id, user_id, email, app in homehub|millitoptv|drive|mavae, level basic|admin, source default|manual, granted_by, revoked). Household default policy (`household_features`: auto apps; Mills-Roberts 664d46b2 = homehub basic + tv + drive + mavae for adults; kids: tv + homehub basic). New/accepted members get the defaults; other tenants get nothing extra. Admin UI in tvadmin (per member toggles). API for apps: `POST /api/sso/access` (Supabase JWT in Authorization) -> {email, apps:{drive:{level},...}}; also bridge-key variant for Drive/Hub servers.
- A2 Drive enforcement: on Supabase sign-in ask the dashboard; no `drive` access = refused ("Ask the household admin"). New users: scope `/users/<email>` (private home), non-admin perms. Mykal keeps "/" and owns existing data. Built-in `admin` disabled (random password + locked). Check Hub/Mavae enforce their app too (Hub: homehub level -> role).
- B Office: Collabora CODE container on millitop-host (office.millitop.net or path behind Drive), WOPI host in Drive Go (CheckFileInfo/GetFile/PutFile, signed short-lived tokens, lock), "New > Word document / Excel workbook / PowerPoint" with blank templates, open .docx/.xlsx/.pptx/.odt etc. in the editor.
- C Meetings: docker-jitsi-meet on millitop-host, JWT auth (ENABLE_AUTH, AUTH_TYPE=jwt, no guests without token), lobby on, Drive mints tokens (moderator = host), guest invite links with expiry; "Start a meeting now" + "Schedule" in Drive Meetings (linked to a Meeting Runner agenda). Router: UDP 10000 -> millitop-host (walk owner through it); Cloudflare for HTTPS.
- D Calendar: Drive Calendar view; Hub bridge API for a member's events (read + create, bridge key, member by email); extra calendars by ICS link (Google/Outlook/iCloud) stored per user; scheduled meetings create Hub events with the join link.
Checklist: [x] A1 [x] A2 [x] B [x] C [x] D (open: UDP media test from outside the house, Collabora first-run tour, see below)
Status:
- Dec 5 ~1 PM: **A1 + A2 done and deployed.** Dashboard `server/app-access.mjs` (MILLITOP `ab94378`): access saved in each Supabase account's `app_metadata.apps` ({homehub:'basic'|'admin', millitoptv:true, drive:'user'|'admin', mavae:true}) + `apps_source`; Home Hub's older `homehub_access`/`role` kept in step (admin <-> standard; child stays child). Table `millitop_tv.household_app_policy` (applied; Mills-Roberts row: auto, adult={homehub basic,tv,drive user,mavae}, child={homehub basic,tv,mavae}, devices_mavae=true). Accounts with no saved apps get their household's defaults once (household = TV membership, or Hub-created users with homehub_access -> Mills-Roberts). tvadmin page **App access** (`web/AppAccessPanel.jsx`): per-person apps + household defaults + "Mavae on this household's TVs". Endpoints: `GET/PUT /api/admin/access[/:userId]`, `GET/PUT /api/admin/households/:id/app-policy`, `POST /api/drive/access` (x-drive-key), `POST /api/hub/access` (x-hub-key). Mavae gated: Drive study (needs mavae), Hub study (refuse only known accounts without mavae), TV `/api/device/ai/*` + device study (household devices_mavae).
- Owner-approved access saved: Mykal = Hub admin/TV/Drive admin/Mavae; Rachel = Hub admin/TV/Drive/Mavae; Melody = Hub basic/TV/Drive/Mavae; Avery (child) = Hub basic/TV/Mavae; homeacct34 ("Home Acct") = Hub admin/TV/Drive/Mavae; master@ + QA/smoke accounts = nothing.
- Drive (`14851bf`): `auth/access.go` asks the dashboard at every Supabase sign-in; no Drive = refused with a reason; new people while the dashboard is unreachable wait, existing keep access; the `Admins` list (owner) is never locked out. Non-admins always get `/users/<email>` (and are moved there if they had "/"); level admin = whole Drive. Drive's built-in `admin` login: random unknown password + locked (Dec 5; reset only with the filebrowser CLI on a stopped container). Existing Drive data (/srv) belongs to Mykal (admin, scope "/"); other people's homes are under /srv/users (Mykal, as owner, can see them).- Dec 5 ~2 PM: **B (office) done and deployed.** Container `millitop-office` (collabora/code, on network `runtipi_tipi_main_network`, 6 GB / 4 CPU, `aliasgroup1=http://millitop-drive:80`, `server_name=files.millitop.net`, ssl.termination, admin console off; started by hand with `docker run`, `--restart unless-stopped`). Drive (`5ed68fc`, earlier `3833c09`): `http/office.go` = Collabora reverse proxy under Drive's own address (`/browser/ /hosting/ /cool/`; Drive's CSP is skipped there, paths containing "admin" blocked), WOPI host (`/api/wopi/files/{id}` CheckFileInfo, `/contents` GET/POST; HMAC-signed 10 h links per person+file; file id = hash of full path so people editing the same file share one session; atomic save via temp+rename; conflict check), `/api/office/new` (blank docx/xlsx/pptx from `http/office_templates/`), `/api/office/open`. UI: `views/files/OfficeEditor.vue` (full-window iframe, form POST of the token), Files.vue opens .docx/.doc/.odt/.rtf/.xlsx/.xls/.ods/.pptx/.ppt/.odp in it, New menu has Word document / Excel workbook / PowerPoint presentation (`prompts/NewOffice.vue`, reads `layoutStore.currentPrompt.props.kind`). Upload of office files works as any upload (they open in the editor). Verified live with a throwaway MILLITOP QA user (Drive 'user' level, deleted afterwards): SSO sign-in -> empty private folder (isolation OK) -> new docx -> open -> typed text -> Ctrl+S changed the file on disk. Known: Collabora shows a first-run tour dialog; `welcome.enable=false` didn't hide it. To update Collabora: `docker pull collabora/code` and re-run the same `docker run` (see this entry).
- Dec 5 evening: **C (video meetings) + D (calendar) built and deployed.**
  - Jitsi: `/home/mykal/millitop-meet` on millitop-host (docker-jitsi-meet stable-11509-2; `.env` has the generated secrets, chmod 600; `cfg/` owned by uid 1000). JWT auth only (`ENABLE_AUTH=1`, `AUTH_TYPE=jwt`, `ENABLE_GUESTS=0`, no anonymous domain), lobby on, `ENABLE_THIRD_PARTY_REQUESTS=0`. Ports: web **TCP 18447** (plain HTTP; Nginx Proxy Manager `meet.millitop.net` -> http://192.168.1.36:18447 with Websockets on), media **UDP 10000** (router forward done, AT&T BGW320). 8888/8080 are internal (Jicofo/JVB, localhost only), 18448 is unused. Shared secret = `/config/mavae/jitsi_jwt_secret` (inside Drive's config volume) + `jitsi_url`, `drive_url`. DNS for meet.millitop.net now points straight at the home IP 108.69.118.150 (owner's choice; hairpin NAT means it times out from inside the LAN, works from outside).
  - Drive `http/calls.go`: meetings are JSON in `/config/calls`; `/api/calls` (list/create), `/{id}` DELETE, `/{id}/join` (per-person JWT, room claim = the meeting's 128-bit room, host = moderator, valid meeting length + 2 h margin max 12 h, joinable 15 min early), `/{id}/guest-link` (HMAC link, expires), public `/api/calls/guest/{token}` GET/POST + page `/meet/:token` (guest gives a name, never moderator). UI: `components/meetings/VideoCalls.vue` on the Meetings page (Start now / Schedule / Join / Guest link / Cancel). Scheduled meetings are also added to the host's Home Hub calendar (and invited members') via the dashboard.
  - Drive `http/calendar.go` + `views/Calendar.vue` (sidebar "Calendar"): month grid + day list; sources = video meetings, Home Hub (default on, linked by the same sign-in), plus calendars added by .ics/webcal link (Google/Outlook/iCloud secret address), per person in `/config/calendars`; SSRF guard (public addresses only), 5-min cache, repeats/EXDATE/time zones handled.
  - Home Hub (`4bbaf4d`, deployed to /opt/homehub, backup `/root/homehub-backups/drivebridge-20261205-212522`): `app/blueprints/drive_bridge.py` answers `POST /api/bridge/calendar/events|create` BEFORE the sign-in gate, only with the bridge key (`x-hub-key`); private/restricted events are never shown to anyone but the people they name (even Hub admins). Dashboard `server/drive-calendar-routes.mjs` (`/api/drive/calendar/hub/*`, drive key; only people with homehub access; Hub down = no Hub events).
  - Verified live: Jitsi refuses sessions with no token or a forged token (XMPP SASL `not-allowed`); QA account: start meeting -> join URL on meet.millitop.net with matching room claim; early join refused; guest link works/expires/forged=410; calendar lists both meetings. NOT verified: room-scope enforcement at MUC join (my XMPP test script stalled before the join, Jitsi's own token module should enforce `room`), and real audio/video across the internet: owner should start a meeting from a phone on cellular and join from another device.
  - QA accounts used for testing were deleted from MILLITOP + Drive.
  - Known issues: Collabora's first-run tour still shows; one `wss://files.millitop.net/cool/ws` 502 was seen after a long idle (Collabora reconnects; if editing drops often, check Cloudflare/NPM websocket idle timeouts). Hub calendar create sends times in America/New_York.

  - **Dec 5 night: meetings moved to `https://files.millitop.net/jitsi/` (Drive `2a11f3f`).** Owner reported meetings time out. Cause: `meet.millitop.net` is DNS-only to the home IP, and the AT&T router has no hairpin NAT, so it can't be reached from inside the house. Fix: Drive reverse-proxies Jitsi at `/jitsi/` (`http/jitsi_proxy.go`; strips the `/jitsi` prefix, rewrites Jitsi's `<base href="/">` to `/jitsi/`, drops the upstream CSP; test in `jitsi_proxy_test.go`). Jitsi `.env` has `PUBLIC_URL=https://files.millitop.net/jitsi` (backup `.env.bak-before-subpath`); Drive settings `/config/mavae/jitsi_upstream=http://192.168.1.36:18447` and `jitsi_url=https://files.millitop.net/jitsi`. No NPM/DNS entry for `meet.millitop.net` is needed any more (it can be removed). Only UDP 10000 (router -> 192.168.1.36) still matters for media. Verified: page + assets + websocket load through Drive and a signed token joins (XMPP session opens). Not testable here: real camera/mic and UDP media; no TURN is configured, so people on very strict networks may not get media.
  - Documents: could not reproduce "won't open or load" (Word/Excel open fine with a QA user over files.millitop.net). Redeploying Drive restarts the container and drops open editor websockets (502 for a moment). Ask the owner for the exact error/device if it recurs. QA user `qa-drive-diag` and its files/meetings were deleted.
