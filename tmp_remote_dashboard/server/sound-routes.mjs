import { tokenHash } from './billing-security.mjs';
import { SoundHub, SoundError } from './sound-hub.mjs';

/// Optional durable store. Needs the table in sound-schema.sql; without it the
/// hub still works and simply forgets rooms/tags on a server restart.
export class PgSoundStore {
  constructor(pool) {
    this.pool = pool;
  }
  async load(hh) {
    const r = await this.pool.query('SELECT doc FROM millitop_tv.sound_config WHERE household_id=$1', [hh]);
    return r.rowCount ? r.rows[0].doc : {};
  }
  async save(hh, doc) {
    await this.pool.query(
      'INSERT INTO millitop_tv.sound_config(household_id,doc,updated_at) VALUES($1,$2,now()) ON CONFLICT(household_id) DO UPDATE SET doc=EXCLUDED.doc,updated_at=now()',
      [hh, JSON.stringify(doc)]
    );
  }
}

export function registerSoundRoutes(app, pool, limit, { hub = new SoundHub({ store: pool ? new PgSoundStore(pool) : null }) } = {}) {
  async function identify(req) {
    const m = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!m) throw new SoundError('Device authentication required.', 401);
    const r = await pool.query(
      `SELECT d.id,d.household_id FROM millitop_tv.device_credentials k JOIN millitop_tv.devices d ON d.id=k.device_id JOIN millitop_tv.households h ON h.id=d.household_id
       WHERE k.token_hash=$1 AND k.revoked_at IS NULL AND (k.expires_at IS NULL OR k.expires_at>now()) AND d.revoked_at IS NULL AND h.active`,
      [tokenHash(m[1])]
    );
    if (!r.rowCount) throw new SoundError('Device credential is invalid or revoked.', 401);
    return { deviceId: r.rows[0].id, householdId: r.rows[0].household_id };
  }
  const route = (path, work) =>
    app.post(path, limit, async (req, res, next) => {
      try {
        const who = await identify(req);
        res.json(await work(who, req.body ?? {}));
      } catch (e) {
        if (e instanceof SoundError) return res.status(e.status).json({ error: e.message });
        next(e);
      }
    });
  // A browser cuts a request off sooner than a phone does, so a device may ask
  // for a shorter hold than the usual ~25 s (never longer).
  const holdMs = (b) => {
    const asked = Number(b.waitMs);
    return Number.isFinite(asked) ? Math.min(25000, Math.max(1000, asked)) : undefined;
  };
  const info = (b) => ({ name: b.player?.name, platform: b.player?.platform });

  route('/api/device/sound/time', async () => ({ now: hub.now() }));
  route('/api/device/sound/state', async (w, b) =>
    b.wait === true
      ? hub.wait(w.householdId, w.deviceId, b.since, info(b), holdMs(b))
      : hub.snapshot(w.householdId, w.deviceId, info(b))
  );
  route('/api/device/sound/command', async (w, b) => hub.command(w.householdId, w.deviceId, b));
  route('/api/device/sound/zones', async (w, b) => {
    await hub.setZones(w.householdId, b.zones);
    return hub.snapshot(w.householdId, w.deviceId);
  });
  route('/api/device/sound/tags', async (w, b) => {
    if (b.action === 'fire') return hub.fireTag(w.householdId, w.deviceId, b.id);
    if (b.action === 'delete') await hub.deleteTag(w.householdId, String(b.id ?? ''));
    else await hub.saveTag(w.householdId, b.tag);
    return hub.snapshot(w.householdId, w.deviceId);
  });
  return hub;
}
