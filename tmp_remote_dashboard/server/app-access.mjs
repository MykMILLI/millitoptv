// Per-person app access across MILLITOP: Home Hub, MILLITOP TV, Drive and Mavae.
//
// Each person's access lives in their MILLITOP (Supabase) account as app_metadata.apps, which only
// the server (service role) can write, so every app can trust it. tvadmin edits it. A household can
// have a default policy (the Mills-Roberts Home gets everything for adults); anyone else gets only
// what an admin switches on. Being part of a MILLITOP TV household (a tenant) does not by itself
// grant Home Hub, Drive or Mavae.
//
// Home Hub still reads its older fields (app_metadata.homehub_access and role); they are kept in
// step with apps.homehub here.

export const APPS = ['homehub', 'millitoptv', 'drive', 'mavae'];
const LEVELS = { homehub: ['basic', 'admin'], drive: ['user', 'admin'], millitoptv: [true], mavae: [true] };

/** The Mills-Roberts Home: its Home Hub is the household's hub (people Home Hub created belong here). */
export const HOME_HOUSEHOLD = '664d46b2-dd0a-41d5-b420-f1875b7d5ad3';

/** Defaults used when a household has no saved policy (only the Mills-Roberts Home has automatic apps). */
export function defaultPolicy(householdId) {
  if (householdId !== HOME_HOUSEHOLD) return { auto: false, adult: {}, child: {}, devices_mavae: false };
  return {
    auto: true,
    adult: { homehub: 'basic', millitoptv: true, drive: 'user', mavae: true },
    child: { homehub: 'basic', millitoptv: true, mavae: true },
    devices_mavae: true
  };
}

/** Keeps only known apps and levels: {homehub:'basic'|'admin', millitoptv:true, drive:'user'|'admin', mavae:true}. */
export function normalizeApps(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object') return out;
  for (const app of APPS) {
    const v = raw[app];
    if (v === undefined || v === null || v === false || v === '') continue;
    const allowed = LEVELS[app];
    if (allowed.includes(v)) out[app] = v;
    else if (v === true) out[app] = allowed[0];
  }
  return out;
}

const isChild = meta => String(meta?.role ?? '').toLowerCase() === 'child';

/** What an account's app_metadata says: the saved apps, or null when nothing was decided yet. */
export function savedApps(meta) {
  return meta && typeof meta.apps === 'object' && meta.apps !== null ? normalizeApps(meta.apps) : null;
}

/** app_metadata to write for these apps (Home Hub's older fields follow apps.homehub). */
export function metadataFor(meta, apps, { by = 'dashboard', source = 'manual' } = {}) {
  const next = { ...(meta ?? {}), apps, apps_source: source, apps_updated_by: by, apps_updated_at: new Date().toISOString() };
  next.homehub_access = Boolean(apps.homehub);
  if (apps.homehub === 'admin') next.role = 'admin';
  else if (apps.homehub && next.role === 'admin') next.role = 'standard';
  return next;
}

export class AppAccess {
  /**
   * @param {{ pool: import('pg').Pool, admin: () => any, log?: Console, now?: () => number }} deps
   * `admin()` returns a Supabase client made with the service role key (or null when not set up).
   */
  constructor({ pool, admin, log = console, now = () => Date.now() }) {
    this.pool = pool;
    this.admin = admin;
    this.log = log;
    this.now = now;
    this.users = null;
    this.policies = new Map();
  }

  client() {
    const c = this.admin?.();
    if (!c) throw Object.assign(new Error('The Supabase service role key is not set up on the dashboard.'), { status: 503 });
    return c;
  }

  /** Every MILLITOP account (cached for 30 seconds; there are only a handful). */
  async allUsers(fresh = false) {
    if (!fresh && this.users && this.now() - this.users.at < 30000) return this.users.list;
    const list = [];
    for (let page = 1; page < 50; page++) {
      const { data, error } = await this.client().auth.admin.listUsers({ page, perPage: 200 });
      if (error) throw error;
      list.push(...(data?.users ?? []));
      if ((data?.users?.length ?? 0) < 200) break;
    }
    this.users = { at: this.now(), list };
    return list;
  }

  async userByEmail(email) {
    const want = String(email ?? '').trim().toLowerCase();
    if (!want) return null;
    const find = list => list.find(u => String(u.email ?? '').toLowerCase() === want) ?? null;
    return find(await this.allUsers()) ?? find(await this.allUsers(true));
  }

  async policy(householdId) {
    if (!householdId) return defaultPolicy(null);
    const cached = this.policies.get(householdId);
    if (cached && this.now() - cached.at < 60000) return cached.value;
    let value = defaultPolicy(householdId);
    try {
      const r = await this.pool.query('SELECT auto, adult, child, devices_mavae FROM millitop_tv.household_app_policy WHERE household_id = $1', [householdId]);
      if (r.rowCount) value = { auto: r.rows[0].auto, adult: normalizeApps(r.rows[0].adult), child: normalizeApps(r.rows[0].child), devices_mavae: r.rows[0].devices_mavae };
    } catch (error) {
      if (error?.code !== '42P01') throw error;
    }
    this.policies.set(householdId, { at: this.now(), value });
    return value;
  }

  async setPolicy(householdId, input, by) {
    const value = {
      auto: input?.auto === true,
      adult: normalizeApps(input?.adult),
      child: normalizeApps(input?.child),
      devices_mavae: input?.devices_mavae === true
    };
    await this.pool.query(
      `INSERT INTO millitop_tv.household_app_policy (household_id, auto, adult, child, devices_mavae, updated_by, updated_at)
       VALUES ($1, $2, $3, $4, $5, $6, now())
       ON CONFLICT (household_id) DO UPDATE SET auto = EXCLUDED.auto, adult = EXCLUDED.adult, child = EXCLUDED.child,
         devices_mavae = EXCLUDED.devices_mavae, updated_by = EXCLUDED.updated_by, updated_at = now()`,
      [householdId, value.auto, value.adult, value.child, value.devices_mavae, by]);
    this.policies.delete(householdId);
    return value;
  }

  /** The household an account belongs to: a MILLITOP TV membership, or the home Hub's household. */
  async householdOf(user) {
    const r = await this.pool.query(
      `SELECT household_id FROM millitop_tv.household_members
       WHERE removed_at IS NULL AND (user_id = $1 OR email = $2) ORDER BY created_at LIMIT 1`,
      [user.id, String(user.email ?? '').toLowerCase()]);
    if (r.rowCount) return r.rows[0].household_id;
    // People Home Hub created (Melody, Avery, ...) belong to the household that owns the Hub.
    if (user.app_metadata?.homehub_access === true) return HOME_HOUSEHOLD;
    return null;
  }

  async write(user, apps, { by, source }) {
    const meta = metadataFor(user.app_metadata, apps, { by, source });
    const { data, error } = await this.client().auth.admin.updateUserById(user.id, { app_metadata: meta });
    if (error) throw error;
    const list = this.users?.list;
    if (list) {
      const i = list.findIndex(u => u.id === user.id);
      if (i >= 0) list[i] = data?.user ?? { ...user, app_metadata: meta };
    }
    return apps;
  }

  /**
   * The apps this account may use. When nothing was decided yet and its household gives apps
   * automatically, the household's defaults are saved to the account (once).
   */
  async appsFor(user) {
    const saved = savedApps(user.app_metadata);
    if (saved) return saved;
    const householdId = await this.householdOf(user);
    const policy = await this.policy(householdId);
    if (!policy.auto) return {};
    const apps = normalizeApps(isChild(user.app_metadata) ? policy.child : policy.adult);
    try {
      await this.write(user, apps, { by: 'household-default', source: 'default' });
    } catch (error) {
      this.log.warn?.(`Could not save default apps for ${user.email}: ${error?.message ?? error}`);
    }
    return apps;
  }

  async appsForEmail(email) {
    const user = await this.userByEmail(email);
    return user ? { user, apps: await this.appsFor(user) } : { user: null, apps: {} };
  }

  async has(email, app) {
    try {
      return Boolean((await this.appsForEmail(email)).apps[app]);
    } catch (error) {
      this.log.warn?.(`App access check failed (${app}): ${error?.message ?? error}`);
      return false;
    }
  }

  /**
   * Whether this person may use an app. `unknown` decides for addresses that have no MILLITOP
   * account (Home Hub children without an email, for instance, are governed by Home Hub itself).
   */
  async allows(email, app, { unknown = false } = {}) {
    try {
      const { user, apps } = await this.appsForEmail(email);
      return user ? Boolean(apps[app]) : unknown;
    } catch (error) {
      this.log.warn?.(`App access check failed (${app}): ${error?.message ?? error}`);
      return unknown;
    }
  }

  /** Mavae on a household's TVs (TV profiles aren't MILLITOP accounts, so the household decides). */
  async devicesMavae(householdId) {
    try { return (await this.policy(householdId)).devices_mavae === true; } catch { return false; }
  }
  async setApps(userId, apps, by) {
    const user = (await this.allUsers()).find(u => u.id === userId) ?? (await this.allUsers(true)).find(u => u.id === userId);
    if (!user) throw Object.assign(new Error('No such account.'), { status: 404 });
    return this.write(user, normalizeApps(apps), { by, source: 'manual' });
  }

  /** Everyone, with their household and apps, for tvadmin. */
  async list() {
    const users = await this.allUsers(true);
    const out = [];
    for (const u of users) {
      const householdId = await this.householdOf(u);
      out.push({
        id: u.id, email: u.email, name: u.app_metadata?.homehub_member_name ?? u.user_metadata?.name ?? null,
        child: isChild(u.app_metadata), household_id: householdId, apps: savedApps(u.app_metadata),
        source: u.app_metadata?.apps_source ?? null, last_sign_in_at: u.last_sign_in_at ?? null, created_at: u.created_at
      });
    }
    return out.sort((a, b) => String(a.email).localeCompare(String(b.email)));
  }
}

/**
 * Routes: tvadmin edits access (behind requireAdmin); Drive and Home Hub ask what a person may use
 * (with their shared keys) when that person signs in.
 */
export function registerAppAccessRoutes(app, { access, limiter, driveKey, bridgeKey, sameKey }) {
  const limit = limiter({ windowMs: 60000, limit: 120, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Too many requests.' } });
  const fail = (res, error) => res.status(error?.status ?? 500).json({ error: error?.status ? error.message : 'Could not load app access.' });

  app.get('/api/admin/access', async (_req, res) => {
    try { res.json({ apps: APPS, users: await access.list() }); } catch (error) { fail(res, error); }
  });
  app.put('/api/admin/access/:userId', async (req, res) => {
    try { res.json({ apps: await access.setApps(String(req.params.userId), req.body?.apps, req.admin?.email ?? 'dashboard') }); } catch (error) { fail(res, error); }
  });
  app.get('/api/admin/households/:id/app-policy', async (req, res) => {
    try { res.json(await access.policy(String(req.params.id))); } catch (error) { fail(res, error); }
  });
  app.put('/api/admin/households/:id/app-policy', async (req, res) => {
    try { res.json(await access.setPolicy(String(req.params.id), req.body, req.admin?.email ?? 'dashboard')); } catch (error) { fail(res, error); }
  });

  const keyed = (header, read) => (req, res, next) => {
    const key = read?.();
    if (!key) return res.status(503).json({ error: 'Not set up.' });
    if (!sameKey(req.get(header) ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    next();
  };
  const answer = async (req, res) => {
    try {
      const { user, apps } = await access.appsForEmail(req.body?.email);
      res.json({ known: Boolean(user), apps });
    } catch (error) {
      fail(res, error);
    }
  };
  app.post('/api/drive/access', limit, keyed('x-drive-key', driveKey), answer);
  app.post('/api/hub/access', limit, keyed('x-hub-key', bridgeKey), answer);
}
