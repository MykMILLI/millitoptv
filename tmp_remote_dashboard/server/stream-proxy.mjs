// Same-origin streaming proxy for the Millitop TV web app.
//
// Browsers enforce CORS and mixed-content rules that the native apps never hit,
// so the web build cannot call IPTV providers (Xtream / M3U / EPG hosts) or play
// their streams directly. This module relays those requests through the
// dashboard origin instead. It is deliberately NOT an open proxy:
//  - callers need a device session token minted from a valid device credential;
//  - only http(s) URLs that resolve to public addresses are fetched. The check
//    runs at connect time (so DNS rebinding cannot reach internal hosts) and on
//    every redirect hop;
//  - responses carry a sandboxing CSP so upstream HTML cannot run script on the
//    dashboard origin;
//  - concurrent upstream connections are capped per device.
import dns from 'node:dns';
import http from 'node:http';
import https from 'node:https';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import zlib from 'node:zlib';
import { CatalogCache, catalogKey, classifyCatalogRequest } from './catalog-cache.mjs';
import { movieHash } from './subtitle-library.mjs';
import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';

const BLOCKED = new net.BlockList();
for (const [address, prefix] of [
  ['0.0.0.0', 8], ['10.0.0.0', 8], ['100.64.0.0', 10], ['127.0.0.0', 8],
  ['169.254.0.0', 16], ['172.16.0.0', 12], ['192.0.0.0', 24], ['192.0.2.0', 24],
  ['192.168.0.0', 16], ['198.18.0.0', 15], ['198.51.100.0', 24],
  ['203.0.113.0', 24], ['224.0.0.0', 4], ['240.0.0.0', 4],
]) BLOCKED.addSubnet(address, prefix, 'ipv4');
for (const [address, prefix] of [
  ['::', 128], ['::1', 128], ['64:ff9b::', 96], ['100::', 64],
  ['2001:db8::', 32], ['fc00::', 7], ['fe80::', 10], ['ff00::', 8],
]) BLOCKED.addSubnet(address, prefix, 'ipv6');

/** True for any address that is not a normal public unicast address. */
export function isBlockedAddress(address) {
  const family = net.isIP(address);
  if (!family) return true;
  if (family === 6) {
    const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(address);
    if (mapped) return BLOCKED.check(mapped[1], 'ipv4');
    const hexMapped = /^::ffff:([0-9a-f]{1,4}):([0-9a-f]{1,4})$/i.exec(address);
    if (hexMapped) {
      const hi = parseInt(hexMapped[1], 16);
      const lo = parseInt(hexMapped[2], 16);
      return BLOCKED.check(`${hi >> 8}.${hi & 255}.${lo >> 8}.${lo & 255}`, 'ipv4');
    }
  }
  return BLOCKED.check(address, family === 6 ? 'ipv6' : 'ipv4');
}

/** Stateless HMAC session tokens: `<deviceId>.<expiresAtSeconds>.<signature>`. */
export class ProxySessionSigner {
  constructor(secret, { now = () => Date.now(), ttlSeconds = 6 * 60 * 60 } = {}) {
    this.key = secret && String(secret).length >= 16
      ? Buffer.from(String(secret))
      : randomBytes(32);
    this.now = now;
    this.ttlSeconds = ttlSeconds;
  }

  sign(deviceId, expiresAt) {
    return createHmac('sha256', this.key)
      .update(`proxy-session.${deviceId}.${expiresAt}`)
      .digest('base64url');
  }

  mint(deviceId) {
    const expiresAt = Math.floor(this.now() / 1000) + this.ttlSeconds;
    return { token: `${deviceId}.${expiresAt}.${this.sign(deviceId, expiresAt)}`, expiresAt };
  }

  /** Returns the device id for a valid, unexpired token, otherwise null. */
  verify(token) {
    if (typeof token !== 'string' || token.length > 200) return null;
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    const [deviceId, exp, signature] = parts;
    const expiresAt = Number(exp);
    if (!/^[0-9a-f-]{36}$/i.test(deviceId)) return null;
    if (!Number.isSafeInteger(expiresAt) || expiresAt < this.now() / 1000) return null;
    if (!/^[A-Za-z0-9_-]{43}$/.test(signature)) return null;
    const expected = Buffer.from(this.sign(deviceId, expiresAt));
    const actual = Buffer.from(signature);
    if (expected.length !== actual.length || !timingSafeEqual(expected, actual)) return null;
    return deviceId;
  }
}

/** Rewrites every URI in an HLS playlist through `wrap(absoluteUrl)`. */
export function rewritePlaylist(text, baseUrl, wrap) {
  const wrapUri = (uri) => {
    try {
      const absolute = new URL(uri, baseUrl);
      if (absolute.protocol !== 'http:' && absolute.protocol !== 'https:') return null;
      return wrap(absolute.toString());
    } catch {
      return null;
    }
  };
  return text.split(/\r?\n/).map((line) => {
    const trimmed = line.trim();
    if (!trimmed) return line;
    if (trimmed.startsWith('#')) {
      return line.replace(/URI="([^"]*)"/g, (whole, uri) => {
        if (!uri || /^data:/i.test(uri)) return whole;
        const wrapped = wrapUri(uri);
        return wrapped ? `URI="${wrapped}"` : whole;
      });
    }
    return wrapUri(trimmed) ?? line;
  }).join('\n');
}

function makeLookup(isAllowed) {
  return (hostname, options, callback) => {
    if (typeof options === 'function') {
      callback = options;
      options = {};
    }
    dns.lookup(hostname, { ...options, all: true }, (error, addresses) => {
      if (error) return callback(error);
      const allowed = addresses.filter((entry) => isAllowed(entry.address));
      if (!allowed.length) {
        const blocked = new Error('Address not permitted.');
        blocked.code = 'EBLOCKEDADDRESS';
        return callback(blocked);
      }
      if (options.all) return callback(null, allowed);
      return callback(null, allowed[0].address, allowed[0].family);
    });
  };
}

function readLimited(stream, limit) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let size = 0;
    const cleanup = () => {
      stream.off('data', onData);
      stream.off('end', onEnd);
      stream.off('error', onError);
    };
    const onData = (chunk) => {
      chunks.push(chunk);
      size += chunk.length;
      if (size > limit) {
        cleanup();
        stream.pause();
        resolve({ overflow: true, chunks });
      }
    };
    const onEnd = () => {
      cleanup();
      resolve({ overflow: false, buffer: Buffer.concat(chunks) });
    };
    const onError = (error) => {
      cleanup();
      reject(error);
    };
    stream.on('data', onData);
    stream.on('end', onEnd);
    stream.on('error', onError);
  });
}

const UPSTREAM_HEADER_DENY = new Set([
  'host', 'connection', 'content-length', 'transfer-encoding', 'upgrade', 'te',
  'trailer', 'keep-alive', 'cookie', 'set-cookie', 'origin', 'referer',
  'accept-encoding', 'expect',
]);

async function readRequestBody(req, limit) {
  // express.json() may already have consumed JSON bodies; re-serialize those.
  if (req.body !== undefined && req.body !== null && !Buffer.isBuffer(req.body)
    && (req.is('application/json') || req.readableEnded)) {
    const text = JSON.stringify(req.body);
    if (Buffer.byteLength(text) > limit) throw new ProxyError(413, 'Request body is too large.');
    return Buffer.from(text);
  }
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > limit) throw new ProxyError(413, 'Request body is too large.');
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

class ProxyError extends Error {
  constructor(status, message, code) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const PASS_HEADERS = [
  'content-type', 'content-length', 'content-range', 'accept-ranges',
  'etag', 'last-modified', 'content-encoding',
];
const REDIRECT_CODES = new Set([301, 302, 303, 307, 308]);

export function registerStreamProxyRoutes(app, {
  authenticateDevice,
  isDeviceActive = null,
  signer,
  limit = (req, res, next) => next(),
  streamLimit = limit,
  isAddressAllowed = (address) => !isBlockedAddress(address),
  userAgent = 'MillitopTV/2.1 (web-proxy)',
  maxRedirects = 5,
  upstreamTimeoutMs = 30000,
  maxPlaylistBytes = 8 * 1024 * 1024,
  maxStreamsPerDevice = 24,
  maxPostBytes = 1024 * 1024,
  catalogCache = new CatalogCache({
    dir: process.env.CATALOG_CACHE_DIR || path.join(os.tmpdir(), 'mtv-catalog-cache'),
  }),
} = {}) {
  if (typeof authenticateDevice !== 'function' || !signer) {
    throw new Error('Stream proxy requires authenticateDevice and signer.');
  }
  const lookup = makeLookup(isAddressAllowed);
  const httpAgent = new http.Agent({ keepAlive: true, maxSockets: 64, lookup });
  const httpsAgent = new https.Agent({ keepAlive: true, maxSockets: 64, lookup });
  const active = new Map();
  const activeCache = new Map();

  async function deviceStillActive(deviceId) {
    if (!isDeviceActive) return true;
    const cached = activeCache.get(deviceId);
    if (cached && Date.now() - cached.at < 60000) return cached.ok;
    const ok = Boolean(await isDeviceActive(deviceId));
    activeCache.set(deviceId, { ok, at: Date.now() });
    return ok;
  }

  function parseTarget(raw) {
    if (typeof raw !== 'string' || !raw || raw.length > 8192) {
      throw new ProxyError(400, 'A valid url is required.');
    }
    let target;
    try {
      target = new URL(raw);
    } catch {
      throw new ProxyError(400, 'A valid url is required.');
    }
    if (target.protocol !== 'http:' && target.protocol !== 'https:') {
      throw new ProxyError(400, 'Only http and https URLs can be proxied.');
    }
    if (target.username || target.password) {
      throw new ProxyError(400, 'URLs with embedded credentials are not allowed.');
    }
    const host = target.hostname.replace(/^\[|\]$/g, '');
    if (net.isIP(host) && !isAddressAllowed(host)) {
      throw new ProxyError(403, 'Destination is not permitted.', 'EBLOCKEDADDRESS');
    }
    return target;
  }

  function requestOnce(target, method, headers, payload) {
    return new Promise((resolve, reject) => {
      const secure = target.protocol === 'https:';
      const upstream = (secure ? https : http).request(target, {
        method,
        headers,
        lookup,
        agent: secure ? httpsAgent : httpAgent,
        timeout: upstreamTimeoutMs,
      });
      upstream.once('response', resolve);
      upstream.once('timeout', () => {
        const timeout = new Error('Upstream timed out.');
        timeout.code = 'ETIMEDOUT';
        upstream.destroy(timeout);
      });
      upstream.once('error', reject);
      upstream.end(payload ?? undefined);
    });
  }

  async function fetchUpstream(initial, initialMethod, initialHeaders, initialPayload) {
    let target = initial;
    let method = initialMethod;
    let headers = initialHeaders;
    let payload = initialPayload;
    for (let hop = 0; ; hop += 1) {
      const response = await requestOnce(target, method, headers, payload);
      const location = response.headers.location;
      if (REDIRECT_CODES.has(response.statusCode) && location) {
        response.resume();
        if (hop >= maxRedirects) throw new ProxyError(502, 'Too many redirects.');
        target = parseTarget(new URL(location, target).toString());
        if (method === 'POST' && [301, 302, 303].includes(response.statusCode)) {
          // Browsers and curl turn these into a body-less GET.
          method = 'GET';
          payload = null;
          headers = Object.fromEntries(Object.entries(headers)
            .filter(([name]) => name !== 'content-type' && name !== 'content-length'));
        }
        continue;
      }
      return { response, finalUrl: target };
    }
  }

  function applyHeaders(res, upstream, extra = {}) {
    for (const name of PASS_HEADERS) {
      const value = upstream.headers[name];
      if (value !== undefined) res.setHeader(name, value);
    }
    for (const [name, value] of Object.entries(extra)) {
      if (value === null) res.removeHeader(name);
      else res.setHeader(name, value);
    }
    res.setHeader('Cache-Control', 'private, no-cache');
    // Never let Cloudflare keep a copy: a cached live playlist stops
    // playback after a few seconds because no new segments appear.
    res.setHeader('CDN-Cache-Control', 'no-store');
    res.setHeader('Cloudflare-CDN-Cache-Control', 'no-store');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    res.setHeader('Content-Security-Policy', "sandbox; default-src 'none'");
    res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
    res.setHeader('Access-Control-Expose-Headers', 'content-length, content-range, accept-ranges, content-type');
  }

  function decodedBody(upstream) {
    const encoding = String(upstream.headers['content-encoding'] ?? '').toLowerCase();
    if (encoding === 'gzip' || encoding === 'deflate') return upstream.pipe(zlib.createUnzip());
    if (encoding === 'br') return upstream.pipe(zlib.createBrotliDecompress());
    return upstream;
  }

  /**
   * The OpenSubtitles hash of a video file, from two 64 KB range reads (never
   * the whole file). Uses the same address checks as the stream proxy. Null
   * for live streams, servers without range support, or small files.
   */
  const hashMemo = new Map();
  async function hashProbe(urlString) {
    const memo = hashMemo.get(urlString);
    if (memo !== undefined) return memo;
    let result = null;
    try {
      const target = parseTarget(urlString);
      if (!/\.m3u8?$/i.test(target.pathname)) {
        const window = 65536;
        const read = async (range) => {
          const { response } = await fetchUpstream(target, 'GET', {
            'user-agent': userAgent, accept: '*/*', 'accept-encoding': 'identity', range,
          }, null);
          if (response.statusCode !== 206) {
            response.destroy();
            return null;
          }
          const { buffer, overflow } = await readLimited(response, window + 1024);
          if (overflow || !buffer) return null;
          const total = Number(/\/(\d+)\s*$/.exec(String(response.headers['content-range'] ?? ''))?.[1]);
          return { buffer, total };
        };
        const head = await read(`bytes=0-${window - 1}`);
        const tail = head ? await read(`bytes=-${window}`) : null;
        if (head && tail && head.total && head.buffer.length === window && tail.buffer.length === window) {
          result = movieHash(head.total, head.buffer, tail.buffer);
        }
      }
    } catch {
      result = null;
    }
    hashMemo.set(urlString, result);
    if (hashMemo.size > 500) hashMemo.delete(hashMemo.keys().next().value);
    return result;
  }

  /** Fetch a provider list in full for the catalog cache (or report it is too big to keep). */
  function catalogFetcher(target, headers) {
    return async () => {
      const result = await fetchUpstream(target, 'GET', headers, null);
      const upstream = result.response;
      const read = await readLimited(decodedBody(upstream), catalogCache.maxEntryBytes);
      if (read.overflow) {
        upstream.destroy();
        return { tooLarge: true };
      }
      return {
        status: upstream.statusCode,
        contentType: String(upstream.headers['content-type'] ?? ''),
        body: read.buffer,
      };
    };
  }

  /** Answer from the cache; the stored copy is gzip, so most browsers get it as is. */
  async function sendCatalog(req, res, key, cacheState) {
    const meta = catalogCache.index.get(key);
    const gz = await catalogCache.readGzip(key);
    if (!meta || !gz) return false;
    const wantsGzip = /\bgzip\b/i.test(req.get('accept-encoding') ?? '');
    const body = wantsGzip ? gz : await zlib.promises.gunzip(gz);
    res.status(200);
    applyHeaders(res, { headers: { 'content-type': meta.contentType || 'application/octet-stream' } }, {
      'content-length': String(body.length),
      ...(wantsGzip ? { 'content-encoding': 'gzip' } : {}),
      Vary: 'Accept-Encoding',
      'X-Cache': cacheState,
      'X-Cache-Age': String(Math.max(0, Math.round((Date.now() - meta.storedAt) / 1000))),
    });
    res.end(body);
    return true;
  }

  function cors(req, res) {
    const origin = req.get('origin');
    if (origin) {
      // The /api origin gate has already rejected origins that are not allowed.
      res.setHeader('Access-Control-Allow-Origin', origin);
      res.setHeader('Vary', 'Origin');
    }
  }

  app.post('/api/device/proxy/session', limit, async (req, res, next) => {
    try {
      const header = req.get('authorization') ?? '';
      const token = header.startsWith('Bearer ') ? header.slice(7).trim() : '';
      const device = token ? await authenticateDevice(token) : null;
      if (!device) {
        return res.status(401).json({ error: 'Device authentication required.' });
      }
      const minted = signer.mint(device.id);
      return res.json({ token: minted.token, expiresAt: minted.expiresAt });
    } catch (error) {
      return next(error);
    }
  });

  app.options('/api/proxy/stream', (req, res) => {
    cors(req, res);
    res.setHeader('Access-Control-Allow-Methods', 'GET, HEAD, POST, OPTIONS');
    res.setHeader('Access-Control-Allow-Headers', req.get('access-control-request-headers')
      || 'x-proxy-session, range, accept, content-type');
    res.setHeader('Access-Control-Max-Age', '600');
    res.status(204).end();
  });

  const handleStream = async (req, res) => {
    let deviceId = null;
    let counted = false;
    let upstream = null;
    const release = () => {
      if (counted) {
        counted = false;
        const left = (active.get(deviceId) ?? 1) - 1;
        if (left <= 0) active.delete(deviceId);
        else active.set(deviceId, left);
      }
    };
    res.on('close', () => {
      release();
      if (upstream) upstream.destroy();
    });
    const fail = (error) => {
      if (res.headersSent) {
        res.destroy();
        return;
      }
      if (error instanceof ProxyError) {
        return res.status(error.status).json({ error: error.message });
      }
      if (error?.code === 'EBLOCKEDADDRESS') {
        return res.status(403).json({ error: 'Destination is not permitted.' });
      }
      if (error?.code === 'ETIMEDOUT') {
        return res.status(504).json({ error: 'Upstream timed out.' });
      }
      return res.status(502).json({ error: 'Upstream request failed.', code: String(error?.code ?? '') });
    };

    try {
      const sessionToken = req.get('x-proxy-session')
        || (typeof req.query.t === 'string' ? req.query.t : '');
      deviceId = signer.verify(sessionToken);
      if (!deviceId || !(await deviceStillActive(deviceId))) {
        return res.status(401).json({ error: 'Proxy session is invalid or expired.' });
      }
      const target = parseTarget(typeof req.query.u === 'string' ? req.query.u : '');
      // Posters and cover art (marked k=img by the app) are small and many at
      // once; they must not use up the limit meant for video streams.
      const isPicture = req.query.k === 'img' && req.method === 'GET';
      if (!isPicture) {
        if ((active.get(deviceId) ?? 0) >= maxStreamsPerDevice) {
          return res.status(429).json({ error: 'Too many simultaneous streams.' });
        }
        active.set(deviceId, (active.get(deviceId) ?? 0) + 1);
        counted = true;
      }
      cors(req, res);

      const headers = {
        'user-agent': userAgent,
        accept: req.get('accept') || '*/*',
        'accept-encoding': 'identity',
      };
      for (const name of ['range', 'if-range', 'if-none-match', 'if-modified-since']) {
        const value = req.get(name);
        if (value) headers[name] = value;
      }
      // The app passes provider headers (Authorization, user agent, ...) as
      // `x-up-<name>` so browser-only headers such as cookies are never relayed.
      const providerHeaders = {};
      for (const [name, value] of Object.entries(req.headers)) {
        if (!name.startsWith('x-up-') || typeof value !== 'string') continue;
        const upstreamName = name.slice(5);
        if (!/^[a-z0-9-]{1,64}$/.test(upstreamName) || UPSTREAM_HEADER_DENY.has(upstreamName)
          || upstreamName.startsWith('proxy-') || upstreamName.startsWith('sec-')) continue;
        headers[upstreamName] = value.slice(0, 4096);
        providerHeaders[upstreamName] = value.slice(0, 4096);
      }

      let payload = null;
      if (req.method === 'POST') {
        payload = await readRequestBody(req, maxPostBytes);
        if (req.get('content-type')) headers['content-type'] = req.get('content-type');
        headers['content-length'] = String(payload.length);
      }

      // Provider lists (movies, series, channels, guide) are big and slow to
      // generate; serve a saved copy and refresh it behind the scenes.
      const catalogKind = classifyCatalogRequest(target, req.method, headers);
      if (catalogKind && !catalogCache.shouldSkip(catalogKey(target.toString(), providerHeaders))) {
        const key = catalogKey(target.toString(), providerHeaders);
        const refreshHeaders = Object.fromEntries(Object.entries(headers)
          .filter(([name]) => name !== 'if-none-match' && name !== 'if-modified-since'));
        const fetcher = catalogFetcher(target, refreshHeaders);
        catalogCache.remember(key, catalogKind, fetcher);
        const found = await catalogCache.lookup(key, catalogKind);
        if (found.state === 'fresh' && await sendCatalog(req, res, key, 'HIT')) return undefined;
        if (found.state === 'stale') {
          void catalogCache.fill(key, catalogKind, fetcher).catch(() => {});
          if (await sendCatalog(req, res, key, 'STALE')) return undefined;
        }
        const filled = await catalogCache.fill(key, catalogKind, fetcher);
        if (filled.stored && await sendCatalog(req, res, key, 'MISS')) return undefined;
        const direct = filled.result;
        if (direct && !direct.tooLarge) {
          // Not worth keeping (an error or an empty list): pass it straight on.
          res.status(direct.status);
          applyHeaders(res, { headers: { 'content-type': direct.contentType } }, {
            'content-length': String(direct.body.length),
            'X-Cache': 'BYPASS',
          });
          res.end(direct.body);
          return undefined;
        }
        // Too large to keep: stream it the normal way below.
      }

      const result = await fetchUpstream(target, req.method === 'POST' ? 'POST' : 'GET', headers, payload);
      upstream = result.response;
      const { finalUrl } = result;
      const contentType = String(upstream.headers['content-type'] ?? '');
      const looksLikePlaylist = upstream.statusCode === 200
        && (/mpegurl/i.test(contentType) || /\.m3u8?$/i.test(finalUrl.pathname));

      if (!looksLikePlaylist) {
        res.status(upstream.statusCode);
        applyHeaders(res, upstream);
        upstream.pipe(res);
        upstream.on('error', () => res.destroy());
        return undefined;
      }

      const encoding = String(upstream.headers['content-encoding'] ?? '').toLowerCase();
      let body = upstream;
      if (encoding === 'gzip' || encoding === 'deflate') body = upstream.pipe(zlib.createUnzip());
      else if (encoding === 'br') body = upstream.pipe(zlib.createBrotliDecompress());
      const read = await readLimited(body, maxPlaylistBytes);

      if (read.overflow) {
        if (encoding) throw new ProxyError(502, 'Playlist is too large.');
        res.status(upstream.statusCode);
        applyHeaders(res, upstream);
        for (const chunk of read.chunks) res.write(chunk);
        body.on('error', () => res.destroy());
        body.pipe(res);
        return undefined;
      }

      const text = read.buffer.toString('utf8');
      const isHls = text.trimStart().startsWith('#EXTM3U') && text.includes('#EXT-X-');
      let output = text;
      if (isHls) {
        output = rewritePlaylist(text, finalUrl, (absolute) => (
          `/api/proxy/stream?t=${encodeURIComponent(sessionToken)}&u=${encodeURIComponent(absolute)}`
        ));
      }
      const playlistBytes = Buffer.from(output, 'utf8');
      res.status(upstream.statusCode);
      applyHeaders(res, upstream, {
        'content-encoding': null,
        'content-length': String(playlistBytes.length),
        'content-range': null,
        ...(isHls ? { 'content-type': 'application/vnd.apple.mpegurl' } : {}),
      });
      res.end(playlistBytes);
      return undefined;
    } catch (error) {
      return fail(error);
    }
  };
  app.get('/api/proxy/stream', streamLimit, handleStream);
  app.post('/api/proxy/stream', streamLimit, handleStream);

  catalogCache.start?.();
  return { signer, catalogCache, hashProbe };
}
