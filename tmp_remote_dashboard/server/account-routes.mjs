// Household sign-in: email + password (Supabase Auth) as an alternative to
// pairing codes. A successful sign-in issues exactly the same device
// credential as /api/device/enroll, so everything after sign-in (profiles,
// sync, Live TV, billing) is unchanged. Pairing codes keep working.
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { INVITE_DAYS, RESET_HOURS, composeInvite, composeReset } from './account-mailer.mjs';

const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const deviceTokenPattern = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/;
const linkTokenPattern = /^[A-Za-z0-9_-]{43}$/;
const emailPattern = /^[^\s@]{1,64}@[^\s@]{1,255}\.[^\s@]{2,}$/;

export const digest = value => createHash('sha256').update(value).digest('hex');

export class AccountError extends Error {
  constructor(status, message, extra = {}) {
    super(message);
    this.status = status;
    this.extra = extra;
  }
}

export function normalizeEmail(value) {
  if (typeof value !== 'string') throw new AccountError(400, 'Enter an email address.');
  const email = value.trim().toLowerCase();
  if (email.length > 320 || !emailPattern.test(email)) throw new AccountError(400, 'Enter a valid email address.');
  return email;
}

export function checkPassword(value) {
  if (typeof value !== 'string' || value.length < 8) {
    throw new AccountError(400, 'Choose a password with at least 8 characters.');
  }
  if (value.length > 128) throw new AccountError(400, 'Passwords can be up to 128 characters.');
  return value;
}

export function optionalName(value) {
  if (value === undefined || value === null || value === '') return null;
  if (typeof value !== 'string') throw new AccountError(400, 'Enter a name.');
  const name = value.trim().replace(/\s+/g, ' ');
  if (!name) return null;
  if (name.length > 80) throw new AccountError(400, 'Names can be up to 80 characters.');
  return name;
}

function deviceName(value, fallback) {
  const name = typeof value === 'string' ? value.trim().replace(/\s+/g, ' ') : '';
  return (name || fallback).slice(0, 120);
}

/** Supabase reports an existing email in a few different shapes. */
export function isExistingUserError(error) {
  if (!error) return false;
  const code = String(error.code ?? '');
  return code === 'email_exists' || code === 'user_already_exists' ||
    /already (been )?registered|already exists/i.test(String(error.message ?? ''));
}

export function serviceRoleKey({ env = process.env, read = readFileSync } = {}) {
  const explicit = env.SUPABASE_SERVICE_ROLE_KEY?.trim();
  if (explicit) return explicit;
  try {
    return read('/run/secrets/supabase_service_role_key', 'utf8').trim() || null;
  } catch {
    return null;
  }
}

export function registerAccountRoutes(app, pool, {
  authClient,
  adminClient = null,
  mailer,
  settings,
  limiter,
  publicOrigin = 'https://tvadmin.millitop.net',
  homeHubUrl = 'https://hub.millitop.net',
  driveUrl = 'https://files.millitop.net',
  log = console
}) {
  const hub = String(homeHubUrl).replace(/\/+$/, '');
  const drive = String(driveUrl).replace(/\/+$/, '');
  const origin = String(publicOrigin).replace(/\/+$/, '');
  const appUrl = `${origin}/app/`;
  let schemaReady = false;

  const limits = {
    signIn: limiter({ windowMs: 15 * 60000, limit: 20, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many sign-in attempts. Try again in a few minutes.' } }),
    link: limiter({ windowMs: 15 * 60000, limit: 30, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many attempts. Try again in a few minutes.' } }),
    reset: limiter({ windowMs: 60 * 60000, limit: 10, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many reset requests. Try again later.' } }),
    device: limiter({ windowMs: 60000, limit: 60, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many requests. Try again shortly.' } })
  };

  async function ensureSchema() {
    if (schemaReady) return;
    const result = await pool.query(
      "SELECT to_regclass('millitop_tv.household_members') AS m, to_regclass('millitop_tv.device_sign_ins') AS d"
    );
    if (!result.rows[0].m || !result.rows[0].d) {
      throw new AccountError(503, 'Email sign-in is not set up on the server yet. Use a pairing code for now.');
    }
    schemaReady = true;
  }

  const wrap = handler => async (req, res, next) => {
    try {
      await ensureSchema();
      await handler(req, res);
    } catch (error) {
      if (error instanceof AccountError) {
        if (!res.headersSent) res.status(error.status).json({ error: error.message, ...error.extra });
        return;
      }
      // Missing tables or grants: say what to do instead of a generic 500.
      if (error?.code === '42P01' || error?.code === '42501') {
        schemaReady = false;
        log.error?.(`Account tables problem (${error.code}): ${error.message}`);
        if (!res.headersSent) {
          res.status(503).json({
            error: error.code === '42501'
              ? "The dashboard isn't allowed to use the sign-in tables yet. Run account-schema.sql again in the Supabase SQL Editor."
              : "The sign-in tables don't exist yet. Run account-schema.sql in the Supabase SQL Editor."
          });
        }
        return;
      }
      next(error);
    }
  };

  async function transaction(work) {
    const connection = await pool.connect();
    try {
      await connection.query('BEGIN');
      const result = await work(connection);
      await connection.query('COMMIT');
      return result;
    } catch (error) {
      await connection.query('ROLLBACK').catch(() => {});
      throw error;
    } finally {
      connection.release();
    }
  }

  async function authenticateDevice(req) {
    const match = deviceTokenPattern.exec(req.get('authorization') ?? '');
    if (!match) throw new AccountError(401, 'Device authentication required.');
    const result = await pool.query(
      `SELECT d.id AS device_id, d.household_id, h.name AS household_name,
              m.id AS member_id, m.email, m.display_name, m.role
       FROM millitop_tv.device_credentials c
       JOIN millitop_tv.devices d ON d.id = c.device_id
       JOIN millitop_tv.households h ON h.id = d.household_id
       LEFT JOIN millitop_tv.device_sign_ins s ON s.device_id = d.id
       LEFT JOIN millitop_tv.household_members m ON m.id = s.member_id AND m.removed_at IS NULL
       WHERE c.token_hash = $1 AND c.revoked_at IS NULL
         AND (c.expires_at IS NULL OR c.expires_at > now())
         AND d.revoked_at IS NULL AND h.active = true`,
      [digest(match[1])]
    );
    if (!result.rowCount) throw new AccountError(401, 'Device credential is invalid or revoked.');
    return result.rows[0];
  }

  async function requireOwner(req) {
    const device = await authenticateDevice(req);
    if (device.role !== 'owner') {
      throw new AccountError(403, 'Only the household owner can manage who signs in. Sign in with the owner email on this device first.');
    }
    return device;
  }

  // Home Hub is only for households an admin turned it on for (Mills-Roberts
  // and any others listed on the dashboard); everyone else never sees it.
  const uuidLike = value => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(value ?? ''));

  async function homeHubEnabled(householdId) {
    if (!householdId) return false;
    try {
      const r = await pool.query('SELECT homehub_enabled FROM millitop_tv.household_features WHERE household_id = $1', [householdId]);
      return r.rows[0]?.homehub_enabled === true;
    } catch {
      return false; // not set up yet
    }
  }

  async function audit(db, { userId = null, deviceId = null, action, type, id }) {
    await db.query(
      `INSERT INTO millitop_tv.audit_log (actor_user_id, actor_device_id, action, entity_type, entity_id)
       VALUES ($1, $2, $3, $4, $5)`,
      [userId, deviceId, action, type, id]
    );
  }

  // ------------------------------------------------------------ links/email
  async function createLink(db, memberId, kind, invitedByName) {
    await db.query(
      `UPDATE millitop_tv.household_invites SET revoked_at = now()
       WHERE member_id = $1 AND kind = $2 AND accepted_at IS NULL AND revoked_at IS NULL`,
      [memberId, kind]
    );
    const token = randomBytes(32).toString('base64url');
    const id = randomUUID();
    const lifetime = kind === 'invite' ? `${INVITE_DAYS} days` : `${RESET_HOURS} hours`;
    const inserted = await db.query(
      `INSERT INTO millitop_tv.household_invites (id, member_id, kind, token_hash, invited_by_name, expires_at)
       VALUES ($1, $2, $3, $4, $5, now() + $6::interval)
       RETURNING expires_at`,
      [id, memberId, kind, digest(`account-link:${token}`), invitedByName ?? null, lifetime]
    );
    return { id, token, expiresAt: inserted.rows[0].expires_at };
  }

  async function deliver(link, message, to) {
    const outcome = await mailer.send({ to, ...message }).catch(error => ({ delivered: false, error: String(error?.message ?? error) }));
    await pool.query(
      'UPDATE millitop_tv.household_invites SET email_sent = $2, email_error = $3 WHERE id = $1',
      [link.id, Boolean(outcome.delivered), outcome.delivered ? null : String(outcome.error ?? '').slice(0, 300)]
    ).catch(() => {});
    return outcome;
  }

  /** Sends (or re-sends) an invite; returns what the inviter sees. */
  async function sendInvite(member, householdName, invitedByName) {
    const link = await transaction(db => createLink(db, member.id, 'invite', invitedByName));
    const inviteUrl = `${origin}/join#invite=${link.token}`;
    const outcome = await deliver(link, composeInvite({
      name: member.display_name,
      householdName,
      invitedBy: invitedByName || 'Your household',
      inviteUrl,
      appUrl,
      owner: member.role === 'owner'
    }), member.email);
    return {
      emailSent: Boolean(outcome.delivered),
      emailError: outcome.delivered ? null : outcome.error ?? null,
      // Shown to the inviter so they can text it if email is not set up.
      inviteUrl,
      expiresAt: link.expiresAt
    };
  }

  async function addMember(householdId, { email, name, role, invitedByUser = null, invitedByAdmin = null, invitedByName, deviceId = null }) {
    const household = await pool.query('SELECT name FROM millitop_tv.households WHERE id = $1 AND active = true', [householdId]);
    if (!household.rowCount) throw new AccountError(404, 'Household not found.');
    const member = await transaction(async db => {
      const existing = await db.query(
        `SELECT id, role FROM millitop_tv.household_members
         WHERE household_id = $1 AND email = $2 AND removed_at IS NULL FOR UPDATE`,
        [householdId, email]
      );
      if (existing.rowCount) {
        throw new AccountError(409, 'That email is already part of this household. Use "Send again" to resend the invite.');
      }
      if (role === 'owner') {
        // Only one owner: the current owner becomes a regular member.
        await db.query(
          `UPDATE millitop_tv.household_members SET role = 'member'
           WHERE household_id = $1 AND role = 'owner' AND removed_at IS NULL`,
          [householdId]
        );
      }
      const id = randomUUID();
      const row = await db.query(
        `INSERT INTO millitop_tv.household_members
           (id, household_id, email, display_name, role, invited_by_user, invited_by_admin)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         RETURNING id, email, display_name, role`,
        [id, householdId, email, name, role, invitedByUser, invitedByAdmin]
      );
      await audit(db, { userId: invitedByAdmin, deviceId, action: 'member.invited', type: 'household_member', id });
      return row.rows[0];
    });
    const invite = await sendInvite(member, household.rows[0].name, invitedByName);
    return { member: { id: member.id, email: member.email, name: member.display_name, role: member.role, status: 'invited' }, ...invite };
  }

  async function removeMember(memberId, { householdId = null, userId = null, deviceId = null }) {
    return transaction(async db => {
      const found = await db.query(
        `SELECT id, household_id FROM millitop_tv.household_members
         WHERE id = $1 AND removed_at IS NULL ${householdId ? 'AND household_id = $2' : ''} FOR UPDATE`,
        householdId ? [memberId, householdId] : [memberId]
      );
      if (!found.rowCount) throw new AccountError(404, 'That person is not part of this household.');
      await db.query('UPDATE millitop_tv.household_members SET removed_at = now() WHERE id = $1', [memberId]);
      await db.query(
        `UPDATE millitop_tv.household_invites SET revoked_at = now()
         WHERE member_id = $1 AND accepted_at IS NULL AND revoked_at IS NULL`,
        [memberId]
      );
      // Sign them out everywhere they signed in.
      const devices = await db.query(
        `UPDATE millitop_tv.devices d SET revoked_at = COALESCE(d.revoked_at, now())
         FROM millitop_tv.device_sign_ins s
         WHERE s.device_id = d.id AND s.member_id = $1 AND d.revoked_at IS NULL
         RETURNING d.id`,
        [memberId]
      );
      for (const row of devices.rows) {
        await db.query(
          'UPDATE millitop_tv.device_credentials SET revoked_at = COALESCE(revoked_at, now()) WHERE device_id = $1',
          [row.id]
        );
      }
      await audit(db, { userId, deviceId, action: 'member.removed', type: 'household_member', id: memberId });
      return { removed: true, signedOutDevices: devices.rowCount };
    });
  }

  async function listMembers(householdId) {
    const result = await pool.query(
      `SELECT m.id, m.email, m.display_name, m.role, m.created_at, m.accepted_at,
              i.expires_at AS invite_expires_at, i.created_at AS invite_sent_at,
              i.email_sent, i.email_error,
              (SELECT count(*)::int FROM millitop_tv.device_sign_ins s
                 JOIN millitop_tv.devices d ON d.id = s.device_id
                WHERE s.member_id = m.id AND d.revoked_at IS NULL) AS devices
       FROM millitop_tv.household_members m
       LEFT JOIN LATERAL (
         SELECT expires_at, created_at, email_sent, email_error
         FROM millitop_tv.household_invites
         WHERE member_id = m.id AND kind = 'invite' AND revoked_at IS NULL
         ORDER BY created_at DESC LIMIT 1
       ) i ON true
       WHERE m.household_id = $1 AND m.removed_at IS NULL
       ORDER BY (m.role = 'owner') DESC, m.created_at`,
      [householdId]
    );
    return result.rows.map(row => ({
      id: row.id,
      email: row.email,
      name: row.display_name,
      role: row.role,
      status: row.accepted_at ? 'active'
        : row.invite_expires_at && new Date(row.invite_expires_at) > new Date() ? 'invited' : 'expired',
      acceptedAt: row.accepted_at,
      invitedAt: row.invite_sent_at ?? row.created_at,
      inviteExpiresAt: row.invite_expires_at,
      emailSent: row.email_sent ?? false,
      emailError: row.email_error ?? null,
      devices: row.devices
    }));
  }

  async function memberForResend(memberId, householdId = null) {
    const result = await pool.query(
      `SELECT m.id, m.email, m.display_name, m.role, m.accepted_at, h.name AS household_name
       FROM millitop_tv.household_members m
       JOIN millitop_tv.households h ON h.id = m.household_id
       WHERE m.id = $1 AND m.removed_at IS NULL ${householdId ? 'AND m.household_id = $2' : ''}`,
      householdId ? [memberId, householdId] : [memberId]
    );
    if (!result.rowCount) throw new AccountError(404, 'That person is not part of this household.');
    const member = result.rows[0];
    if (member.accepted_at) throw new AccountError(409, 'They already joined. They can use "Forgot password" on the sign-in screen if needed.');
    return member;
  }

  /// Issues a device credential for a Supabase user who belongs to a
  /// household (sign-in with password, or a one-time link from Home Hub).
  async function issueDeviceForUser(req, res, user, email) {
    const data = { user };
    const memberships = await pool.query(
      `SELECT m.id, m.household_id, m.role, m.display_name, h.name AS household_name
       FROM millitop_tv.household_members m
       JOIN millitop_tv.households h ON h.id = m.household_id
       WHERE m.user_id = $1 AND m.removed_at IS NULL AND m.accepted_at IS NOT NULL AND h.active = true
       ORDER BY (m.role = 'owner') DESC, h.name`,
      [data.user.id]
    );
    if (!memberships.rowCount) {
      throw new AccountError(403, "This email isn't part of a MILLITOP TV household yet. Ask your household owner to invite you.");
    }
    const requested = req.body?.householdId;
    let chosen = memberships.rows[0];
    if (memberships.rowCount > 1) {
      chosen = memberships.rows.find(row => row.household_id === requested);
      if (!chosen) {
        return res.json({
          chooseHousehold: memberships.rows.map(row => ({ id: row.household_id, name: row.household_name, role: row.role }))
        });
      }
    }

    const result = await transaction(async db => {
      const deviceId = randomUUID();
      const token = `mtv_${randomBytes(32).toString('base64url')}`;
      // e.g. "Mike's Windows PC", so the dashboard shows whose device it is.
      const who = (chosen.display_name || email.split('@')[0]).split(' ')[0];
      const kind = deviceName(req.body?.deviceName, 'device');
      const name = deviceName(`${who}'s ${kind}`, `${who}'s device`);
      await db.query('INSERT INTO millitop_tv.devices (id, household_id, name) VALUES ($1, $2, $3)', [deviceId, chosen.household_id, name]);
      await db.query('INSERT INTO millitop_tv.device_credentials (device_id, token_hash) VALUES ($1, $2)', [deviceId, digest(token)]);
      await db.query('INSERT INTO millitop_tv.device_sign_ins (device_id, member_id) VALUES ($1, $2)', [deviceId, chosen.id]);
      await audit(db, { deviceId, action: 'device.signed_in', type: 'device', id: deviceId });
      return { deviceId, token, name };
    });

    res.status(201).json({
      deviceId: result.deviceId,
      deviceName: result.name,
      householdId: chosen.household_id,
      householdName: chosen.household_name,
      deviceToken: result.token,
      heartbeatIntervalSeconds: 30,
      member: { email, name: chosen.display_name, role: chosen.role },
      homeHub: await homeHubEnabled(chosen.household_id)
    });
  }

  // ------------------------------------------------------------ sign-in
  app.post('/api/device/sign-in', limits.signIn, wrap(async (req, res) => {
    const email = normalizeEmail(req.body?.email);
    const password = req.body?.password;
    if (typeof password !== 'string' || !password || password.length > 4096) {
      throw new AccountError(400, 'Enter your email and password.');
    }
    const { data, error } = await authClient().auth.signInWithPassword({ email, password });
    if (error || !data?.user) {
      if (String(error?.code ?? '') === 'email_not_confirmed') {
        throw new AccountError(401, 'Confirm your email first, then sign in.');
      }
      throw new AccountError(401, 'That email and password did not match. Check them and try again.');
    }

    return issueDeviceForUser(req, res, data.user, email);
  }));

  // ------------------------------------------------------------ Home Hub
  // Both apps sign people in with the same Supabase accounts. A one-time
  // Supabase sign-in link (token hash only, never a password or session)
  // carries the person across:
  //   MILLITOP -> Home Hub: /api/device/homehub/handoff, Home Hub redeems it.
  //   Home Hub -> MILLITOP: Home Hub makes one; /api/account/sso redeems it.
  async function oneTimeLink(email) {
    const admin = adminClient();
    if (!admin) return null;
    const { data, error } = await admin.auth.admin.generateLink({ type: 'magiclink', email });
    const hash = data?.properties?.hashed_token;
    if (error || typeof hash !== 'string' || !hash) {
      log.warn?.(`Home Hub link could not be made: ${error?.message ?? 'no token'}`);
      return null;
    }
    return hash;
  }

  app.post('/api/device/homehub/handoff', limits.device, wrap(async (req, res) => {
    const device = await authenticateDevice(req);
    const page = typeof req.body?.page === 'string' && /^\/[A-Za-z0-9/_-]{0,80}$/.test(req.body.page)
      ? req.body.page
      : '/';
    const plain = `${hub}${page}`;
    if (!(await homeHubEnabled(device.household_id))) {
      return res.status(403).json({ error: "Home Hub isn't part of this household." });
    }
    if (!device.member_id || !device.email) {
      return res.json({ url: plain, signedIn: false, reason: 'This device is not signed in with an email.' });
    }
    const hash = await oneTimeLink(device.email);
    if (!hash) return res.json({ url: plain, signedIn: false, reason: 'One-time sign-in is not available right now.' });
    await audit(pool, { deviceId: device.device_id, action: 'homehub.handoff', type: 'device', id: device.device_id });
    res.json({
      url: `${hub}/auth/handoff#token_hash=${encodeURIComponent(hash)}&next=${encodeURIComponent(page)}`,
      signedIn: true
    });
  }));

  // MILLITOP -> Drive: the same one-time link, redeemed by Drive's /login?sso=.
  app.post('/api/device/drive/handoff', limits.device, wrap(async (req, res) => {
    const device = await authenticateDevice(req);
    const page = typeof req.body?.page === 'string' && /^\/[A-Za-z0-9/_-]{0,80}$/.test(req.body.page)
      ? req.body.page
      : '/files/';
    const plain = `${drive}/login?redirect=${encodeURIComponent(page)}`;
    if (!device.member_id || !device.email) {
      return res.json({ url: plain, signedIn: false, reason: 'This device is not signed in with an email.' });
    }
    const hash = await oneTimeLink(device.email);
    if (!hash) return res.json({ url: plain, signedIn: false, reason: 'One-time sign-in is not available right now.' });
    await audit(pool, { deviceId: device.device_id, action: 'drive.handoff', type: 'device', id: device.device_id });
    res.json({ url: `${drive}/login?sso=${encodeURIComponent(hash)}&redirect=${encodeURIComponent(page)}`, signedIn: true });
  }));

  app.post('/api/account/sso', limits.signIn, wrap(async (req, res) => {
    const tokenHash = req.body?.tokenHash;
    if (typeof tokenHash !== 'string' || !/^[A-Za-z0-9_-]{16,200}$/.test(tokenHash)) {
      throw new AccountError(400, 'That sign-in link is not valid. Sign in with your email and password.');
    }
    const { data, error } = await authClient().auth.verifyOtp({ type: 'magiclink', token_hash: tokenHash });
    if (error || !data?.user?.email) {
      throw new AccountError(401, 'That sign-in link has expired or was already used. Sign in with your email and password.');
    }
    return issueDeviceForUser(req, res, data.user, String(data.user.email).toLowerCase());
  }));

  app.post('/api/account/password-reset', limits.reset, wrap(async (req, res) => {
    const email = normalizeEmail(req.body?.email);
    const generic = { sent: true, message: 'If that email belongs to a MILLITOP TV account, a reset link is on its way.' };
    const found = await pool.query(
      `SELECT m.id, m.email, m.display_name, m.role, m.user_id, m.accepted_at, h.name AS household_name
       FROM millitop_tv.household_members m
       JOIN millitop_tv.households h ON h.id = m.household_id AND h.active = true
       WHERE m.email = $1 AND m.removed_at IS NULL
       ORDER BY m.accepted_at DESC NULLS LAST LIMIT 1`,
      [email]
    );
    const member = found.rows[0];
    if (!member) return res.json(generic);
    if (!member.accepted_at) {
      // Never finished joining: a fresh invite is the right link.
      await sendInvite(member, member.household_name, null);
      return res.json(generic);
    }
    if (!adminClient()) {
      log.warn?.('Password reset requested but the Supabase service role key is not configured.');
      return res.json(generic);
    }
    const link = await transaction(db => createLink(db, member.id, 'reset', null));
    await deliver(link, composeReset({ name: member.display_name, resetUrl: `${origin}/join#reset=${link.token}` }), member.email);
    res.json(generic);
  }));

  async function findLink(token) {
    if (typeof token !== 'string' || !linkTokenPattern.test(token)) {
      throw new AccountError(404, 'This link is not valid. Check that you copied all of it.');
    }
    const result = await pool.query(
      `SELECT i.id, i.kind, i.expires_at, i.accepted_at, i.revoked_at, i.invited_by_name,
              m.id AS member_id, m.email, m.display_name, m.role, m.user_id, m.removed_at,
              h.name AS household_name
       FROM millitop_tv.household_invites i
       JOIN millitop_tv.household_members m ON m.id = i.member_id
       JOIN millitop_tv.households h ON h.id = m.household_id
       WHERE i.token_hash = $1`,
      [digest(`account-link:${token}`)]
    );
    const link = result.rows[0];
    if (!link || link.removed_at) throw new AccountError(404, 'This link is no longer valid.');
    if (link.revoked_at) throw new AccountError(410, 'A newer email was sent. Please use the most recent one.');
    if (link.accepted_at) {
      throw new AccountError(410, link.kind === 'invite'
        ? 'This invite was already used. Open MILLITOP TV and sign in with your email and password.'
        : 'This reset link was already used. Sign in with your new password.');
    }
    if (new Date(link.expires_at) <= new Date()) {
      throw new AccountError(410, link.kind === 'invite'
        ? 'This invite has expired. Ask the person who invited you to send a new one.'
        : 'This reset link has expired. Use "Forgot password" again on the sign-in screen.');
    }
    return link;
  }

  app.get('/api/account/link/:token', limits.link, wrap(async (req, res) => {
    const link = await findLink(req.params.token);
    res.json({
      kind: link.kind,
      email: link.email,
      name: link.display_name,
      role: link.role,
      householdName: link.household_name,
      invitedBy: link.invited_by_name,
      appUrl
    });
  }));

  app.post('/api/account/link/:token', limits.link, wrap(async (req, res) => {
    const link = await findLink(req.params.token);
    const password = checkPassword(req.body?.password);
    const name = optionalName(req.body?.name);
    let userId = link.user_id;
    const admin = adminClient();

    if (link.kind === 'reset') {
      if (!admin || !userId) throw new AccountError(503, 'Password resets are not available right now. Ask your household owner for help.');
      const { error } = await admin.auth.admin.updateUserById(userId, { password });
      if (error) throw new AccountError(400, error.message || 'That password could not be saved.');
    } else if (req.body?.existingAccount === true) {
      // Joining with a MILLITOP/Supabase account that already exists.
      const { data, error } = await authClient().auth.signInWithPassword({ email: link.email, password });
      if (error || !data?.user) throw new AccountError(401, 'That is not the current password for this email. Try again, or use "Forgot password" after joining.', { existingAccount: true });
      userId = data.user.id;
    } else if (admin) {
      const { data, error } = await admin.auth.admin.createUser({ email: link.email, password, email_confirm: true });
      if (isExistingUserError(error)) {
        throw new AccountError(409, 'This email already has an account. Enter its current password to join.', { existingAccount: true });
      }
      if (error || !data?.user) throw new AccountError(400, error?.message || 'Your account could not be created.');
      userId = data.user.id;
    } else {
      const { data, error } = await authClient().auth.signUp({ email: link.email, password });
      if (isExistingUserError(error) || (data?.user && Array.isArray(data.user.identities) && !data.user.identities.length)) {
        throw new AccountError(409, 'This email already has an account. Enter its current password to join.', { existingAccount: true });
      }
      if (error || !data?.user) throw new AccountError(400, error?.message || 'Your account could not be created.');
      userId = data.user.id;
    }

    await transaction(async db => {
      await db.query(
        `UPDATE millitop_tv.household_members
         SET user_id = $2, accepted_at = COALESCE(accepted_at, now()), display_name = COALESCE($3, display_name)
         WHERE id = $1`,
        [link.member_id, userId, name]
      );
      await db.query('UPDATE millitop_tv.household_invites SET accepted_at = now() WHERE id = $1', [link.id]);
      await db.query(
        `UPDATE millitop_tv.household_invites SET revoked_at = now()
         WHERE member_id = $1 AND kind = $2 AND id <> $3 AND accepted_at IS NULL AND revoked_at IS NULL`,
        [link.member_id, link.kind, link.id]
      );
      await audit(db, { userId, action: link.kind === 'invite' ? 'member.joined' : 'member.password_reset', type: 'household_member', id: link.member_id });
    });

    res.json({ done: true, kind: link.kind, email: link.email, householdName: link.household_name, appUrl });
  }));

  // ------------------------------------------------------------ device: account
  // GET for browsers, POST for the app's device client.
  app.post('/api/device/account', limits.device, (req, res, next) => accountInfo(req, res, next));
  app.get('/api/device/account', limits.device, (req, res, next) => accountInfo(req, res, next));
  const accountInfo = wrap(async (req, res) => {
    const device = await authenticateDevice(req);
    const signedIn = Boolean(device.member_id);
    res.json({
      signedIn,
      household: { id: device.household_id, name: device.household_name },
      member: signedIn ? { id: device.member_id, email: device.email, name: device.display_name, role: device.role } : null,
      members: device.role === 'owner' ? await listMembers(device.household_id) : null,
      emailConfigured: device.role === 'owner' ? await mailer.configured() : null,
      homeHub: await homeHubEnabled(device.household_id)
    });
  });

  app.post('/api/device/account/members', limits.device, wrap(async (req, res) => {
    const owner = await requireOwner(req);
    const result = await addMember(owner.household_id, {
      email: normalizeEmail(req.body?.email),
      name: optionalName(req.body?.name),
      role: 'member',
      invitedByName: owner.display_name || owner.email,
      deviceId: owner.device_id
    });
    res.status(201).json(result);
  }));

  app.post('/api/device/account/members/:id/resend', limits.device, wrap(async (req, res) => {
    const owner = await requireOwner(req);
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid member.');
    const member = await memberForResend(req.params.id, owner.household_id);
    res.json(await sendInvite(member, member.household_name, owner.display_name || owner.email));
  }));

  app.post('/api/device/account/members/:id/remove', limits.device, wrap(async (req, res) => {
    const owner = await requireOwner(req);
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid member.');
    if (req.params.id === owner.member_id) throw new AccountError(400, "You can't remove yourself as the owner. Choose Make owner on someone else first.");
    res.json(await removeMember(req.params.id, { householdId: owner.household_id, deviceId: owner.device_id }));
  }));

  // The owner hands the household over to another member who has already joined.
  // They become a regular member and the chosen person becomes the owner.
  app.post('/api/device/account/members/:id/make-owner', limits.device, wrap(async (req, res) => {
    const owner = await requireOwner(req);
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid member.');
    if (req.params.id === owner.member_id) throw new AccountError(400, 'You are already the owner.');
    await transaction(async db => {
      const found = await db.query(
        `SELECT id, accepted_at FROM millitop_tv.household_members
         WHERE id = $1 AND household_id = $2 AND removed_at IS NULL FOR UPDATE`,
        [req.params.id, owner.household_id]
      );
      if (!found.rowCount) throw new AccountError(404, 'That person is not part of this household.');
      if (!found.rows[0].accepted_at) throw new AccountError(409, 'They have not joined yet. They can become the owner after they sign up.');
      await db.query(
        `UPDATE millitop_tv.household_members SET role = 'member'
         WHERE household_id = $1 AND role = 'owner' AND removed_at IS NULL`,
        [owner.household_id]
      );
      await db.query("UPDATE millitop_tv.household_members SET role = 'owner' WHERE id = $1", [req.params.id]);
      await audit(db, { deviceId: owner.device_id, action: 'member.made_owner', type: 'household_member', id: req.params.id });
    });
    res.json({ owner: true });
  }));

  app.post('/api/device/account/sign-out', limits.device, wrap(async (req, res) => {
    const device = await authenticateDevice(req);
    await transaction(async db => {
      await db.query('UPDATE millitop_tv.devices SET revoked_at = COALESCE(revoked_at, now()) WHERE id = $1', [device.device_id]);
      await db.query('UPDATE millitop_tv.device_credentials SET revoked_at = COALESCE(revoked_at, now()) WHERE device_id = $1', [device.device_id]);
      await audit(db, { deviceId: device.device_id, action: 'device.signed_out', type: 'device', id: device.device_id });
    });
    res.json({ signedOut: true });
  }));

  // ------------------------------------------------------------ admin
  // (/api/admin/* is already behind requireAdmin in index.mjs.)
  // Dashboard: turn Home Hub on or off for a household.
  app.get('/api/admin/households/:id/features', async (req, res) => {
    if (!uuidLike(req.params.id)) return res.status(400).json({ error: 'Unknown household.' });
    res.json({ homeHub: await homeHubEnabled(req.params.id) });
  });
  app.post('/api/admin/households/:id/features', async (req, res) => {
    if (!uuidLike(req.params.id)) return res.status(400).json({ error: 'Unknown household.' });
    try {
      await pool.query(
        `INSERT INTO millitop_tv.household_features (household_id, homehub_enabled, updated_by, updated_at)
         VALUES ($1, $2, $3, now())
         ON CONFLICT (household_id) DO UPDATE SET homehub_enabled = EXCLUDED.homehub_enabled, updated_by = EXCLUDED.updated_by, updated_at = now()`,
        [req.params.id, req.body?.homeHub === true, req.admin?.email ?? 'dashboard']);
      res.json({ homeHub: req.body?.homeHub === true });
    } catch (error) {
      if (['42P01', '42501'].includes(error?.code)) {
        return res.status(503).json({ error: 'Run account-schema.sql again (it adds the household settings table).' });
      }
      res.status(500).json({ error: 'Could not save.' });
    }
  });

  app.get('/api/admin/accounts/status', async (req, res, next) => {
    try {
      let ready = true;
      let schemaProblem = null;
      try {
        await ensureSchema();
        // Tables exist; make sure the dashboard may write to them.
        const grants = await pool.query(
          `SELECT bool_and(has_table_privilege(t, 'INSERT')) AS ok
           FROM unnest(ARRAY['millitop_tv.household_members','millitop_tv.household_invites','millitop_tv.device_sign_ins']) AS t`
        );
        // Row-level security is on, so each table also needs its access rule.
        const policies = await pool.query(
          `SELECT count(DISTINCT tablename)::int AS n FROM pg_policies
           WHERE schemaname = 'millitop_tv'
             AND tablename IN ('household_members','household_invites','device_sign_ins','account_settings')`
        );
        if (!grants.rows[0].ok || policies.rows[0].n < 4) {
          ready = false;
          schemaProblem = "The sign-in tables exist but the dashboard can't write to them. Run account-schema.sql again in the Supabase SQL Editor.";
        }
      } catch (error) {
        ready = false;
        schemaProblem = error instanceof AccountError ? "The sign-in tables don't exist yet. Run account-schema.sql in the Supabase SQL Editor." : String(error?.message ?? error);
      }
      const smtp = await mailer.describe();
      res.json({
        schemaReady: ready,
        schemaProblem,
        serviceKeyConfigured: Boolean(adminClient()),
        smtp
      });
    } catch (error) {
      next(error);
    }
  });

  app.get('/api/admin/households/:id/members', wrap(async (req, res) => {
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid household.');
    res.json(await listMembers(req.params.id));
  }));

  app.post('/api/admin/households/:id/members', wrap(async (req, res) => {
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid household.');
    const role = req.body?.role === 'owner' ? 'owner' : 'member';
    res.status(201).json(await addMember(req.params.id, {
      email: normalizeEmail(req.body?.email),
      name: optionalName(req.body?.name),
      role,
      invitedByAdmin: req.admin.id,
      invitedByName: 'MILLITOP TV'
    }));
  }));

  app.post('/api/admin/members/:id/resend', wrap(async (req, res) => {
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid member.');
    const member = await memberForResend(req.params.id);
    res.json(await sendInvite(member, member.household_name, 'MILLITOP TV'));
  }));

  app.post('/api/admin/members/:id/remove', wrap(async (req, res) => {
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid member.');
    res.json(await removeMember(req.params.id, { userId: req.admin.id }));
  }));

  app.post('/api/admin/members/:id/make-owner', wrap(async (req, res) => {
    if (!uuidPattern.test(req.params.id)) throw new AccountError(400, 'Invalid member.');
    await transaction(async db => {
      const found = await db.query(
        'SELECT household_id FROM millitop_tv.household_members WHERE id = $1 AND removed_at IS NULL FOR UPDATE',
        [req.params.id]
      );
      if (!found.rowCount) throw new AccountError(404, 'That person is not part of this household.');
      await db.query(
        `UPDATE millitop_tv.household_members SET role = 'member'
         WHERE household_id = $1 AND role = 'owner' AND removed_at IS NULL`,
        [found.rows[0].household_id]
      );
      await db.query("UPDATE millitop_tv.household_members SET role = 'owner' WHERE id = $1", [req.params.id]);
      await audit(db, { userId: req.admin.id, action: 'member.made_owner', type: 'household_member', id: req.params.id });
    });
    res.json({ owner: true });
  }));

  app.put('/api/admin/accounts/smtp', wrap(async (req, res) => {
    const value = smtpSettings(req.body);
    const { password, ...stored } = value;
    await settings.write('smtp', stored, req.body?.clearPassword === true ? null : password, req.admin.id);
    res.json({ saved: true });
  }));

  app.post('/api/admin/accounts/smtp/test', wrap(async (req, res) => {
    const to = normalizeEmail(req.body?.to ?? req.admin.email);
    const outcome = await mailer.send({
      to,
      subject: 'MILLITOP TV email test',
      text: 'Email is working. Household invites and password resets will be sent from this address.',
      html: '<p style="font-family:Segoe UI,Arial,sans-serif">Email is working. Household invites and password resets will be sent from this address.</p>'
    });
    if (!outcome.delivered) throw new AccountError(400, outcome.error || 'The test email could not be sent.');
    res.json({ sent: true, to });
  }));
}

export function smtpSettings(value) {
  if (typeof value !== 'object' || value === null) throw new AccountError(400, 'SMTP settings are required.');
  const security = ['ssl', 'starttls', 'none'].includes(value.security) ? value.security : null;
  if (!security) throw new AccountError(400, 'Choose SSL/TLS, STARTTLS or none.');
  const host = typeof value.host === 'string' ? value.host.trim() : '';
  if (!host || host.length > 253 || /\s/.test(host)) throw new AccountError(400, 'Enter the SMTP server name.');
  const port = Number(value.port);
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new AccountError(400, 'Enter an SMTP port between 1 and 65535.');
  const username = typeof value.username === 'string' && value.username.trim() ? value.username.trim().slice(0, 320) : null;
  let password;
  if (typeof value.password === 'string' && value.password !== '') {
    if (value.password.length > 1024) throw new AccountError(400, 'The SMTP password is too long.');
    password = value.password;
  }
  const fromName = typeof value.fromName === 'string' && value.fromName.trim() ? value.fromName.trim().slice(0, 80) : 'MILLITOP TV';
  return {
    enabled: value.enabled !== false,
    host,
    port,
    security,
    username,
    password,
    fromEmail: normalizeEmail(value.fromEmail),
    fromName,
    replyTo: value.replyTo ? normalizeEmail(value.replyTo) : null
  };
}
