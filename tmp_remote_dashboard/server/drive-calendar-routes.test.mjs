import test from 'node:test';
import assert from 'node:assert/strict';
import { registerDriveCalendarRoutes } from './drive-calendar-routes.mjs';

function setup({ allowed = true, hubAnswer = { ok: true, found: true, events: [{ title: 'Dinner' }] }, hubStatus = 200, bridge = 'bridge-key' } = {}) {
  const routes = new Map();
  const app = { post: (path, ...handlers) => routes.set(path, handlers) };
  const hubCalls = [];
  registerDriveCalendarRoutes(app, {
    limiter: () => (_req, _res, next) => next(),
    driveKey: () => 'drive-key', bridgeKey: () => bridge, sameKey: (a, b) => a === b,
    access: { allows: async (email, name) => { assert.equal(name, 'homehub'); return allowed; } },
    fetchImpl: async (url, init) => { hubCalls.push({ url, init }); return { ok: hubStatus === 200, status: hubStatus, json: async () => hubAnswer }; },
    log: { warn() {} }
  });
  async function call(path, body, key = 'drive-key') {
    const [limit, auth, handler] = routes.get(path);
    const req = { body, get: h => (h === 'x-drive-key' ? key : '') };
    const out = { status: 200, body: null, headers: {} };
    const res = { set(k, v) { out.headers[k] = v; return res; }, status(c) { out.status = c; return res; }, json(b) { out.body = b; return res; } };
    let proceed = false;
    auth(req, res, () => { proceed = true; });
    if (proceed) await handler(req, res);
    return out;
  }
  return { call, hubCalls };
}

test('only Drive (with its key) can ask, and only for people who have Home Hub', async () => {
  const s = setup();
  assert.equal((await s.call('/api/drive/calendar/hub/events', { email: 'a@b.co' }, 'wrong')).status, 401);
  const ok = await s.call('/api/drive/calendar/hub/events', { email: 'Rachel@Family.example', start: '2026-12-01T00:00', end: '2026-12-31' });
  assert.deepEqual(ok.body.events, [{ title: 'Dinner' }]);
  assert.equal(s.hubCalls[0].url, 'https://hub.millitop.net/api/bridge/calendar/events');
  assert.equal(s.hubCalls[0].init.headers['x-hub-key'], 'bridge-key');
  assert.deepEqual(JSON.parse(s.hubCalls[0].init.body), { email: 'rachel@family.example', start: '2026-12-01', end: '2026-12-31' });

  const nohub = setup({ allowed: false });
  assert.deepEqual((await nohub.call('/api/drive/calendar/hub/events', { email: 'a@b.co' })).body, { found: false, events: [] });
  assert.equal(nohub.hubCalls.length, 0, 'people without Home Hub never reach it');
  assert.equal((await s.call('/api/drive/calendar/hub/events', { email: 'nope' })).status, 400);
});

test('Home Hub being down just means no Hub events, and scheduled meetings are passed on cleanly', async () => {
  const down = setup({ hubStatus: 502 });
  const r = await down.call('/api/drive/calendar/hub/events', { email: 'a@b.co', start: '2026-12-01', end: '2026-12-02' });
  assert.deepEqual([r.status, r.body.events, r.body.unavailable], [200, [], true]);

  const s = setup({ hubAnswer: { ok: true, found: true, id: 7 } });
  await s.call('/api/drive/calendar/hub/create', { email: 'a@b.co', title: 'Call', start_date: '2026-12-05', start_time: '14:30', end_time: '15:30', link: 'https://files/x', invitees: ['c@d.co', 'bad', 5] });
  const sent = JSON.parse(s.hubCalls[0].init.body);
  assert.deepEqual(sent.invitees, ['c@d.co']);
  assert.equal(s.hubCalls[0].url, 'https://hub.millitop.net/api/bridge/calendar/create');
});
