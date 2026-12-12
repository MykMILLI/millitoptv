import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { ImportError, JellyfinImporter, chooseTracks, itemKeys, languageTwo, normalizeBase, startJellyfinSchedule } from './jellyfin-subtitle-import.mjs';
import { SubtitleLibrary, libraryKeys } from './subtitle-library.mjs';

const SRT = (n) => `1\n00:00:01,000 --> 00:00:02,000\nLine number ${n} of this subtitle.\n`;
const sub = (Index, over = {}) => ({ Type: 'Subtitle', Index, Language: 'eng', IsTextSubtitleStream: true, ...over });
const movie = { Id: 'm1', Type: 'Movie', Name: 'The Body', ProductionYear: 2023, MediaSources: [{ Id: 'ms1', MediaStreams: [sub(2)] }] };
const episode = { Id: 'e1', Type: 'Episode', SeriesName: 'Severance', ParentIndexNumber: 1, IndexNumber: 4, MediaSources: [{ Id: 'ms2', MediaStreams: [sub(3), sub(4, { Language: 'spa' })] }] };

function fakeJellyfin(items, { goodKey = 'k' } = {}) {
  const calls = [];
  const fetchImpl = async (input, init) => {
    const url = new URL(String(input));
    calls.push(url.pathname + url.search);
    if (init.headers['X-Emby-Token'] !== goodKey) return new Response('no', { status: 401 });
    if (url.pathname === '/Items') {
      const start = Number(url.searchParams.get('StartIndex') ?? 0);
      const limit = Number(url.searchParams.get('Limit') ?? 100);
      return new Response(JSON.stringify({ Items: items.slice(start, start + limit), TotalRecordCount: items.length }));
    }
    const m = /^\/Videos\/(.+?)\/(.+?)\/Subtitles\/(\d+)\/0\/Stream\.srt$/.exec(url.pathname);
    if (m) return new Response(SRT(`${m[1]}-${m[3]}`));
    return new Response('?', { status: 404 });
  };
  return { fetchImpl, calls };
}

const wait = async (importer) => { for (let i = 0; i < 200 && importer.status().running; i += 1) await new Promise((r) => setTimeout(r, 10)); };
const lib = async () => new SubtitleLibrary({ dir: await fs.mkdtemp(path.join(os.tmpdir(), 'jf-')) });

test('addresses are tidied and unsafe ones refused', () => {
  assert.equal(normalizeBase('192.168.1.208:8096'), 'http://192.168.1.208:8096');
  assert.equal(normalizeBase('https://jf.example.com/jellyfin/'), 'https://jf.example.com/jellyfin');
  assert.throws(() => normalizeBase(''), ImportError);
  assert.throws(() => normalizeBase('http://user:pw@host'), ImportError);
  assert.throws(() => normalizeBase('http://169.254.169.254/'), ImportError);
});

test('languages map to two letters and tracks are chosen one per language', () => {
  assert.equal(languageTwo('eng'), 'en');
  assert.equal(languageTwo('fr'), 'fr');
  assert.equal(languageTwo('und'), '');
  const picked = chooseTracks([
    sub(1, { Title: 'English SDH', IsDefault: true }), sub(2), sub(3, { IsForced: true }),
    sub(4, { Language: 'spa' }), sub(5, { IsTextSubtitleStream: false }), { Type: 'Audio', Index: 0 },
  ]);
  assert.deepEqual(picked.map((p) => [p.language, p.stream.Index]).sort(), [['en', 2], ['es', 4]]);
});

test('movies and episodes are named the way the player looks them up', () => {
  assert.equal(itemKeys(movie, 'en').title, libraryKeys({ title: 'The Body', year: 2023 }).title);
  assert.equal(itemKeys(episode, 'en').title, libraryKeys({ title: 'Severance', season: 1, episode: 4 }).title);
  assert.equal(itemKeys({ Type: 'Episode', Name: 'x' }, 'en'), null);
});

test('imports Jellyfin subtitles into the library, finds them again, and is safe to rerun', async () => {
  const library = await lib();
  const fake = fakeJellyfin([movie, episode]);
  const importer = new JellyfinImporter({ library, fetchImpl: fake.fetchImpl });
  const started = await importer.start({ url: 'jf.local:8096', apiKey: 'k' });
  assert.equal(started.total, 2);
  await wait(importer);
  const done = importer.status();
  assert.equal(done.error, '');
  assert.equal(done.imported, 3);
  assert.equal(done.failed, 0);
  const found = await library.find({ title: libraryKeys({ title: 'Severance', season: 1, episode: 4 }).title });
  assert.match(found.text, /e1-3/);
  assert.equal(found.meta.source, 'jellyfin');
  assert.equal(found.meta.exact, false);
  const before = fake.calls.filter((c) => c.includes('Subtitles')).length;
  await importer.start({ url: 'jf.local:8096', apiKey: 'k' });
  await wait(importer);
  assert.equal(importer.status().imported, 0);
  assert.equal(fake.calls.filter((c) => c.includes('Subtitles')).length, before);
});

test('an existing library entry is never replaced by an import', async () => {
  const library = await lib();
  const keys = libraryKeys({ title: 'The Body', year: 2023 });
  await library.put({ text: SRT('mine'), keys, source: 'viewer', exact: true });
  const importer = new JellyfinImporter({ library, fetchImpl: fakeJellyfin([movie]).fetchImpl });
  await importer.start({ url: 'jf.local', apiKey: 'k' });
  await wait(importer);
  assert.match((await library.find({ title: keys.title })).text, /mine/);
  assert.equal(importer.status().imported, 0);
});

test('a wrong key or unreachable server is reported plainly, before anything runs', async () => {
  const library = await lib();
  const bad = new JellyfinImporter({ library, fetchImpl: fakeJellyfin([movie]).fetchImpl });
  await assert.rejects(bad.start({ url: 'jf.local', apiKey: 'wrong' }), /rejected the API key/);
  assert.equal(bad.status().running, false);
  const down = new JellyfinImporter({ library, fetchImpl: async () => { throw new Error('ECONNREFUSED'); } });
  await assert.rejects(down.start({ url: 'jf.local', apiKey: 'k' }), /could not reach Jellyfin/);
  await assert.rejects(down.start({ url: 'jf.local', apiKey: '' }), /API key/);
});

test('the schedule imports by itself from the app settings, and does nothing without them', async () => {
  const library = await lib();
  const fake = fakeJellyfin([movie]);
  const importer = new JellyfinImporter({ library, fetchImpl: fake.fetchImpl });
  const empty = startJellyfinSchedule({ importer, getSettings: async () => ({}), firstDelayMs: 1e9, intervalMs: 1e9 });
  assert.equal(await empty.runNow(), false);
  empty.stop();
  assert.equal(fake.calls.length, 0);
  const logs = [];
  const bad = startJellyfinSchedule({
    importer, getSettings: async () => ({ JELLYFIN_URL: 'jf.local', JELLYFIN_API_KEY: 'wrong' }),
    firstDelayMs: 1e9, intervalMs: 1e9, log: (m) => logs.push(m),
  });
  assert.equal(await bad.runNow(), false);
  bad.stop();
  assert.match(logs[0], /rejected the API key/);
  const good = startJellyfinSchedule({
    importer, getSettings: async () => ({ JELLYFIN_URL: 'jf.local:8096', JELLYFIN_API_KEY: 'k' }),
    firstDelayMs: 1e9, intervalMs: 1e9,
  });
  assert.equal(await good.runNow(), true);
  await wait(importer);
  good.stop();
  assert.equal(importer.status().imported, 1);
});
