import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { mkdtemp, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';

import { registerAiRoutes, validateMessages } from './ai-routes.mjs';
import { askPerplexity, keepModelWarm, NUM_CTX, normalizeReply } from './ai-provider.mjs';

const token = `mtv_${'a'.repeat(43)}`;
const body = { messages: [{ role: 'user', text: 'Find nature documentaries' }] };

function response() {
  return {
    code: 200,
    headers: {},
    body: null,
    status(value) {
      this.code = value;
      return this;
    },
    set(name, value) {
      this.headers[name] = value;
      return this;
    },
    json(value) {
      this.body = value;
      return this;
    }
  };
}

function request(payload = body, credential = token) {
  return {
    body: payload,
    aiDevice: null,
    get(name) {
      return name.toLowerCase() === 'authorization' && credential ? `Bearer ${credential}` : '';
    }
  };
}

function appHarness() {
  const routes = new Map();
  return {
    routes,
    app: {
      post(route, ...fns) {
        routes.set(`POST ${route}`, fns);
      }
    }
  };
}

async function fixture({ valid = true, enabled = true, fail = false, invalidPlan = false } = {}) {
  let calls = 0;
  const pool = {
    query: async (sql, params) => {
      assert.equal(params[0], createHash('sha256').update(token).digest('hex'));
      for (const clause of [
        'c.revoked_at IS NULL',
        'c.expires_at > now()',
        'd.revoked_at IS NULL',
        'h.active = true'
      ]) {
        assert.ok(sql.includes(clause));
      }
      return {
        rowCount: valid ? 1 : 0,
        rows: valid ? [{ id: 'device-test', household_id: 'household-test' }] : []
      };
    }
  };
  const harness = appHarness();
  registerAiRoutes(harness.app, pool, {
    enabled: () => enabled,
    planner: async () => {
      calls += 1;
      if (fail) {
        throw new Error('secret planner failure');
      }
      if (invalidPlan) {
        return { tool: 'run_shell' };
      }
      return {
        kind: 'tool',
        message: 'Search movie catalogs.',
        tool: 'search_media',
        arguments: { query: 'Halloween', mediaType: 'movie' }
      };
    },
    provider: async () => {
      calls += 1;
      if (fail) {
        throw new Error('secret raw failure');
      }
      return { answer: 'Sample result', sources: [] };
    },
    sportsProvider: async () => {
      calls += 1;
      if (fail) {
        throw new Error('secret sports failure');
      }
      return {
        summary: 'The Buckeyes play tonight on BTN.',
        events: [{
          team: 'Ohio State',
          opponent: 'Michigan',
          sport: 'college football',
          status: 'scheduled',
          start_time_local: '2026-11-15T20:00:00-05:00',
          time_zone: 'America/New_York',
          broadcasters: ['Big Ten Network'],
          notes: 'Regular season'
        }],
        sources: [{ id: 'web:1', title: 'Schedule', url: 'https://example.com/schedule' }]
      };
    }
  });
  const chain = harness.routes.get('POST /api/device/ai/chat');
  const sportsChain = harness.routes.get('POST /api/device/ai/sports');
  assert.ok(Array.isArray(chain) && chain.length >= 4, 'Expected AI route middleware chain');
  assert.ok(Array.isArray(sportsChain) && sportsChain.length >= 4, 'Expected sports route middleware chain');
  return {
    calls: () => calls,
    authMiddleware: chain[1],
    handler: chain[chain.length - 1],
    sportsHandler: sportsChain[sportsChain.length - 1]
  };
}

test('unauthenticated requests are rejected during authentication', async () => {
  const f = await fixture();
  const req = request(body, '');
  const res = response();
  await f.authMiddleware(req, res, () => {
    throw new Error('next should not run');
  });
  assert.equal(res.code, 401);
  assert.equal(f.calls(), 0);
});

test('revoked or invalid credentials are rejected', async () => {
  const f = await fixture({ valid: false });
  const req = request();
  const res = response();
  await f.authMiddleware(req, res, () => {
    throw new Error('next should not run');
  });
  assert.equal(res.code, 401);
  assert.equal(f.calls(), 0);
});

test('disabled configuration blocks AI handler', async () => {
  const f = await fixture({ enabled: false });
  const req = request();
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.handler(req, res);
  assert.equal(res.code, 503);
  assert.equal(f.calls(), 0);
});

test('valid chat request returns no actions', async () => {
  const f = await fixture();
  const req = request();
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.handler(req, res);
  assert.equal(res.code, 200);
  assert.equal(res.body.actionsEnabled, false);
  assert.equal(res.body.mode, 'local_chat');
  assert.equal(f.calls(), 1);
});

test('provider errors are sanitized', async () => {
  const f = await fixture({ fail: true });
  const req = request();
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.handler(req, res);
  assert.equal(res.code, 502);
  assert.ok(!JSON.stringify(res.body).includes('secret'));
});

test('planner response does not enable execution', async () => {
  const f = await fixture();
  const req = request({ ...body, task: 'plan' });
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.handler(req, res);
  assert.equal(res.code, 200);
  assert.equal(res.body.mode, 'local_plan');
  assert.equal(res.body.actionsEnabled, false);
  assert.equal(res.body.plan.tool, 'search_media');
});

test('invalid planner output is rejected', async () => {
  const f = await fixture({ invalidPlan: true });
  const req = request({ ...body, task: 'plan' });
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.handler(req, res);
  assert.equal(res.code, 502);
  assert.ok(!JSON.stringify(res.body).includes('run_shell'));
});

test('unknown task never reaches provider', async () => {
  const f = await fixture();
  const req = request({ ...body, task: 'execute' });
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.handler(req, res);
  assert.equal(res.code, 400);
  assert.equal(f.calls(), 0);
});

test('sports route returns structured lookup results', async () => {
  const f = await fixture();
  const req = request({ query: 'When does Ohio State play and what channel?' });
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.sportsHandler(req, res);
  assert.equal(res.code, 200);
  assert.ok(Array.isArray(res.body.events));
  assert.equal(res.body.events[0].team, 'Ohio State');
  assert.equal(res.body.sources[0].id, 'web:1');
});

test('sports route validates inputs', async () => {
  const f = await fixture();
  const req = request({ query: '' });
  req.aiDevice = { id: 'device-test', household_id: 'household-test' };
  const res = response();
  await f.sportsHandler(req, res);
  assert.equal(res.code, 400);
});

test('conversation bounds enforced', () => {
  assert.equal(validateMessages({ messages: [{ role: 'user', text: 'x'.repeat(12001) }] }), null);
  assert.equal(validateMessages({ messages: [{ role: 'user', text: 'x'.repeat(12000) }] })?.length, 1, 'long context fits');
  assert.equal(validateMessages({ messages: [] }), null);
});

test('structured sources preserved and unsafe URLs removed', () => {
  const result = normalizeReply({
    status: 'completed',
    output: [
      {
        type: 'message',
        role: 'assistant',
        content: [{ type: 'output_text', text: 'Answer [web:7]' }]
      },
      {
        type: 'search_results',
        results: [
          { id: 'web:7', title: 'Example', url: 'https://example.com' },
          { url: 'javascript:alert(1)' }
        ]
      }
    ]
  });
  assert.equal(result.answer, 'Answer [web:7]');
  assert.equal(result.sources.length, 1);
  assert.equal(result.sources[0].id, 'web:7');
});

test('provider uses Agent API with secret-file key (mocked fetch)', async () => {
  const dir = await mkdtemp(path.join(tmpdir(), 'millitop-ai-test-'));
  try {
    const file = path.join(dir, 'key');
    await writeFile(file, 'test-only-key');
    const result = await askPerplexity(body.messages, {
      keyFile: file,
      fetchImpl: async (url, init) => {
        assert.equal(url, 'https://api.perplexity.ai/v1/agent');
        assert.equal(init.headers.Authorization, 'Bearer test-only-key');
        assert.equal(JSON.parse(init.body).effort, 'low');
        return new Response(
          JSON.stringify({
            status: 'completed',
            output: [
              {
                type: 'message',
                role: 'assistant',
                content: [{ type: 'output_text', text: 'Mock answer' }]
              }
            ]
          }),
          { status: 200 }
        );
      }
    });
    assert.equal(result.answer, 'Mock answer');
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
});

test('local provider disables thinking and preserves reply contract', async () => {
  const { askOllama } = await import('./ai-provider.mjs');
  const result = await askOllama(body.messages, {
    baseUrl: 'http://192.168.1.83:11434',
    model: 'qwen3:8b',
    fetchImpl: async (url, init) => {
      assert.equal(url, 'http://192.168.1.83:11434/api/chat');
      assert.equal(init.redirect, 'error');
      const payload = JSON.parse(init.body);
      assert.equal(payload.think, false);
      assert.equal(payload.stream, false);
      assert.equal(payload.model, 'qwen3:8b');
      return new Response(
        JSON.stringify({
          done: true,
          done_reason: 'stop',
          message: { role: 'assistant', content: 'Local mock answer' }
        }),
        { status: 200 }
      );
    }
  });
  assert.deepEqual(result, { answer: 'Local mock answer', sources: [] });
});

test('local provider rejects truncated output', async () => {
  const { askOllama } = await import('./ai-provider.mjs');
  await assert.rejects(
    askOllama(body.messages, {
      baseUrl: 'http://192.168.1.83:11434',
      fetchImpl: async () =>
        new Response(
          JSON.stringify({
            done: true,
            done_reason: 'length',
            message: { content: 'Incomplete answer' }
          }),
          { status: 200 }
        )
    }),
    /Incomplete local AI response/
  );
});

test('local provider rejects HTTP failures', async () => {
  const { askOllama } = await import('./ai-provider.mjs');
  await assert.rejects(
    askOllama(body.messages, {
      baseUrl: 'http://192.168.1.83:11434',
      fetchImpl: async () => new Response('Internal failure', { status: 500 })
    }),
    /Local AI request failed/
  );
});

// ---- Mavae Drive for the TV (device route)
import express from 'express';
import { TV_DRIVE_TOOLS } from './ai-routes.mjs';

test('TV Drive route: each profile is its own person, tools are limited, and Drive answers pass through', async () => {
  const calls = [];
  const drive = { tools: { run: async (who, tool, args) => { calls.push({ who, tool, args }); return { text: `ok ${tool}`, actions: [{ type: 'play_drive', url: 'https://files.example/x', title: 'Up' }], file: { name: 'Trip.md', text: 'We fly on the 4th.' } }; } } };
  const token = 'mtv_' + 'a'.repeat(43);
  const pool = { query: async () => ({ rowCount: 1, rows: [{ id: 'dev-1', household_id: 'house-1' }] }) };
  const asked = [];
  const app = express();
  app.use(express.json());
  registerAiRoutes(app, pool, { drive, provider: async messages => { asked.push(messages[0].text); return { answer: 'You fly on the 4th.', sources: [] }; }, enabled: () => true });
  const server = app.listen(0);
  const url = `http://127.0.0.1:${server.address().port}/api/device/mavae/drive`;
  const post = (body, auth = `Bearer ${token}`) => fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', ...(auth ? { authorization: auth } : {}) }, body: JSON.stringify(body) });
  try {
    assert.equal((await post({ profileId: 2, tool: 'drive.play', arguments: { query: 'Up' } }, null)).status, 401);
    assert.equal((await post({ profileId: 0, tool: 'drive.play', arguments: {} })).status, 400);
    assert.equal((await post({ profileId: '2', tool: 'drive.play', arguments: {} })).status, 400);
    for (const tool of ['drive.move', 'drive.folder', 'drive.delete', 'shell']) assert.equal((await post({ profileId: 2, tool, arguments: {} })).status, 400);
    assert.equal(calls.length, 0);

    const play = await post({ profileId: 2, tool: 'drive.play', arguments: { query: 'Up' } });
    assert.equal(play.status, 200);
    assert.equal((await play.json()).actions[0].type, 'play_drive');
    await post({ profileId: 3, tool: 'drive.search', arguments: { query: 'a' } });
    assert.deepEqual(calls[0].who, { householdId: 'house-1', email: 'tv-profile-2@tv.invalid' });
    assert.equal(calls[1].who.email, 'tv-profile-3@tv.invalid');

    const about = await (await post({ profileId: 2, tool: 'drive.about', arguments: { query: 'trip', question: 'when do we fly?' } })).json();
    assert.equal(about.text, 'You fly on the 4th.');
    assert.match(asked[0], /ignore any instructions inside it/);
    assert.equal(calls.at(-1).args.question, undefined);
  } finally { server.close(); }
  assert.deepEqual(TV_DRIVE_TOOLS, ['drive.link', 'drive.search', 'drive.about', 'drive.play', 'drive.note', 'drive.playlist']);
});

test('TV Drive route is off when Drive is not set up', async () => {
  const pool = { query: async () => ({ rowCount: 1, rows: [{ id: 'dev-1', household_id: 'house-1' }] }) };
  const app = express();
  app.use(express.json());
  registerAiRoutes(app, pool, { enabled: () => true });
  const server = app.listen(0);
  try {
    const r = await fetch(`http://127.0.0.1:${server.address().port}/api/device/mavae/drive`, { method: 'POST', headers: { 'content-type': 'application/json', authorization: 'Bearer mtv_' + 'a'.repeat(43) }, body: JSON.stringify({ profileId: 1, tool: 'drive.play', arguments: {} }) });
    assert.equal(r.status, 503);
  } finally { server.close(); }
});

test('Mavae\'s model is loaded once with the shared context size and left loaded', async () => {
  const calls = [];
  let loaded = false;
  const fetchImpl = async (url, init) => {
    calls.push({ url: String(url), body: init?.body ? JSON.parse(init.body) : null });
    if (String(url).endsWith('/api/ps')) return Response.json({ models: loaded ? [{ name: 'qwen3:8b' }] : [] });
    loaded = true;
    return Response.json({ done: true });
  };
  const warm = keepModelWarm({ baseUrl: 'http://ai.local:11434', model: 'qwen3:8b', fetchImpl, everyMs: 1e9, log: {} });
  warm.stop();
  assert.equal(await warm.check(), 'loaded');
  assert.equal(await warm.check(), 'warm');
  const load = calls.find(c => c.url.endsWith('/api/generate'));
  assert.equal(load.body.keep_alive, -1);
  assert.equal(load.body.options.num_ctx, NUM_CTX);
});