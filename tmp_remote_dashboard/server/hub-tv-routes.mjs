// Live TV channels for Home Hub's TV pop-up.
//
//   POST /api/hub/tv/channels   (Home Hub server, x-hub-key)
//     { member:{name,email}, admin_emails }
//   -> { sources:[{id,name,count,error?}], channels:[{id, title, group, logo, url, source}] }
//
// The household's Live TV sources (M3U / Xtream, set up in MILLITOP TV) are read from
// profile sync, the same ones the TV app uses. Stream addresses go only to the Home Hub
// server, which plays them through its own proxy; they are never sent to a browser.
//
//   POST /api/hub/tv/vod        -> { sources, movies:[{id,title,group,poster,url,source,sid}], shows:[{id,title,group,poster,source,sid,seasons?|xtream}] }
//   POST /api/hub/tv/series     { sid, series_id } -> { seasons:[{season, episodes:[{id,episode,title,poster,url}]}] }   (Xtream shows)
//   POST /api/hub/tv/playlists  -> { playlists:[{id,name,profile,items:[{type,title,url?,media_id,series_id,source}]}] }
import { configPrefix, loadChannelsForSource, parseSources } from './live-tv-routes.mjs';
import { loadSeriesSeasons, loadVodForSource, playlistsFrom } from './hub-tv-routes-vod.mjs';

const CACHE_MS = 15 * 60 * 1000;
const MAX_CHANNELS = 25000;

export function registerHubTvRoutes(app, { pool, limiter, bridgeKey, sameKey, householdFor, loadChannels = loadChannelsForSource,
  loadVod = loadVodForSource, loadSeries = loadSeriesSeasons, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 30, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many requests. Try again in a moment.' } });
  const cache = new Map();   // household -> { at, value }
  const vodCache = new Map();

  async function configRows(householdId) {
    return (await pool.query(
      `SELECT entity_key, payload FROM millitop_tv.profile_sync_entities
        WHERE household_id = $1 AND kind = 'preference' AND NOT deleted AND entity_key LIKE $2
        ORDER BY updated_at DESC`,
      [householdId, `${configPrefix}%:household`]
    )).rows;
  }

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

  // Shared by the routes below: the Hub key, then the household.
  function hubRoute(path, handler) {
    app.post(path, limit, async (req, res) => {
      res.set('Cache-Control', 'no-store');
      const key = bridgeKey();
      if (!key) return res.status(503).json({ error: 'Home Hub is not set up yet.' });
      if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
      try {
        const member = req.body?.member && typeof req.body.member === 'object' ? req.body.member : {};
        const adminEmails = Array.isArray(req.body?.admin_emails) ? req.body.admin_emails.filter(e => typeof e === 'string').slice(0, 10) : [];
        const householdId = await householdFor({ email: typeof member.email === 'string' ? member.email : null, emails: adminEmails });
        if (!householdId) return res.status(404).json({ error: "This Home Hub isn't linked to a MILLITOP household." });
        return res.json(await handler(householdId, req.body ?? {}));
      } catch (error) {
        log.warn?.(`Home Hub ${path}: ${error?.message ?? error}`);
        return res.status(error?.status ?? 500).json({ error: error?.status ? error.message : 'Could not load that from MILLITOP TV.' });
      }
    });
  }

  hubRoute('/api/hub/tv/vod', async (householdId, body) => {
    const hit = vodCache.get(householdId);
    if (hit && !body.refresh && Date.now() - hit.at < 2 * CACHE_MS) return hit.value;
    const sources = await sourcesFor(householdId);
    const results = await Promise.allSettled(sources.map(source => loadVod(source)));
    const out = { sources: [], movies: [], shows: [] };
    results.forEach((result, i) => {
      const source = sources[i];
      if (result.status === 'rejected') {
        out.sources.push({ id: source.id, name: source.name, movies: 0, shows: 0, error: String(result.reason?.message ?? result.reason).slice(0, 160) });
        return;
      }
      const { movies = [], shows = [] } = result.value ?? {};
      out.sources.push({ id: source.id, name: source.name, movies: movies.length, shows: shows.length });
      for (const m of movies) out.movies.push({ ...m, source: source.name, sid: source.id });
      for (const s of shows) out.shows.push({ ...s, source: source.name, sid: source.id });
    });
    vodCache.set(householdId, { at: Date.now(), value: out });
    return out;
  });

  hubRoute('/api/hub/tv/series', async (householdId, body) => {
    const source = (await sourcesFor(householdId)).find(s => s.id === String(body.sid ?? ''));
    if (!source) throw Object.assign(new Error('That source is no longer in MILLITOP TV.'), { status: 404 });
    return { seasons: await loadSeries(source, String(body.series_id ?? '')) };
  });

  hubRoute('/api/hub/tv/playlists', async (householdId) => {
    const names = new Map();
    try {
      const r = await pool.query(
        `SELECT payload FROM millitop_tv.profile_sync_entities
          WHERE household_id = $1 AND kind = 'preference' AND entity_key = 'live_tv_profiles:household' AND NOT deleted
          ORDER BY updated_at DESC LIMIT 1`, [householdId]);
      for (const p of r.rows[0]?.payload?.profiles ?? []) {
        const id = Number.parseInt(String(p?.id ?? ''), 10);
        if (Number.isSafeInteger(id) && p?.name) names.set(id, String(p.name).slice(0, 80));
      }
    } catch { /* names are a nice-to-have */ }
    return { playlists: playlistsFrom(await configRows(householdId), names) };
  });

  // The picture a person uses in MILLITOP TV, so Home Hub and Mavae can show the same one. Matched by profile name.
  hubRoute('/api/hub/avatar', async (householdId, body) => {
    const name = String(body.member?.name ?? '').trim().toLowerCase().slice(0, 120);
    if (!name) return { avatar: null };
    const r = await pool.query(
      `SELECT a.png FROM millitop_tv.profile_sync_entities e
         JOIN millitop_tv.profile_sync_avatars a ON a.household_id = e.household_id AND a.profile_id = e.profile_id
        WHERE e.household_id = $1 AND e.kind = 'profile' AND NOT e.deleted AND lower(e.payload->>'name') = $2
        ORDER BY a.updated_at DESC LIMIT 1`, [householdId, name]);
    const png = r.rows[0]?.png;
    return { avatar: png?.length ? `data:image/png;base64,${Buffer.from(png).toString('base64')}` : null };
  });
}
