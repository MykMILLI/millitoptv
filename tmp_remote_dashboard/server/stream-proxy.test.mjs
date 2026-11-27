import test from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { gzipSync } from 'node:zlib';
import express from 'express';
import {
  ProxySessionSigner,
  isBlockedAddress,
  registerStreamProxyRoutes,
  rewritePlaylist,
} from './stream-proxy.mjs';

const DEVICE = '55555555-5555-4555-8555-555555555555';
const BYTES = Buffer.from(Array.from({ length: 256 }, (_, i) => i));

function startUpstream() {
  const server = createServer((req, res) => {
    const base = `http://127.0.0.1:${server.address().port}`;
    const send = (status, headers, body) => { res.writeHead(status, headers); res.end(body); };
    if (req.url === '/bytes') {
      const range = /^bytes=(\d+)-(\d+)$/.exec(req.headers.range ?? '');
      if (range) {
        const [start, end] = [Number(range[1]), Number(range[2])];
        return send(206, {
          'content-type': 'video/mp4', 'accept-ranges': 'bytes',
          'content-range': `bytes ${start}-${end}/${BYTES.length}`,
        }, BYTES.subarray(start, end + 1));
      }
      return send(200, { 'content-type': 'video/mp4', 'accept-ranges': 'bytes' }, BYTES);
    }
    if (req.url === '/page.html') {
      return send(200, { 'content-type': 'text/html' }, '<script>alert(1)</script>');
    }
    if (req.url === '/master.m3u8') {
      return send(200, { 'content-type': 'application/vnd.apple.mpegurl' },
        `#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000\nlow/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=1600000\n${base}/abs/high.m3u8\n`);
    }
    if (req.url === '/low/index.m3u8') {
      return send(200, { 'content-type': 'application/x-mpegURL' },
        '#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n#EXTINF:6.0,\nseg1.ts\n#EXTINF:6.0,\n/rooted/seg2.ts\n#EXT-X-ENDLIST\n');
    }
    if (req.url === '/gz.m3u8') {
      return send(200, { 'content-type': 'application/vnd.apple.mpegurl', 'content-encoding': 'gzip' },
        gzipSync('#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6.0,\nzseg.ts\n'));
    }
    if (req.url === '/list.m3u') {
      return send(200, { 'content-type': 'audio/x-mpegurl' },
        '#EXTM3U\n#EXTINF:-1 tvg-id="a",Channel A\nhttp://provider.example/live/u/p/1.ts\n');
    }
    if (req.url === '/echo') {
      const chunks = [];
      req.on('data', (c) => chunks.push(c));
      req.on('end', () => send(200, { 'content-type': 'application/json', 'set-cookie': 'a=b' }, JSON.stringify({
        method: req.method,
        body: Buffer.concat(chunks).toString('utf8'),
        authorization: req.headers.authorization ?? null,
        cookie: req.headers.cookie ?? null,
        origin: req.headers.origin ?? null,
        userAgent: req.headers['user-agent'],
        contentType: req.headers['content-type'] ?? null,
        custom: req.headers['x-emby-token'] ?? null,
      })));
      return undefined;
    }
    if (req.url === '/post-redirect') return send(303, { location: '/echo' }, '');
    if (req.url === '/redir') return send(302, { location: '/bytes' }, '');
    if (req.url === '/redir-private') {
      return send(302, { location: `http://127.0.0.2:${server.address().port}/bytes` }, '');
    }
    if (req.url === '/hang') {
      res.writeHead(200, { 'content-type': 'video/mp2t' });
      res.write('x');
      return undefined;
    }
    return send(404, {}, 'nope');
  });
  return new Promise((resolve) => server.listen(0, '127.0.0.1', () => resolve({
    base: `http://127.0.0.1:${server.address().port}`,
    close: () => { server.closeAllConnections(); server.close(); },
  })));
}

async function startProxy(options = {}) {
  const clock = { now: Date.now() };
  const signer = new ProxySessionSigner('test-secret-test-secret', { now: () => clock.now });
  const app = express();
  registerStreamProxyRoutes(app, {
    authenticateDevice: async (token) => (token === 'mtv_good' ? { id: DEVICE } : null),
    signer,
    isAddressAllowed: (address) => address === '127.0.0.1',
    ...options,
  });
  const server = await new Promise((resolve) => { const s = app.listen(0, '127.0.0.1', () => resolve(s)); });
  const base = `http://127.0.0.1:${server.address().port}`;
  const { token } = signer.mint(DEVICE);
  return {
    base, token, signer, clock,
    url: (target, session = token) => `${base}/api/proxy/stream?t=${encodeURIComponent(session)}&u=${encodeURIComponent(target)}`,
    close: () => { server.closeAllConnections(); server.close(); },
  };
}

test('isBlockedAddress blocks private, loopback, link-local and mapped addresses', () => {
  for (const ip of ['127.0.0.1', '10.0.0.1', '192.168.1.1', '172.16.5.5', '169.254.169.254', '100.64.0.1',
    '0.0.0.0', '224.0.0.1', '::1', '::', 'fd00:ec2::254', 'fe80::1', '::ffff:127.0.0.1', '::ffff:7f00:1', 'garbage']) {
    assert.equal(isBlockedAddress(ip), true, ip);
  }
  for (const ip of ['8.8.8.8', '93.184.216.34', '172.32.0.1', '2606:4700:4700::1111', '::ffff:8.8.8.8']) {
    assert.equal(isBlockedAddress(ip), false, ip);
  }
});

test('session tokens verify, expire and reject tampering', () => {
  const clock = { now: 1_000_000 };
  const signer = new ProxySessionSigner('another-secret-another-secret', { now: () => clock.now, ttlSeconds: 60 });
  const { token } = signer.mint(DEVICE);
  assert.equal(signer.verify(token), DEVICE);
  const [id, exp, sig] = token.split('.');
  assert.equal(signer.verify(`${id}.${Number(exp) + 1}.${sig}`), null);
  const flipped = sig.slice(0, -1) + (sig.endsWith('A') ? 'Q' : 'A');
  assert.equal(signer.verify(`${id}.${exp}.${flipped}`), null);
  assert.equal(signer.verify('nonsense'), null);
  clock.now += 61_000;
  assert.equal(signer.verify(token), null);
});

test('rewritePlaylist resolves relative, rooted and absolute URIs and leaves other schemes', () => {
  const out = rewritePlaylist(
    '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://abc"\nseg.ts\n/r/s.ts\nhttp://other/x.ts\n',
    new URL('http://host/a/b/index.m3u8'),
    (u) => `P(${u})`,
  );
  assert.equal(out,
    '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="P(http://host/a/b/key.bin)"\n#EXT-X-KEY:METHOD=SAMPLE-AES,URI="skd://abc"\nP(http://host/a/b/seg.ts)\nP(http://host/r/s.ts)\nP(http://other/x.ts)\n');
});

test('session endpoint requires a valid device credential', async (t) => {
  const proxy = await startProxy();
  t.after(proxy.close);
  const none = await fetch(`${proxy.base}/api/device/proxy/session`, { method: 'POST' });
  assert.equal(none.status, 401);
  const bad = await fetch(`${proxy.base}/api/device/proxy/session`, { method: 'POST', headers: { authorization: 'Bearer mtv_bad' } });
  assert.equal(bad.status, 401);
  const good = await fetch(`${proxy.base}/api/device/proxy/session`, { method: 'POST', headers: { authorization: 'Bearer mtv_good' } });
  assert.equal(good.status, 200);
  const body = await good.json();
  assert.equal(proxy.signer.verify(body.token), DEVICE);
});

test('stream requires a valid, unexpired session', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  assert.equal((await fetch(`${proxy.base}/api/proxy/stream?u=${encodeURIComponent(`${up.base}/bytes`)}`)).status, 401);
  assert.equal((await fetch(proxy.url(`${up.base}/bytes`, 'junk'))).status, 401);
  assert.equal((await fetch(proxy.url(`${up.base}/bytes`))).status, 200);
  const header = await fetch(`${proxy.base}/api/proxy/stream?u=${encodeURIComponent(`${up.base}/bytes`)}`, { headers: { 'x-proxy-session': proxy.token } });
  assert.equal(header.status, 200);
  proxy.clock.now += 7 * 60 * 60 * 1000;
  assert.equal((await fetch(proxy.url(`${up.base}/bytes`))).status, 401);
});

test('relays bytes, Range requests and safe headers', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const full = await fetch(proxy.url(`${up.base}/bytes`));
  assert.equal(full.status, 200);
  assert.deepEqual(Buffer.from(await full.arrayBuffer()), BYTES);
  assert.equal(full.headers.get('x-content-type-options'), 'nosniff');
  const ranged = await fetch(proxy.url(`${up.base}/bytes`), { headers: { range: 'bytes=10-19' } });
  assert.equal(ranged.status, 206);
  assert.equal(ranged.headers.get('content-range'), 'bytes 10-19/256');
  assert.deepEqual(Buffer.from(await ranged.arrayBuffer()), BYTES.subarray(10, 20));
});

test('upstream HTML is sandboxed so it cannot run script on our origin', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const res = await fetch(proxy.url(`${up.base}/page.html`));
  assert.match(res.headers.get('content-security-policy'), /^sandbox/);
  assert.equal(res.headers.get('x-content-type-options'), 'nosniff');
});

test('HLS playlists are rewritten through the proxy and the chain keeps working', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const master = await fetch(proxy.url(`${up.base}/master.m3u8`));
  assert.equal(master.headers.get('content-type'), 'application/vnd.apple.mpegurl');
  const lines = (await master.text()).split('\n').filter((l) => l && !l.startsWith('#'));
  assert.equal(lines.length, 2);
  const first = new URL(lines[0], proxy.base);
  assert.equal(first.pathname, '/api/proxy/stream');
  assert.equal(first.searchParams.get('t'), proxy.token);
  assert.equal(first.searchParams.get('u'), `${up.base}/low/index.m3u8`);
  assert.equal(new URL(lines[1], proxy.base).searchParams.get('u'), `${up.base}/abs/high.m3u8`);
  const variant = await (await fetch(new URL(lines[0], proxy.base))).text();
  const uris = [...variant.matchAll(/URI="([^"]+)"/g)].map((m) => new URL(m[1], proxy.base).searchParams.get('u'));
  assert.deepEqual(uris, [`${up.base}/low/key.bin`]);
  const segs = variant.split('\n').filter((l) => l && !l.startsWith('#')).map((l) => new URL(l, proxy.base).searchParams.get('u'));
  assert.deepEqual(segs, [`${up.base}/low/seg1.ts`, `${up.base}/rooted/seg2.ts`]);
});

test('gzip-encoded playlists are decoded before rewriting', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const res = await fetch(proxy.url(`${up.base}/gz.m3u8`));
  const text = await res.text();
  assert.match(text, /^#EXTM3U/);
  assert.equal(res.headers.get('content-encoding'), null);
  const seg = text.split('\n').find((l) => l && !l.startsWith('#'));
  assert.equal(new URL(seg, proxy.base).searchParams.get('u'), `${up.base}/zseg.ts`);
});

test('plain IPTV channel lists (M3U without HLS tags) pass through unchanged', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const res = await fetch(proxy.url(`${up.base}/list.m3u`));
  assert.equal(await res.text(), '#EXTM3U\n#EXTINF:-1 tvg-id="a",Channel A\nhttp://provider.example/live/u/p/1.ts\n');
});

test('redirects are followed server-side and every hop is checked', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const ok = await fetch(proxy.url(`${up.base}/redir`));
  assert.equal(ok.status, 200);
  assert.deepEqual(Buffer.from(await ok.arrayBuffer()), BYTES);
  const blocked = await fetch(proxy.url(`${up.base}/redir-private`));
  assert.equal(blocked.status, 403);
});

test('internal and malformed destinations are refused', async (t) => {
  const up = await startUpstream();
  const strict = await startProxy({ isAddressAllowed: undefined });
  const proxy = await startProxy();
  t.after(() => { strict.close(); proxy.close(); up.close(); });
  assert.equal((await fetch(strict.url(`${up.base}/bytes`))).status, 403);
  for (const target of ['http://10.0.0.5/x', 'http://169.254.169.254/latest/meta-data', 'http://[::1]/x',
    'http://[::ffff:7f00:1]/x', 'http://2130706433/x']) {
    assert.equal((await fetch(strict.url(target))).status, 403, target);
  }
  for (const target of ['file:///etc/passwd', 'ftp://example.com/x', 'javascript:alert(1)', 'not a url']) {
    assert.equal((await fetch(proxy.url(target))).status, 400, target);
  }
  assert.equal((await fetch(proxy.url('http://user:pass@127.0.0.1/x'))).status, 400);
  assert.equal((await fetch(`${proxy.base}/api/proxy/stream?t=${encodeURIComponent(proxy.token)}`)).status, 400);
});

test('simultaneous streams per device are capped', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy({ maxStreamsPerDevice: 1 });
  t.after(() => { proxy.close(); up.close(); });
  const controller = new AbortController();
  const first = await fetch(proxy.url(`${up.base}/hang`), { signal: controller.signal });
  assert.equal(first.status, 200);
  assert.equal((await fetch(proxy.url(`${up.base}/bytes`))).status, 429);
  controller.abort();
  await new Promise((resolve) => setTimeout(resolve, 100));
  assert.equal((await fetch(proxy.url(`${up.base}/bytes`))).status, 200);
});

test('CORS preflight echoes the origin and allows the session header', async (t) => {
  const proxy = await startProxy();
  t.after(proxy.close);
  const res = await fetch(`${proxy.base}/api/proxy/stream`, { method: 'OPTIONS', headers: { origin: 'https://tvadmin.example' } });
  assert.equal(res.status, 204);
  assert.equal(res.headers.get('access-control-allow-origin'), 'https://tvadmin.example');
  assert.match(res.headers.get('access-control-allow-headers'), /x-proxy-session/);
});

test('POST relays JSON bodies and provider headers, but never cookies or origin', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const res = await fetch(proxy.url(`${up.base}/echo`), {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'x-up-authorization': 'Bearer provider-token',
      'x-up-x-emby-token': 'emby-123',
      'x-up-user-agent': 'Jellyfin/10',
      'x-up-cookie': 'session=steal',
      'x-up-host': 'evil.example',
      cookie: 'dashboard=secret',
    },
    body: JSON.stringify({ Username: 'a', Pw: 'b' }),
  });
  assert.equal(res.status, 200);
  assert.equal(res.headers.get('set-cookie'), null);
  const seen = await res.json();
  assert.equal(seen.method, 'POST');
  assert.deepEqual(JSON.parse(seen.body), { Username: 'a', Pw: 'b' });
  assert.equal(seen.authorization, 'Bearer provider-token');
  assert.equal(seen.custom, 'emby-123');
  assert.equal(seen.userAgent, 'Jellyfin/10');
  assert.equal(seen.contentType, 'application/json');
  assert.equal(seen.cookie, null);
  assert.equal(seen.origin, null);
});

test('POST works behind express.json() and enforces the body limit', async (t) => {
  const up = await startUpstream();
  const clock = { now: Date.now() };
  const signer = new ProxySessionSigner('test-secret-test-secret', { now: () => clock.now });
  const app = express();
  app.use(express.json({ limit: '32kb' }));
  registerStreamProxyRoutes(app, {
    authenticateDevice: async () => ({ id: DEVICE }),
    signer,
    isAddressAllowed: (a) => a === '127.0.0.1',
    maxPostBytes: 64,
  });
  const server = await new Promise((resolve) => { const sv = app.listen(0, '127.0.0.1', () => resolve(sv)); });
  t.after(() => { server.closeAllConnections(); server.close(); up.close(); });
  const base = `http://127.0.0.1:${server.address().port}`;
  const { token } = signer.mint(DEVICE);
  const target = `${base}/api/proxy/stream?t=${encodeURIComponent(token)}&u=${encodeURIComponent(`${up.base}/echo`)}`;
  const small = await fetch(target, { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"a":1}' });
  assert.deepEqual(JSON.parse((await small.json()).body), { a: 1 });
  const big = await fetch(target, { method: 'POST', headers: { 'content-type': 'text/plain' }, body: 'x'.repeat(200) });
  assert.equal(big.status, 413);
});

test('a 303 after POST becomes a GET without the body', async (t) => {
  const up = await startUpstream();
  const proxy = await startProxy();
  t.after(() => { proxy.close(); up.close(); });
  const res = await fetch(proxy.url(`${up.base}/post-redirect`), {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: '{"a":1}',
  });
  const seen = await res.json();
  assert.equal(seen.method, 'GET');
  assert.equal(seen.body, '');
});
