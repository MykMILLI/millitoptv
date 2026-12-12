import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { SubtitleLibrary, libraryKeys, movieHash, normalizeTitle, pickBest } from './subtitle-library.mjs';

const tmp = () => fs.mkdtemp(path.join(os.tmpdir(), 'sublib-'));
const SRT = '1\n00:00:01,000 --> 00:00:02,000\nHello there, this is a subtitle line.\n';

test('movie hash is the file size plus the 64-bit sums of both 64 KB windows', () => {
  const zero = Buffer.alloc(65536);
  assert.equal(movieHash(131072, zero, zero), '0000000000020000');
  const head = Buffer.alloc(65536);
  head.writeBigUInt64LE(5n, 0);
  const tail = Buffer.alloc(65536);
  tail.writeBigUInt64LE(7n, 65528);
  assert.equal(movieHash(131072, head, tail), (131072n + 12n).toString(16).padStart(16, '0'));
});

test('movie hash wraps at 64 bits and rejects small files', () => {
  const head = Buffer.alloc(65536);
  head.writeBigUInt64LE((1n << 64n) - 1n, 0);
  const tail = Buffer.alloc(65536);
  assert.equal(movieHash(131073, head, tail), (131072n).toString(16).padStart(16, '0'));
  assert.equal(movieHash(1000, Buffer.alloc(65536), Buffer.alloc(65536)), null);
  assert.equal(movieHash(500000, Buffer.alloc(10), Buffer.alloc(10)), null);
});

test('titles normalise and keys separate movies, episodes, hashes and languages', () => {
  assert.equal(normalizeTitle('The  Body: (2023)!'), 'the body 2023');
  const movie = libraryKeys({ title: 'The Body', year: 2023, language: 'EN' });
  assert.equal(movie.title, 'm:the body:2023:en');
  assert.equal(movie.hash, undefined);
  const episode = libraryKeys({ title: 'Severance', season: 1, episode: 4, language: 'en', hash: 'abc' });
  assert.equal(episode.title, 'e:severance:1:4:en');
  assert.equal(episode.hash, 'h:abc:en');
  assert.notEqual(libraryKeys({ title: 'Severance', season: 1, episode: 5 }).title, episode.title);
});

test('a stored subtitle is found by hash first, then by title, and survives a restart', async () => {
  const dir = await tmp();
  const lib = new SubtitleLibrary({ dir });
  const keys = libraryKeys({ title: 'The Body', year: 2023, hash: 'deadbeef' });
  await lib.put({ text: SRT, keys, source: 'opensubtitles', provider: 'opensubtitles', providerId: '9', exact: true });
  const byHash = await lib.find({ hash: keys.hash, title: 'x' });
  assert.equal(byHash.via, 'hash');
  assert.equal(byHash.text, SRT);
  const other = await lib.find({ hash: 'h:other:en', title: keys.title });
  assert.equal(other.via, 'title');
  assert.equal(lib.providerKnown('opensubtitles', '9'), true);
  const again = new SubtitleLibrary({ dir });
  assert.equal((await again.find({ title: keys.title })).text, SRT);
  assert.equal(await again.find({ title: 'm:nothing:0:en' }), null);
});

test('a guess never replaces an exact match, but the viewer\'s pick does', async () => {
  const lib = new SubtitleLibrary({ dir: await tmp() });
  const keys = libraryKeys({ title: 'Movie', year: 2020 });
  const exactText = `${SRT}exact`;
  await lib.put({ text: exactText, keys, source: 'os', exact: true });
  await lib.put({ text: `${SRT}guess`, keys, source: 'os', exact: false });
  assert.equal((await lib.find({ title: keys.title })).text, exactText);
  await lib.put({ text: `${SRT}chosen`, keys, source: 'viewer', chosen: true });
  assert.equal((await lib.find({ title: keys.title })).text, `${SRT}chosen`);
});

test('junk is not stored', async () => {
  const lib = new SubtitleLibrary({ dir: await tmp() });
  assert.equal(await lib.put({ text: '', keys: libraryKeys({ title: 'A' }), source: 'x' }), null);
  assert.equal(await lib.put({ text: 'short', keys: libraryKeys({ title: 'A' }), source: 'x' }), null);
});

test('the daily download budget keeps a reserve for exact matches and resets each day', async () => {
  const lib = new SubtitleLibrary({ dir: await tmp(), dailyBudget: 4, looseReserve: 2 });
  assert.equal(lib.canDownload({ exact: false }), true);
  lib.recordDownload();
  lib.recordDownload();
  assert.equal(lib.canDownload({ exact: false }), false);
  assert.equal(lib.canDownload({ exact: true }), true);
  lib.recordDownload();
  lib.recordDownload();
  assert.equal(lib.canDownload({ exact: true }), false);
  lib.usage.day = '2000-01-01';
  assert.equal(lib.canDownload({ exact: false }), true);
  assert.equal(lib.stats().downloadsToday, 0);
});

test('best pick prefers exact, then plain over hearing-impaired, then popularity', () => {
  const rows = [
    { language: 'en', downloads: 900, hearingImpaired: false },
    { language: 'en', downloads: 10, hearingImpaired: false, exact: true },
    { language: 'en', downloads: 5000, hearingImpaired: true },
    { language: 'en', downloads: 99999, forced: true },
    { language: 'en', downloads: 99999, machineTranslated: true },
    { language: 'es', downloads: 99999 },
  ];
  assert.equal(pickBest(rows, 'en').exact, true);
  assert.equal(pickBest(rows.filter((r) => !r.exact), 'en').downloads, 900);
  assert.equal(pickBest(rows, 'fr'), null);
});
