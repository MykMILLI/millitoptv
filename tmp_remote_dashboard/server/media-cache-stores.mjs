// Where the subtitle library and the saved provider lists keep their bytes.
//
// In production both live in Postgres (the dashboard's own database), so they
// survive redeploys and every device sees the same copy through the API. The
// file stores exist only as a fallback while the tables are missing and for
// tests. Each store has the same small interface:
//
//   subtitle store: load() readData(id) writeRecord(id, meta, gz)
//                   setKeys([[key, id]]) deleteRecords(ids) saveUsage(usage)
//   catalog store:  list() read(key) write(meta, gz) remove(key)
import fs from 'node:fs/promises';
import path from 'node:path';

const T = 'millitop_tv';

/* ----------------------------- Postgres stores ----------------------------- */

export class PgSubtitleStore {
  constructor(pool) {
    this.pool = pool;
  }

  async load() {
    const records = await this.pool.query(`SELECT id, meta FROM ${T}.subtitle_library_records`);
    const keys = await this.pool.query(`SELECT key, record_id FROM ${T}.subtitle_library_keys`);
    const usage = await this.pool.query(
      `SELECT day, downloads FROM ${T}.subtitle_library_usage ORDER BY day DESC LIMIT 1`
    );
    return {
      records: records.rows.map((row) => [row.id, row.meta]),
      keys: keys.rows.map((row) => [row.key, row.record_id]),
      usage: usage.rows[0] ? { day: usage.rows[0].day, downloads: Number(usage.rows[0].downloads) } : null,
    };
  }

  async readData(id) {
    const result = await this.pool.query(`SELECT data FROM ${T}.subtitle_library_records WHERE id = $1`, [id]);
    if (!result.rows[0]) throw new Error('missing record');
    return result.rows[0].data;
  }

  async writeRecord(id, meta, gz) {
    await this.pool.query(
      `INSERT INTO ${T}.subtitle_library_records (id, meta, data) VALUES ($1, $2::jsonb, $3)
       ON CONFLICT (id) DO UPDATE SET meta = EXCLUDED.meta, data = EXCLUDED.data`,
      [id, JSON.stringify(meta), gz]
    );
  }

  async setKeys(entries) {
    for (const [key, id] of entries) {
      await this.pool.query(
        `INSERT INTO ${T}.subtitle_library_keys (key, record_id) VALUES ($1, $2)
         ON CONFLICT (key) DO UPDATE SET record_id = EXCLUDED.record_id`,
        [key, id]
      );
    }
  }

  async deleteRecords(ids) {
    if (!ids.length) return;
    await this.pool.query(`DELETE FROM ${T}.subtitle_library_records WHERE id = ANY($1::text[])`, [ids]);
  }

  async saveUsage(usage) {
    await this.pool.query(
      `INSERT INTO ${T}.subtitle_library_usage (day, downloads) VALUES ($1, $2)
       ON CONFLICT (day) DO UPDATE SET downloads = EXCLUDED.downloads`,
      [usage.day, usage.downloads]
    );
  }
}

export class PgCatalogStore {
  constructor(pool) {
    this.pool = pool;
  }

  async list() {
    const result = await this.pool.query(`SELECT key, meta FROM ${T}.catalog_cache_entries`);
    return result.rows.map((row) => ({ ...row.meta, key: row.key }));
  }

  async read(key) {
    const result = await this.pool.query(`SELECT data FROM ${T}.catalog_cache_entries WHERE key = $1`, [key]);
    return result.rows[0]?.data ?? null;
  }

  async write(meta, gz) {
    await this.pool.query(
      `INSERT INTO ${T}.catalog_cache_entries (key, meta, data, stored_at) VALUES ($1, $2::jsonb, $3, now())
       ON CONFLICT (key) DO UPDATE SET meta = EXCLUDED.meta, data = EXCLUDED.data, stored_at = now()`,
      [meta.key, JSON.stringify(meta), gz]
    );
  }

  async remove(key) {
    await this.pool.query(`DELETE FROM ${T}.catalog_cache_entries WHERE key = $1`, [key]);
  }
}

/* ------------------------------- File stores ------------------------------- */

export class FileSubtitleStore {
  constructor(dir) {
    this.dir = dir;
    this.state = { records: {}, keys: {}, usage: null };
    this.writing = Promise.resolve();
  }

  async load() {
    await fs.mkdir(this.dir, { recursive: true });
    try {
      const saved = JSON.parse(await fs.readFile(path.join(this.dir, 'index.json'), 'utf8'));
      this.state = { records: saved.records ?? {}, keys: saved.keys ?? {}, usage: saved.usage ?? null };
    } catch { /* first run */ }
    return {
      records: Object.entries(this.state.records),
      keys: Object.entries(this.state.keys),
      usage: this.state.usage,
    };
  }

  readData(id) {
    return fs.readFile(path.join(this.dir, `${id}.gz`));
  }

  async writeRecord(id, meta, gz) {
    await fs.mkdir(this.dir, { recursive: true });
    await fs.writeFile(path.join(this.dir, `${id}.gz`), gz);
    this.state.records[id] = meta;
    return this.flush();
  }

  setKeys(entries) {
    for (const [key, id] of entries) this.state.keys[key] = id;
    return this.flush();
  }

  async deleteRecords(ids) {
    for (const id of ids) {
      delete this.state.records[id];
      await fs.rm(path.join(this.dir, `${id}.gz`), { force: true });
    }
    for (const [key, id] of Object.entries(this.state.keys)) {
      if (ids.includes(id)) delete this.state.keys[key];
    }
    return this.flush();
  }

  saveUsage(usage) {
    this.state.usage = usage;
    return this.flush();
  }

  flush() {
    const snapshot = JSON.stringify(this.state);
    this.writing = this.writing.then(async () => {
      const temp = path.join(this.dir, 'index.json.tmp');
      await fs.writeFile(temp, snapshot);
      await fs.rename(temp, path.join(this.dir, 'index.json'));
    }).catch(() => {});
    return this.writing;
  }
}

export class FileCatalogStore {
  constructor(dir) {
    this.dir = dir;
  }

  async list() {
    await fs.mkdir(this.dir, { recursive: true });
    const metas = [];
    for (const name of await fs.readdir(this.dir).catch(() => [])) {
      if (!name.endsWith('.json')) continue;
      try {
        const meta = JSON.parse(await fs.readFile(path.join(this.dir, name), 'utf8'));
        const key = name.slice(0, -5);
        if (/^[0-9a-f]{64}$/.test(key)) metas.push({ ...meta, key });
      } catch { /* damaged entry: a miss */ }
    }
    return metas;
  }

  async read(key) {
    try {
      return await fs.readFile(path.join(this.dir, `${key}.gz`));
    } catch {
      return null;
    }
  }

  async write(meta, gz) {
    await fs.mkdir(this.dir, { recursive: true });
    const temp = path.join(this.dir, `${meta.key}.gz.tmp`);
    await fs.writeFile(temp, gz);
    await fs.rename(temp, path.join(this.dir, `${meta.key}.gz`));
    await fs.writeFile(path.join(this.dir, `${meta.key}.json`), JSON.stringify(meta));
  }

  async remove(key) {
    await fs.rm(path.join(this.dir, `${key}.gz`), { force: true });
    await fs.rm(path.join(this.dir, `${key}.json`), { force: true });
  }
}

/* ------------------------------- Fallback ---------------------------------- */

/**
 * Uses the database store when its tables exist and the file store when they
 * do not yet (the install step creates them). Decided once, on first use.
 */
export class FallbackStore {
  constructor({ primary, fallback, probe, log = () => {} }) {
    const store = this;
    this.chosen = null;
    this.choose = async () => {
      store.chosen ??= (async () => {
        try {
          await probe();
          return primary;
        } catch (error) {
          log(`media cache tables are not ready (${error?.code || error?.message}); using local files until they are`);
          return fallback;
        }
      })();
      return store.chosen;
    };
    for (const name of new Set([...Object.getOwnPropertyNames(Object.getPrototypeOf(primary)), ...Object.getOwnPropertyNames(primary)])) {
      if (name === 'constructor' || typeof primary[name] !== 'function') continue;
      this[name] = async (...args) => (await store.choose())[name](...args);
    }
  }

  get backend() {
    return this.chosen;
  }
}

/** Database stores for [pool], falling back to files in [dir] if the tables are missing. */
export function createMediaStores(pool, { dir, log } = {}) {
  const probe = (table) => () => pool.query(`SELECT 1 FROM ${T}.${table} LIMIT 1`);
  return {
    subtitles: pool
      ? new FallbackStore({
        primary: new PgSubtitleStore(pool),
        fallback: new FileSubtitleStore(`${dir}/subtitles`),
        probe: probe('subtitle_library_records'),
        log,
      })
      : new FileSubtitleStore(`${dir}/subtitles`),
    catalog: pool
      ? new FallbackStore({
        primary: new PgCatalogStore(pool),
        fallback: new FileCatalogStore(`${dir}/catalog`),
        probe: probe('catalog_cache_entries'),
        log,
      })
      : new FileCatalogStore(`${dir}/catalog`),
  };
}

/**
 * App-wide settings kept in the database (millitop_tv.subtitle_settings),
 * keyed by environment-variable name. Cached briefly; an unreachable table
 * simply means "no settings".
 */
export function createSettingsReader(pool, { ttlMs = 60000, now = () => Date.now() } = {}) {
  let cached = null;
  let at = 0;
  return async () => {
    if (cached && now() - at < ttlMs) return cached;
    try {
      const result = await pool.query(`SELECT key, value FROM ${T}.subtitle_settings`);
      cached = Object.fromEntries(result.rows.map((row) => [row.key, String(row.value)]));
    } catch {
      cached = cached ?? {};
    }
    at = now();
    return cached;
  };
}
