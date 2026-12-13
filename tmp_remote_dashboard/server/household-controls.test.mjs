import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { HouseholdControls, registerHouseholdControlRoutes, normalizeFeatures, FEATURES } from './household-controls.mjs';

const HH = '2d7ea297-b387-4165-9f55-9fcb3f7f4f02';
const TOKEN = 'mtv_' + 'a'.repeat(43);
const HASH = createHash('sha256').update(TOKEN).digest('hex');

function fakePool() {
  const state = { controls: new Map(), events: [], failReads: false };
  return {
    state,
    async query(sql, params = []) {
      if (sql.includes('FROM millitop_tv.device_credentials')) {
        return params[0] === HASH ? { rowCount: 1, rows: [{ household_id: HH }] } : { rowCount: 0, rows: [] };
      }
      if (sql.includes('SELECT 1 FROM millitop_tv.households')) return params[0] === HH ? { rowCount: 1, rows: [{}] } : { rowCount: 0, rows: [] };
      if (sql.includes('FROM millitop_tv.household_controls WHERE')) {
        if (state.failReads) throw new Error('db down');
        const row = state.controls.get(params[0]);
        return { rowCount: row ? 1 : 0, rows: row ? [row] : [] };
      }
      if (sql.includes('INSERT INTO millitop_tv.household_controls')) {
        const prev = state.controls.get(params[0]);
        state.controls.set(params[0], { household_id: params[0], locked: params[1], lock_reason: params[2], features: JSON.parse(params[3]), locked_at: params[1] ? (prev?.locked ? prev.locked_at : new Date()) : null, updated_by: params[5], updated_at: new Date() });
        return { rowCount: 1, rows: [] };
      }
      if (sql.includes('INSERT INTO millitop_tv.household_control_events')) {
        state.events.push({ action: params[1], details: JSON.parse(params[2]), actor: params[3], created_at: new Date() });
        return { rowCount: 1, rows: [] };
      }
      if (sql.includes('FROM millitop_tv.household_control_events')) return { rowCount: state.events.length, rows: state.events.slice().reverse() };
      if (sql.includes('FROM millitop_tv.households h')) return { rowCount: 1, rows: [{ id: HH, name: 'Home', ...(state.controls.get(HH) ?? {}) }] };
      throw new Error('unexpected sql ' + sql.slice(0, 60));
    }
  };
}

function harness(pool = fakePool()) {
  const routes = {};
  const app = {
    get: (path, ...h) => { routes['GET ' + path] = h; },
    post: (path, ...h) => { routes['POST ' + path] = h; },
    put: (path, ...h) => { routes['PUT ' + path] = h; }
  };
  registerHouseholdControlRoutes(app, pool);
  const call = async (key, { params = {}, body = {}, headers = {}, admin = { email: 'me@example.com' } } = {}) => {
    const req = { params, body, admin, get: n => headers[n.toLowerCase()] };
    const res = { code: 200, body: null, headers: {}, status(c) { this.code = c; return this; }, json(b) { this.body = b; return this; }, set(k, v) { this.headers[k] = v; return this; } };
    const fns = routes[key];
    for (const fn of fns) {
      let moved = false;
      await fn(req, res, () => { moved = true; });
      if (!moved) break;
    }
    return res;
  };
  return { pool, call };
}

test('features default to off and ignore unknown names', () => {
  assert.deepEqual(normalizeFeatures({}), { music: false, youtube: false, podcasts: false });
  assert.deepEqual(normalizeFeatures({ music: true, bogus: true, youtube: 'yes' }), { music: true, youtube: false, podcasts: false });
  assert.deepEqual(FEATURES, ['music', 'youtube', 'podcasts']);
});

test('a household with no row is unlocked with every extra off', async () => {
  const h = harness();
  const res = await h.call('POST /api/device/service/access', { headers: { authorization: `Bearer ${TOKEN}` } });
  assert.equal(res.code, 200);
  assert.deepEqual(res.body, { locked: false, reason: '', features: { music: false, youtube: false, podcasts: false } });
  assert.equal(res.headers['Cache-Control'], 'no-store');
});

test('lock gives the device the reason, unlock clears it', async () => {
  const h = harness();
  const put = await h.call('PUT /api/admin/households/:id/controls', { params: { id: HH }, body: { locked: true, reason: 'December invoice unpaid' } });
  assert.equal(put.body.locked, true);
  const dev = await h.call('POST /api/device/service/access', { headers: { authorization: `Bearer ${TOKEN}` } });
  assert.equal(dev.body.locked, true);
  assert.equal(dev.body.reason, 'December invoice unpaid');
  const off = await h.call('PUT /api/admin/households/:id/controls', { params: { id: HH }, body: { locked: false } });
  assert.equal(off.body.locked, false);
  assert.equal(off.body.reason, '');
  assert.deepEqual(h.pool.state.events.map(e => e.action), ['lock', 'unlock']);
});

test('a lock with no reason still shows a pay-your-bill message', async () => {
  const h = harness();
  await h.call('PUT /api/admin/households/:id/controls', { params: { id: HH }, body: { locked: true } });
  const dev = await h.call('POST /api/device/service/access', { headers: { authorization: `Bearer ${TOKEN}` } });
  assert.match(dev.body.reason, /Open Account to pay/);
});

test('turning a feature on does not disturb the others or the lock', async () => {
  const h = harness();
  await h.call('PUT /api/admin/households/:id/controls', { params: { id: HH }, body: { features: { music: true } } });
  await h.call('PUT /api/admin/households/:id/controls', { params: { id: HH }, body: { features: { podcasts: true } } });
  const dev = await h.call('POST /api/device/service/access', { headers: { authorization: `Bearer ${TOKEN}` } });
  assert.deepEqual(dev.body.features, { music: true, youtube: false, podcasts: true });
  assert.equal(dev.body.locked, false);
});

test('a database error never locks a household out', async () => {
  const h = harness();
  h.pool.state.failReads = true;
  const dev = await h.call('POST /api/device/service/access', { headers: { authorization: `Bearer ${TOKEN}` } });
  assert.equal(dev.code, 200);
  assert.equal(dev.body.locked, false);
  assert.equal(dev.body.degraded, true);
});

test('devices need a valid token', async () => {
  const h = harness();
  assert.equal((await h.call('POST /api/device/service/access', {})).code, 401);
  assert.equal((await h.call('POST /api/device/service/access', { headers: { authorization: 'Bearer mtv_' + 'b'.repeat(43) } })).code, 401);
});

test('admin input is checked', async () => {
  const h = harness();
  assert.equal((await h.call('PUT /api/admin/households/:id/controls', { params: { id: 'nope' }, body: {} })).code, 400);
  const other = '3d7ea297-b387-4165-9f55-9fcb3f7f4f02';
  assert.equal((await h.call('PUT /api/admin/households/:id/controls', { params: { id: other }, body: { locked: true } })).code, 404);
  const long = await h.call('PUT /api/admin/households/:id/controls', { params: { id: HH }, body: { locked: true, reason: 'x'.repeat(301) } });
  assert.equal(long.code, 400);
});

test('the admin list and history show the change', async () => {
  const h = harness();
  await h.call('PUT /api/admin/households/:id/controls', { params: { id: HH }, body: { locked: true, reason: 'Past due', features: { youtube: true } } });
  const list = await h.call('GET /api/admin/household-controls');
  assert.equal(list.body.households[0].locked, true);
  assert.equal(list.body.households[0].features.youtube, true);
  const one = await h.call('GET /api/admin/households/:id/controls', { params: { id: HH } });
  assert.equal(one.body.events[0].actor, 'me@example.com');
});
