// PostgreSQL persistence for app diagnostics/analytics. Table: telemetry-schema.sql.
import { createHash } from 'node:crypto';

const T = 'millitop_tv';

function digest(value) {
  return createHash('sha256').update(value).digest('hex');
}

export class PgTelemetryStore {
  constructor(pool) {
    this.pool = pool;
  }

  async authenticateDevice(token) {
    const result = await this.pool.query(
      `SELECT d.id, d.household_id
       FROM ${T}.device_credentials c
       JOIN ${T}.devices d ON d.id = c.device_id
       JOIN ${T}.households h ON h.id = d.household_id
       WHERE c.token_hash = $1
         AND c.revoked_at IS NULL
         AND (c.expires_at IS NULL OR c.expires_at > now())
         AND d.revoked_at IS NULL
         AND h.active = true`,
      [digest(token)]
    );
    return result.rowCount ? result.rows[0] : null;
  }

  async insertEvents(rows) {
    if (!rows.length) return 0;
    const cols = ['household_id', 'device_id', 'session_id', 'profile_id', 'app_version', 'platform',
      'occurred_at', 'level', 'category', 'message', 'error', 'hint', 'details'];
    const values = [];
    const tuples = rows.map((row, i) => {
      values.push(row.householdId, row.deviceId, row.sessionId, row.profileId, row.appVersion, row.platform,
        row.occurredAt, row.level, row.category, row.message, row.error, row.hint, JSON.stringify(row.details));
      return `(${cols.map((_, j) => `$${i * cols.length + j + 1}`).join(',')})`;
    });
    const r = await this.pool.query(
      `INSERT INTO ${T}.app_telemetry (${cols.join(',')}) VALUES ${tuples.join(',')}`,
      values
    );
    return r.rowCount;
  }

  async prune(retentionDays) {
    await this.pool.query(
      `DELETE FROM ${T}.app_telemetry WHERE received_at < now() - make_interval(days => $1)`,
      [retentionDays]
    );
  }

  async summary({ days, householdId = null }) {
    const params = [days, householdId];
    const where = `occurred_at > now() - make_interval(days => $1) AND ($2::uuid IS NULL OR household_id = $2::uuid)`;
    const [totals, errors, events, versions, recent] = await Promise.all([
      this.pool.query(`SELECT level, count(*)::int AS n FROM ${T}.app_telemetry WHERE ${where} GROUP BY level`, params),
      this.pool.query(
        `SELECT category, message, max(hint) AS hint, count(*)::int AS n, count(DISTINCT device_id)::int AS devices, max(occurred_at) AS last_seen
         FROM ${T}.app_telemetry WHERE ${where} AND level IN ('warn','error')
         GROUP BY category, message ORDER BY n DESC LIMIT 50`, params),
      this.pool.query(
        `SELECT message AS event, count(*)::int AS n, count(DISTINCT device_id)::int AS devices
         FROM ${T}.app_telemetry WHERE ${where} AND category = 'analytics'
         GROUP BY message ORDER BY n DESC LIMIT 50`, params),
      this.pool.query(
        `SELECT coalesce(app_version,'unknown') AS version, coalesce(platform,'unknown') AS platform,
                count(DISTINCT device_id)::int AS devices, count(DISTINCT session_id)::int AS sessions
         FROM ${T}.app_telemetry WHERE ${where} GROUP BY 1,2 ORDER BY devices DESC LIMIT 50`, params),
      this.pool.query(
        `SELECT occurred_at, level, category, message, error, hint, platform, app_version, device_id
         FROM ${T}.app_telemetry WHERE ${where} AND level = 'error'
         ORDER BY occurred_at DESC LIMIT 100`, params),
    ]);
    return {
      totals: Object.fromEntries(totals.rows.map(r => [r.level, r.n])),
      topProblems: errors.rows,
      topEvents: events.rows,
      versions: versions.rows,
      recentErrors: recent.rows,
    };
  }

  /** One row per device that reported in the last `days`: what it is, how it's doing, when it was last seen. */
  async deviceSummaries({ days = 7, householdId = null } = {}) {
    const r = await this.pool.query(
      `SELECT d.id, d.name, max(t.occurred_at) AS last_seen,
              count(*) FILTER (WHERE t.level = 'error')::int AS errors,
              count(*) FILTER (WHERE t.level = 'warn')::int AS warnings,
              count(*) FILTER (WHERE t.message LIKE 'Previous run%')::int AS crashes,
              count(*) FILTER (WHERE t.category = 'perf')::int AS perf_minutes,
              count(*) FILTER (WHERE t.category = 'perf' AND t.level = 'warn')::int AS janky_minutes,
              round(avg((t.details->>'slowPct')::numeric) FILTER (WHERE t.category = 'perf'), 1) AS avg_slow_pct,
              max((t.details->>'memoryMb')::numeric) FILTER (WHERE t.category = 'perf') AS peak_memory_mb,
              (array_agg(t.app_version ORDER BY t.occurred_at DESC))[1] AS app_version,
              (array_agg(t.platform ORDER BY t.occurred_at DESC))[1] AS platform,
              (array_agg(t.details ORDER BY t.occurred_at DESC) FILTER (WHERE t.message = 'App started'))[1] AS started
         FROM ${T}.app_telemetry t
         JOIN ${T}.devices d ON d.id = t.device_id
        WHERE t.occurred_at > now() - make_interval(days => $1)
          AND ($2::uuid IS NULL OR t.household_id = $2::uuid)
        GROUP BY d.id, d.name
        ORDER BY last_seen DESC
        LIMIT 200`,
      [days, householdId]
    );
    return r.rows.map(({ started, ...row }) => ({
      ...row,
      model: started ? [started.manufacturer, started.model].filter(Boolean).join(' ') || null : null,
      hardware: started ?? null,
    }));
  }

  /** One device's log, newest first, from `minLevel` up. `beforeId` pages back; `sinceId` gets newer rows (live). */
  async deviceEvents({ deviceId, minLevel = 'info', category = null, search = null, beforeId = null, sinceId = null, limit = 200 }) {
    const levels = ['debug', 'info', 'warn', 'error'];
    const allowed = levels.slice(Math.max(0, levels.indexOf(minLevel)));
    const r = await this.pool.query(
      `SELECT id, occurred_at, level, category, message, error, hint, details, platform, app_version, session_id, profile_id
         FROM ${T}.app_telemetry
        WHERE device_id = $1::uuid
          AND level = ANY($2::text[])
          AND ($3::text IS NULL OR category = $3::text)
          AND ($4::text IS NULL OR message ILIKE '%' || $4::text || '%' OR error ILIKE '%' || $4::text || '%')
          AND ($5::bigint IS NULL OR id < $5::bigint)
          AND ($6::bigint IS NULL OR id > $6::bigint)
        ORDER BY id DESC
        LIMIT $7`,
      [deviceId, allowed, category, search, beforeId, sinceId, Math.min(500, Math.max(1, Number(limit) || 200))]
    );
    return r.rows;
  }

  async recentEvents({
    sinceId = null,
    householdId = null,
    category = null,
    level = null,
    limit = 100,
    latest = false,
    search = null,
  } = {}) {
    const bounded = Math.min(500, Math.max(1, Number(limit) || 100));
    const params = [sinceId, householdId, category, level, bounded, search];
    // Oldest first from sinceId (live tail), or the newest `limit` rows,
    // still returned oldest first, when asked for the latest.
    const pick = latest && sinceId === null ? 'DESC' : 'ASC';
    const r = await this.pool.query(
      `SELECT * FROM (
         SELECT id, occurred_at, received_at, level, category, message, error, hint,
                details, platform, app_version, device_id, session_id, profile_id
           FROM ${T}.app_telemetry
          WHERE ($1::bigint IS NULL OR id > $1::bigint)
            AND ($2::uuid IS NULL OR household_id = $2::uuid)
            AND ($3::text IS NULL OR category = $3::text)
            AND ($4::text IS NULL OR level = $4::text)
            AND ($6::text IS NULL
                 OR message ILIKE '%' || $6::text || '%'
                 OR error ILIKE '%' || $6::text || '%'
                 OR platform ILIKE '%' || $6::text || '%')
          ORDER BY id ${pick}
          LIMIT $5
       ) recent ORDER BY id ASC`,
      params
    );
    return r.rows;
  }
}
