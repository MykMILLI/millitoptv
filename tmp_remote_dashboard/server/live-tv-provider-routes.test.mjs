import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';

import { registerLiveTvRoutes } from './live-tv-routes.mjs';

const token = `mtv_${'a'.repeat(43)}`;
const tokenHash = createHash('sha256').update(token).digest('hex');

function response() {
  return {
    code: 200,
    body: null,
    status(value) {
      this.code = value;
      return this;
    },
    json(value) {
      this.body = value;
      return this;
    },
  };
}

function appHarness() {
  const routes = new Map();
  return {
    routes,
    app: {
      get(route, ...fns) {
        routes.set(`GET ${route}`, fns);
      },
      post(route, ...fns) {
        routes.set(`POST ${route}`, fns);
      },
    },
  };
}

function createPool({
  householdByToken = { [tokenHash]: '11111111-1111-1111-1111-111111111111' },
  revisions = [],
  draft = null,
  history = [],
}) {
  const publishedRows = revisions.map(item => ({
    revision: item.revision,
    status: 'published',
    providers: item.providers,
    assignments: item.assignments ?? { mode: 'all', householdIds: [] },
    destination_review: item.destinationReview ?? [],
    published_at: new Date('2026-01-01T00:00:00Z').toISOString(),
    updated_at: new Date('2026-01-01T00:00:00Z').toISOString(),
    updated_by: 'admin-user',
    source_revision: null,
  }));
  const state = {
    publishedRows,
    draft,
    history: history.length ? history : publishedRows,
  };
  const connection = {
    async query(sql, args = []) {
      if (sql.startsWith('BEGIN') || sql.startsWith('COMMIT') || sql.startsWith('ROLLBACK')) {
        return { rowCount: 0, rows: [] };
      }
      if (sql.includes('FROM millitop_tv.device_credentials')) {
        const householdId = householdByToken[args[0]];
        if (!householdId) {
          return { rowCount: 0, rows: [] };
        }
        return {
          rowCount: 1,
          rows: [{ id: 'device-1', household_id: householdId }],
        };
      }
      if (sql.includes('FROM millitop_tv.live_tv_provider_catalog_revisions') && sql.includes("status = 'published'") && sql.includes('LIMIT 1')) {
        const row = state.publishedRows[0] ?? null;
        return row ? { rowCount: 1, rows: [row] } : { rowCount: 0, rows: [] };
      }
      if (sql.includes('FROM millitop_tv.live_tv_provider_catalog_revisions') && sql.includes("status = 'draft'")) {
        return state.draft ? { rowCount: 1, rows: [state.draft] } : { rowCount: 0, rows: [] };
      }
      if (sql.includes('SELECT COALESCE(max(revision), 0) AS max_revision')) {
        const revisions = [
          ...state.publishedRows.map(item => Number(item.revision)),
          ...state.history.map(item => Number(item.revision)),
        ];
        if (state.draft?.revision != null) {
          revisions.push(Number(state.draft.revision));
        }
        const maxRevision = revisions.length
          ? Math.max(...revisions.filter(value => Number.isFinite(value)))
          : 0;
        return { rowCount: 1, rows: [{ max_revision: maxRevision }] };
      }
      if (sql.includes('SELECT pg_advisory_xact_lock')) {
        return { rowCount: 1, rows: [{ pg_advisory_xact_lock: null }] };
      }
      if (sql.includes('FROM millitop_tv.live_tv_provider_catalog_revisions') && sql.includes('ORDER BY revision DESC') && sql.includes('LIMIT $1')) {
        return { rowCount: state.history.length, rows: state.history };
      }
      if (sql.includes('FROM millitop_tv.profile_sync_entities')) {
        return { rowCount: 0, rows: [] };
      }
      if (sql.startsWith('INSERT INTO millitop_tv.live_tv_provider_catalog_revisions')) {
        const row = {
          revision: args[0],
          status: sql.includes("'draft'") ? 'draft' : 'published',
          providers: JSON.parse(args[1]),
          assignments: JSON.parse(args[2]),
          destination_review: JSON.parse(args[3]),
          published_at: new Date('2026-01-02T00:00:00Z').toISOString(),
          updated_at: new Date('2026-01-02T00:00:00Z').toISOString(),
          updated_by: args[4] ?? 'admin-user',
          source_revision: null,
        };
        if (row.status === 'published') {
          state.publishedRows.unshift(row);
          state.history.unshift(row);
        } else {
          state.draft = row;
        }
        return { rowCount: 1, rows: [] };
      }
      if (sql.includes('FROM millitop_tv.devices')) {
        return { rowCount: 1, rows: [{ id: args[0], household_id: '11111111-1111-1111-1111-111111111111' }] };
      }
      if (sql.includes('FROM millitop_tv.live_tv_provider_host_checks')) {
        return { rowCount: 0, rows: [] };
      }
      if (sql.includes('INSERT INTO millitop_tv.live_tv_provider_host_checks')) {
        return { rowCount: 1, rows: [{ checked_at: new Date('2026-01-02T00:00:00Z').toISOString() }] };
      }
      if (sql.includes('WHERE status = \'published\' AND revision = $1')) {
        const target = state.history.find(item => Number(item.revision) === Number(args[0]));
        return target ? { rowCount: 1, rows: [target] } : { rowCount: 0, rows: [] };
      }
      throw new Error(`Unhandled query: ${sql}`);
    },
    release() {},
  };
  return {
    connect: async () => connection,
    query: async (sql, args) => connection.query(sql, args),
    state,
  };
}

function request({ body = {}, headers = {}, params = {} } = {}) {
  return {
    body,
    params,
    admin: { id: 'admin-user' },
    get(name) {
      return headers[name.toLowerCase()] ?? '';
    },
  };
}

test('device provider route serves shared published catalog when assigned', async () => {
  const pool = createPool({
    revisions: [
      {
        revision: 5,
        providers: [{
          id: 'infolink',
          name: 'Infolink',
          type: 'templated_m3u',
          enabled: true,
          order: 10,
          hosts: ['infolink.me'],
          templates: { live: 'https://{host}/api/list/{username}/{password}/m3u8/livetv' },
          defaults: { seriesStartPage: 1, seriesEndPage: 10, epgTemplate: 'https://storage.cablerebel.com/eee/files/utc.xml.gz' },
        }],
        assignments: { mode: 'households', householdIds: ['11111111-1111-1111-1111-111111111111'] },
      },
    ],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/device/live-tv/providers');
  assert.ok(chain);
  const req = request({
    body: { action: 'get' },
    headers: { authorization: `Bearer ${token}` },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  assert.equal(res.code, 200);
  assert.equal(res.body.revision, 5);
  assert.equal(res.body.assigned, true);
  assert.equal(res.body.providers.length, 1);
});

test('device provider route returns empty providers when household not assigned', async () => {
  const otherHash = createHash('sha256').update(`mtv_${'b'.repeat(43)}`).digest('hex');
  const pool = createPool({
    householdByToken: { [otherHash]: '22222222-2222-2222-2222-222222222222' },
    revisions: [
      {
        revision: 6,
        providers: [{
          id: 'xtream',
          name: 'XC',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['provider.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
        assignments: { mode: 'households', householdIds: ['11111111-1111-1111-1111-111111111111'] },
      },
    ],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/device/live-tv/providers');
  const req = request({
    body: { action: 'get' },
    headers: { authorization: `Bearer mtv_${'b'.repeat(43)}` },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  assert.equal(res.code, 200);
  assert.equal(res.body.assigned, false);
  assert.deepEqual(res.body.providers, []);
});

test('admin validate detects destination changes requiring review', async () => {
  const pool = createPool({
    revisions: [
      {
        revision: 2,
        providers: [{
          id: 'xtream',
          name: 'XC',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['old.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
      },
    ],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');
  const req = request({
    body: {
      action: 'validate',
      providers: [{
        id: 'xtream',
        name: 'XC',
        type: 'xtream_api',
        enabled: true,
        order: 20,
        hosts: ['new.example'],
        templates: { host: 'https://{host}' },
        defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
      }],
      assignments: { mode: 'all', householdIds: [] },
    },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  assert.equal(res.code, 200);
  assert.equal(res.body.requiresDestinationReview, true);
  assert.equal(res.body.destinationChanges.length, 1);
});

test('admin publish rejects unreviewed destination changes', async () => {
  const pool = createPool({
    revisions: [
      {
        revision: 2,
        providers: [{
          id: 'xtream',
          name: 'XC',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['old.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
      },
    ],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');
  const req = request({
    body: {
      action: 'publish',
      providers: [{
        id: 'xtream',
        name: 'XC',
        type: 'xtream_api',
        enabled: true,
        order: 20,
        hosts: ['new.example'],
        templates: { host: 'https://{host}' },
        defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
      }],
      assignments: { mode: 'all', householdIds: [] },
      destinationReview: [],
    },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  assert.equal(res.code, 400);
  assert.equal(res.body.error, 'Destination changes require review before publication.');
});

test('admin publish succeeds with reviewed destination changes', async () => {
  const pool = createPool({
    revisions: [
      {
        revision: 4,
        providers: [{
          id: 'xtream',
          name: 'XC',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['old.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
      },
    ],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');
  const req = request({
    body: {
      action: 'publish',
      providers: [{
        id: 'xtream',
        name: 'XC',
        type: 'xtream_api',
        enabled: true,
        order: 20,
        hosts: ['new.example'],
        templates: { host: 'https://{host}' },
        defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
      }],
      assignments: { mode: 'households', householdIds: ['11111111-1111-1111-1111-111111111111'] },
      destinationReview: [{
        providerId: 'xtream',
        beforeHost: 'old.example',
        afterHost: 'new.example',
        reason: 'Approved migration test',
      }],
    },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  assert.equal(res.code, 200);
  assert.equal(res.body.published, true);
  assert.equal(res.body.revision, 5);
  assert.equal(res.body.assignments.mode, 'households');
});

test('published provider catalog responses remain definition-only', async () => {
  const pool = createPool({
    revisions: [
      {
        revision: 9,
        providers: [{
          id: 'infolink',
          name: 'Infolink',
          type: 'templated_m3u',
          enabled: true,
          order: 10,
          hosts: ['infolink.me'],
          templates: { live: 'https://{host}/api/list/{username}/{password}/m3u8/livetv' },
          defaults: { epgTemplate: 'https://storage.cablerebel.com/eee/files/utc.xml.gz' },
        }],
      },
    ],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/device/live-tv/providers');
  const req = request({
    body: { action: 'get' },
    headers: { authorization: `Bearer ${token}` },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  const encoded = JSON.stringify(res.body);
  assert.equal(encoded.includes('"username"'), false);
  assert.equal(encoded.includes('"password"'), false);
});

test('admin rollback republishes selected published revision', async () => {
  const pool = createPool({
    revisions: [
      {
        revision: 7,
        providers: [{
          id: 'xtream',
          name: 'XC modern',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['modern.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
      },
      {
        revision: 6,
        providers: [{
          id: 'xtream',
          name: 'XC stable',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['stable.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
      },
    ],
    history: [
      {
        revision: 7,
        status: 'published',
        providers: [{
          id: 'xtream',
          name: 'XC modern',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['modern.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
        assignments: { mode: 'all', householdIds: [] },
        destination_review: [],
      },
      {
        revision: 6,
        status: 'published',
        providers: [{
          id: 'xtream',
          name: 'XC stable',
          type: 'xtream_api',
          enabled: true,
          order: 20,
          hosts: ['stable.example'],
          templates: { host: 'https://{host}' },
          defaults: { epgTemplate: 'https://{host}/xmltv.php?username={username}&password={password}' },
        }],
        assignments: { mode: 'all', householdIds: [] },
        destination_review: [],
      },
    ],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');
  const req = request({
    body: {
      action: 'rollback',
      targetRevision: 6,
    },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  assert.equal(res.code, 200);
  assert.equal(res.body.rolledBack, true);
  assert.equal(res.body.sourceRevision, 6);
});

test('admin save_draft picks next global revision when draft already exists', async () => {
  const pool = createPool({
    revisions: [
      {
        revision: 1,
        providers: [{
          id: 'infolink',
          name: 'Infolink',
          type: 'templated_m3u',
          enabled: true,
          order: 10,
          hosts: ['infolink.me'],
          templates: { live: 'https://{host}/api/list/{username}/{password}/m3u8/livetv' },
          defaults: { epgTemplate: 'https://storage.cablerebel.com/eee/files/utc.xml.gz' },
        }],
      },
    ],
    draft: {
      revision: 2,
      status: 'draft',
      providers: [{
        id: 'infolink',
        name: 'Draft',
        type: 'templated_m3u',
        enabled: true,
        order: 10,
        hosts: ['infolink.me'],
        templates: { live: 'https://{host}/api/list/{username}/{password}/m3u8/livetv' },
        defaults: { epgTemplate: 'https://storage.cablerebel.com/eee/files/utc.xml.gz' },
      }],
      assignments: { mode: 'all', householdIds: [] },
      destination_review: [],
      published_at: null,
      updated_at: new Date('2026-01-03T00:00:00Z').toISOString(),
      updated_by: 'admin-user',
      source_revision: null,
    },
  });

  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (req, res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');
  const req = request({
    body: {
      action: 'save_draft',
      providers: [{
        id: 'infolink',
        name: 'Draft 2',
        type: 'templated_m3u',
        enabled: true,
        order: 10,
        hosts: ['infolink.me'],
        templates: { live: 'https://{host}/api/list/{username}/{password}/m3u8/livetv' },
        defaults: { epgTemplate: 'https://storage.cablerebel.com/eee/files/utc.xml.gz' },
      }],
      assignments: { mode: 'all', householdIds: [] },
      destinationReview: [],
    },
  });
  const res = response();
  await chain[chain.length - 1](req, res, error => {
    throw error;
  });
  assert.equal(res.code, 200);
  assert.equal(res.body.saved, true);
  assert.equal(pool.state.draft.revision, 3);
});


test('admin draft preserves explicit host URLs and path case', async () => {
  const pool = createPool({});
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (_req, _res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');

  const req = request({
    body: {
      action: 'save_draft',
      providers: [{
        id: 'xtream',
        name: 'XC',
        type: 'xtream_api',
        enabled: true,
        order: 20,
        hosts: [
          'http://Provider.Example:8080/CaseSensitive/',
          'https://Other.Example/OtherPath/',
        ],
        templates: { host: 'https://{host}' },
        defaults: {
          epgTemplate:
            'https://{host}/xmltv.php?username={username}&password={password}',
        },
      }],
      assignments: { mode: 'households', householdIds: [] },
    },
  });

  const res = response();
  let caught;
  await chain[chain.length - 1](req, res, error => { caught = error; });
  assert.ifError(caught);
  assert.equal(res.code, 200);
  assert.equal(res.body.saved, true);
  assert.deepEqual(pool.state.draft.providers[0].hosts, [
    'http://provider.example:8080/CaseSensitive',
    'https://other.example/OtherPath',
  ]);
});

test('unpublished default catalog includes all nine XC hosts', async () => {
  const pool = createPool({});
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (_req, _res, next) => next());
  const chain = harness.routes.get('GET /api/admin/live-tv/providers');
  const res = response();

  let caught;
  await chain[chain.length - 1](request({}), res, error => { caught = error; });
  assert.ifError(caught);
  assert.equal(res.code, 200);

  const provider = res.body.published.providers.find(p => p.id === 'xtream');
  assert.ok(provider);
  assert.deepEqual(provider.hosts, [
    'http://cf.l7i.asia',
    'http://cf.l7i.cc',
    'http://cf.l7i.co.uk',
    'http://cf.l7i.me',
    'http://cf.l7i.org',
    'http://cf.l7i.net',
    'https://cf.layerseveny.com',
    'https://cf.layersevenz.com',
    'https://cf.layersevenw.com',
  ]);
});

test('explicit host migration requires destination review', async () => {
  const baseline = {
    id: 'xtream',
    name: 'XC',
    type: 'xtream_api',
    enabled: true,
    order: 20,
    hosts: ['old.example'],
    templates: { host: 'https://{host}' },
    defaults: {
      epgTemplate:
        'https://{host}/xmltv.php?username={username}&password={password}',
    },
  };

  const pool = createPool({
    revisions: [{ revision: 1, providers: [baseline] }],
  });
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (_req, _res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');

  const changed = structuredClone(baseline);
  changed.defaults.hostMigrations = {
    'https://old.example': 'https://new.example',
  };

  const res = response();
  let caught;
  await chain[chain.length - 1](
    request({
      body: {
        action: 'validate',
        providers: [changed],
        assignments: { mode: 'all', householdIds: [] },
        destinationReview: [],
      },
    }),
    res,
    error => { caught = error; }
  );

  assert.ifError(caught);
  assert.equal(res.code, 200);
  assert.equal(res.body.requiresDestinationReview, true);
  assert.ok(res.body.destinationChanges.some(change =>
    change.beforeHost === 'https://old.example' &&
    change.afterHost === 'https://new.example'
  ));
});

test('cyclic host migrations are rejected before saving', async () => {
  const pool = createPool({});
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (_req, _res, next) => next());
  const chain = harness.routes.get('POST /api/admin/live-tv/providers');

  const res = response();
  let caught;
  await chain[chain.length - 1](
    request({
      body: {
        action: 'save_draft',
        providers: [{
          id: 'xtream',
          name: 'XC',
          type: 'xtream_api',
          hosts: ['provider.example'],
          templates: { host: 'https://{host}' },
          defaults: {
            hostMigrations: {
              'https://a.example': 'https://b.example',
              'https://b.example': 'https://a.example',
            },
          },
        }],
      },
    }),
    res,
    error => { caught = error; }
  );

  assert.ok(caught);
  assert.match(caught.message, /cycle/);
  assert.equal(pool.state.draft, null);
});

function statusProviderFixture() {
  return {
    id: 'xtream',
    name: 'XC status fixture',
    type: 'xtream_api',
    enabled: true,
    order: 1,
    hosts: ['http://provider.example:8080/CaseSensitive'],
    templates: { host: 'https://{host}' },
    defaults: {},
  };
}

function recordStatusQueries(pool) {
  const calls = [];
  const connect = pool.connect.bind(pool);
  pool.connect = async () => {
    const connection = await connect();
    return {
      ...connection,
      async query(sql, args) {
        calls.push({ sql, args });
        return connection.query(sql, args);
      },
    };
  };
  return calls;
}

test('device host status requires device authentication', async () => {
  const pool = createPool({});
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (_req, _res, next) => next());
  const chain = harness.routes.get('POST /api/device/live-tv/providers');
  const res = response();
  let caught;

  await chain[chain.length - 1](
    request({ body: { action: 'host_status' } }),
    res,
    error => { caught = error; }
  );

  assert.ifError(caught);
  assert.equal(res.code, 401);
});

test('device host status ignores caller targets and uses assigned catalog', async () => {
  const pool = createPool({
    revisions: [{
      revision: 10,
      providers: [statusProviderFixture()],
      assignments: {
        mode: 'households',
        householdIds: ['11111111-1111-1111-1111-111111111111'],
      },
    }],
  });
  const calls = recordStatusQueries(pool);
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (_req, _res, next) => next());
  const chain = harness.routes.get('POST /api/device/live-tv/providers');
  const res = response();
  let caught;

  await chain[chain.length - 1](
    request({
      body: {
        action: 'host_status',
        hosts: ['http://unapproved.example'],
      },
      headers: { authorization: `Bearer ${token}` },
    }),
    res,
    error => { caught = error; }
  );

  assert.ifError(caught);
  assert.equal(res.code, 200);
  assert.deepEqual(res.body.checks, []);

  const query = calls.find(item =>
    item.sql.includes('FROM millitop_tv.live_tv_provider_host_checks')
  );
  assert.ok(query);
  assert.deepEqual(query.args, [
    ['http://provider.example:8080/CaseSensitive'],
  ]);
  assert.match(query.sql, /probe-v2/);
});

test('unassigned household cannot retrieve catalog host checks', async () => {
  const pool = createPool({
    revisions: [{
      revision: 10,
      providers: [statusProviderFixture()],
      assignments: {
        mode: 'households',
        householdIds: ['22222222-2222-2222-2222-222222222222'],
      },
    }],
  });
  const calls = recordStatusQueries(pool);
  const harness = appHarness();
  registerLiveTvRoutes(harness.app, pool, (_req, _res, next) => next());
  const chain = harness.routes.get('POST /api/device/live-tv/providers');
  const res = response();
  let caught;

  await chain[chain.length - 1](
    request({
      body: { action: 'host_status' },
      headers: { authorization: `Bearer ${token}` },
    }),
    res,
    error => { caught = error; }
  );

  assert.ifError(caught);
  assert.equal(res.code, 200);
  assert.deepEqual(res.body.checks, []);
  assert.equal(calls.some(item =>
    item.sql.includes('FROM millitop_tv.live_tv_provider_host_checks')
  ), false);
});