// Mavae's ears, as seen from the dashboard.
//
// Devices (MILLITOP TV apps) and Home Hub pages stream microphone audio to
// Mavae's ears service on the AI server through this dashboard:
//
//   1. Get a one-time ticket (60 s):
//        POST /api/device/mavae/ears/ticket   device credential
//        POST /api/hub/ears/ticket            Home Hub (x-hub-key), for its signed-in member
//   2. Open wss://<dashboard>/api/mavae/ears?ticket=...  (relayed to the ears;
//      the ears' key and the household are added here, never sent to devices)
//
// Voice profiles (Home Hub records them):
//   POST /api/hub/ears/enroll   {member, admin_emails, person, samples:[base64 16 kHz PCM]}
//   POST /api/hub/ears/voices   {member, admin_emails}
//   POST /api/hub/ears/forget   {member, admin_emails, person}
//   GET  /api/admin/mavae/ears/status
import http from 'node:http';
import https from 'node:https';
import { createHash, randomBytes } from 'node:crypto';
import { readFileSync } from 'node:fs';

function secret(name, env) {
  const explicit = process.env[env]?.trim();
  if (explicit) return explicit;
  try {
    return readFileSync(`/run/secrets/${name}`, 'utf8').trim() || null;
  } catch {
    return null;
  }
}

export function earsConfig() {
  const url = secret('mavae_ears_url', 'MAVAE_EARS_URL');
  const key = secret('mavae_ears_key', 'MAVAE_EARS_KEY');
  return url && key && /^https?:\/\/[^\s/]+\/?$/.test(url) ? { url: url.replace(/\/+$/, ''), key } : null;
}

export class EarsTickets {
  constructor({ ttlMs = 60000, now = () => Date.now() } = {}) {
    Object.assign(this, { ttlMs, now });
    this.tickets = new Map();
  }

  issue(info) {
    for (const [t, v] of this.tickets) if (v.expires < this.now()) this.tickets.delete(t);
    const ticket = randomBytes(24).toString('base64url');
    this.tickets.set(ticket, { ...info, expires: this.now() + this.ttlMs });
    return ticket;
  }

  take(ticket) {
    const info = this.tickets.get(String(ticket ?? ''));
    if (!info) return null;
    this.tickets.delete(ticket);
    return info.expires >= this.now() ? info : null;
  }
}

const PASS = ['sec-websocket-key', 'sec-websocket-version', 'sec-websocket-extensions', 'sec-websocket-protocol'];

/** Relays /api/mavae/ears WebSocket upgrades to the ears (no extra packages). */
export function attachEarsProxy(server, { tickets, config = earsConfig, log = console }) {
  server.on('upgrade', (req, socket, head) => {
    let url;
    try {
      url = new URL(req.url ?? '/', 'http://local');
    } catch {
      return;
    }
    if (url.pathname !== '/api/mavae/ears') return;
    const refuse = status => socket.end(`HTTP/1.1 ${status}\r\nConnection: close\r\nContent-Length: 0\r\n\r\n`);
    const info = tickets.take(url.searchParams.get('ticket'));
    const cfg = config();
    if (!info) return refuse('401 Unauthorized');
    if (!cfg) return refuse('503 Service Unavailable');
    const target = new URL(cfg.url);
    const headers = {
      connection: 'Upgrade',
      upgrade: 'websocket',
      'x-ears-key': cfg.key,
      'x-household': String(info.household),
      'x-name-only': info.nameOnly ? '1' : '0',
      'x-voices-only': info.voicesOnly === false ? '0' : '1',
      ...(info.person ? { 'x-person': info.person } : {}),   // the signed-in person: their own device counts as them
    };
    for (const h of PASS) if (req.headers[h]) headers[h] = req.headers[h];
    const client = target.protocol === 'https:' ? https : http;
    const upstream = client.request({
      hostname: target.hostname, port: target.port || (target.protocol === 'https:' ? 443 : 80),
      path: '/listen', method: 'GET', headers, timeout: 15000,
    });
    upstream.on('upgrade', (res, upSocket, upHead) => {
      const lines = [`HTTP/1.1 ${res.statusCode} ${res.statusMessage}`];
      for (let i = 0; i < res.rawHeaders.length; i += 2) lines.push(`${res.rawHeaders[i]}: ${res.rawHeaders[i + 1]}`);
      socket.write(`${lines.join('\r\n')}\r\n\r\n`);
      if (upHead?.length) socket.write(upHead);
      if (head?.length) upSocket.write(head);
      socket.setNoDelay(true);
      upSocket.setNoDelay(true);
      upSocket.pipe(socket);
      socket.pipe(upSocket);
      const close = () => { upSocket.destroy(); socket.destroy(); };
      upSocket.on('error', close);
      socket.on('error', close);
      upSocket.on('close', close);
      socket.on('close', close);
    });
    upstream.on('response', res => { res.resume(); refuse(`${res.statusCode} ${res.statusMessage}`); });
    upstream.on('timeout', () => upstream.destroy(new Error('timeout')));
    upstream.on('error', error => {
      log.warn?.(`Mavae's ears unreachable: ${error?.message ?? error}`);
      refuse('502 Bad Gateway');
    });
    upstream.end();
  });
}

export function registerEarsRoutes(app, { pool, tickets, limiter, bridgeKey, sameKey, householdFor, householdProblem = null, config = earsConfig, fetchImpl = fetch, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 30, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Slow down a little, please.' } });
  const text = (v, max) => (typeof v === 'string' ? v.trim().slice(0, max) : '');

  async function ears(path, body) {
    const cfg = config();
    if (!cfg) return { status: 503, body: { ok: false, error: "Mavae's ears aren't set up yet (tools\\setup-mavae-ears.ps1)." } };
    try {
      const r = await fetchImpl(`${cfg.url}${path}`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(120000),
        headers: { 'Content-Type': 'application/json', 'X-Ears-Key': cfg.key }, body: JSON.stringify(body),
      });
      return { status: r.ok ? 200 : 502, body: r.ok ? await r.json() : { ok: false, error: "Mavae's ears had a problem. Try again in a moment." } };
    } catch (error) {
      log.warn?.(`Mavae's ears: ${error?.message ?? error}`);
      return { status: 502, body: { ok: false, error: "I can't reach Mavae's ears right now." } };
    }
  }

  // ---- MILLITOP TV devices
  app.post('/api/device/mavae/ears/ticket', limit, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!match) return res.status(401).json({ error: 'Device authentication required.' });
    try {
      const r = await pool.query(`
        SELECT d.id, d.household_id FROM millitop_tv.device_credentials c
        JOIN millitop_tv.devices d ON d.id = c.device_id
        JOIN millitop_tv.households h ON h.id = d.household_id
        WHERE c.token_hash = $1 AND c.revoked_at IS NULL AND (c.expires_at IS NULL OR c.expires_at > now())
          AND d.revoked_at IS NULL AND h.active = true LIMIT 1`, [createHash('sha256').update(match[1]).digest('hex')]);
      if (!r.rowCount) return res.status(401).json({ error: 'Device credential is invalid or revoked.' });
      if (!config()) return res.status(503).json({ error: "Mavae's ears aren't set up yet." });
      const ticket = tickets.issue({
        household: r.rows[0].household_id, device: r.rows[0].id,
        nameOnly: req.body?.name_only === true, voicesOnly: req.body?.voices_only !== false,
      });
      res.json({ ticket, path: '/api/mavae/ears' });
    } catch {
      res.status(503).json({ error: 'Device access could not be verified.' });
    }
  });

  // ---- Home Hub (its server vouches for the signed-in member)
  async function hubHousehold(req, res) {
    const key = bridgeKey?.();
    if (!key) { res.status(503).json({ ok: false, error: 'Home Hub is not connected yet.' }); return null; }
    if (!sameKey(req.get('x-hub-key') ?? '', key)) { res.status(401).json({ ok: false, error: 'Not allowed.' }); return null; }
    const member = req.body?.member && typeof req.body.member === 'object' ? req.body.member : {};
    const emails = Array.isArray(req.body?.admin_emails) ? req.body.admin_emails.filter(e => typeof e === 'string').slice(0, 10) : [];
    let household = null;
    const query = { email: text(member.email, 320).toLowerCase() || null, emails };
    try {
      household = await householdFor(query);
    } catch {
      household = null;
    }
    if (!household) {
      let why = "I couldn't tell which household this Home Hub belongs to.";
      try { if (householdProblem) why = (await householdProblem(query)) || why; } catch { /* keep the plain message */ }
      log.warn?.(`Mavae ears: no household for Home Hub request (${why})`);
      res.status(404).json({ ok: false, error: why, code: 'no_household' });
      return null;
    }
    return household;
  }

  app.post('/api/hub/ears/ticket', limit, async (req, res) => {
    const household = await hubHousehold(req, res);
    if (!household) return;
    if (!config()) return res.status(503).json({ ok: false, error: "Mavae's ears aren't set up yet." });
    res.json({ ok: true, ticket: tickets.issue({ household, nameOnly: req.body?.name_only === true, voicesOnly: req.body?.voices_only !== false,
      person: String(req.body?.member?.name ?? '').replace(/[^A-Za-z0-9 _'.-]/g, '').slice(0, 64) }), path: '/api/mavae/ears' });
  });

  app.post('/api/hub/ears/enroll', limit, async (req, res) => {
    const household = await hubHousehold(req, res);
    if (!household) return;
    const samples = Array.isArray(req.body?.samples) ? req.body.samples.filter(s => typeof s === 'string').slice(0, 12) : [];
    const person = text(req.body?.person, 64);
    if (!person || samples.length < 3) return res.status(400).json({ ok: false, error: 'Please record all the phrases.' });
    const out = await ears('/enroll', { household, person, samples });
    res.status(out.status).json(out.body);
  });

  app.post('/api/hub/ears/voices', limit, async (req, res) => {
    const household = await hubHousehold(req, res);
    if (!household) return;
    const out = await ears('/voices', { household });
    res.status(out.status).json(out.body);
  });

  app.post('/api/hub/ears/forget', limit, async (req, res) => {
    const household = await hubHousehold(req, res);
    if (!household) return;
    const out = await ears('/forget', { household, person: text(req.body?.person, 64) });
    res.status(out.status).json(out.body);
  });

  app.get('/api/admin/mavae/ears/status', async (_req, res) => {
    const cfg = config();
    if (!cfg) return res.json({ connected: false, reason: 'Run tools\\setup-mavae-ears.ps1.' });
    try {
      const r = await fetchImpl(`${cfg.url}/health`, { signal: AbortSignal.timeout(5000) });
      res.json({ connected: r.ok, ...(r.ok ? await r.json() : {}) });
    } catch (error) {
      res.json({ connected: false, reason: error?.message ?? 'No answer.' });
    }
  });
}
