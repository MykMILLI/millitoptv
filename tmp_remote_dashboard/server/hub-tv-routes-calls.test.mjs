import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import test from 'node:test';
import { registerHubCallRoutes } from './hub-tv-routes-calls.mjs';

const TOKEN = `mtv_${'b'.repeat(43)}`;
function setup({ household = 'home', status = 200, answer = { ok: true, found: true, signals: [], notes: [] } } = {}) {
  const routes = {}; const calls = [];
  const app = { post: (path, _l, fn) => { routes[path] = fn; } };
  const pool = { query: async (_sql, [hash]) => ({ rowCount: hash === createHash('sha256').update(TOKEN).digest('hex') ? 1 : 0, rows: [{ household_id: household }] }) };
  registerHubCallRoutes(app, { pool, limiter: () => null, bridgeKey: () => 'k'.repeat(30), hubUrl: 'https://hub.example/', homeHousehold: 'home',
    fetchImpl: async (url, init) => { calls.push({ url, init, body: JSON.parse(init.body) }); return { ok: status < 400, status, json: async () => answer }; }, log: { warn() {} } });
  const call = async (body, auth = `Bearer ${TOKEN}`) => {
    const out = {};
    await routes['/api/device/hub-calls']({ get: (h) => (h === 'authorization' ? auth : ''), body }, { set() {}, status(c) { out.code = c; return this; }, json(b) { out.body = b; return this; } });
    return out;
  };
  return { call, calls };
}

test('needs a TV credential and the Home Hub household', async () => {
  assert.equal((await setup().call({ profileName: 'Avery' }, 'Bearer nope')).code, 401);
  const other = setup({ household: 'elsewhere' });
  assert.equal((await other.call({ profileName: 'Avery' })).body.unavailable, true);
  assert.equal(other.calls.length, 0);
});

test('passes calls on to Home Hub as the profile\'s person, with the bridge key', async () => {
  const { call, calls } = setup();
  await call({ profileName: 'Avery', action: 'signal', room: 'room_x', to: 'Mykal', type: 'offer', payload: { sdp: 'v=0', type: 'offer' }, sneaky: 1 });
  assert.equal(calls[0].url, 'https://hub.example/api/bridge/calls');
  assert.equal(calls[0].init.headers['x-hub-key'], 'k'.repeat(30));
  assert.deepEqual(calls[0].body, { name: 'Avery', action: 'signal', room: 'room_x', to: 'Mykal', type: 'offer', payload: { sdp: 'v=0', type: 'offer' } });
  await call({ profileName: 'Avery', action: 'poll', after_signal: 12 });
  assert.deepEqual(calls[1].body, { name: 'Avery', action: 'poll', after_signal: 12 });     // no after_note: a first look
  await call({ profileName: 'Avery', action: 'rm -rf' });
  assert.equal(calls[2].body.action, 'poll');
});

test('Home Hub\'s "that call is over" reaches the app as it is', async () => {
  const { call } = setup({ status: 410, answer: { ok: false, error: 'That call is over.' } });
  const out = await call({ profileName: 'Avery', action: 'join', room: 'room_x' });
  assert.equal(out.code, 410); assert.equal(out.body.error, 'That call is over.');
});
