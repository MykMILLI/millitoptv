// Home Hub notifications and family calls in the MILLITOP TV app.
//
//   POST /api/device/hub-calls   TV app (device credential) {profileId, profileName, action, ...}
//     action 'poll'      {after_signal, after_note?} -> { found, signals:[...], notes:[...], note_cursor }
//     action 'ice' | 'family' | 'create' | 'join' | 'heartbeat' | 'leave' | 'decline' | 'invite' | 'signal' | 'note_read'
//
// The person is the Home Hub family member with the TV profile's name (as for Game Day scores). Only TVs in
// the Home Hub household may ask; the request goes on to Home Hub's /api/bridge/calls with the bridge key.
import { createHash } from 'node:crypto';
import { HOME_HOUSEHOLD } from './app-access.mjs';

const ACTIONS = new Set(['poll', 'ice', 'family', 'create', 'join', 'heartbeat', 'leave', 'decline', 'invite', 'signal', 'note_read']);
const PASS = ['after_signal', 'after_note', 'room', 'to', 'type', 'reason', 'kind', 'id'];

export function registerHubCallRoutes(app, { pool, limiter, bridgeKey, hubUrl = 'https://hub.millitop.net', homeHousehold = HOME_HOUSEHOLD, fetchImpl = fetch, log = console }) {
  // Polling every 2 s plus a burst of network routes when a call connects.
  const limit = limiter({ windowMs: 60000, limit: 900, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many requests. Try again in a moment.' } });
  const hub = String(hubUrl).replace(/\/+$/, '');
  const households = new Map();   // token hash -> { at, id }

  async function household(req) {
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!match) return null;
    const hash = createHash('sha256').update(match[1]).digest('hex');
    const hit = households.get(hash);
    if (hit && Date.now() - hit.at < 60000) return hit.id;
    const r = await pool.query(`
      SELECT d.household_id FROM millitop_tv.device_credentials c
      JOIN millitop_tv.devices d ON d.id = c.device_id
      JOIN millitop_tv.households h ON h.id = d.household_id
      WHERE c.token_hash = $1 AND c.revoked_at IS NULL AND (c.expires_at IS NULL OR c.expires_at > now())
        AND d.revoked_at IS NULL AND h.active = true LIMIT 1`, [hash]);
    const id = r.rowCount ? r.rows[0].household_id : null;
    if (id) households.set(hash, { at: Date.now(), id });
    return id;
  }

  app.post('/api/device/hub-calls', limit, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    let householdId;
    try { householdId = await household(req); } catch (error) { log.warn?.(`Hub calls: ${error?.message ?? error}`); return res.status(500).json({ error: 'Could not check this TV.' }); }
    if (!householdId) return res.status(401).json({ error: 'Device authentication required.' });
    if (householdId !== homeHousehold) return res.json({ found: false, unavailable: true, signals: [], notes: [] });
    const name = String(req.body?.profileName ?? '').trim().slice(0, 120);
    const action = ACTIONS.has(req.body?.action) ? req.body.action : 'poll';
    if (!name) return res.json({ found: false, signals: [], notes: [] });
    const key = bridgeKey?.();
    if (!key) return res.json({ found: false, unavailable: true, signals: [], notes: [] });
    const body = { name, action };
    for (const k of PASS) if (req.body?.[k] != null) body[k] = typeof req.body[k] === 'number' ? req.body[k] : String(req.body[k]).slice(0, 200);
    if (Array.isArray(req.body?.invite)) body.invite = req.body.invite.slice(0, 12).map((n) => String(n).slice(0, 120));
    if (req.body?.payload && typeof req.body.payload === 'object' && !Array.isArray(req.body.payload)) body.payload = req.body.payload;
    try {
      const response = await fetchImpl(`${hub}/api/bridge/calls`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000),
        headers: { 'content-type': 'application/json', 'x-hub-key': key, 'user-agent': 'MillitopDashboard-Calls/1' },
        body: JSON.stringify(body)
      });
      const out = await response.json().catch(() => ({}));
      if (!response.ok) return res.status([400, 403, 404, 409, 410].includes(response.status) ? response.status : 502).json({ error: out.error || `Home Hub answered ${response.status}` });
      return res.json(out);
    } catch (error) {
      log.warn?.(`Hub calls: Home Hub unavailable (${error?.message ?? error})`);
      return res.json({ found: false, unavailable: true, signals: [], notes: [] });
    }
  });
}
