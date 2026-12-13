import { readDriveKey, registerMavaeStudyRoutes } from './mavae-study-routes.mjs';
import { createStudyHub } from './mavae-study-hub.mjs';
import { registerMavaeCoachRoutes } from './mavae-coach.mjs';
import { createVisionModel, registerMavaeFoodRoutes } from './mavae-food.mjs';
import { registerHubTvRoutes } from './hub-tv-routes.mjs';
import { registerHubSportsRoutes } from './hub-tv-routes-sports.mjs';
import { registerHubCallRoutes } from './hub-tv-routes-calls.mjs';
import { PgStudyStore, StudyService } from './mavae-study.mjs';
import { createStudyModel } from './mavae-study-model.mjs';
import { searchEnabled as studySearchEnabled, webSearch as studyWebSearch } from './mavae-search.mjs';
import { interactiveRequests } from './model-priority.mjs';
import { registerWatchPartyRoutes } from './watch-party-routes.mjs';
import { registerMoodistBridgeRoute } from './moodist-bridge-route.mjs';
import {registerProfileSyncRoutes} from './profile-sync-routes.mjs';
import {TmdbDiscovery,registerTmdbDiscoveryRoutes} from './tmdb-discovery.mjs';
import {registerCommunityRoutes} from './community-routes.mjs';
import { registerBillingRoutes, billingRateKey } from './billing-routes.mjs';
import { registerHouseholdControlRoutes } from './household-controls.mjs';
import { registerWebAppRoutes } from './web-app-routes.mjs';
import { registerUpdateRoutes } from './update-routes.mjs';
import { registerMessageRoutes } from './message-routes.mjs';
import { registerDeviceRoutes } from './device-routes.mjs';
import { authenticateDevice, registerLiveTvRoutes } from './live-tv-routes.mjs';
import { registerSubtitleRoutes } from './subtitle-routes.mjs';
import { SubtitleLibrary } from './subtitle-library.mjs';
import { CatalogCache } from './catalog-cache.mjs';
import { createMediaStores, createSettingsReader } from './media-cache-stores.mjs';
import { JellyfinImporter, startJellyfinSchedule } from './jellyfin-subtitle-import.mjs';
import { registerMediaLibraryRoutes } from './media-library-routes.mjs';
import { registerListeningSessionRoutes } from './listening-session-routes.mjs';
import { registerSoundRoutes } from './sound-routes.mjs';
import { registerDvrRoutes } from './dvr-routes.mjs';
import { DvrRecorder, DvrSigner } from './dvr-recorder.mjs';
import { PgDvrStore } from './dvr-store.mjs';
import { registerAiRoutes } from './ai-routes.mjs';
import { ProxySessionSigner, registerStreamProxyRoutes } from './stream-proxy.mjs';
import { registerTelemetryRoutes } from './telemetry-routes.mjs';
import { registerAccountRoutes, serviceRoleKey } from './account-routes.mjs';
import { AppAccess, registerAppAccessRoutes } from './app-access.mjs';
import { registerDriveCalendarRoutes } from './drive-calendar-routes.mjs';
import { registerPlaybackDiagnosticsRoutes } from './playback-diagnostics-routes.mjs';
import { readBridgeKey, registerHubMavaeRoutes, sameKey as mavaeSameKey } from './hub-mavae-routes.mjs';
import { MavaeVoice, registerMavaeVoiceRoutes } from './mavae-voice.mjs';
import { keepModelWarm } from './ai-provider.mjs';
import { DriveClient, DriveLinkStore, DrivePairings, DriveSealer, createDriveTools } from './mavae-drive.mjs';
import { LessonNotifier, LessonStore, registerMavaeLessonRoutes } from './mavae-lessons.mjs';
import { registerHomeAssistantRoutes } from './home-assistant.mjs';
import { EarsTickets, attachEarsProxy, registerEarsRoutes } from './ears.mjs';
import { registerMavaeJournalRoutes } from './mavae-journal.mjs';
import { AccountMailer, AccountSettings, SettingsSealer, composeLessonDigest, loadMasterSecret as loadAccountSecret, smtpFromFile } from './account-mailer.mjs';
import { PgTelemetryStore } from './telemetry-store.mjs';
import express from 'express';
import helmet from 'helmet';
import { rateLimit } from 'express-rate-limit';
import { Pool } from 'pg';
import { createClient } from '@supabase/supabase-js';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { randomUUID } from 'node:crypto';

function required(name) {
  const value = process.env[name];
  if (!value) throw new Error(`Missing configuration: ${name}`);
  return value;
}

function secret(name) {
  const value = readFileSync(`/run/secrets/${name}`, 'utf8').trim();
  if (!value) throw new Error(`Empty secret: ${name}`);
  return value;
}

const supabaseUrl = required('SUPABASE_URL');
const publicKey = secret('supabase_public_key');

function authClient() {
  return createClient(supabaseUrl, publicKey, {
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false
    }
  });
}

// This client is used only for token validation, never sign-in.
const verifier = authClient();

const pool = new Pool({
  host: required('DB_HOST'),
  port: Number(required('DB_PORT')),
  database: required('DB_NAME'),
  user: required('DB_USER'),
  password: secret('db_password'),
  max: 5,
  connectionTimeoutMillis: 10000,
  idleTimeoutMillis: 30000,
  ssl: false
});

pool.on('error', () => {
  console.error('Idle database connection error.');
});

const allowedOrigins = new Set(
  required('ALLOWED_ORIGINS').split(',').map(value => value.trim())
);

const app = express();
app.disable('x-powered-by');

// Do not trust arbitrary forwarded headers.
// Reverse-proxy trust will be configured when NPM is connected.
app.set('trust proxy', 1);

app.use(helmet({
  strictTransportSecurity: false,
  contentSecurityPolicy: {
    directives: {
      upgradeInsecureRequests: null
    }
  }
}));

app.use('/api/admin/content/articles', express.json({ limit: '256kb' }));
app.use('/api/device/profile-sync/push', express.json({ limit: '1mb' }));
app.use('/api/device/live-tv/config', express.json({ limit: '1mb' }));
app.use('/api/device/household/profiles', express.json({ limit: '64mb' }));
app.use('/api/device/telemetry', express.json({ limit: '1mb' }));
// Voice profiles carry a few short recordings.
app.use('/api/hub/ears/enroll', express.json({ limit: '6mb' }));
// Mavae's study and story requests carry pasted text and whole assignments.
// Meal photos for Coach Mavae (Home Hub shrinks them first; this is the ceiling).
app.use('/api/hub/mavae/food', express.json({ limit: '8mb' }));
app.use(['/api/hub/mavae/study', '/api/device/mavae/study', '/api/drive/mavae/study'], express.json({ limit: '8mb' }));
// Long messages to Mavae (up to 12,000 characters plus the conversation).
app.use(['/api/hub/mavae', '/api/device/ai'], express.json({ limit: '256kb' }));
app.use(express.json({ limit: '32kb' }));
// Chat with Mavae comes first on the AI server: background writing (lesson plans, stories ahead)
// pauses while any of these is being answered (model-priority.mjs).
const MAVAE_CHAT_PATHS = new Set([
  '/api/hub/mavae', '/api/hub/mavae/stream', '/api/hub/mavae/drive', '/api/hub/mavae/teach',
  '/api/device/ai/chat', '/api/device/ai/sports', '/api/device/mavae/drive', '/api/device/mavae/teach'
]);
app.use((req, res, next) => (req.method === 'POST' && MAVAE_CHAT_PATHS.has(req.path) ? interactiveRequests(req, res, next) : next()));

app.use('/api', (req, res, next) => {
  res.setHeader('Cache-Control', 'no-store');

  const origin = req.get('origin');

  if (origin && !allowedOrigins.has(origin)) {
    return res.status(403).json({ error: 'Origin not permitted.' });
  }

  next();
});

const loginLimit = rateLimit({
  windowMs: 15 * 60 * 1000,
  limit: 20,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: 'Too many sign-in attempts. Try again later.' }
});

const adminLimit = rateLimit({
  windowMs: 60 * 1000,
  limit: 120,
  standardHeaders: 'draft-8',
  legacyHeaders: false,
  message: { error: 'Too many requests. Try again shortly.' }
});

app.get('/api/health', (req, res) => {
  res.json({ status: 'ok', application: 'Millitop TV Dashboard' });
});

app.post('/api/login', loginLimit, async (req, res, next) => {
  try {
    const { email, password } = req.body ?? {};

    if (
      typeof email !== 'string' ||
      typeof password !== 'string' ||
      !email.trim() ||
      email.length > 320 ||
      !password ||
      password.length > 4096
    ) {
      return res.status(400).json({ error: 'Enter your email and password.' });
    }

    // Separate client per sign-in: no shared mutable user session.
    const client = authClient();

    const { data, error } = await client.auth.signInWithPassword({
      email: email.trim(),
      password
    });

    if (error || !data.user || !data.session) {
      console.warn('Supabase sign-in rejected:', JSON.stringify({
        status: error?.status ?? null,
        code: error?.code ?? null,
        type: error?.name ?? null,
        hasUser: Boolean(data?.user),
        hasSession: Boolean(data?.session)
      }));

      return res.status(401).json({ error: 'Sign-in failed.' });
    }

    const membership = await pool.query(
      `SELECT role
       FROM millitop_tv.admin_members
       WHERE user_id = $1 AND active = true`,
      [data.user.id]
    );

    if (!membership.rowCount) {
      return res.status(403).json({
        error: 'This account is not authorized for the dashboard.'
      });
    }

    // Return no refresh token. This first slice keeps the access token
    // only in browser memory; refresh/reopen requires sign-in.
    res.json({
      accessToken: data.session.access_token,
      expiresAt: data.session.expires_at
    });
  } catch (error) {
    next(error);
  }
});

async function requireAdmin(req, res, next) {
  try {
    const header = req.get('authorization') ?? '';
    const match = /^Bearer ([^\s]+)$/.exec(header);

    if (!match || match[1].length > 16000) {
      return res.status(401).json({ error: 'Sign in to continue.' });
    }

    const { data, error } = await verifier.auth.getUser(match[1]);

    if (error || !data.user) {
      return res.status(401).json({ error: 'Your session has expired.' });
    }

    const membership = await pool.query(
      `SELECT role
       FROM millitop_tv.admin_members
       WHERE user_id = $1 AND active = true`,
      [data.user.id]
    );

    if (!membership.rowCount) {
      return res.status(403).json({ error: 'Dashboard access is not permitted.' });
    }

    req.admin = {
      id: data.user.id,
      email: data.user.email,
      role: membership.rows[0].role
    };

    next();
  } catch (error) {
    next(error);
  }
}

app.use('/api/admin', adminLimit, requireAdmin);

app.get('/api/admin/overview', async (req, res, next) => {
  try {
    const result = await pool.query(`
      SELECT
        (SELECT count(*)::int
         FROM millitop_tv.households WHERE active) AS households,
        (SELECT count(*)::int
         FROM millitop_tv.devices WHERE revoked_at IS NULL) AS devices,
        (SELECT count(*)::int
         FROM millitop_tv.devices
         WHERE revoked_at IS NULL
           AND last_seen_at > now() - interval '90 seconds') AS online,
        (SELECT count(*)::int
         FROM millitop_tv.messages WHERE archived_at IS NULL) AS messages,
        (SELECT max(version)
         FROM millitop_tv.schema_migrations) AS schema_version
    `);

    res.json({ admin: req.admin, ...result.rows[0] });
  } catch (error) {
    next(error);
  }
});

app.get('/api/admin/households', async (req, res, next) => {
  try {
    const result = await pool.query(`
      SELECT h.id, h.name, h.created_at,
        count(d.id) FILTER (WHERE d.revoked_at IS NULL)::int AS devices
      FROM millitop_tv.households h
      LEFT JOIN millitop_tv.devices d ON d.household_id = h.id
      WHERE h.active = true
      GROUP BY h.id
      ORDER BY h.created_at DESC
    `);

    res.json(result.rows);
  } catch (error) {
    next(error);
  }
});

app.post('/api/admin/households', async (req, res, next) => {
  const name = req.body?.name;

  if (
    typeof name !== 'string' ||
    !name.trim() ||
    name.trim().length > 120
  ) {
    return res.status(400).json({
      error: 'Household name must contain 1–120 characters.'
    });
  }

  let connection;

  try {
    connection = await pool.connect();
    await connection.query('BEGIN');

    const result = await connection.query(
      `INSERT INTO millitop_tv.households (name, created_by)
       VALUES ($1, $2)
       RETURNING id, name, created_at`,
      [name.trim(), req.admin.id]
    );

    await connection.query(
      `INSERT INTO millitop_tv.audit_log
       (actor_user_id, action, entity_type, entity_id)
       VALUES ($1, 'household.created', 'household', $2)`,
      [req.admin.id, result.rows[0].id]
    );

    await connection.query('COMMIT');
    res.status(201).json(result.rows[0]);
  } catch (error) {
    if (connection) {
      await connection.query('ROLLBACK').catch(() => {});
    }
    next(error);
  } finally {
    connection?.release();
  }
});

registerDeviceRoutes(app, pool);

// Email + password sign-in for households (pairing codes keep working).
let accountAdmin;
const accountSettings = new AccountSettings(pool, new SettingsSealer(loadAccountSecret()));
const getAccountAdmin = () => {
  if (accountAdmin === undefined) {
    const key = serviceRoleKey();
    accountAdmin = key
      ? createClient(supabaseUrl, key, { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } })
      : null;
    if (!key) console.warn('Supabase service role key not configured: invites use sign-up and password resets are off.');
  }
  return accountAdmin;
};
registerAccountRoutes(app, pool, {
  authClient,
  adminClient: getAccountAdmin,
  // Email settings copied from Home Hub (secrets/smtp.json) come first.
  mailer: new AccountMailer({ loadSmtp: async () => smtpFromFile() ?? accountSettings.smtp().catch(() => null) }),
  settings: accountSettings,
  limiter: rateLimit,
  publicOrigin: process.env.PUBLIC_ORIGIN ?? 'https://tvadmin.millitop.net',
  homeHubUrl: process.env.HOMEHUB_PUBLIC_URL ?? 'https://hub.millitop.net',
  driveUrl: process.env.DRIVE_PUBLIC_URL ?? 'https://files.millitop.net'
});
// Who may use Home Hub, MILLITOP TV, Drive and Mavae (tvadmin decides; one sign-in for all of them).
const appAccess = new AppAccess({ pool, admin: getAccountAdmin });
registerAppAccessRoutes(app, { access: appAccess, limiter: rateLimit, driveKey: () => readDriveKey(), bridgeKey: readBridgeKey, sameKey: mavaeSameKey });
registerDriveCalendarRoutes(app, { limiter: rateLimit, driveKey: () => readDriveKey(), bridgeKey: readBridgeKey, sameKey: mavaeSameKey, access: appAccess, hubUrl: process.env.HOMEHUB_PUBLIC_URL ?? 'https://hub.millitop.net' });
registerPlaybackDiagnosticsRoutes(app, pool);
// Mavae's lessons: what the family teaches her, per household (both apps).
const mavaeLessonStore = new LessonStore(pool);
const mavaeLessonNotifier = new LessonNotifier({
  store: mavaeLessonStore,
  mailer: new AccountMailer({ loadSmtp: async () => smtpFromFile() ?? accountSettings.smtp().catch(() => null) }),
  compose: composeLessonDigest,
  publicOrigin: process.env.PUBLIC_ORIGIN ?? 'https://tvadmin.millitop.net'
});
mavaeLessonNotifier.start();
const mavaeLessons = registerMavaeLessonRoutes(app, {
  pool, store: mavaeLessonStore, notifier: mavaeLessonNotifier, limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey
});
// Mavae for MILLITOP Home Hub (Home Hub's server calls this with a shared key).
// Mavae in each person's own Drive. Off (with a warning) if its secret or table isn't set up.
let mavaeDrive = null;
try {
  mavaeDrive = {
    householdFor: query => mavaeLessonStore.householdFor(query),
    tools: createDriveTools({
      links: new DriveLinkStore(pool, new DriveSealer(loadAccountSecret())),
      client: new DriveClient(),
      pairings: new DrivePairings(),
      // Signed in with Supabase already? A one-time link for the same email lets Mavae link herself.
      signIn: async email => {
        const admin = getAccountAdmin();
        if (!admin) return null;
        const { data, error } = await admin.auth.admin.generateLink({ type: 'magiclink', email });
        const hash = data?.properties?.hashed_token;
        return !error && typeof hash === 'string' && hash ? hash : null;
      },
      // The journal is created further down; it is only used when someone asks for Drive.
      journal: (householdId, events) => mavaeJournal.store.addHub(householdId, events)
    })
  };
} catch (error) {
  console.warn(`Mavae Drive is off: ${error.message}`);
}
registerHubMavaeRoutes(app, { limiter: rateLimit, teach: mavaeLessons.hubTeach, lessonsFor: mavaeLessons.hubLessons, drive: mavaeDrive });
// Mavae's hands in the house (lights, TV, locks...) through Home Assistant.
registerHomeAssistantRoutes(app, { limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey });
// Mavae's ears: wake word, speech-to-text and voiceprints on the AI server.
const earsTickets = new EarsTickets();
registerEarsRoutes(app, {
  pool, tickets: earsTickets, limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey,
  householdFor: query => mavaeLessonStore.householdFor(query),
  householdProblem: query => mavaeLessonStore.householdProblem(query)
});
const mavaeVoice = new MavaeVoice();
registerMavaeVoiceRoutes(app, { pool, limiter: rateLimit, bridgeKey: readBridgeKey, driveKey: () => readDriveKey(), voice: mavaeVoice });
// Mavae the teacher and storyteller (Home Hub, TV app and Drive's Study section). Stories are
// voiced ahead by her expressive voice (mavae-voice-expressive on the AI server) when it is set up.
// Classes follow Ohio / HLC standards; without a book she researches the web for sources to cite.
const mavaeStudy = new StudyService({
  store: new PgStudyStore(pool), model: createStudyModel(),
  voice: { prepare: segments => mavaeVoice.prepare(segments), ready: segments => mavaeVoice.expressive() ? mavaeVoice.ready(segments) : null },
  search: studySearchEnabled() ? (query, options) => studyWebSearch(query, options) : null,
  // Homework due dates go on the student's Home Hub to-dos and the family calendar.
  hub: createStudyHub({ bridgeKey: readBridgeKey, access: appAccess })
});
registerMavaeStudyRoutes(app, {
  pool, limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey,
  householdFor: query => mavaeLessonStore.householdFor(query),
  study: mavaeStudy,
  access: appAccess
});
// Coach Mavae: trainer and nutrition coach for the Home Hub Fitness page.
registerMavaeCoachRoutes(app, { limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey, model: createStudyModel({ timeoutMs: 300000 }) });
// Mavae reads food ("2 eggs and toast", or a meal photo with MAVAE_VISION_MODEL) for Fitness food logging.
registerMavaeFoodRoutes(app, { limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey, model: createStudyModel(), vision: createVisionModel() });
// Courses whose lessons or lesson plans were still being written carry on after a restart.
setTimeout(() => mavaeStudy.resumeBuilds().catch(error => console.warn(`Course builds not resumed: ${error?.message ?? error}`)), 15000).unref?.();
app.use('/join', express.static(resolve('server/account-web'), { index: 'index.html', dotfiles: 'deny', maxAge: 0, setHeaders: noEdgeCache }));
const mavaeJournal = registerMavaeJournalRoutes(app, {
  pool, limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey,
  householdFor: query => mavaeLessonStore.householdFor(query)
});
// Every "now playing / stopped" report from a TV also goes into Mavae's journal.
app.post('/api/device/live-tv/playback', mavaeJournal.watchPlayback);
// Home Hub's TV pop-up: the household's Live TV channels (stream addresses only go to the Hub server).
registerHubTvRoutes(app, { pool, limiter: rateLimit, bridgeKey: readBridgeKey, sameKey: mavaeSameKey, householdFor: query => mavaeLessonStore.householdFor(query) });
// Game Day scores for the TV home screen and Live TV's sports schedule (the teams followed in Home Hub Fitness).
registerHubSportsRoutes(app, { pool, limiter: rateLimit, bridgeKey: readBridgeKey, hubUrl: process.env.HOMEHUB_PUBLIC_URL ?? 'https://hub.millitop.net' });
// Home Hub notifications and family calls in the TV app (the person = the TV profile's name).
registerHubCallRoutes(app, { pool, limiter: rateLimit, bridgeKey: readBridgeKey, hubUrl: process.env.HOMEHUB_PUBLIC_URL ?? 'https://hub.millitop.net' });
registerLiveTvRoutes(
  app,
  pool,
  rateLimit({
    windowMs: 60000,
    limit: 120,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  })
);
// Every subtitle downloaded once is kept here and reused by all devices.
// Both caches live in the database (millitop_tv.media-cache-schema.sql) so a
// redeploy loses nothing and every device reads the same copy through the API.
const mediaStores = createMediaStores(pool, {
  dir: '/tmp/mtv-media-cache-fallback',
  log: (message) => console.warn(message)
});
const subtitleLibrary = new SubtitleLibrary({
  store: mediaStores.subtitles,
  dailyBudget: Number.parseInt(process.env.SUBTITLE_DAILY_DOWNLOADS ?? '', 10) || 15
});
// Provider keys and the Jellyfin address are app-wide settings (database table
// millitop_tv.subtitle_settings, or the same-named environment variables).
const subtitleSettings = createSettingsReader(pool);
const jellyfinImporter = new JellyfinImporter({
  library: subtitleLibrary,
  log: (message) => console.warn(message)
});
startJellyfinSchedule({
  importer: jellyfinImporter,
  getSettings: async () => ({ ...process.env, ...(await subtitleSettings()) }),
  log: (message) => console.warn(message)
});
// Filled in once the stream proxy (registered further down) exists.
let subtitleHashProbe = null;
registerSubtitleRoutes(
  app,
  pool,
  rateLimit({
    windowMs: 60000,
    limit: 60,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  }),
  {
    authenticateDevice,
    library: subtitleLibrary,
    settings: async () => ({ ...process.env, ...(await subtitleSettings()) }),
    importer: jellyfinImporter,
    hashProbe: (url) => (subtitleHashProbe ? subtitleHashProbe(url) : Promise.resolve(null))
  }
);
registerMediaLibraryRoutes(
  app,
  pool,
  rateLimit({
    windowMs: 60000,
    limit: 120,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  })
);
registerTelemetryRoutes(app, {
  store: new PgTelemetryStore(pool),
  deviceLimit: rateLimit({
    windowMs: 60000,
    limit: 30,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  }),
  options: { retentionDays: Number(process.env.TELEMETRY_RETENTION_DAYS ?? 90) }
});
const dvr = registerDvrRoutes(app, {
  store: new PgDvrStore(pool),
  recorder: new DvrRecorder({
    storageDir: process.env.DVR_STORAGE_DIR ?? '/recordings',
    ffmpegPath: process.env.DVR_FFMPEG_PATH ?? 'ffmpeg',
    minFreeBytes: Number(process.env.DVR_MIN_FREE_GB ?? 5) * 1024 * 1024 * 1024
  }),
  signer: new DvrSigner(process.env.DVR_SIGNING_SECRET),
  deviceLimit: rateLimit({
    windowMs: 60000,
    limit: 120,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  }),
  options: {
    maxConcurrent: Number(process.env.DVR_MAX_CONCURRENT ?? 4),
    maxRecordingHours: Number(process.env.DVR_MAX_RECORDING_HOURS ?? 4)
  }
});
registerProfileSyncRoutes(app,pool,rateLimit({windowMs:60000,limit:90,keyGenerator:billingRateKey,standardHeaders:'draft-8',legacyHeaders:false}));
const tmdbDiscovery=new TmdbDiscovery();tmdbDiscovery.start();
registerCommunityRoutes(app,pool,rateLimit({windowMs:60000,limit:60,standardHeaders:'draft-8',legacyHeaders:false}),{discovery:tmdbDiscovery});
registerTmdbDiscoveryRoutes(app,tmdbDiscovery);

registerMessageRoutes(app, pool);
registerUpdateRoutes(app, pool);
registerAiRoutes(app, pool, { drive: mavaeDrive, mavaeAllowed: householdId => appAccess.devicesMavae(householdId) });
registerListeningSessionRoutes(
  app,
  pool,
  rateLimit({
    windowMs: 60000,
    limit: 120,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  }),
  { publicOrigin: process.env.PUBLIC_ORIGIN ?? null }
);
registerSoundRoutes(app, pool, rateLimit({windowMs:60000,limit:600,keyGenerator:billingRateKey,standardHeaders:'draft-8',legacyHeaders:false}));
registerBillingRoutes(app, pool, {device:rateLimit({windowMs:60000,limit:120,standardHeaders:'draft-8',legacyHeaders:false}),unlock:rateLimit({windowMs:900000,limit:10,keyGenerator:billingRateKey,standardHeaders:'draft-8',legacyHeaders:false})});
registerHouseholdControlRoutes(app, pool, {deviceLimit:rateLimit({windowMs:60000,limit:240,keyGenerator:billingRateKey,standardHeaders:'draft-8',legacyHeaders:false})});
registerWebAppRoutes(app, pool, rateLimit({windowMs:60000,limit:120,standardHeaders:'draft-8',legacyHeaders:false}));

// Same-origin relay so the browser build can reach IPTV providers and play their
// streams without CORS / mixed-content failures. Requires a device session.
const streamProxyStore = new PgDvrStore(pool);
const streamProxy = registerStreamProxyRoutes(app, {
  catalogCache: new CatalogCache({
    store: mediaStores.catalog,
    maxTotalBytes: 800 * 1024 * 1024,
    log: (message) => console.warn(message)
  }),
  authenticateDevice: (token) => streamProxyStore.authenticateDevice(token),
  isDeviceActive: async (deviceId) => {
    const result = await pool.query(
      `SELECT 1
       FROM millitop_tv.devices d
       JOIN millitop_tv.households h ON h.id = d.household_id
       WHERE d.id = $1 AND d.revoked_at IS NULL AND h.active = true`,
      [deviceId]
    );
    return result.rowCount > 0;
  },
  signer: new ProxySessionSigner(
    process.env.STREAM_PROXY_SECRET ?? process.env.DVR_SIGNING_SECRET
  ),
  limit: rateLimit({
    windowMs: 60000,
    limit: 60,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  }),
  streamLimit: rateLimit({
    windowMs: 60000,
    limit: 3000,
    standardHeaders: 'draft-8',
    legacyHeaders: false
  }),
  userAgent: process.env.STREAM_PROXY_USER_AGENT || undefined
});
subtitleHashProbe = streamProxy.hashProbe;

// Cloudflare must never keep its own copy of the app: a cached build means
// people keep getting an old version after a deploy. Browsers revalidate.
function noEdgeCache(res) {
  res.setHeader('Cache-Control', 'no-cache');
  res.setHeader('CDN-Cache-Control', 'no-store');
  res.setHeader('Cloudflare-CDN-Cache-Control', 'no-store');
}

// Flutter web build (see web-app/README.md). Needs wasm-unsafe-eval for
// CanvasKit and blob: for the HLS player's media source and workers.
const webAppCsp = [
  "default-src 'self'",
  "script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com",
  "style-src 'self' 'unsafe-inline'",
  "img-src 'self' data: blob: https:",
  "media-src 'self' blob:",
  // 127.0.0.1: the optional Millitop PC Agent on the viewer's own computer.
  "connect-src 'self' blob: data: https://fonts.gstatic.com https://www.gstatic.com http://127.0.0.1:47831 http://localhost:47831",
  // Moodist sleep sounds are shown inside the Sleep Mode panel.
  "frame-src https://sleep.millitop.net",
  "font-src 'self' data: https://fonts.gstatic.com",
  "worker-src 'self' blob:",
  "object-src 'none'",
  "base-uri 'self'",
  "frame-ancestors 'self'"
].join('; ');

app.use(
  '/app',
  (req, res, next) => {
    res.setHeader('Content-Security-Policy', webAppCsp);
    next();
  },
  express.static(resolve(process.env.WEB_APP_DIR ?? 'web-app'), {
    index: 'index.html',
    dotfiles: 'deny',
    maxAge: 0,
    setHeaders: noEdgeCache
  })
);

registerWatchPartyRoutes(app, pool, { publicOrigin: process.env.PUBLIC_ORIGIN ?? 'https://tvadmin.millitop.net' });

registerMoodistBridgeRoute(app);
app.use('/downloads', express.static('/releases', {index:false, dotfiles:'deny', redirect:false, maxAge:'1y', immutable:true}));

app.use('/api', (req, res) => {
  res.status(404).json({ error: 'API route not found.' });
});

app.use(express.static(resolve('dist'), {
  index: 'index.html',
  maxAge: 0
}));

app.use((error, req, res, next) => {
  const reference = randomUUID();
  const message = String(error?.message ?? 'Unknown error');
  const code = String(error?.code ?? '');
  const stackTop = String(error?.stack ?? '').split('\n').slice(0, 2).join(' | ');

  // Never log request bodies, credentials, or Authorization headers.
  console.error(
    `Request failed: ${reference}; ${req.method} ${req.originalUrl}; ${error?.name ?? 'Error'}; code=${code}; message=${message}; stack=${stackTop}`
  );

  if (!res.headersSent) {
    res.status(500).json({
      error: 'The request could not be completed.',
      reference
    });
  }
});

if (process.env.MILLITOP_AI_ENABLED === 'true') keepModelWarm();
const server = app.listen(3000, '0.0.0.0', () => {
  console.log('Millitop TV Dashboard listening on port 3000.');
});
attachEarsProxy(server, { tickets: earsTickets });

async function shutdown() {
  tmdbDiscovery.stop();
  // Finalize in-progress recordings before the database pool closes.
  await dvr.shutdown().catch(() => {});
  server.close(async () => {
    await pool.end();
    process.exit(0);
  });

  setTimeout(() => process.exit(1), 10000).unref();
}

process.on('SIGTERM', shutdown);
process.on('SIGINT', shutdown);
