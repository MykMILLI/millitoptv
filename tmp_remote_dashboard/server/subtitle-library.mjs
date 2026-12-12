// The household's subtitle library, plus OpenSubtitles file hashing.
//
// Every subtitle that is downloaded once is kept here, so the next device (or
// the next viewing) gets it instantly and costs no provider download. Entries
// are found by:
//   - the file's hash   (exact: this subtitle was made for this very file),
//   - title/season/episode (a good guess: same episode, maybe another release),
//   - the provider's own id (so the same provider file is never fetched twice).
import { createHash } from 'node:crypto';
import os from 'node:os';
import path from 'node:path';
import zlib from 'node:zlib';
import { FileSubtitleStore } from './media-cache-stores.mjs';
import { promisify } from 'node:util';

const gzip = promisify(zlib.gzip);
const gunzip = promisify(zlib.gunzip);

const WINDOW = 65536;

/** OpenSubtitles "moviehash": file size plus the 64-bit sums of the first and last 64 KB. */
export function movieHash(size, head, tail) {
  if (!Number.isFinite(size) || size < WINDOW * 2) return null;
  if (head.length !== WINDOW || tail.length !== WINDOW) return null;
  const mask = (1n << 64n) - 1n;
  let hash = BigInt(size) & mask;
  for (const chunk of [head, tail]) {
    for (let i = 0; i < WINDOW; i += 8) {
      hash = (hash + chunk.readBigUInt64LE(i)) & mask;
    }
  }
  return hash.toString(16).padStart(16, '0');
}

/** Lower-case letters and digits only, so "The Body (2023)" and "the body" match. */
export function normalizeTitle(title) {
  return String(title ?? '')
    .toLowerCase()
    .replace(/&/g, ' and ')
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim()
    .replace(/\s+/g, ' ')
    .slice(0, 120);
}

/** The keys a subtitle for this video can be filed under or found by. */
export function libraryKeys({ title, year = 0, season = 0, episode = 0, language = 'en', hash = null }) {
  const lang = String(language || 'en').toLowerCase();
  const name = normalizeTitle(title);
  const keys = {};
  if (hash) keys.hash = `h:${hash}:${lang}`;
  if (name) {
    keys.title = season || episode
      ? `e:${name}:${season}:${episode}:${lang}`
      : `m:${name}:${year || 0}:${lang}`;
  }
  return keys;
}

const UTC_DAY = () => new Date().toISOString().slice(0, 10);

export class SubtitleLibrary {
  constructor({
    dir = null,
    store = new FileSubtitleStore(dir ?? path.join(os.tmpdir(), 'mtv-subtitle-library')),
    now = () => Date.now(),
    dailyBudget = 15,
    looseReserve = 5,
    maxRecords = 20000,
  } = {}) {
    this.store = store;
    this.now = now;
    this.dailyBudget = dailyBudget;
    this.looseReserve = looseReserve;
    this.maxRecords = maxRecords;
    this.keys = new Map(); // key -> record id
    this.records = new Map(); // record id -> meta
    this.usage = { day: UTC_DAY(), downloads: 0 };
    this.ready = null;
  }

  init() {
    this.ready ??= (async () => {
      try {
        const saved = await this.store.load();
        for (const [id, meta] of saved.records) this.records.set(id, meta);
        for (const [key, id] of saved.keys) if (this.records.has(id)) this.keys.set(key, id);
        if (saved.usage?.day) this.usage = saved.usage;
      } catch { /* an unreadable store starts empty */ }
    })();
    return this.ready;
  }

  /** Best stored subtitle for these keys: an exact (hash) hit first, then the title. */
  async find({ hash, title }) {
    await this.init();
    for (const key of [hash, title]) {
      if (!key) continue;
      const id = this.keys.get(key);
      const meta = id ? this.records.get(id) : null;
      if (!meta) continue;
      try {
        const text = (await gunzip(await this.store.readData(id))).toString('utf8');
        meta.lastUsed = this.now();
        return { text, meta: { ...meta, id }, via: key === hash ? 'hash' : 'title' };
      } catch {
        this.records.delete(id);
        this.keys.delete(key);
      }
    }
    return null;
  }

  /** Is this provider file already in the library (so it need not be downloaded again)? */
  providerKnown(provider, providerId) {
    return this.keys.has(`p:${provider}:${providerId}`);
  }

  /**
   * File [text] under the given keys. [exact] marks a subtitle made for the
   * exact file; a title entry is only replaced by an exact one or by an
   * explicit viewer choice ([chosen]).
   */
  async put({ text, keys, source, provider = '', providerId = '', exact = false, chosen = false, release = '', language = 'en' }) {
    await this.init();
    if (typeof text !== 'string' || text.trim().length < 20) return null;
    const id = createHash('sha256').update(text).digest('hex').slice(0, 40);
    const meta = {
      source, provider, providerId: String(providerId), exact, release: String(release).slice(0, 160),
      language, storedAt: this.now(), lastUsed: this.now(), bytes: Buffer.byteLength(text),
    };
    await this.store.writeRecord(id, meta, await gzip(Buffer.from(text, 'utf8'), { level: 6 }));
    this.records.set(id, meta);
    const changed = [];
    const file = (key) => { this.keys.set(key, id); changed.push([key, id]); };
    if (keys?.hash) file(keys.hash);
    if (keys?.title) {
      const existing = this.records.get(this.keys.get(keys.title));
      if (!existing || exact || chosen || !existing.exact) file(keys.title);
    }
    if (provider && providerId) file(`p:${provider}:${providerId}`);
    await this.store.setKeys(changed);
    await this.trim();
    return { id, meta };
  }

  async trim() {
    if (this.records.size <= this.maxRecords) return;
    const order = [...this.records.entries()]
      .sort((a, b) => (a[1].lastUsed ?? a[1].storedAt) - (b[1].lastUsed ?? b[1].storedAt));
    const drop = [];
    for (const [id] of order) {
      if (this.records.size - drop.length <= this.maxRecords * 0.9) break;
      drop.push(id);
    }
    for (const id of drop) this.records.delete(id);
    for (const [key, id] of [...this.keys]) if (!this.records.has(id)) this.keys.delete(key);
    await this.store.deleteRecords(drop);
  }

  /**
   * Provider downloads are capped per day (a free OpenSubtitles account gets
   * about 20). Exact matches may use all of the budget; looser guesses leave
   * a reserve so a title guess can never starve an exact match.
   */
  canDownload({ exact }) {
    this.rollDay();
    const limit = exact ? this.dailyBudget : Math.max(0, this.dailyBudget - this.looseReserve);
    return this.usage.downloads < limit;
  }

  recordDownload() {
    this.rollDay();
    this.usage.downloads += 1;
    void Promise.resolve(this.store.saveUsage({ ...this.usage })).catch(() => {});
  }

  rollDay() {
    const today = UTC_DAY();
    if (this.usage.day !== today) this.usage = { day: today, downloads: 0 };
  }

  stats() {
    this.rollDay();
    return { subtitles: this.records.size, downloadsToday: this.usage.downloads, dailyBudget: this.dailyBudget };
  }
}

/** The best result to load without asking: exact first, then plain full-dialogue by popularity. */
export function pickBest(results, language) {
  const wanted = String(language || 'en').toLowerCase();
  const pool = results.filter((r) => String(r.language).toLowerCase().startsWith(wanted) && !r.forced && !r.machineTranslated);
  const rank = (r) => [r.exact ? 1 : 0, r.hearingImpaired ? 0 : 1, r.downloads];
  pool.sort((a, b) => {
    const x = rank(a);
    const y = rank(b);
    for (let i = 0; i < x.length; i += 1) if (x[i] !== y[i]) return y[i] - x[i];
    return 0;
  });
  return pool[0] ?? null;
}
