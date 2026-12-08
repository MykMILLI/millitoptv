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

const ACTIONS = new Set(['scores', 'leagues', 'teams', 'follow', 'search']);
const CATALOG_MS = 10 * 60 * 1000;
const SCORES_MS = 45000;

export function registerHubSportsRoutes(app, { pool, limiter, bridgeKey, hubUrl = 'https://hub.millitop.net', homeHousehold = HOME_HOUSEHOLD, fetchImpl = fetch, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 60, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many requests. Try again in a moment.' } });
  const hub = String(hubUrl).replace(/\/+$/, '');
  const cache = new Map();   // name|tz -> { at, body }
  const catalogs = new Map(); // name -> { at, items }  every team in every league, for typing-to-search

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

  const arr = (v) => (Array.isArray(v) ? v : []);
  async function hubCall(body) {
    const response = await fetchImpl(`${hub}/api/bridge/sports`, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(20000),
      headers: { 'content-type': 'application/json', 'x-hub-key': bridgeKey?.() ?? '', 'user-agent': 'MillitopDashboard-Sports/1' },
      body: JSON.stringify(body)
    });
    if (!response.ok) throw new Error(`Home Hub answered ${response.status}`);
    return response.json();
  }
  // Every team in every league this person can follow, kept for a few minutes so each keystroke is a local filter.
  async function catalog(name) {
    const hit = catalogs.get(name.toLowerCase());
    if (hit && Date.now() - hit.at < CATALOG_MS) return hit.items;
    if (!bridgeKey?.()) return [];
    try {
      const leagues = arr((await hubCall({ name, action: 'leagues' })).leagues);
      const lists = await Promise.all(leagues.map(async (l) => {
        try {
          return arr((await hubCall({ name, action: 'teams', league: String(l.key) })).teams).map((t) => ({
            kind: 'team', league: String(l.key), leagueLabel: String(l.label ?? l.key), emoji: String(l.emoji ?? ''),
            id: String(t.id), name: String(t.name ?? ''), abbr: String(t.abbr ?? ''), logo: String(t.logo ?? ''), rank: String(t.rank ?? ''), following: t.following === true }));
        } catch { return []; }
      }));
      const items = lists.flat();
      catalogs.set(name.toLowerCase(), { at: Date.now(), items });
      return items;
    } catch (error) { log.warn?.(`Sports search: ${error?.message ?? error}`); return hit?.items ?? []; }
  }
  async function searchTeams(name, query) {
    const tokens = query.toLowerCase().split(/\s+/).filter(Boolean);
    const scored = [];
    for (const t of await catalog(name)) {
      const hay = `${t.name} ${t.abbr} ${t.leagueLabel}`.toLowerCase();
      if (!tokens.every((x) => hay.includes(x))) continue;
      scored.push({ t, s: t.name.toLowerCase().startsWith(tokens[0]) || t.abbr.toLowerCase() === tokens[0] ? 0 : 1 });
    }
    return scored.sort((a, b) => a.s - b.s).map((x) => x.t);
  }

  app.post('/api/device/sports', limit, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    let householdId;
    try { householdId = await household(req); } catch (error) { log.warn?.(`Sports: ${error?.message ?? error}`); return res.status(500).json({ error: 'Could not check this TV.' }); }
    if (!householdId) return res.status(401).json({ error: 'Device authentication required.' });
    if (householdId !== homeHousehold) return res.json({ found: false, follows: [], games: [], unavailable: true });
    const name = String(req.body?.profileName ?? '').trim().slice(0, 120);
    const action = ACTIONS.has(req.body?.action) ? req.body.action : 'scores';
    if (action === 'search') {
      const query = String(req.body?.q ?? '').trim().slice(0, 80);
      const teams = query.length >= 2 ? await searchTeams(name, query) : [];
      return res.json({ results: teams });
    }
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
      if (action === 'follow') { catalogs.delete(name.toLowerCase()); for (const k of cache.keys()) if (k.startsWith(`${name.toLowerCase()}|`)) cache.delete(k); }
      return res.json(out);
    } catch (error) {
      log.warn?.(`Sports: Home Hub unavailable (${error?.message ?? error})`);
      return res.json({ found: false, follows: [], games: [], unavailable: true });
    }
  });
}
