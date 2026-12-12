import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { FallbackStore, FileCatalogStore, FileSubtitleStore, PgCatalogStore, PgSubtitleStore, createMediaStores, createSettingsReader } from './media-cache-stores.mjs';
import { SubtitleLibrary, libraryKeys } from './subtitle-library.mjs';
import { CatalogCache, catalogKey } from './catalog-cache.mjs';

const tmp = () => fs.mkdtemp(path.join(os.tmpdir(), 'stores-'));
const SRT = '1\n00:00:01,000 --> 00:00:02,000\nHello there, this is a subtitle line.\n';
const JSON_LIST = Buffer.from(JSON.stringify(Array.from({ length: 40 }, (_, i) => ({ id: i, name: `T${i}` }))));

/** A tiny in-memory stand-in for the three tables, matched by SQL text. */
function fakePool() {
  const records = new Map();
  const keys = new Map();
  const usage = new Map();
  const catalog = new Map();
  const calls = [];
  return {
    calls,
    async query(sql, params = []) {
      calls.push(sql.replace(/\s+/g, ' ').trim());
      const q = sql.replace(/\s+/g, ' ');
      if (/SELECT 1 FROM/.test(q)) return { rows: [] };
      if (/SELECT id, meta FROM .*subtitle_library_records/.test(q)) return { rows: [...records].map(([id, r]) => ({ id, meta: r.meta })) };
      if (/SELECT key, record_id/.test(q)) return { rows: [...keys].map(([key, record_id]) => ({ key, record_id })) };
      if (/SELECT day, downloads/.test(q)) return { rows: [...usage].map(([day, downloads]) => ({ day, downloads })).slice(-1) };
      if (/SELECT data FROM .*subtitle_library_records/.test(q)) return { rows: records.has(params[0]) ? [{ data: records.get(params[0]).data }] : [] };
      if (/INSERT INTO .*subtitle_library_records/.test(q)) { records.set(params[0], { meta: JSON.parse(params[1]), data: params[2] }); return { rows: [] }; }
      if (/INSERT INTO .*subtitle_library_keys/.test(q)) { keys.set(params[0], params[1]); return { rows: [] }; }
      if (/INSERT INTO .*subtitle_library_usage/.test(q)) { usage.set(params[0], params[1]); return { rows: [] }; }
      if (/DELETE FROM .*subtitle_library_records/.test(q)) {
        for (const id of params[0]) { records.delete(id); for (const [k, v] of keys) if (v === id) keys.delete(k); }
        return { rows: [] };
      }
      if (/SELECT key, meta FROM .*catalog_cache_entries/.test(q)) return { rows: [...catalog].map(([key, v]) => ({ key, meta: v.meta })) };
      if (/SELECT data FROM .*catalog_cache_entries/.test(q)) return { rows: catalog.has(params[0]) ? [{ data: catalog.get(params[0]).data }] : [] };
      if (/INSERT INTO .*catalog_cache_entries/.test(q)) { catalog.set(params[0], { meta: JSON.parse(params[1]), data: params[2] }); return { rows: [] }; }
      if (/DELETE FROM .*catalog_cache_entries/.test(q)) { catalog.delete(params[0]); return { rows: [] }; }
      throw new Error(`unexpected query: ${q}`);
    },
  };
}

test('the subtitle library keeps everything in the database and a restart finds it again', async () => {
  const pool = fakePool();
  const keys = libraryKeys({ title: 'The Body', year: 2023, hash: 'abc' });
  const first = new SubtitleLibrary({ store: new PgSubtitleStore(pool) });
  await first.put({ text: SRT, keys, source: 'opensubtitles', provider: 'opensubtitles', providerId: '5', exact: true });
  first.recordDownload();
  const second = new SubtitleLibrary({ store: new PgSubtitleStore(pool) });
  assert.equal((await second.find({ hash: keys.hash })).text, SRT);
  assert.equal(second.providerKnown('opensubtitles', '5'), true);
  await second.init();
  assert.equal(second.stats().downloadsToday, 1);
});

test('saved provider lists live in the database and survive a restart', async () => {
  const pool = fakePool();
  const key = catalogKey('http://p/player_api.php?action=get_series');
  const first = new CatalogCache({ store: new PgCatalogStore(pool) });
  await first.fill(key, 'xtream', async () => ({ status: 200, contentType: 'application/json', body: JSON_LIST }));
  const second = new CatalogCache({ store: new PgCatalogStore(pool) });
  assert.equal((await second.lookup(key, 'xtream')).state, 'fresh');
  assert.deepEqual(await second.readPlain(key), JSON_LIST);
});

test('without the tables it uses files and says so; with them it uses the database', async () => {
  const logs = [];
  const missing = { query: async () => { throw Object.assign(new Error('no table'), { code: '42P01' }); } };
  const stores = createMediaStores(missing, { dir: await tmp(), log: (m) => logs.push(m) });
  const lib = new SubtitleLibrary({ store: stores.subtitles });
  await lib.put({ text: SRT, keys: libraryKeys({ title: 'X' }), source: 'viewer', chosen: true });
  assert.equal((await lib.find({ title: libraryKeys({ title: 'X' }).title })).text, SRT);
  assert.ok(logs.length >= 1);

  const pool = fakePool();
  const real = createMediaStores(pool, { dir: await tmp() });
  const lib2 = new SubtitleLibrary({ store: real.subtitles });
  await lib2.put({ text: SRT, keys: libraryKeys({ title: 'Y' }), source: 'viewer', chosen: true });
  assert.ok(pool.calls.some((c) => c.startsWith('INSERT INTO millitop_tv.subtitle_library_records')));
});

test('the file stores still round-trip (used only as a fallback)', async () => {
  const dir = await tmp();
  const store = new FileSubtitleStore(`${dir}/s`);
  await store.writeRecord('r', { a: 1 }, Buffer.from('zz'));
  await store.setKeys([['k', 'r']]);
  const again = new FileSubtitleStore(`${dir}/s`);
  assert.deepEqual((await again.load()).keys, [['k', 'r']]);
  await again.deleteRecords(['r']);
  assert.deepEqual((await new FileSubtitleStore(`${dir}/s`).load()).records, []);
  const cat = new FileCatalogStore(`${dir}/c`);
  const key = 'a'.repeat(64);
  await cat.write({ key, storedAt: 1, bytes: 2 }, Buffer.from('hi'));
  assert.equal((await cat.list())[0].key, key);
  assert.equal((await cat.read(key)).toString(), 'hi');
  await cat.remove(key);
  assert.equal(await cat.read(key), null);
  void FallbackStore;
});

test('app settings are read from the table, cached briefly, and an unreachable table means none', async () => {
  let calls = 0;
  let clock = 0;
  const pool = { query: async () => { calls += 1; return { rows: [{ key: 'JELLYFIN_URL', value: 'http://x:8096' }] }; } };
  const read = createSettingsReader(pool, { ttlMs: 1000, now: () => clock });
  assert.deepEqual(await read(), { JELLYFIN_URL: 'http://x:8096' });
  await read();
  assert.equal(calls, 1);
  clock = 2000;
  await read();
  assert.equal(calls, 2);
  const broken = createSettingsReader({ query: async () => { throw new Error('no table'); } });
  assert.deepEqual(await broken(), {});
});
