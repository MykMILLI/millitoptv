import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { registerHubSportsRoutes } from './hub-tv-routes-sports.mjs';

const TOKEN = `mtv_${'a'.repeat(43)}`;
function setup({ household = 'home', hub = async () => ({ ok: true, status: 200, json: async () => ({ found: true, games: [{ id: '1' }] }) }) } = {}) {
  const routes = {}; const calls = [];
  const app = { post: (path, _l, fn) => { routes[path] = fn; } };
  const pool = { query: async (_sql, [hash]) => ({ rowCount: hash === createHash('sha256').update(TOKEN).digest('hex') ? 1 : 0, rows: [{ household_id: household }] }) };
  registerHubSportsRoutes(app, { pool, limiter: () => null, bridgeKey: () => 'k'.repeat(30), hubUrl: 'https://hub.example', homeHousehold: 'home',
    fetchImpl: async (url, init) => { calls.push({ url, init, body: JSON.parse(init.body) }); return hub(); }, log: { warn() {} } });
  const call = async (body, auth = `Bearer ${TOKEN}`) => {
    const out = {};
    await routes['/api/device/sports']({ get: (h) => (h === 'authorization' ? auth : ''), body }, { set() {}, status(c) { out.code = c; return this; }, json(b) { out.body = b; return this; } });
    return out;
  };
  return { call, calls };
}

test('needs a TV credential', async () => {
  assert.equal((await setup().call({ profileName: 'Mykal' }, 'Bearer nope')).code, 401);
});

test('only the Home Hub household reaches Home Hub', async () => {
  const { call, calls } = setup({ household: 'someone-else' });
  const out = await call({ profileName: 'Mykal' });
  assert.equal(out.body.unavailable, true); assert.equal(calls.length, 0);
});

test('scores go to Home Hub with the bridge key, cached briefly; following clears the cache', async () => {
  const { call, calls } = setup();
  const a = await call({ profileName: 'Mykal', tz: 300 });
  assert.equal(a.body.games[0].id, '1');
  assert.equal(calls[0].url, 'https://hub.example/api/bridge/sports');
  assert.equal(calls[0].init.headers['x-hub-key'], 'k'.repeat(30));
  assert.deepEqual(calls[0].body, { name: 'Mykal', action: 'scores', tz: 300 });
  await call({ profileName: 'Mykal', tz: 300 });
  assert.equal(calls.length, 1);
  await call({ profileName: 'Mykal', action: 'follow', league: 'wnba', team_id: '9', follow: false });
  assert.equal(calls[1].body.follow, false);
  await call({ profileName: 'Mykal', tz: 300 });
  assert.equal(calls.length, 3);
});
