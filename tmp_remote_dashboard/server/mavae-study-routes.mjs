// HTTP routes for Mavae's study service (mavae-study.mjs), one per front end.
// Every route works out who is asking, then calls study.run(who, action, args).
//
//   POST /api/hub/mavae/study            Home Hub server (x-hub-key) {member:{name,email,kind}, admin_emails, action, args}
//   POST /api/hub/mavae/study/upload     same key; raw file body; ?name=&audience=; member in x-mavae-member (base64 JSON)
//   POST /api/device/mavae/study         TV app (device credential) {profileId, profileName, action, args}
//   POST /api/device/mavae/study/upload  TV app; raw file body; ?profileId=&profileName=&name=&audience=
//   POST /api/drive/mavae/study          Drive server (x-drive-key) {user:{email,name}, action, args}
//   POST /api/drive/mavae/study/upload   Drive server; raw file body; ?name=&audience=; user in x-mavae-member
//   POST /api/drive/mavae/study/submit   Drive server; raw file body (handed-in work); ?assignmentId=&name=; user in x-mavae-member
//
// Action names and arguments are documented in mavae-study.mjs (ACTIONS).
import { createHash } from 'node:crypto';
import { readFileSync } from 'node:fs';
import express from 'express';
import { BookError, MAX_BOOK_BYTES } from './mavae-books.mjs';
import { ModelError } from './mavae-study-model.mjs';
import { StudyError } from './mavae-study.mjs';

export function readDriveKey({ env = process.env, read = readFileSync } = {}) {
  const explicit = env.DRIVE_BRIDGE_KEY?.trim();
  if (explicit) return explicit;
  try {
    return read('/run/secrets/drive_bridge_key', 'utf8').trim() || null;
  } catch {
    return null;
  }
}

const KINDS = new Set(['child', 'adult', 'admin']);

function memberFromHeader(req) {
  try {
    const raw = req.get('x-mavae-member');
    return raw ? JSON.parse(Buffer.from(raw, 'base64').toString('utf8')) : null;
  } catch {
    return null;
  }
}

export function registerMavaeStudyRoutes(app, {
  pool, study, limiter, bridgeKey, sameKey, householdFor, driveKey = readDriveKey, access = null, log = console
}) {
  const NO_MAVAE = 'Mavae isn\'t switched on for your account. Ask your household admin.';
  const limit = limiter({ windowMs: 60000, limit: 40, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Mavae is busy teaching. Try again in a moment.' } });
  const uploadLimit = limiter({ windowMs: 60 * 60000, limit: 30, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many books uploaded this hour.' } });
  const raw = express.raw({ type: () => true, limit: MAX_BOOK_BYTES + 1024 });

  const fail = (res, error) => {
    if (error instanceof StudyError || error instanceof BookError || error instanceof ModelError) {
      return res.status(error.status ?? 400).json({ error: error.message });
    }
    if (error?.type === 'entity.too.large') return res.status(413).json({ error: 'That file is too large (250 MB at most).' });
    log.error?.(`Mavae study failed: ${error?.name ?? 'Error'} ${error?.message ?? ''}`);
    return res.status(500).json({ error: 'Mavae couldn\'t finish that. Please try again.' });
  };

  const run = async (res, who, action, args) => {
    res.set('Cache-Control', 'no-store');
    try {
      res.json(await study.run(who, action, args));
    } catch (error) { fail(res, error); }
  };
  const upload = async (req, res, who) => {
    res.set('Cache-Control', 'no-store');
    try {
      if (!Buffer.isBuffer(req.body) || !req.body.length) throw new StudyError(400, 'No file was sent.');
      res.json(await study.addBook(who, { name: String(req.query.name ?? 'book').slice(0, 300), bytes: req.body, audience: req.query.audience }));
    } catch (error) { fail(res, error); }
  };

  // ------------------------------------------------------------ Home Hub
  async function hubWho(req, member, admins) {
    const key = bridgeKey();
    if (!key) throw new StudyError(503, 'Mavae for Home Hub is not set up yet (bridge key missing).');
    if (!sameKey(req.get('x-hub-key') ?? '', key)) throw new StudyError(401, 'Not allowed.');
    const email = String(member?.email ?? '').trim().toLowerCase();
    if (!email) throw new StudyError(400, 'Add an email to your Home Hub profile so Mavae can keep your classes and stories.');
    const householdId = await householdFor({ email, emails: Array.isArray(admins) ? admins.filter(e => typeof e === 'string').slice(0, 10) : [] });
    const kind = KINDS.has(member?.kind) ? member.kind : 'adult';
    if (access && !(await access.allows(email, 'mavae', { unknown: true }))) throw new StudyError(403, NO_MAVAE);
    return { householdId, email, name: String(member?.name ?? '').slice(0, 120), kind };
  }
  app.post('/api/hub/mavae/study', limit, async (req, res) => {
    let who;
    try { who = await hubWho(req, req.body?.member, req.body?.admin_emails); } catch (error) { return fail(res, error); }
    return run(res, who, String(req.body?.action ?? ''), req.body?.args);
  });
  app.post('/api/hub/mavae/study/upload', uploadLimit, raw, async (req, res) => {
    const member = memberFromHeader(req);
    let who;
    try { who = await hubWho(req, member, member?.admin_emails); } catch (error) { return fail(res, error); }
    return upload(req, res, who);
  });

  // ------------------------------------------------------------ TV app
  async function deviceWho(req, profileId, profileName) {
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!match) throw new StudyError(401, 'Device authentication required.');
    const id = Number(profileId);
    if (!Number.isSafeInteger(id) || id < 1 || id > 1000000) throw new StudyError(400, 'Invalid profile.');
    const r = await pool.query(`
      SELECT d.household_id FROM millitop_tv.device_credentials c
      JOIN millitop_tv.devices d ON d.id = c.device_id
      JOIN millitop_tv.households h ON h.id = d.household_id
      WHERE c.token_hash = $1 AND c.revoked_at IS NULL AND (c.expires_at IS NULL OR c.expires_at > now())
        AND d.revoked_at IS NULL AND h.active = true LIMIT 1`, [createHash('sha256').update(match[1]).digest('hex')]);
    if (!r.rowCount) throw new StudyError(401, 'Device credential is invalid or revoked.');
    if (access && !(await access.devicesMavae(r.rows[0].household_id))) throw new StudyError(403, 'Mavae isn\'t switched on for this household.');
    // Each TV profile is its own student, like Mavae in Drive.
    return { householdId: r.rows[0].household_id, email: `tv-profile-${id}@tv.invalid`, name: String(profileName ?? '').slice(0, 120), kind: 'adult' };
  }
  app.post('/api/device/mavae/study', limit, async (req, res) => {
    let who;
    try { who = await deviceWho(req, req.body?.profileId, req.body?.profileName); } catch (error) { return fail(res, error); }
    return run(res, who, String(req.body?.action ?? ''), req.body?.args);
  });
  app.post('/api/device/mavae/study/upload', uploadLimit, raw, async (req, res) => {
    let who;
    try { who = await deviceWho(req, req.query.profileId, req.query.profileName); } catch (error) { return fail(res, error); }
    return upload(req, res, who);
  });

  // ------------------------------------------------------------ Drive
  async function driveWho(req, user) {
    const key = driveKey();
    if (!key) throw new StudyError(503, 'Study for Drive is not set up yet (drive bridge key missing).');
    if (!sameKey(req.get('x-drive-key') ?? '', key)) throw new StudyError(401, 'Not allowed.');
    const email = String(user?.email ?? '').trim().toLowerCase();
    if (!email) throw new StudyError(400, 'Your Drive account needs an email address to use Study.');
    if (access && !(await access.allows(email, 'mavae'))) throw new StudyError(403, NO_MAVAE);
    const householdId = await householdFor({ email, emails: [email] });
    return { householdId, email, name: String(user?.name ?? '').slice(0, 120), kind: KINDS.has(user?.kind) ? user.kind : 'adult' };
  }
  app.post('/api/drive/mavae/study', limit, async (req, res) => {
    let who;
    try { who = await driveWho(req, req.body?.user); } catch (error) { return fail(res, error); }
    return run(res, who, String(req.body?.action ?? ''), req.body?.args);
  });
  app.post('/api/drive/mavae/study/upload', uploadLimit, raw, async (req, res) => {
    let who;
    try { who = await driveWho(req, memberFromHeader(req)); } catch (error) { return fail(res, error); }
    return upload(req, res, who);
  });
  // Work handed in as a file (uploaded, or picked from the person's Drive): read, then graded.
  app.post('/api/drive/mavae/study/submit', limit, raw, async (req, res) => {
    let who;
    try { who = await driveWho(req, memberFromHeader(req)); } catch (error) { return fail(res, error); }
    res.set('Cache-Control', 'no-store');
    try {
      if (!Buffer.isBuffer(req.body) || !req.body.length) throw new StudyError(400, 'No file was sent.');
      res.json(await study.submitFile(who, { assignmentId: String(req.query.assignmentId ?? ''), name: String(req.query.name ?? 'work').slice(0, 300), bytes: req.body }));
    } catch (error) { fail(res, error); }
  });
}
