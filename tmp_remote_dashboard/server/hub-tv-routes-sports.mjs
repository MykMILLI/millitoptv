// Game Day scores for MILLITOP TV: the home-screen ticker and Live TV's sports schedule.
//
//   POST /api/device/sports   TV app (device credential) {profileId, profileName, action, tz, league, q, team_id, follow, ...}
//     action 'scores' (default) -> { found, follows:[...], games:[{state, detail, start, tv:[...], teams:[{abbr,name,logo,score,winner,mine}], label, emoji}] }
//     action 'leagues' | 'teams' | 'follow'  -> pick teams from the TV
//
// The teams are the ones the person follows in Home Hub Fitness (matched by the TV profile's
// name). Only TVs in the Home Hub household may ask; the request goes on to Home Hub with the
// bridge key it already shares with MILLITOP.
import { createHash } from 'node:crypto';
import { HOME_HOUSEHOLD } from './app-access.mjs';

const ACTIONS = new Set(['scores', 'leagues', 'teams', 'follow']);
const SCORES_MS = 45000;

export function registerHubSportsRoutes(app, { pool, limiter, bridgeKey, hubUrl = 'https://hub.millitop.net', homeHousehold = HOME_HOUSEHOLD, fetchImpl = fetch, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 60, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many requests. Try again in a moment.' } });
  const hub = String(hubUrl).replace(/\/+$/, '');
  const cache = new Map();   // name|tz -> { at, body }

  async function household(req) {
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!match) return null;
    const r = await pool.query(`
      SELECT d.household_id FROM millitop_tv.device_credentials c
      JOIN millitop_tv.devices d ON d.id = c.device_id
      JOIN millitop_tv.households h ON h.id = d.household_id
      WHERE c.token_hash = $1 AND c.revoked_at IS NULL AND (c.expires_at IS NULL OR c.expires_at > now())
        AND d.revoked_at IS NULL AND h.active = true LIMIT 1`, [createHash('sha256').update(match[1]).digest('hex')]);
    return r.rowCount ? r.rows[0].household_id : null;
  }

  app.post('/api/device/sports', limit, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    let householdId;
    try { householdId = await household(req); } catch (error) { log.warn?.(`Sports: ${error?.message ?? error}`); return res.status(500).json({ error: 'Could not check this TV.' }); }
    if (!householdId) return res.status(401).json({ error: 'Device authentication required.' });
    if (householdId !== homeHousehold) return res.json({ found: false, follows: [], games: [], unavailable: true });
    const name = String(req.body?.profileName ?? '').trim().slice(0, 120);
    const action = ACTIONS.has(req.body?.action) ? req.body.action : 'scores';
    if (!name) return res.json({ found: false, follows: [], games: [] });
    const tz = Number.isFinite(Number(req.body?.tz)) ? Math.max(-900, Math.min(900, Math.round(Number(req.body.tz)))) : 0;
    const key = bridgeKey?.();
    if (!key) return res.json({ found: false, follows: [], games: [], unavailable: true });
    const ck = `${name.toLowerCase()}|${tz}`;
    if (action === 'scores') {
      const hit = cache.get(ck);
      if (hit && Date.now() - hit.at < SCORES_MS) return res.json(hit.body);
    }
    const body = { name, action, tz };
    for (const k of ['league', 'q', 'team_id', 'team_name', 'abbr', 'logo']) if (req.body?.[k] != null) body[k] = String(req.body[k]).slice(0, 400);
    if (action === 'follow') body.follow = req.body?.follow !== false;
    try {
      const response = await fetchImpl(`${hub}/api/bridge/sports`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(20000),
        headers: { 'content-type': 'application/json', 'x-hub-key': key, 'user-agent': 'MillitopDashboard-Sports/1' },
        body: JSON.stringify(body)
      });
      const out = await response.json().catch(() => ({}));
      if (!response.ok) return res.status(response.status === 400 ? 400 : 502).json({ error: out.error || `Home Hub answered ${response.status}` });
      if (action === 'scores') cache.set(ck, { at: Date.now(), body: out });
      if (action === 'follow') for (const k of cache.keys()) if (k.startsWith(`${name.toLowerCase()}|`)) cache.delete(k);
      return res.json(out);
    } catch (error) {
      log.warn?.(`Sports: Home Hub unavailable (${error?.message ?? error})`);
      return res.json({ found: false, follows: [], games: [], unavailable: true });
    }
  });
}
