import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';

import { registerLiveTvRoutes } from './live-tv-routes.mjs';

const token = `mtv_${'b'.repeat(43)}`;
const hash = createHash('sha256').update(token).digest('hex');
const household = '664d46b2-dd0a-41d5-b420-f1875b7d5ad3';

// An in-memory stand-in for the few tables these routes touch.
function fakePool(rows) {
  let revision = 0;
  const connection = {
    async query(sql, args = []) {
      const text = String(sql).trim();
      if (/^(BEGIN|COMMIT|ROLLBACK)/.test(text)) return { rowCount: 0, rows: [] };
      if (text.includes('FROM millitop_tv.device_credentials')) {
        return args[0] === hash
          ? { rowCount: 1, rows: [{ id: 'dev-1', household_id: household }] }
          : { rowCount: 0, rows: [] };
      }
      if (text.includes('INTO millitop_tv.profile_sync_heads')) return { rowCount: 0, rows: [] };
      if (text.includes('FROM millitop_tv.profile_sync_heads')) return { rowCount: 1, rows: [{ revision }] };
      if (text.includes('UPDATE millitop_tv.profile_sync_heads')) {
        revision += 1;
        return { rowCount: 1, rows: [{ revision }] };
      }
      if (text.includes('INTO millitop_tv.profile_sync_events')) return { rowCount: 1, rows: [] };
      if (text.includes('INSERT INTO millitop_tv.profile_sync_entities')) {
        const key = args[2];
        rows.set(key, { entity_key: key, payload: JSON.parse(args[4]), updated_at: new Date() });
        return { rowCount: 1, rows: [] };
      }
      if (text.includes('FROM millitop_tv.profile_sync_entities')) {
        if (text.includes('entity_key LIKE')) {
          return { rowCount: 1, rows: [...rows.values()].filter(r => r.entity_key.startsWith('live_tv_config:')) };
        }
        const wanted = Array.isArray(args[2]) ? args[2] : [args[2]];
        const hits = wanted.map(k => rows.get(k)).filter(Boolean);
        return { rowCount: hits.length, rows: hits };
      }
      throw new Error(`unexpected query: ${text.slice(0, 80)}`);
    },
    release() {},
  };
  return { async connect() { return connection; } };
}

function setup(rows) {
  const routes = new Map();
  registerLiveTvRoutes(
    { get: (r, ...f) => routes.set(`GET ${r}`, f), post: (r, ...f) => routes.set(`POST ${r}`, f) },
    fakePool(rows),
    (_req, _res, next) => next(),
  );
  return async function call(path, body) {
    const handlers = routes.get(`POST ${path}`);
    const res = { code: 200, body: null, status(c) { this.code = c; return this; }, json(v) { this.body = v; return this; } };
    let failure = null;
    await handlers[handlers.length - 1](
      { body, get: h => (h.toLowerCase() === 'authorization' ? `Bearer ${token}` : ''), ip: '127.0.0.1' },
      res,
      e => { failure = e; },
    );
    if (failure) throw failure;
    return res;
  };
}

const profiles = rows => rows.set('live_tv_profiles:household', {
  entity_key: 'live_tv_profiles:household',
  updated_at: new Date(),
  payload: {
    profiles: [
      { id: 1, name: 'Rachel', deleted: false },
      { id: 4, name: 'Mykal', deleted: false },
      { id: 5, name: '', deleted: true },
    ],
  },
});

test('profile list is returned unchanged when nobody is duplicated', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  const res = await call('/api/device/household/profiles', { action: 'get' });
  assert.equal(res.code, 200);
  assert.deepEqual(res.body.profiles.map(p => [p.id, p.deleted]), [[1, false], [4, false], [5, true]]);
});

test('create hands out the next number and reuses an existing name', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  const made = await call('/api/device/household/profiles', { action: 'create', name: 'Sam' });
  assert.equal(made.code, 201);
  assert.equal(made.body.id, 6);
  const again = await call('/api/device/household/profiles', { action: 'create', name: ' mykal ' });
  assert.equal(again.body.id, 4);
  assert.equal(again.body.existing, true);
});

test('config upload and download round-trip for a profile', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  const state = { recentMedia: [{ title: 'Countdown', mediaId: 'a', updatedAtUtc: '2026-12-18T00:00:00Z' }] };
  const set = await call('/api/device/live-tv/config', { action: 'set', profileId: 4, sources: [], profileState: state });
  assert.equal(set.code, 200);
  assert.ok(rows.has('live_tv_config:4:household'));
  const got = await call('/api/device/live-tv/config', { action: 'get', profileId: 4 });
  assert.equal(got.body.profileState.recentMedia[0].title, 'Countdown');
});

test('two devices uploading to the same profile see each other\'s history', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  await call('/api/device/live-tv/config', { action: 'set', profileId: 4, sources: [],
    profileState: { recentMedia: [{ title: 'Countdown', mediaId: 'a', updatedAtUtc: '2026-12-18T00:00:00Z' }] } });
  await call('/api/device/live-tv/config', { action: 'set', profileId: 4, sources: [],
    profileState: { recentMedia: [{ title: 'Ted Lasso', mediaId: 'b', updatedAtUtc: '2026-12-19T00:00:00Z' }] } });
  const got = await call('/api/device/live-tv/config', { action: 'get', profileId: 4 });
  const titles = got.body.profileState.recentMedia.map(m => m.title).sort();
  assert.deepEqual(titles, ['Countdown', 'Ted Lasso']);
});

test('Rachel and Mykal stay separate', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  await call('/api/device/live-tv/config', { action: 'set', profileId: 1, sources: [],
    profileState: { recentMedia: [{ title: 'Younger', mediaId: 'r', updatedAtUtc: '2026-12-19T00:00:00Z' }] } });
  const got = await call('/api/device/live-tv/config', { action: 'get', profileId: 4 });
  assert.deepEqual(got.body.profileState?.recentMedia ?? [], []);
});

test('the Kids setup is shared by every device in the household', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  assert.equal((await call('/api/device/household/profiles', { action: 'get' })).body.kids, null);
  const saved = await call('/api/device/household/profiles', {
    action: 'setkids',
    kids: { profileId: 7, sourceProfileId: 4, config: { title: 'Avery & Harley' }, updatedAtUtc: '2026-12-19T12:00:00Z' },
  });
  assert.equal(saved.body.kids.profileId, 7);
  const seen = await call('/api/device/household/profiles', { action: 'get' });
  assert.equal(seen.body.kids.profileId, 7);
  assert.equal(seen.body.kids.config.title, 'Avery & Harley');
});

test('an older Kids update does not undo a newer one', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  await call('/api/device/household/profiles', { action: 'setkids', kids: { profileId: 7, updatedAtUtc: '2026-12-19T12:00:00Z' } });
  const stale = await call('/api/device/household/profiles', { action: 'setkids', kids: { profileId: null, updatedAtUtc: '2026-12-19T09:00:00Z' } });
  assert.equal(stale.body.kids.profileId, 7);
});

test('an upload without a TMDB key keeps the saved key', async () => {
  const rows = new Map(); profiles(rows);
  const call = setup(rows);
  await call('/api/device/live-tv/config', { action: 'set', profileId: 4, sources: [], tmdbApiKey: 'abc123', profileState: {} });
  await call('/api/device/live-tv/config', { action: 'set', profileId: 4, sources: [], tmdbApiKey: '', profileState: {} });
  const got = await call('/api/device/live-tv/config', { action: 'get', profileId: 4 });
  assert.equal(got.body.tmdbApiKey, 'abc123');
});
