import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Pool } from 'pg';

import { registerLiveTvRoutes } from './live-tv-routes.mjs';

function createResponse() {
  return {
    statusCode: 200,
    body: null,
    status(code) {
      this.statusCode = code;
      return this;
    },
    json(payload) {
      this.body = payload;
      return this;
    },
  };
}

function createRouteHarness(pool) {
  const routes = new Map();
  const app = {
    get(route, ...handlers) {
      routes.set(`GET ${route}`, handlers);
    },
    post(route, ...handlers) {
      routes.set(`POST ${route}`, handlers);
    },
  };
  registerLiveTvRoutes(app, pool, (_req, _res, next) => next());
  return routes;
}

async function invokeRoute(routes, key, req) {
  const handlers = routes.get(key);
  assert.ok(handlers && handlers.length, `Missing route handler: ${key}`);
  const res = createResponse();
  let nextError = null;
  await handlers[handlers.length - 1](req, res, error => {
    nextError = error;
  });
  if (nextError) {
    throw nextError;
  }
  return res;
}

const shouldRun = process.env.LIVE_TV_PROVIDER_REAL_DB_TEST === '1';

test('provider revision writers are concurrency-safe on real database', { skip: !shouldRun }, async () => {
  const pool = new Pool({
    host: process.env.DB_HOST,
    port: Number(process.env.DB_PORT),
    database: process.env.DB_NAME,
    user: process.env.DB_USER,
    password: readFileSync('/run/secrets/db_password', 'utf8').trim(),
    ssl: false,
    max: 16,
    connectionTimeoutMillis: 10000,
  });
  const routes = createRouteHarness(pool);
  const admin = { id: '00000000-0000-0000-0000-000000000001' };
  const startedAtUtc = new Date();

  let baselineDraft = null;
  try {
    const initial = await invokeRoute(routes, 'GET /api/admin/live-tv/providers', { admin });
    assert.equal(initial.statusCode, 200);
    const published = initial.body?.published;
    assert.ok(published && Array.isArray(published.providers) && published.providers.length > 0);
    baselineDraft = initial.body?.draft ?? null;

    const draftPayloadOne = {
      action: 'save_draft',
      providers: structuredClone(published.providers),
      assignments: structuredClone(published.assignments ?? { mode: 'all', householdIds: [] }),
      destinationReview: structuredClone(published.destinationReview ?? []),
    };
    draftPayloadOne.providers[0].name = `${draftPayloadOne.providers[0].name} [real-concurrency-a]`;
    const draftPayloadTwo = structuredClone(draftPayloadOne);
    draftPayloadTwo.providers[0].name = `${published.providers[0].name} [real-concurrency-b]`;

    const [draftOne, draftTwo] = await Promise.all([
      invokeRoute(routes, 'POST /api/admin/live-tv/providers', { admin, body: draftPayloadOne }),
      invokeRoute(routes, 'POST /api/admin/live-tv/providers', { admin, body: draftPayloadTwo }),
    ]);
    assert.equal(draftOne.statusCode, 200);
    assert.equal(draftTwo.statusCode, 200);
    assert.equal(draftOne.body?.saved, true);
    assert.equal(draftTwo.body?.saved, true);

    const publishPayload = {
      action: 'publish',
      providers: structuredClone(published.providers),
      assignments: structuredClone(published.assignments ?? { mode: 'all', householdIds: [] }),
      destinationReview: structuredClone(published.destinationReview ?? []),
    };

    const [publishOne, publishTwo] = await Promise.all([
      invokeRoute(routes, 'POST /api/admin/live-tv/providers', { admin, body: publishPayload }),
      invokeRoute(routes, 'POST /api/admin/live-tv/providers', { admin, body: publishPayload }),
    ]);
    assert.equal(publishOne.statusCode, 200);
    assert.equal(publishTwo.statusCode, 200);
    assert.equal(publishOne.body?.published, true);
    assert.equal(publishTwo.body?.published, true);
    assert.notEqual(publishOne.body?.revision, publishTwo.body?.revision);

    const latestPublished = await invokeRoute(routes, 'GET /api/admin/live-tv/providers', { admin });
    const rollbackTarget = Number(latestPublished.body?.published?.revision);
    assert.ok(Number.isSafeInteger(rollbackTarget) && rollbackTarget > 0);

    const rollbackBody = {
      action: 'rollback',
      targetRevision: rollbackTarget,
    };
    const [rollbackOne, rollbackTwo] = await Promise.all([
      invokeRoute(routes, 'POST /api/admin/live-tv/providers', { admin, body: rollbackBody }),
      invokeRoute(routes, 'POST /api/admin/live-tv/providers', { admin, body: rollbackBody }),
    ]);
    assert.equal(rollbackOne.statusCode, 200);
    assert.equal(rollbackTwo.statusCode, 200);
    assert.equal(rollbackOne.body?.rolledBack, true);
    assert.equal(rollbackTwo.body?.rolledBack, true);
    assert.notEqual(rollbackOne.body?.revision, rollbackTwo.body?.revision);

    const check = await pool.query(
      `SELECT revision, status
       FROM millitop_tv.live_tv_provider_catalog_revisions
       WHERE updated_at >= $1::timestamptz
       ORDER BY revision DESC
       LIMIT 20`,
      [startedAtUtc.toISOString()]
    );
    assert.ok(check.rowCount >= 6);
  } finally {
    if (baselineDraft?.providers && baselineDraft?.assignments) {
      await invokeRoute(routes, 'POST /api/admin/live-tv/providers', {
        admin,
        body: {
          action: 'save_draft',
          providers: baselineDraft.providers,
          assignments: baselineDraft.assignments,
          destinationReview: baselineDraft.destinationReview ?? [],
        },
      }).catch(() => {});
    }
    await pool.end().catch(() => {});
  }
});
