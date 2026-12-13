// Per-household service controls: payment lockdown and optional features.
// Everything is stored in the database so it follows the household to every
// device. Devices ask `POST /api/device/service/access`; admins change it with
// `PUT /api/admin/households/:id/controls`.
import { createHash } from 'node:crypto';

export const FEATURES = ['music', 'youtube', 'podcasts'];
const MAX_REASON = 300;
const DEFAULT_REASON = 'Your account is past due. Open Account to pay and restore access.';

const tokenHash = token => createHash('sha256').update(token).digest('hex');

class ControlError extends Error {
  constructor(message, status = 400) { super(message); this.status = status; }
}

export function normalizeFeatures(input) {
  const out = {};
  for (const name of FEATURES) out[name] = input?.[name] === true;
  return out;
}

function shape(row) {
  const locked = row?.locked === true;
  const reason = String(row?.lock_reason ?? '').trim();
  return {
    locked,
    reason: locked ? (reason || DEFAULT_REASON) : '',
    features: normalizeFeatures(row?.features),
    lockedAt: row?.locked_at ? new Date(row.locked_at).toISOString() : null,
    updatedAt: row?.updated_at ? new Date(row.updated_at).toISOString() : null,
    updatedBy: row?.updated_by ?? ''
  };
}

export class HouseholdControls {
  constructor(pool) { this.pool = pool; }

  async get(householdId) {
    const r = await this.pool.query('SELECT * FROM millitop_tv.household_controls WHERE household_id=$1', [householdId]);
    return shape(r.rows[0]);
  }

  async identify(authorization) {
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(authorization ?? '');
    if (!match) throw new ControlError('Device authentication required.', 401);
    const r = await this.pool.query(
      `SELECT d.household_id FROM millitop_tv.device_credentials k
         JOIN millitop_tv.devices d ON d.id=k.device_id
         JOIN millitop_tv.households h ON h.id=d.household_id
        WHERE k.token_hash=$1 AND k.revoked_at IS NULL AND (k.expires_at IS NULL OR k.expires_at>now())
          AND d.revoked_at IS NULL AND h.active`, [tokenHash(match[1])]);
    if (!r.rowCount) throw new ControlError('Device credential is invalid or revoked.', 401);
    return r.rows[0].household_id;
  }

  async set(householdId, patch, actor = 'dashboard') {
    const exists = await this.pool.query('SELECT 1 FROM millitop_tv.households WHERE id=$1', [householdId]);
    if (!exists.rowCount) throw new ControlError('Household not found.', 404);
    const current = await this.get(householdId);
    const locked = typeof patch?.locked === 'boolean' ? patch.locked : current.locked;
    let reason = patch?.reason === undefined ? current.reason : String(patch.reason ?? '').trim();
    if (reason.length > MAX_REASON) throw new ControlError(`Reason must be ${MAX_REASON} characters or fewer.`);
    if (reason === DEFAULT_REASON) reason = '';
    const features = patch?.features === undefined ? current.features : normalizeFeatures({ ...current.features, ...patch.features });
    const relock = locked && !current.locked;
    await this.pool.query(
      `INSERT INTO millitop_tv.household_controls (household_id, locked, lock_reason, features, locked_at, updated_by, updated_at)
       VALUES ($1,$2,$3,$4::jsonb,$5,$6,now())
       ON CONFLICT (household_id) DO UPDATE SET locked=EXCLUDED.locked, lock_reason=EXCLUDED.lock_reason,
         features=EXCLUDED.features,
         locked_at=CASE WHEN EXCLUDED.locked THEN COALESCE(CASE WHEN millitop_tv.household_controls.locked THEN millitop_tv.household_controls.locked_at END, now()) ELSE NULL END,
         updated_by=EXCLUDED.updated_by, updated_at=now()`,
      [householdId, locked, locked ? reason : '', JSON.stringify(features), locked ? new Date() : null, String(actor).slice(0, 200)]);
    const changes = {};
    if (locked !== current.locked) changes.locked = locked;
    if (locked && reason !== current.reason) changes.reason = reason;
    for (const name of FEATURES) if (features[name] !== current.features[name]) changes[name] = features[name];
    if (Object.keys(changes).length) {
      await this.pool.query(
        'INSERT INTO millitop_tv.household_control_events (household_id, action, details, actor) VALUES ($1,$2,$3::jsonb,$4)',
        [householdId, relock ? 'lock' : (current.locked && !locked ? 'unlock' : 'update'), JSON.stringify(changes), String(actor).slice(0, 200)]);
    }
    return this.get(householdId);
  }

  async list() {
    const r = await this.pool.query(
      `SELECT h.id, h.name, c.locked, c.lock_reason, c.features, c.locked_at, c.updated_by, c.updated_at
         FROM millitop_tv.households h LEFT JOIN millitop_tv.household_controls c ON c.household_id=h.id
        WHERE h.active ORDER BY c.locked DESC NULLS LAST, h.name`);
    return r.rows.map(row => ({ id: row.id, name: row.name, ...shape(row) }));
  }

  async events(householdId, limit = 20) {
    const r = await this.pool.query(
      'SELECT action, details, actor, created_at FROM millitop_tv.household_control_events WHERE household_id=$1 ORDER BY created_at DESC LIMIT $2',
      [householdId, Math.min(100, Math.max(1, limit | 0))]);
    return r.rows.map(row => ({ action: row.action, details: row.details, actor: row.actor, at: new Date(row.created_at).toISOString() }));
  }
}

export function registerHouseholdControlRoutes(app, pool, { deviceLimit, controls = new HouseholdControls(pool) } = {}) {
  const fail = (res, e, fallback) => res.status(e?.status ?? 500).json({ error: e?.status ? e.message : fallback });
  const passthrough = (_req, _res, next) => next();
  const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
  const idOf = (req, res) => {
    const id = String(req.params.id ?? '');
    if (!UUID.test(id)) { res.status(400).json({ error: 'Household id is not valid.' }); return null; }
    return id;
  };

  // Devices ask what this household may use. Fails open on server errors so a
  // database hiccup never locks a paying household out.
  app.post('/api/device/service/access', deviceLimit ?? passthrough, async (req, res) => {
    let householdId;
    try { householdId = await controls.identify(req.get('authorization')); } catch (e) { return fail(res, e, 'Could not check access.'); }
    try {
      const { locked, reason, features } = await controls.get(householdId);
      res.set('Cache-Control', 'no-store');
      res.json({ locked, reason, features });
    } catch (e) {
      res.set('Cache-Control', 'no-store');
      res.json({ locked: false, reason: '', features: normalizeFeatures({}), degraded: true });
    }
  });

  app.get('/api/admin/household-controls', async (_req, res) => {
    try { res.json({ features: FEATURES, households: await controls.list() }); } catch (e) { fail(res, e, 'Could not load household controls.'); }
  });
  app.get('/api/admin/households/:id/controls', async (req, res) => {
    const id = idOf(req, res); if (!id) return;
    try { res.json({ ...(await controls.get(id)), events: await controls.events(id) }); } catch (e) { fail(res, e, 'Could not load household controls.'); }
  });
  app.put('/api/admin/households/:id/controls', async (req, res) => {
    const id = idOf(req, res); if (!id) return;
    try { res.json(await controls.set(id, req.body ?? {}, req.admin?.email ?? 'dashboard')); } catch (e) { fail(res, e, 'Could not save household controls.'); }
  });
}
