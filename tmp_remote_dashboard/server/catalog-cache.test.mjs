import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { CatalogCache, catalogKey, classifyCatalogRequest, looksLikeCatalog } from './catalog-cache.mjs';

const u = (s) => new URL(s);
const json = (n) => Buffer.from(JSON.stringify(Array.from({ length: n }, (_, i) => ({ id: i, name: `Title ${i}` }))));
const tmp = () => fs.mkdtemp(path.join(os.tmpdir(), 'catcache-'));

test('classifies only provider lists', () => {
  assert.equal(classifyCatalogRequest(u('http://p/player_api.php?username=a&password=b&action=get_vod_streams')), 'xtream');
  assert.equal(classifyCatalogRequest(u('http://p/player_api.php?action=get_series')), 'xtream');
  assert.equal(classifyCatalogRequest(u('http://p/player_api.php?action=get_series_info&series_id=1')), null);
  assert.equal(classifyCatalogRequest(u('http://p/player_api.php?username=a')), null);
  assert.equal(classifyCatalogRequest(u('http://p/xmltv.php?username=a')), 'xmltv');
  assert.equal(classifyCatalogRequest(u('http://p/get.php?type=m3u_plus')), 'm3u');
  assert.equal(classifyCatalogRequest(u('http://p/list.m3u')), 'm3u');
  assert.equal(classifyCatalogRequest(u('http://p/live/a/b/1.m3u8')), null);
  assert.equal(classifyCatalogRequest(u('http://p/movie/a/b/1.mp4')), null);
  assert.equal(classifyCatalogRequest(u('http://p/player_api.php?action=get_series'), 'POST'), null);
  assert.equal(classifyCatalogRequest(u('http://p/player_api.php?action=get_series'), 'GET', { range: 'bytes=0-1' }), null);
});

test('rejects error pages, empty lists and HLS playlists', () => {
  assert.equal(looksLikeCatalog('xtream', json(50)), true);
  assert.equal(looksLikeCatalog('xtream', Buffer.from('[]')), false);
  assert.equal(looksLikeCatalog('xtream', Buffer.from('<html>' + 'x'.repeat(200) + '</html>')), false);
  assert.equal(looksLikeCatalog('xtream', Buffer.from('[{"a":1},' + '{"a":2},'.repeat(20))), false);
  const m3u = '#EXTM3U\n' + '#EXTINF:-1,Channel\nhttp://x/1\n'.repeat(5);
  assert.equal(looksLikeCatalog('m3u', Buffer.from(m3u)), true);
  assert.equal(looksLikeCatalog('m3u', Buffer.from(m3u + '#EXT-X-TARGETDURATION:6\n')), false);
  assert.equal(looksLikeCatalog('xmltv', Buffer.from('<?xml version="1.0"?>' + '<tv/>'.repeat(20))), true);
});

test('keys differ by url and provider headers but never contain credentials', () => {
  const a = catalogKey('http://p/player_api.php?username=me&password=secret&action=get_series');
  assert.match(a, /^[0-9a-f]{64}$/);
  assert.ok(!a.includes('secret'));
  assert.notEqual(a, catalogKey('http://p/player_api.php?username=me&password=secret&action=get_vod_streams'));
  assert.notEqual(a, catalogKey('http://p/player_api.php?username=me&password=secret&action=get_series', { authorization: 'x' }));
  assert.equal(a, catalogKey('http://p/player_api.php?username=me&password=secret&action=get_series', { 'user-agent': 'z' }));
});

test('miss, fresh, stale and expired follow the clock', async () => {
  let t = 1_000_000;
  const cache = new CatalogCache({ dir: await tmp(), now: () => t });
  const key = catalogKey('http://p/a');
  assert.equal((await cache.lookup(key, 'xtream')).state, 'miss');
  const out = await cache.fill(key, 'xtream', async () => ({ status: 200, contentType: 'application/json', body: json(40) }));
  assert.equal(out.stored, true);
  assert.equal((await cache.lookup(key, 'xtream')).state, 'fresh');
  t += 21 * 60 * 1000;
  assert.equal((await cache.lookup(key, 'xtream')).state, 'stale');
  t += 25 * 60 * 60 * 1000;
  assert.equal((await cache.lookup(key, 'xtream')).state, 'miss');
});

test('stored copy round-trips and survives a restart', async () => {
  const dir = await tmp();
  const body = json(60);
  const first = new CatalogCache({ dir });
  const key = catalogKey('http://p/b');
  await first.fill(key, 'xtream', async () => ({ status: 200, contentType: 'application/json', body }));
  assert.deepEqual(await first.readPlain(key), body);
  const second = new CatalogCache({ dir });
  assert.equal((await second.lookup(key, 'xtream')).state, 'fresh');
  assert.deepEqual(await second.readPlain(key), body);
});

test('concurrent fills share one provider request', async () => {
  const cache = new CatalogCache({ dir: await tmp() });
  const key = catalogKey('http://p/c');
  let calls = 0;
  const fetcher = async () => {
    calls += 1;
    await new Promise((r) => setTimeout(r, 20));
    return { status: 200, contentType: 'application/json', body: json(40) };
  };
  await Promise.all([1, 2, 3, 4].map(() => cache.fill(key, 'xtream', fetcher)));
  assert.equal(calls, 1);
});

test('errors and bad bodies are not stored and the old copy is kept', async () => {
  const cache = new CatalogCache({ dir: await tmp() });
  const key = catalogKey('http://p/d');
  await cache.fill(key, 'xtream', async () => ({ status: 200, contentType: 'application/json', body: json(40) }));
  const bad = await cache.fill(key, 'xtream', async () => ({ status: 503, contentType: 'text/html', body: Buffer.from('down') }));
  assert.equal(bad.stored, false);
  assert.equal(bad.result.status, 503);
  const html = await cache.fill(key, 'xtream', async () => ({ status: 200, contentType: 'text/html', body: Buffer.from('<html>' + 'x'.repeat(200)) }));
  assert.equal(html.stored, false);
  assert.ok((await cache.readPlain(key)).length > 100);
});

test('oversize lists are skipped for a while', async () => {
  let t = 5_000;
  const cache = new CatalogCache({ dir: await tmp(), now: () => t, maxEntryBytes: 100 });
  const key = catalogKey('http://p/e');
  const out = await cache.fill(key, 'xtream', async () => ({ status: 200, contentType: 'application/json', body: json(50) }));
  assert.equal(out.stored, false);
  assert.equal(cache.shouldSkip(key), true);
  t += 61 * 60 * 1000;
  assert.equal(cache.shouldSkip(key), false);
});

test('least recently used entries go first when over the size cap', async () => {
  let t = 1;
  const cache = new CatalogCache({ dir: await tmp(), now: () => t, maxTotalBytes: 1 });
  const a = catalogKey('http://p/f1');
  const b = catalogKey('http://p/f2');
  await cache.fill(a, 'xtream', async () => ({ status: 200, contentType: 'application/json', body: json(40) }));
  t += 10;
  await cache.fill(b, 'xtream', async () => ({ status: 200, contentType: 'application/json', body: json(41) }));
  assert.equal(cache.index.has(a), false);
  assert.equal(cache.index.has(b), true);
});

test('keep-warm refreshes lists that are half way to stale and drops unused ones', async () => {
  let t = 1_000_000;
  const cache = new CatalogCache({ dir: await tmp(), now: () => t, keepWarmMs: 60 * 60 * 1000 });
  const key = catalogKey('http://p/g');
  let calls = 0;
  const run = async () => { calls += 1; return { status: 200, contentType: 'application/json', body: json(40 + calls) }; };
  cache.remember(key, 'xtream', run);
  assert.equal(await cache.refreshDue(), 1);
  assert.equal(calls, 1);
  t += 5 * 60 * 1000;
  assert.equal(await cache.refreshDue(), 0);
  t += 8 * 60 * 1000;
  assert.equal(await cache.refreshDue(), 1);
  t += 2 * 60 * 60 * 1000;
  assert.equal(await cache.refreshDue(), 0);
  assert.equal(cache.refreshers.size, 0);
});
