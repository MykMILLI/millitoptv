// Live TV channels for Home Hub's TV pop-up.
//
//   POST /api/hub/tv/channels   (Home Hub server, x-hub-key)
//     { member:{name,email}, admin_emails }
//   -> { sources:[{id,name,count,error?}], channels:[{id, title, group, logo, url, source}] }
//
// The household's Live TV sources (M3U / Xtream, set up in MILLITOP TV) are read from
// profile sync, the same ones the TV app uses. Stream addresses go only to the Home Hub
// server, which plays them through its own proxy; they are never sent to a browser.
import { configPrefix, loadChannelsForSource, parseSources } from './live-tv-routes.mjs';

const CACHE_MS = 15 * 60 * 1000;
const MAX_CHANNELS = 25000;

export function registerHubTvRoutes(app, { pool, limiter, bridgeKey, sameKey, householdFor, loadChannels = loadChannelsForSource, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 30, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many requests. Try again in a moment.' } });
  const cache = new Map();   // household -> { at, value }

  async function sourcesFor(householdId) {
    const rows = await pool.query(
      `SELECT payload FROM millitop_tv.profile_sync_entities
        WHERE household_id = $1 AND kind = 'preference' AND NOT deleted AND entity_key LIKE $2
        ORDER BY updated_at DESC`,
      [householdId, `${configPrefix}%:household`]
    );
    const byId = new Map();
    for (const row of rows.rows) {
      let list = [];
      try { list = parseSources(Array.isArray(row.payload?.sources) ? row.payload.sources : []); } catch { list = []; }
      for (const source of list) if (!byId.has(source.id) && source.enabled !== false) byId.set(source.id, source);
    }
    return [...byId.values()];
  }

  async function channelsFor(householdId) {
    const hit = cache.get(householdId);
    if (hit && Date.now() - hit.at < CACHE_MS) return hit.value;
    const sources = await sourcesFor(householdId);
    const results = await Promise.allSettled(sources.map(source => loadChannels(source)));
    const out = { sources: [], channels: [] };
    results.forEach((result, i) => {
      const source = sources[i];
      if (result.status === 'rejected') {
        out.sources.push({ id: source.id, name: source.name, count: 0, error: String(result.reason?.message ?? result.reason).slice(0, 160) });
        return;
      }
      const list = Array.isArray(result.value) ? result.value : [];
      out.sources.push({ id: source.id, name: source.name, count: list.length });
      for (const ch of list) {
        if (out.channels.length >= MAX_CHANNELS) break;
        if (!ch?.streamUrl || !ch?.title) continue;
        out.channels.push({ id: String(ch.id), title: String(ch.title).slice(0, 160), group: String(ch.group ?? '').slice(0, 120),
          logo: /^https?:\/\//.test(ch.logo ?? '') ? String(ch.logo).slice(0, 600) : '', url: String(ch.streamUrl), source: source.name });
      }
    });
    cache.set(householdId, { at: Date.now(), value: out });
    return out;
  }

  app.post('/api/hub/tv/channels', limit, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const key = bridgeKey();
    if (!key) return res.status(503).json({ error: 'Home Hub is not set up yet.' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    try {
      const member = req.body?.member && typeof req.body.member === 'object' ? req.body.member : {};
      const adminEmails = Array.isArray(req.body?.admin_emails) ? req.body.admin_emails.filter(e => typeof e === 'string').slice(0, 10) : [];
      const householdId = await householdFor({ email: typeof member.email === 'string' ? member.email : null, emails: adminEmails });
      if (!householdId) return res.status(404).json({ error: "This Home Hub isn't linked to a MILLITOP household." });
      if (req.body?.refresh) cache.delete(householdId);
      return res.json(await channelsFor(householdId));
    } catch (error) {
      log.warn?.(`Home Hub TV channels: ${error?.message ?? error}`);
      return res.status(500).json({ error: 'Could not load the channels.' });
    }
  });
}
