import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import express from 'express';
import { JournalStore, cleanDetails, cleanHubEvent, registerMavaeJournalRoutes, watchKind } from './mavae-journal.mjs';

const H = '11111111-1111-4111-8111-111111111111';
const D = '22222222-2222-4222-8222-222222222222';
const TOKEN = 'mtv_' + 'a'.repeat(43);

// A tiny in-memory stand-in for the journal table.
function fakePool() {
  const rows = [];
  let id = 0;
  const pool = {
    rows,
    async query(sql, p = []) {
      const q = sql.replace(/\s+/g, ' ').trim();
      if (q.startsWith('SELECT id, item_id FROM millitop_tv.mavae_journal')) {
        const open = rows.filter(r => r.device_id === p[0] && !r.ended_at && r.kind.startsWith('watch.')).reverse();
        return { rows: open, rowCount: open.length };
      }
      if (q.startsWith('UPDATE millitop_tv.mavae_journal SET ended_at = $2')) {
        for (const r of rows) if (p[0].includes(r.id)) { r.ended_at = p[1]; r.last_seen_at = p[1]; }
        return { rows: [], rowCount: p[0].length };
      }
      if (q.startsWith('UPDATE millitop_tv.mavae_journal SET last_seen_at')) {
        rows.find(r => r.id === p[0]).last_seen_at = p[1];
        return { rows: [], rowCount: 1 };
      }
      if (q.startsWith('SELECT who, item_id, title, source_name, started_at')) {
        const out = rows.filter(r => r.household_id === p[0] && r.app === 'tv' && /^(tvg|name):/.test(r.item_id ?? ''))
          .map(r => ({ ...r, ended_at: r.ended_at ?? r.last_seen_at }));
        return { rows: out, rowCount: out.length };
      }
      if (q.includes('FROM millitop_tv.profile_sync_entities')) {
        return { rows: [{ payload: { profiles: [{ id: 2, name: 'Harley' }] } }], rowCount: 1 };
      }
      if (q.startsWith("INSERT INTO millitop_tv.mavae_journal (household_id, app, kind, who, profile_id")) {
        rows.push({ id: ++id, household_id: p[0], app: 'tv', kind: p[1], who: p[2], profile_id: p[3], device_id: p[4], device_name: 'Kids Shield', item_id: p[5], title: p[6], source_name: p[7], started_at: p[8], ended_at: null });
        return { rows: [{ id }], rowCount: 1 };
      }
      if (q.startsWith("INSERT INTO millitop_tv.mavae_journal (household_id, app, kind, who, title, details")) {
        rows.push({ id: ++id, household_id: p[0], app: 'hub', kind: p[1], who: p[2], title: p[3], details: JSON.parse(p[4]), started_at: p[5], ended_at: p[5] });
        return { rows: [], rowCount: 1 };
      }
      if (q.includes('FROM millitop_tv.device_credentials c')) {
        const ok = p[0] === createHash('sha256').update(TOKEN).digest('hex');
        return ok ? { rows: [{ id: D, household_id: H }], rowCount: 1 } : { rows: [], rowCount: 0 };
      }
      throw new Error(`unexpected query: ${q.slice(0, 80)}`);
    },
  };
  return pool;
}

test('kinds and details are kept small and safe', () => {
  assert.equal(watchKind('channel'), 'watch.channel');
  assert.equal(watchKind('Movie!'), 'watch.movie');
  assert.equal(watchKind(''), 'watch.other');
  assert.deepEqual(cleanDetails({ list: 'Costco', pin: '1234', count: 2, nested: { a: 1 }, 'bad key': 'x' }), { list: 'Costco', count: 2 });
  assert.equal(cleanHubEvent({ kind: 'DROP TABLE' }), null);
  const now = new Date('2026-11-30T12:00:00Z');
  const e = cleanHubEvent({ kind: 'shopping.add', title: 'milk', at: '2030-01-01T00:00:00Z' }, now);
  assert.equal(e.kind, 'shopping.add');
  assert.equal(e.at.getTime(), now.getTime(), 'a future time becomes now');
});

test('a TV tune is one entry; a new channel closes the last one; stop closes it', async () => {
  const pool = fakePool();
  let clock = new Date('2026-11-30T23:30:00Z');
  const store = new JournalStore(pool, { now: () => clock });
  const base = { householdId: H, deviceId: D, profileId: 2, mediaType: 'channel', sourceName: 'IPTV' };
  await store.watch({ ...base, mediaId: 'food', title: 'Food Network', active: true });
  assert.equal(pool.rows.length, 1);
  assert.equal(pool.rows[0].who, 'Harley');
  assert.equal(pool.rows[0].kind, 'watch.channel');
  clock = new Date('2026-11-30T23:35:00Z');
  const again = await store.watch({ ...base, mediaId: 'food', title: 'Food Network', active: true });
  assert.ok(again.kept, 'the same channel again is not a new entry');
  clock = new Date('2026-11-30T23:50:00Z');
  await store.watch({ ...base, mediaId: 'disney', title: 'Disney Channel', active: true });
  assert.equal(pool.rows.length, 2);
  assert.equal(pool.rows[0].ended_at.toISOString(), '2026-11-30T23:50:00.000Z');
  clock = new Date('2026-12-01T00:40:00Z');
  await store.watch({ ...base, mediaId: 'disney', title: 'Disney Channel', active: false });
  assert.equal(pool.rows[1].ended_at.toISOString(), '2026-12-01T00:40:00.000Z');
  assert.deepEqual(await store.watch({ ...base, deviceId: 'not-a-device', mediaId: 'x', active: true }), { skipped: true });
});

async function serve(pool, opts = {}) {
  const app = express();
  app.use(express.json());
  const limiter = () => (_q, _s, n) => n();
  const journal = registerMavaeJournalRoutes(app, {
    pool, limiter, sweepEveryMs: 0, log: { warn() {} },
    bridgeKey: () => 'hub-key-' + 'x'.repeat(30), sameKey: (a, b) => a === b,
    householdFor: async ({ emails }) => (emails.includes('mom@example.com') ? H : null), ...opts,
  });
  app.post('/api/device/live-tv/playback', journal.watchPlayback);
  app.post('/api/device/live-tv/playback', (req, res) => (req.body.title ? res.json({ accepted: true }) : res.status(400).json({ error: 'x' })));
  const server = app.listen(0);
  await new Promise(r => server.once('listening', r));
  const url = `http://127.0.0.1:${server.address().port}`;
  return { url, close: () => new Promise(r => { server.closeAllConnections?.(); server.close(r); }) };
}
const wait = () => new Promise(r => setTimeout(r, 50));

test('accepted playback reports from a signed-in TV are journaled; refused ones are not', async () => {
  const pool = fakePool();
  const s = await serve(pool);
  try {
    const post = (body, token = TOKEN) => fetch(`${s.url}/api/device/live-tv/playback`, {
      method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${token}` }, body: JSON.stringify(body) });
    assert.equal((await post({ action: 'status', profileId: 2, mediaType: 'channel', mediaId: 'food', title: 'Food Network', sourceName: 'IPTV', active: true })).status, 200);
    await wait();
    assert.equal(pool.rows.length, 1);
    assert.equal((await post({ action: 'status', mediaType: 'channel', mediaId: 'x', active: true })).status, 400);
    assert.equal((await post({ action: 'status', profileId: 2, mediaType: 'channel', mediaId: 'y', title: 'Y', sourceName: 'IPTV', active: true }, 'mtv_' + 'b'.repeat(43))).status, 200);
    await wait();
    assert.equal(pool.rows.length, 1, 'unknown devices and refused reports add nothing');
  } finally {
    await s.close();
  }
});

test('Home Hub needs the bridge key and a linked household', async () => {
  const pool = fakePool();
  const s = await serve(pool);
  try {
    const post = (body, key = 'hub-key-' + 'x'.repeat(30)) => fetch(`${s.url}/api/hub/journal`, {
      method: 'POST', headers: { 'content-type': 'application/json', 'x-hub-key': key }, body: JSON.stringify(body) });
    assert.equal((await post({ events: [] }, 'wrong')).status, 401);
    assert.equal((await post({ admin_emails: ['stranger@example.com'], events: [{ kind: 'chore.done' }] })).status, 404);
    const ok = await post({ admin_emails: ['mom@example.com'], events: [{ kind: 'chore.done', who: 'Harley', title: 'Feed the cat' }, { kind: 'bad kind!' }] });
    assert.equal(ok.status, 200);
    assert.deepEqual(await ok.json(), { saved: 1 });
    assert.equal(pool.rows[0].title, 'Feed the cat');
  } finally {
    await s.close();
  }
});


test('usual morning channel: most mornings wins, per person, falls back to the household', async () => {
  const pool = fakePool();
  const store = new JournalStore(pool);
  const at = (day, h, m = 0) => new Date(Date.UTC(2026, 10, day, h + 5, m)); // New York is UTC-5 in November
  const add = (who, item, title, day, h, mins) => pool.rows.push({ id: pool.rows.length + 1, household_id: H, app: 'tv', kind: 'watch.live_tv', who, item_id: item,
    title, source_name: 'IPTV', started_at: at(day, h), ended_at: new Date(at(day, h).getTime() + mins * 60000) });
  add('Rachel', 'tvg:gma', 'Good Morning America', 2, 7, 40);
  add('Rachel', 'tvg:gma', 'Good Morning America', 3, 7, 30);
  add('Rachel', 'tvg:news', 'News 11', 4, 7, 90);          // one long morning loses to two mornings
  add('Rachel', 'tvg:movies', 'Movie Channel', 4, 21, 120); // evening, ignored
  add('Rachel', 'tvg:blip', 'Blip', 5, 8, 1);               // under 2 minutes, ignored
  add('Kids', 'tvg:toons', 'Cartoons', 2, 7, 60);
  const rachel = await store.usualWatch(H, 'Rachel', { tz: 'America/New_York', fromHour: 5, toHour: 10 });
  assert.equal(rachel.matched, 'person');
  assert.equal(rachel.channel.id, 'tvg:gma');
  assert.equal(rachel.channel.mornings, 2);
  assert.deepEqual(rachel.others.map(c => c.id), ['tvg:news']);
  const mykal = await store.usualWatch(H, 'Mykal', { tz: 'America/New_York', fromHour: 5, toHour: 10 });
  assert.equal(mykal.matched, 'household');
  const none = await store.usualWatch(H, 'Rachel', { tz: 'America/New_York', fromHour: 12, toHour: 13 });
  assert.equal(none.channel, null);
});
