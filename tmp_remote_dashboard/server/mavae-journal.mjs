// Mavae's journal: what the family does, so she can notice routines.
//
// - MILLITOP TV: every app already tells the server when something starts or
//   stops playing (POST /api/device/live-tv/playback). Each start becomes a
//   "watch" entry (who, which TV, what, when); it is closed when that TV
//   stops or plays something else, so it also has a length.
// - Home Hub sends what people do there (shopping, chores, memos, stars,
//   calendar, reminders, meals) over the shared bridge key.
// - The dashboard's "Mavae's journal" page shows that it is all arriving.
//
// The journal stores no passwords, messages, money or camera data. Entries
// older than a year are removed (a year keeps seasonal habits visible).

import { createHash } from 'node:crypto';

const KEEP_DAYS = 400;
const STALE_HOURS = 8;
// Same values as live-tv-routes.mjs (where household profile names live).
const STATE_PROFILE_ID = '00000000-0000-0000-0000-000000000001';
const PROFILES_KEY = 'live_tv_profiles:household';
const HUB_KIND = /^[a-z]{2,20}(?:\.[a-z_]{2,20}){0,3}$/;

const clip = (value, max) => {
  const s = String(value ?? '').replace(/\s+/g, ' ').trim();
  return s.length > max ? s.slice(0, max).trim() : s;
};
const uuidLike = value => /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(String(value ?? ''));

export function watchKind(mediaType) {
  const t = String(mediaType ?? '').toLowerCase().replace(/[^a-z_]/g, '').slice(0, 20);
  return `watch.${t || 'other'}`;
}

/** Small, safe details object (at most ~2 KB, plain values only). */
export function cleanDetails(value) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return {};
  const out = {};
  for (const [k, v] of Object.entries(value).slice(0, 12)) {
    if (!/^[a-z][a-z0-9_]{0,30}$/i.test(k)) continue;
    if (/pass|pin|token|secret|card|key/i.test(k)) continue;
    if (typeof v === 'string') out[k] = clip(v, 200);
    else if (typeof v === 'number' && Number.isFinite(v)) out[k] = v;
    else if (typeof v === 'boolean') out[k] = v;
  }
  return JSON.stringify(out).length > 2000 ? {} : out;
}

export function cleanHubEvent(e, now = new Date()) {
  if (!e || typeof e !== 'object') return null;
  const kind = String(e.kind ?? '').trim().toLowerCase();
  if (!HUB_KIND.test(kind)) return null;
  let at = e.at ? new Date(e.at) : now;
  // Accept times from the last 3 days (Home Hub may have been catching up), never the future.
  if (Number.isNaN(at.getTime()) || at > new Date(now.getTime() + 120000) || at < new Date(now.getTime() - 3 * 86400000)) at = now;
  return { kind, title: clip(e.title, 200) || null, who: clip(e.who, 80) || null, at, details: cleanDetails(e.details) };
}

export class JournalStore {
  constructor(pool, { now = () => new Date() } = {}) {
    this.pool = pool;
    this.now = now;
    this.names = new Map(); // household -> { until, byId }
  }

  async profileName(householdId, profileId) {
    if (!Number.isSafeInteger(profileId)) return null;
    const hit = this.names.get(householdId);
    if (hit && hit.until > Date.now()) return hit.byId.get(profileId) ?? null;
    const byId = new Map();
    try {
      const r = await this.pool.query(
        `SELECT payload FROM millitop_tv.profile_sync_entities
         WHERE household_id = $1 AND profile_id = $2 AND kind = 'preference' AND entity_key = $3 AND NOT deleted
         ORDER BY updated_at DESC LIMIT 1`, [householdId, STATE_PROFILE_ID, PROFILES_KEY]);
      for (const p of r.rows[0]?.payload?.profiles ?? []) {
        const id = Number.parseInt(String(p?.id ?? ''), 10);
        if (Number.isSafeInteger(id) && p?.name) byId.set(id, clip(p.name, 80));
      }
    } catch { /* names are a nice-to-have */ }
    this.names.set(householdId, { until: Date.now() + 5 * 60000, byId });
    return byId.get(profileId) ?? null;
  }

  /** A TV started (active) or stopped playing something. */
  async watch({ householdId, deviceId, profileId, mediaType, mediaId, title, sourceName, active }) {
    if (!uuidLike(householdId) || !uuidLike(deviceId)) return { skipped: true };
    const item = clip(mediaId, 300);
    const now = this.now();
    const open = await this.pool.query(
      `SELECT id, item_id FROM millitop_tv.mavae_journal
       WHERE device_id = $1 AND ended_at IS NULL AND kind LIKE 'watch.%'
       ORDER BY started_at DESC LIMIT 10`, [deviceId]);
    const same = open.rows.find(r => r.item_id === item);
    if (!active) {
      const ids = (same ? [same] : open.rows).map(r => r.id);
      if (ids.length) {
        await this.pool.query(`UPDATE millitop_tv.mavae_journal SET ended_at = $2, last_seen_at = $2 WHERE id = ANY($1::bigint[])`, [ids, now]);
      }
      return { closed: ids.length };
    }
    const others = open.rows.filter(r => r !== same).map(r => r.id);
    if (others.length) {
      await this.pool.query(`UPDATE millitop_tv.mavae_journal SET ended_at = $2, last_seen_at = $2 WHERE id = ANY($1::bigint[])`, [others, now]);
    }
    if (same) {
      await this.pool.query(`UPDATE millitop_tv.mavae_journal SET last_seen_at = $2 WHERE id = $1`, [same.id, now]);
      return { kept: same.id };
    }
    const who = await this.profileName(householdId, profileId);
    const r = await this.pool.query(
      `INSERT INTO millitop_tv.mavae_journal
         (household_id, app, kind, who, profile_id, device_id, device_name, item_id, title, source_name, started_at, last_seen_at)
       VALUES ($1, 'tv', $2, $3, $4, $5, (SELECT name FROM millitop_tv.devices WHERE id = $5), $6, $7, $8, $9, $9)
       RETURNING id`,
      [householdId, watchKind(mediaType), who, Number.isSafeInteger(profileId) ? profileId : null, deviceId,
        item || null, clip(title, 200) || null, clip(sourceName, 120) || null, now]);
    return { added: r.rows[0]?.id };
  }

  /** Things people did in Home Hub. */
  async addHub(householdId, events) {
    if (!uuidLike(householdId)) return 0;
    const now = this.now();
    const rows = (Array.isArray(events) ? events : []).slice(0, 50).map(e => cleanHubEvent(e, now)).filter(Boolean);
    for (const e of rows) {
      await this.pool.query(
        `INSERT INTO millitop_tv.mavae_journal (household_id, app, kind, who, title, details, started_at, last_seen_at, ended_at)
         VALUES ($1, 'hub', $2, $3, $4, $5::jsonb, $6, $6, $6)`,
        [householdId, e.kind, e.who, e.title, JSON.stringify(e.details), e.at]);
    }
    return rows.length;
  }

  /**
   * What someone usually watches on Live TV at this time of day ("her morning channel").
   * Counts the separate days each channel was on for at least 2 minutes in the window,
   * then total time. Falls back to the whole household when the person has no history
   * (their TV profile may have a different name than in Home Hub).
   */
  async usualWatch(householdId, who, { tz = 'UTC', fromHour = 5, toHour = 10, days = 45 } = {}) {
    if (!uuidLike(householdId)) return null;
    const zone = /^[A-Za-z_]+(?:\/[A-Za-z0-9_+-]+){0,2}$/.test(String(tz)) ? String(tz) : 'UTC';
    const from = Math.min(Math.max(Number.parseInt(fromHour, 10) || 0, 0), 23);
    const to = Math.min(Math.max(Number.parseInt(toHour, 10) || 24, from + 1), 24);
    const span = Math.min(Math.max(Number.parseInt(days, 10) || 45, 7), 120);
    const r = await this.pool.query(
      `SELECT who, item_id, title, source_name, started_at, coalesce(ended_at, last_seen_at) AS ended_at
       FROM millitop_tv.mavae_journal
       WHERE household_id = $1 AND app = 'tv' AND started_at > now() - make_interval(days => $2)
         AND (item_id LIKE 'tvg:%' OR item_id LIKE 'name:%')
       ORDER BY started_at DESC LIMIT 5000`, [householdId, span]);
    const hourFmt = new Intl.DateTimeFormat('en-US', { timeZone: zone, hour: 'numeric', hourCycle: 'h23' });
    const dayFmt = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
    const inWindow = r.rows.filter(row => {
      const start = new Date(row.started_at);
      const seconds = (new Date(row.ended_at ?? start) - start) / 1000;
      const hour = Number(hourFmt.format(start));
      return seconds >= 120 && hour >= from && hour < to;
    });
    const name = clip(who, 80).toLowerCase();
    const first = name.split(' ')[0];
    const mine = inWindow.filter(row => { const w = String(row.who ?? '').toLowerCase(); return w && (w === name || w.split(' ')[0] === first); });
    const pool = mine.length ? mine : inWindow;
    const by = new Map();
    for (const row of pool) {
      const start = new Date(row.started_at);
      const seconds = Math.min((new Date(row.ended_at ?? start) - start) / 1000, 3 * 3600);
      const hit = by.get(row.item_id) ?? { id: row.item_id, title: row.title || row.item_id.replace(/^(tvg|name):/, ''), source: row.source_name || null, days: new Set(), seconds: 0 };
      hit.days.add(dayFmt.format(start));
      hit.seconds += seconds;
      by.set(row.item_id, hit);
    }
    const ranked = [...by.values()]
      .map(c => ({ id: c.id, title: c.title, source: c.source, mornings: c.days.size, minutes: Math.round(c.seconds / 60) }))
      .sort((a, b) => b.mornings - a.mornings || b.minutes - a.minutes);
    return { channel: ranked[0] ?? null, others: ranked.slice(1, 3), matched: ranked.length ? (mine.length ? 'person' : 'household') : null, days: span, tz: zone };
  }

  /** Closes TV entries that never got a "stopped" (app closed, TV unplugged) and removes old entries. */
  async sweep() {
    const closed = await this.pool.query(
      `UPDATE millitop_tv.mavae_journal SET ended_at = last_seen_at, details = details || '{"unclosed": true}'::jsonb
       WHERE ended_at IS NULL AND started_at < now() - make_interval(hours => $1)`, [STALE_HOURS]);
    const removed = await this.pool.query(
      `DELETE FROM millitop_tv.mavae_journal WHERE started_at < now() - make_interval(days => $1)`, [KEEP_DAYS]);
    return { closed: closed.rowCount, removed: removed.rowCount };
  }

  async households() {
    const r = await this.pool.query(
      `SELECT h.id, h.name,
              count(j.id) FILTER (WHERE j.started_at > now() - interval '7 days')::int AS week,
              max(j.started_at) AS last_at
       FROM millitop_tv.households h
       LEFT JOIN millitop_tv.mavae_journal j ON j.household_id = h.id
       WHERE h.active = true
       GROUP BY h.id, h.name
       ORDER BY max(j.started_at) DESC NULLS LAST, h.name`);
    return r.rows;
  }

  async health(householdId, { days = 7, tz = 'UTC' } = {}) {
    const span = Math.min(Math.max(Number.parseInt(days, 10) || 7, 1), 60);
    const zone = /^[A-Za-z_]+(?:\/[A-Za-z0-9_+-]+){0,2}$/.test(String(tz)) ? String(tz) : 'UTC';
    const q = (sql, params) => this.pool.query(sql, params);
    const [perDay, devices, people, hub, recent, totals] = await Promise.all([
      q(`SELECT to_char(started_at AT TIME ZONE $3, 'YYYY-MM-DD') AS day, app, count(*)::int AS n
         FROM millitop_tv.mavae_journal WHERE household_id = $1 AND started_at > now() - make_interval(days => $2)
         GROUP BY 1, 2 ORDER BY 1`, [householdId, span, zone]),
      q(`SELECT DISTINCT ON (device_id) device_id, device_name, who, title, kind, started_at, ended_at, last_seen_at
         FROM millitop_tv.mavae_journal WHERE household_id = $1 AND app = 'tv'
         ORDER BY device_id, started_at DESC`, [householdId]),
      q(`SELECT coalesce(who, 'Unknown profile') AS who, count(*)::int AS tunes,
                round((sum(extract(epoch FROM (coalesce(ended_at, last_seen_at) - started_at))) / 3600.0)::numeric, 1)::float AS hours
         FROM millitop_tv.mavae_journal WHERE household_id = $1 AND app = 'tv' AND started_at > now() - make_interval(days => $2)
         GROUP BY 1 ORDER BY hours DESC NULLS LAST`, [householdId, span]),
      q(`SELECT kind, count(*)::int AS n, max(started_at) AS last_at
         FROM millitop_tv.mavae_journal WHERE household_id = $1 AND app = 'hub' AND started_at > now() - make_interval(days => $2)
         GROUP BY kind ORDER BY n DESC`, [householdId, span]),
      q(`SELECT id, app, kind, who, device_name, title, source_name, started_at, ended_at, details
         FROM millitop_tv.mavae_journal WHERE household_id = $1 ORDER BY started_at DESC LIMIT 80`, [householdId]),
      q(`SELECT count(*)::int AS all_time, min(started_at) AS first_at,
                max(started_at) FILTER (WHERE app = 'tv') AS last_tv, max(started_at) FILTER (WHERE app = 'hub') AS last_hub
         FROM millitop_tv.mavae_journal WHERE household_id = $1`, [householdId]),
    ]);
    const t = totals.rows[0] ?? {};
    const ago = at => (at ? (Date.now() - new Date(at).getTime()) / 3600000 : Infinity);
    const status = {
      tv: ago(t.last_tv) < 48 ? 'ok' : (t.last_tv ? 'quiet' : 'waiting'),
      hub: ago(t.last_hub) < 48 ? 'ok' : (t.last_hub ? 'quiet' : 'waiting'),
    };
    const firstDays = t.first_at ? Math.floor(ago(t.first_at) / 24) : 0;
    return {
      days: span, tz: zone, status, totals: { allTime: t.all_time ?? 0, firstAt: t.first_at ?? null, lastTv: t.last_tv ?? null, lastHub: t.last_hub ?? null, daysOfHistory: firstDays },
      readyForRoutines: firstDays >= 21,
      perDay: perDay.rows, devices: devices.rows, people: people.rows, hub: hub.rows, recent: recent.rows,
    };
  }
}

export function registerMavaeJournalRoutes(app, { pool, store = new JournalStore(pool), limiter, bridgeKey, sameKey, householdFor, log = console, sweepEveryMs = 3600000 }) {
  const missing = error => ['42P01', '42501'].includes(error?.code);
  const setupError = { error: "Mavae's journal isn't set up in the database yet. Run the web deploy again (it applies account-schema.sql).", setup: true };
  const limit = limiter({ windowMs: 60000, limit: 120, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Slow down a little, please.' } });

  function hub(req, res, next) {
    const key = bridgeKey?.();
    if (!key) return res.status(503).json({ error: 'Home Hub is not connected yet.' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    next();
  }

  app.post('/api/hub/journal', limit, hub, async (req, res) => {
    try {
      const member = req.body?.member && typeof req.body.member === 'object' ? req.body.member : {};
      const adminEmails = Array.isArray(req.body?.admin_emails) ? req.body.admin_emails.filter(e => typeof e === 'string').slice(0, 10) : [];
      const householdId = await householdFor({ email: typeof member.email === 'string' ? member.email : null, emails: adminEmails });
      if (!householdId) return res.status(404).json({ error: "This Home Hub isn't linked to a MILLITOP household with Home Hub turned on." });
      res.json({ saved: await store.addHub(householdId, req.body?.events) });
    } catch (error) {
      if (missing(error)) return res.status(503).json(setupError);
      log.warn?.(`Mavae journal (Home Hub): ${error?.message ?? error}`);
      res.status(500).json({ error: 'Could not save to the journal.' });
    }
  });

  // Home Hub asks what someone usually watches now (Mavae offers to open it).
  app.post('/api/hub/tv/usual', limit, hub, async (req, res) => {
    try {
      const member = req.body?.member && typeof req.body.member === 'object' ? req.body.member : {};
      const adminEmails = Array.isArray(req.body?.admin_emails) ? req.body.admin_emails.filter(e => typeof e === 'string').slice(0, 10) : [];
      const householdId = await householdFor({ email: typeof member.email === 'string' ? member.email : null, emails: adminEmails });
      if (!householdId) return res.status(404).json({ error: "This Home Hub isn't linked to a MILLITOP household with Home Hub turned on." });
      const w = req.body?.window && typeof req.body.window === 'object' ? req.body.window : {};
      res.json(await store.usualWatch(householdId, member.name, { tz: w.tz, fromHour: w.from_hour, toHour: w.to_hour, days: w.days }));
    } catch (error) {
      if (missing(error)) return res.status(503).json(setupError);
      log.warn?.(`Mavae usual channel: ${error?.message ?? error}`);
      res.status(500).json({ error: 'Could not read the journal.' });
    }
  });

  // Admin (the dashboard protects /api/admin).
  app.get('/api/admin/mavae/journal', async (req, res) => {
    res.set('Cache-Control', 'no-store');
    try {
      const households = await store.households();
      const chosen = uuidLike(req.query.household) ? String(req.query.household) : households[0]?.id;
      const health = chosen ? await store.health(chosen, { days: req.query.days, tz: req.query.tz }) : null;
      res.json({ households, household: chosen ?? null, health });
    } catch (error) {
      if (missing(error)) return res.status(503).json(setupError);
      log.warn?.(`Mavae journal: ${error?.message ?? error}`);
      res.status(500).json({ error: 'Could not read the journal.' });
    }
  });

  let timer = null;
  if (sweepEveryMs > 0) {
    const run = () => store.sweep().catch(error => { if (!missing(error)) log.warn?.(`Mavae journal sweep: ${error?.message ?? error}`); });
    timer = setInterval(run, sweepEveryMs);
    timer.unref?.();
    setTimeout(run, 30000).unref?.();
  }

  /** For the Live TV playback route: never throws, never slows the TV down. */
  const recordWatch = event => {
    store.watch(event).catch(error => {
      if (!missing(error)) log.warn?.(`Mavae journal (TV): ${error?.message ?? error}`);
    });
  };
  /**
   * Express middleware placed in front of the Live TV playback route. After
   * that route has accepted a status report (200), the report is journaled.
   * It never changes the TV's request or answer.
   */
  const watchPlayback = (req, res, next) => {
    const body = req.body ?? {};
    const token = /^Bearer (\S{20,200})$/.exec(req.get('authorization') ?? '')?.[1];
    if (token && String(body.action ?? '').trim().toLowerCase() === 'status') {
      res.on('finish', () => {
        if (res.statusCode !== 200) return;
        deviceFor(token).then(device => {
          if (!device) return;
          const profileId = Number.parseInt(String(body.profileId ?? ''), 10);
          recordWatch({
            householdId: device.household_id, deviceId: device.id,
            profileId: Number.isSafeInteger(profileId) ? profileId : null,
            mediaType: body.mediaType, mediaId: body.mediaId, title: body.title,
            sourceName: body.sourceName, active: Boolean(body.active),
          });
        }).catch(error => log.warn?.(`Mavae journal (TV device): ${error?.message ?? error}`));
      });
    }
    next();
  };
  async function deviceFor(token) {
    const r = await pool.query(
      `SELECT d.id, d.household_id FROM millitop_tv.device_credentials c
       JOIN millitop_tv.devices d ON d.id = c.device_id
       WHERE c.token_hash = $1 AND c.revoked_at IS NULL AND d.revoked_at IS NULL LIMIT 1`,
      [createHash('sha256').update(token).digest('hex')]);
    return r.rows[0] ?? null;
  }

  return { store, recordWatch, watchPlayback, stop: () => timer && clearInterval(timer) };
}
