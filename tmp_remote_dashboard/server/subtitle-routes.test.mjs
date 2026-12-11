import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import test from 'node:test';
import { deflateRawSync } from 'node:zlib';
import express from 'express';
import { extractFirstSubtitle, registerSubtitleRoutes, resolveKeys } from './subtitle-routes.mjs';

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

async function start({ fetchImpl, env = {}, authed = true }) {
  const app = express();
  app.use(express.json());
  const pool = { connect: async () => ({ release() {} }) };
  registerSubtitleRoutes(app, pool, (_req, _res, next) => next(), {
    authenticateDevice: async () => (authed ? { id: 'd', household_id: 'h' } : null),
    fetchImpl,
    env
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
