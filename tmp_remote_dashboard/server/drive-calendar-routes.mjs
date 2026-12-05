// Drive's calendar asks the dashboard for a person's Home Hub events (and to add a scheduled video
// meeting to them). The dashboard is the trust broker: Drive proves itself with the drive key, the
// person must have Home Hub switched on (tvadmin > App access), and the request goes on to Home Hub
// with the bridge key Hub already shares with MILLITOP.

const EMAIL = /^[^\s@]{1,128}@[^\s@]{1,190}$/;

export function registerDriveCalendarRoutes(app, { limiter, driveKey, bridgeKey, sameKey, access, hubUrl = 'https://hub.millitop.net', fetchImpl = fetch, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 120, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many calendar requests.' } });
  const hub = String(hubUrl).replace(/\/+$/, '');

  function drive(req, res, next) {
    const key = driveKey?.();
    if (!key) return res.status(503).json({ error: 'Not set up.' });
    if (!sameKey(req.get('x-drive-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    next();
  }

  async function forward(req, res, path, pick) {
    res.set('Cache-Control', 'no-store');
    const email = String(req.body?.email ?? '').trim().toLowerCase();
    if (!EMAIL.test(email)) return res.status(400).json({ error: 'An email is required.' });
    // Not everyone has Home Hub: they just have no Hub events.
    if (access && !(await access.allows(email, 'homehub'))) return res.json({ found: false, events: [] });
    const key = bridgeKey?.();
    if (!key) return res.json({ found: false, events: [], unavailable: true });
    try {
      const response = await fetchImpl(`${hub}${path}`, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(12000),
        headers: { 'content-type': 'application/json', 'x-hub-key': key, 'user-agent': 'MillitopDashboard-Drive/1' },
        body: JSON.stringify({ email, ...pick(req.body ?? {}) })
      });
      if (!response.ok) throw new Error(`Home Hub answered ${response.status}`);
      const body = await response.json();
      return res.json(body);
    } catch (error) {
      log.warn?.(`Drive calendar: Home Hub unavailable (${error?.message ?? error})`);
      return res.json({ found: false, events: [], unavailable: true });
    }
  }

  app.post('/api/drive/calendar/hub/events', limit, drive, (req, res) =>
    forward(req, res, '/api/bridge/calendar/events', b => ({ start: String(b.start ?? '').slice(0, 10), end: String(b.end ?? '').slice(0, 10) })));

  app.post('/api/drive/calendar/hub/create', limit, drive, (req, res) =>
    forward(req, res, '/api/bridge/calendar/create', b => ({
      title: String(b.title ?? '').slice(0, 160), start_date: String(b.start_date ?? '').slice(0, 10),
      start_time: String(b.start_time ?? '').slice(0, 5), end_time: String(b.end_time ?? '').slice(0, 5),
      link: String(b.link ?? '').slice(0, 300), notes: String(b.notes ?? '').slice(0, 2000),
      invitees: (Array.isArray(b.invitees) ? b.invitees : []).filter(e => typeof e === 'string' && EMAIL.test(e)).slice(0, 100)
    })));
}
