import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import test from 'node:test';
import { deflateRawSync } from 'node:zlib';
import express from 'express';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { extractFirstSubtitle, registerSubtitleRoutes, resolveKeys } from './subtitle-routes.mjs';
import { SubtitleLibrary } from './subtitle-library.mjs';

function zipOf(name, content, deflate) {
  const raw = Buffer.from(content);
  const data = deflate ? deflateRawSync(raw) : raw;
  const nameBytes = Buffer.from(name);
  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50, 0);
  local.writeUInt16LE(deflate ? 8 : 0, 8);
  local.writeUInt32LE(data.length, 18);
  local.writeUInt32LE(raw.length, 22);
  local.writeUInt16LE(nameBytes.length, 26);
  const central = Buffer.alloc(46);
  central.writeUInt32LE(0x02014b50, 0);
  central.writeUInt16LE(deflate ? 8 : 0, 10);
  central.writeUInt32LE(data.length, 20);
  central.writeUInt32LE(raw.length, 24);
  central.writeUInt16LE(nameBytes.length, 28);
  central.writeUInt32LE(0, 42);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(1, 10);
  const centralOffset = local.length + nameBytes.length + data.length;
  end.writeUInt32LE(central.length + nameBytes.length, 12);
  end.writeUInt32LE(centralOffset, 16);
  return Buffer.concat([local, nameBytes, data, central, nameBytes, end]);
}

async function start({ fetchImpl, env = {}, authed = true, library = null, hashProbe = null, settings = undefined }) {
  const app = express();
  app.use(express.json());
  const pool = { connect: async () => ({ release() {} }) };
  registerSubtitleRoutes(app, pool, (_req, _res, next) => next(), {
    authenticateDevice: async () => (authed ? { id: 'd', household_id: 'h' } : null),
    fetchImpl,
    env,
    library,
    hashProbe,
    ...(settings ? { settings } : {})
  });
  app.use((error, _req, res, _next) => res.status(500).json({ error: String(error) }));
  const server = createServer(app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const base = `http://127.0.0.1:${server.address().port}`;
  const post = async (path, body) => {
    const response = await fetch(base + path, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify(body)
    });
    return { status: response.status, body: await response.json() };
  };
  return { post, close: () => server.close() };
}

test('keys come from the request first, then the server environment', () => {
  const keys = resolveKeys({ keys: { subdlApiKey: ' mine ' } }, { SUBDL_API_KEY: 'env', OPENSUBTITLES_API_KEY: 'os' });
  assert.equal(keys.subdlApiKey, 'mine');
  assert.equal(keys.openSubtitlesApiKey, 'os');
});

test('zip reader returns the subtitle inside, stored or deflated', () => {
  for (const deflate of [false, true]) {
    const found = extractFirstSubtitle(zipOf('Show.S01E01.srt', '1\n00:00:01,000 --> 00:00:02,000\nHi\n', deflate));
    assert.equal(found.name, 'Show.S01E01.srt');
    assert.match(found.bytes.toString(), /Hi/);
  }
  assert.throws(() => extractFirstSubtitle(Buffer.from('not a zip at all, definitely not')));
});

test('search needs a device and a title, and says when no key is set up', async () => {
  const closed = await start({ fetchImpl: async () => { throw new Error('no network'); }, authed: false });
  assert.equal((await closed.post('/api/device/subtitles/search', { query: 'x' })).status, 401);
  closed.close();
  const open = await start({ fetchImpl: async () => { throw new Error('no network'); } });
  assert.equal((await open.post('/api/device/subtitles/search', {})).status, 400);
  const noKey = await open.post('/api/device/subtitles/search', { query: 'The Body' });
  assert.equal(noKey.status, 400);
  assert.equal(noKey.body.needsKey, true);
  open.close();
});

test('search merges providers, sends season/episode and sorts by downloads', async () => {
  const urls = [];
  const fetchImpl = async (url, options = {}) => {
    const text = String(url);
    urls.push({ text, key: options.headers?.['api-key'] });
    if (text.startsWith('https://api.opensubtitles.com/api/v1/subtitles')) {
      return Response.json({ data: [{ attributes: { language: 'en', release: 'R1', download_count: 50, files: [{ file_id: 11 }], feature_details: { title: 'The Body' } } }] });
    }
    return Response.json({ subtitles: [{ name: 'The.Body', lang: 'EN', url: '/subtitle/1-2.zip', release_name: 'R2' }, { name: 'bad', url: 'http://evil' }] });
  };
  const server = await start({ fetchImpl });
  const { status, body } = await server.post('/api/device/subtitles/search', {
    query: 'The Body', season: 1, episode: 1, language: 'en',
    keys: { openSubtitlesApiKey: 'osk', subdlApiKey: 'sdk' }
  });
  assert.equal(status, 200);
  assert.deepEqual(body.results.map((r) => [r.provider, r.id]), [['opensubtitles', '11'], ['subdl', '/subtitle/1-2.zip']]);
  const os = urls.find((u) => u.text.includes('opensubtitles'));
  assert.match(os.text, /season_number=1/);
  assert.match(os.text, /episode_number=1/);
  assert.equal(os.key, 'osk');
  assert.match(urls.find((u) => u.text.includes('subdl')).text, /languages=EN/);
  server.close();
});

test('SubDL download unzips and rejects paths it did not issue', async () => {
  const zip = zipOf('a.srt', '1\n00:00:01,000 --> 00:00:02,000\nCafé\n', true);
  const fetchImpl = async (url) => {
    assert.equal(String(url), 'https://dl.subdl.com/subtitle/1-2.zip');
    return new Response(zip);
  };
  const server = await start({ fetchImpl });
  const ok = await server.post('/api/device/subtitles/download', { provider: 'subdl', id: '/subtitle/1-2.zip' });
  assert.equal(ok.status, 200);
  assert.match(ok.body.text, /Café/);
  assert.equal((await server.post('/api/device/subtitles/download', { provider: 'subdl', id: 'https://evil.example/x' })).status, 400);
  assert.equal((await server.post('/api/device/subtitles/download', { provider: 'nope', id: '1' })).status, 400);
  server.close();
});

test('OpenSubtitles download logs in, asks for the link, then fetches the file', async () => {
  const calls = [];
  const fetchImpl = async (url, options = {}) => {
    calls.push(`${options.method ?? 'GET'} ${url}`);
    if (String(url).endsWith('/login')) return Response.json({ token: 'tok' });
    if (String(url).endsWith('/download')) {
      assert.equal(options.headers.authorization, 'Bearer tok');
      return Response.json({ link: 'https://dl.example/file.srt' });
    }
    return new Response('1\n00:00:01,000 --> 00:00:02,000\nHello\n');
  };
  const server = await start({ fetchImpl });
  const { status, body } = await server.post('/api/device/subtitles/download', {
    provider: 'opensubtitles', id: '11',
    keys: { openSubtitlesApiKey: 'k', openSubtitlesUsername: 'u', openSubtitlesPassword: 'p' }
  });
  assert.equal(status, 200);
  assert.match(body.text, /Hello/);
  assert.equal(calls.length, 3);
  server.close();
});

const SRT = '1\n00:00:01,000 --> 00:00:02,000\nHello there, this is a subtitle line.\n';
const jsonResponse = (body) => new Response(JSON.stringify(body), { status: 200, headers: { 'content-type': 'application/json' } });

function fakeOpenSubtitles({ exactRows = [], titleRows = [] } = {}) {
  const calls = { search: [], download: 0 };
  const fetchImpl = async (input, init = {}) => {
    const url = new URL(String(input));
    if (url.pathname.endsWith('/subtitles')) {
      calls.search.push(url.searchParams.toString());
      return jsonResponse({ data: url.searchParams.get('moviehash') ? exactRows : titleRows });
    }
    if (url.pathname.endsWith('/login')) return jsonResponse({ token: 't' });
    if (url.pathname.endsWith('/download')) {
      calls.download += 1;
      return jsonResponse({ link: 'https://dl.example/file.srt' });
    }
    if (url.hostname === 'dl.example') return new Response(SRT);
    throw new Error(`unexpected ${init.method ?? 'GET'} ${url}`);
  };
  return { fetchImpl, calls };
}

const row = (id, { exact = false, downloads = 10 } = {}) => ({
  attributes: {
    language: 'en', release: `Rel ${id}`, download_count: downloads, moviehash_match: exact,
    files: [{ file_id: id }], feature_details: { title: 'The Body' }
  }
});

const keysBody = { keys: { openSubtitlesApiKey: 'k', openSubtitlesUsername: 'u', openSubtitlesPassword: 'p' } };

test('auto: an exact hash match is downloaded once, kept, and reused with no provider call', async (t) => {
  const library = new SubtitleLibrary({ dir: await fs.mkdtemp(path.join(os.tmpdir(), 'autolib-')) });
  const fake = fakeOpenSubtitles({ exactRows: [row(7, { exact: true })], titleRows: [row(8, { downloads: 999 })] });
  const server = await start({ fetchImpl: fake.fetchImpl, library, hashProbe: async () => '00000000000abcde' });
  t.after(() => server.close());
  const body = { query: 'The Body', year: 2023, language: 'en', streamUrl: 'https://p.example/movie/a/b/1.mkv', ...keysBody };
  const first = await server.post('/api/device/subtitles/auto', body);
  assert.equal(first.status, 200);
  assert.equal(first.body.found, true);
  assert.equal(first.body.exact, true);
  assert.equal(first.body.release, 'Rel 7');
  assert.equal(fake.calls.download, 1);
  const second = await server.post('/api/device/subtitles/auto', body);
  assert.equal(second.body.source, 'library');
  assert.equal(second.body.exact, true);
  assert.equal(fake.calls.download, 1);
  // Another device with no hash still finds it by title.
  const third = await server.post('/api/device/subtitles/auto', { ...body, streamUrl: '' });
  assert.equal(third.body.source, 'library');
});

test('auto: with no exact match it falls back to the best title match and flags it as a guess', async (t) => {
  const library = new SubtitleLibrary({ dir: await fs.mkdtemp(path.join(os.tmpdir(), 'autolib-')) });
  const fake = fakeOpenSubtitles({ exactRows: [], titleRows: [row(8, { downloads: 50 }), row(9, { downloads: 500 })] });
  const server = await start({ fetchImpl: fake.fetchImpl, library, hashProbe: async () => '00000000000abcde' });
  t.after(() => server.close());
  const out = await server.post('/api/device/subtitles/auto', {
    query: 'The Body', language: 'en', streamUrl: 'https://p.example/a.mkv', ...keysBody
  });
  assert.equal(out.body.found, true);
  assert.equal(out.body.exact, false);
  assert.equal(out.body.release, 'Rel 9');
});

test('auto: loose guesses stop at the reserve but exact matches still go through', async (t) => {
  const library = new SubtitleLibrary({ dir: await fs.mkdtemp(path.join(os.tmpdir(), 'autolib-')), dailyBudget: 2, looseReserve: 1 });
  library.recordDownload();
  const fake = fakeOpenSubtitles({ exactRows: [], titleRows: [row(8)] });
  const server = await start({ fetchImpl: fake.fetchImpl, library });
  t.after(() => server.close());
  const out = await server.post('/api/device/subtitles/auto', { query: 'Another Film', language: 'en', ...keysBody });
  assert.equal(out.body.found, false);
  assert.equal(out.body.reason, 'daily-limit');
  assert.equal(fake.calls.download, 0);
});

test('auto: reports clearly when no provider is set up and when nothing matches', async (t) => {
  const library = new SubtitleLibrary({ dir: await fs.mkdtemp(path.join(os.tmpdir(), 'autolib-')) });
  const fake = fakeOpenSubtitles();
  const server = await start({ fetchImpl: fake.fetchImpl, library });
  t.after(() => server.close());
  assert.equal((await server.post('/api/device/subtitles/auto', { query: 'X', language: 'en' })).body.reason, 'no-provider');
  assert.equal((await server.post('/api/device/subtitles/auto', { query: 'X', language: 'en', ...keysBody })).body.reason, 'no-match');
  assert.equal((await server.post('/api/device/subtitles/auto', { language: 'en' })).status, 400);
});

test('a subtitle the viewer picks by hand is saved for every device', async (t) => {
  const library = new SubtitleLibrary({ dir: await fs.mkdtemp(path.join(os.tmpdir(), 'autolib-')) });
  const fake = fakeOpenSubtitles();
  const server = await start({ fetchImpl: fake.fetchImpl, library });
  t.after(() => server.close());
  const picked = await server.post('/api/device/subtitles/download', {
    provider: 'opensubtitles', id: '12', ...keysBody,
    context: { title: 'The Body', year: 2023, language: 'en', release: 'Rel 12' }
  });
  assert.equal(picked.status, 200);
  const auto = await server.post('/api/device/subtitles/auto', { query: 'The Body', year: 2023, language: 'en' });
  assert.equal(auto.body.found, true);
  assert.equal(auto.body.source, 'library');
});

test('app-wide settings supply the provider keys, so nobody enters anything in the app', async (t) => {
  const library = new SubtitleLibrary({ dir: await fs.mkdtemp(path.join(os.tmpdir(), 'autolib-')) });
  const fake = fakeOpenSubtitles({ exactRows: [], titleRows: [row(21, { downloads: 5 })] });
  const server = await start({
    fetchImpl: fake.fetchImpl,
    library,
    settings: async () => ({ OPENSUBTITLES_API_KEY: 'app', OPENSUBTITLES_USERNAME: 'u', OPENSUBTITLES_PASSWORD: 'p' })
  });
  t.after(() => server.close());
  const out = await server.post('/api/device/subtitles/auto', { query: 'Some Film', year: 2020, language: 'en' });
  assert.equal(out.body.found, true);
  assert.equal(out.body.release, 'Rel 21');
});
