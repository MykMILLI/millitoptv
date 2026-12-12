// Server-side copy of IPTV provider catalogs (Xtream movie / series / channel
// lists, M3U playlists, XMLTV guides) for the web app's same-origin proxy.
//
// Providers generate these lists on demand and they are large, so every visit
// to Movies & Series or Live TV used to wait on the provider. Here the first
// request fills the cache; after that the list comes from the dashboard
// straight away, a stale copy is still served while a fresh one is fetched in
// the background, and a timer keeps recently used lists warm so they are ready
// before anyone opens the screen.
//
// Nothing here ever holds a provider login: entries are keyed by a hash of the
// request, and the headers needed to refresh an entry live in memory only.
import { createHash } from 'node:crypto';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import zlib from 'node:zlib';
import { promisify } from 'node:util';

const gzip = promisify(zlib.gzip);
const gunzip = promisify(zlib.gunzip);

const XTREAM_ACTIONS = new Set([
  'get_vod_streams', 'get_series', 'get_live_streams',
  'get_vod_categories', 'get_series_categories', 'get_live_categories',
]);

const MINUTE = 60 * 1000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;

/** How long a copy counts as fresh for each kind of list. */
export const FRESH_MS = { xtream: 20 * MINUTE, m3u: 20 * MINUTE, xmltv: 30 * MINUTE };

/**
 * Which kind of list a proxied request is, or null when it must pass through
 * untouched (streams, HLS playlists, ranged or non-GET requests, anything else).
 */
export function classifyCatalogRequest(target, method = 'GET', headers = {}) {
  if (String(method).toUpperCase() !== 'GET') return null;
  if (headers.range || headers['if-range']) return null;
  const pathname = String(target?.pathname ?? '').toLowerCase();
  const params = target?.searchParams;
  if (pathname.endsWith('/player_api.php')) {
    return XTREAM_ACTIONS.has(String(params?.get('action') ?? '').toLowerCase()) ? 'xtream' : null;
  }
  if (pathname.endsWith('/xmltv.php')) return 'xmltv';
  if (pathname.endsWith('/get.php') && /^m3u/i.test(String(params?.get('type') ?? ''))) return 'm3u';
  // A plain .m3u playlist is a channel or movie list; .m3u8 is a stream.
  if (pathname.endsWith('.m3u')) return 'm3u';
  return null;
}

/** True when a body looks like what its kind should be, not an error page or an empty list. */
export function looksLikeCatalog(kind, buffer) {
  if (!buffer || buffer.length < 64) return false;
  const head = buffer.subarray(0, 512).toString('utf8').trimStart();
  if (kind === 'xtream') {
    const tail = buffer.subarray(Math.max(0, buffer.length - 64)).toString('utf8').trimEnd();
    return (head.startsWith('[') && tail.endsWith(']')) || (head.startsWith('{') && tail.endsWith('}'));
  }
  if (kind === 'xmltv') return head.startsWith('<');
  if (kind === 'm3u') {
    if (!head.startsWith('#EXTM3U')) return false;
    // A stream's own HLS playlist changes every few seconds and must never be kept.
    return !buffer.toString('utf8', 0, Math.min(buffer.length, 65536)).includes('#EXT-X-');
  }
  return false;
}

/** A stable key for a request: the URL plus the headers the provider will see. */
export function catalogKey(url, upstreamHeaders = {}) {
  const extra = Object.entries(upstreamHeaders)
    .filter(([name]) => name !== 'user-agent' && name !== 'accept')
    .sort(([a], [b]) => a.localeCompare(b))
    .map(([name, value]) => `${name}:${value}`)
    .join('\n');
  return createHash('sha256').update(`${url}\n${extra}`).digest('hex');
}

export class CatalogCache {
  constructor({
    dir = path.join(os.tmpdir(), 'mtv-catalog-cache'),
    now = () => Date.now(),
    maxTotalBytes = 1_200_000_000,
    maxEntryBytes = 96 * 1024 * 1024,
    staleMs = DAY,
    keepWarmMs = 7 * DAY,
    concurrency = 2,
    log = () => {},
  } = {}) {
    this.dir = dir;
    this.now = now;
    this.maxTotalBytes = maxTotalBytes;
    this.maxEntryBytes = maxEntryBytes;
    this.staleMs = staleMs;
    this.keepWarmMs = keepWarmMs;
    this.concurrency = Math.max(1, concurrency);
    this.log = log;
    this.index = new Map(); // key -> meta
    this.inflight = new Map(); // key -> Promise
    this.refreshers = new Map(); // key -> { run, kind }
    this.skipUntil = new Map(); // key -> ms (too large / not cacheable)
    this.running = 0;
    this.waiting = [];
    this.ready = null;
    this.timer = null;
  }

  async init() {
    this.ready ??= (async () => {
      await fs.mkdir(this.dir, { recursive: true });
      for (const name of await fs.readdir(this.dir).catch(() => [])) {
        if (!name.endsWith('.json')) continue;
        try {
          const meta = JSON.parse(await fs.readFile(path.join(this.dir, name), 'utf8'));
          const key = name.slice(0, -5);
          if (/^[0-9a-f]{64}$/.test(key) && Number.isFinite(meta.storedAt) && Number.isFinite(meta.bytes)) {
            this.index.set(key, { ...meta, key });
          }
        } catch { /* a damaged entry is simply a miss */ }
      }
    })();
    return this.ready;
  }

  /** Decide what to do for [key]: serve fresh, serve stale and refresh, or fetch. */
  async lookup(key, kind) {
    await this.init();
    const meta = this.index.get(key);
    if (!meta) return { state: 'miss' };
    const age = this.now() - meta.storedAt;
    const fresh = FRESH_MS[kind] ?? 20 * MINUTE;
    if (age <= fresh) return { state: 'fresh', meta };
    if (age <= this.staleMs) return { state: 'stale', meta };
    return { state: 'miss' };
  }

  shouldSkip(key) {
    const until = this.skipUntil.get(key);
    if (until == null) return false;
    if (until > this.now()) return true;
    this.skipUntil.delete(key);
    return false;
  }

  markUncacheable(key, ms = HOUR) {
    this.skipUntil.set(key, this.now() + ms);
  }

  /** The stored gzip bytes for an entry, or null if the file is gone. */
  async readGzip(key) {
    const meta = this.index.get(key);
    if (!meta) return null;
    try {
      const bytes = await fs.readFile(path.join(this.dir, `${key}.gz`));
      meta.lastUsed = this.now();
      meta.hits = (meta.hits ?? 0) + 1;
      return bytes;
    } catch {
      this.index.delete(key);
      return null;
    }
  }

  async readPlain(key) {
    const bytes = await this.readGzip(key);
    return bytes ? gunzip(bytes) : null;
  }

  /** Remember how to refresh [key] so the timer can keep it warm. */
  remember(key, kind, run) {
    this.refreshers.set(key, { kind, run, requestedAt: this.now() });
    if (this.refreshers.size > 2000) {
      const oldest = [...this.refreshers.entries()].sort((a, b) => a[1].requestedAt - b[1].requestedAt)[0];
      if (oldest) this.refreshers.delete(oldest[0]);
    }
  }

  async limited(task) {
    if (this.running >= this.concurrency) {
      await new Promise((resolve) => this.waiting.push(resolve));
    }
    this.running += 1;
    try {
      return await task();
    } finally {
      this.running -= 1;
      this.waiting.shift()?.();
    }
  }

  /**
   * Fetch and store [key], once at a time. [fetcher] returns
   * `{ status, contentType, body }`, `{ tooLarge: true }`, or throws.
   * Resolves `{ stored, result }`; a result that cannot be kept is passed back
   * so the caller can still answer the request with it.
   */
  fill(key, kind, fetcher) {
    const running = this.inflight.get(key);
    if (running) return running;
    const task = this.limited(async () => {
      await this.init();
      const result = await fetcher();
      if (result?.tooLarge) {
        this.markUncacheable(key);
        return { stored: false, result };
      }
      if (!result || result.status !== 200 || !looksLikeCatalog(kind, result.body)) {
        return { stored: false, result };
      }
      if (result.body.length > this.maxEntryBytes) {
        this.markUncacheable(key);
        return { stored: false, result };
      }
      const packed = await gzip(result.body, { level: 6 });
      const meta = {
        key,
        kind,
        storedAt: this.now(),
        lastUsed: this.now(),
        hits: 0,
        bytes: packed.length,
        plainBytes: result.body.length,
        contentType: String(result.contentType || '').slice(0, 200),
      };
      const temp = path.join(this.dir, `${key}.gz.tmp`);
      await fs.writeFile(temp, packed);
      await fs.rename(temp, path.join(this.dir, `${key}.gz`));
      await fs.writeFile(path.join(this.dir, `${key}.json`), JSON.stringify(meta));
      this.index.set(key, meta);
      await this.evict(key);
      return { stored: true, result, meta };
    }).finally(() => this.inflight.delete(key));
    this.inflight.set(key, task);
    return task;
  }

  /** Keep the total size under the cap by dropping the least recently used. */
  async evict(keep) {
    let total = 0;
    for (const meta of this.index.values()) total += meta.bytes;
    if (total <= this.maxTotalBytes) return;
    const order = [...this.index.values()]
      .filter((meta) => meta.key !== keep && !this.inflight.has(meta.key))
      .sort((a, b) => (a.lastUsed ?? a.storedAt) - (b.lastUsed ?? b.storedAt));
    for (const meta of order) {
      if (total <= this.maxTotalBytes) break;
      total -= meta.bytes;
      this.index.delete(meta.key);
      await fs.rm(path.join(this.dir, `${meta.key}.gz`), { force: true });
      await fs.rm(path.join(this.dir, `${meta.key}.json`), { force: true });
    }
  }

  /**
   * One pass of the keep-warm timer: refresh every list that was asked for in
   * the last week and is more than half way to going stale.
   */
  async refreshDue() {
    await this.init();
    const now = this.now();
    const jobs = [];
    for (const [key, entry] of [...this.refreshers.entries()]) {
      if (now - entry.requestedAt > this.keepWarmMs) {
        this.refreshers.delete(key);
        continue;
      }
      const meta = this.index.get(key);
      const fresh = FRESH_MS[entry.kind] ?? 20 * MINUTE;
      if (meta && now - meta.storedAt < fresh / 2) continue;
      if (this.inflight.has(key) || this.shouldSkip(key)) continue;
      jobs.push(
        this.fill(key, entry.kind, entry.run).catch((error) => {
          this.log(`catalog refresh failed: ${error?.code || error?.message || error}`);
        }),
      );
    }
    await Promise.all(jobs);
    return jobs.length;
  }

  start(intervalMs = 10 * MINUTE) {
    if (this.timer) return;
    this.timer = setInterval(() => { void this.refreshDue(); }, intervalMs);
    this.timer.unref?.();
  }

  stop() {
    if (this.timer) clearInterval(this.timer);
    this.timer = null;
  }
}
