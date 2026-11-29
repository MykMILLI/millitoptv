import { test } from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import { hubMavaeAnswer, readBridgeKey, registerHubMavaeRoutes } from './hub-mavae-routes.mjs';

test('open requests navigate', () => {
  assert.equal(hubMavaeAnswer('open the calendar').actions[0].url, '/calendar');
  assert.equal(hubMavaeAnswer('take me to chores').actions[0].open, true);
  assert.equal(hubMavaeAnswer('open millitop tv').actions[0].url, '/go/millitop');
});

test('how-to questions explain and offer the page', () => {
  const reply = hubMavaeAnswer('how do I add to the shopping list?');
  assert.match(reply.text, /Shopping/);
  assert.equal(reply.actions[0].url, '/shopping');
  assert.equal(reply.actions[0].open, undefined);
});

test('bridge key from env or secret file', () => {
  assert.equal(readBridgeKey({ env: { HOMEHUB_BRIDGE_KEY: ' k ' }, read: () => '' }), 'k');
  assert.equal(readBridgeKey({ env: {}, read: () => { throw new Error('none'); } }), null);
});

async function serve(options, fn) {
  const app = express();
  app.use(express.json());
  registerHubMavaeRoutes(app, { limiter: () => (req, res, next) => next(), log: { warn() {} }, ...options });
  const server = app.listen(0);
  try { await fn(`http://127.0.0.1:${server.address().port}/api/hub/mavae`); } finally { server.close(); }
}
const post = (url, body, key) => fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', ...(key ? { 'x-hub-key': key } : {}) }, body: JSON.stringify(body) });

test('the route needs the shared key', async () => {
  await serve({ bridgeKey: () => 'secret-key' }, async url => {
    assert.equal((await post(url, { message: 'open chores' })).status, 401);
    assert.equal((await post(url, { message: 'open chores' }, 'wrong-key-x')).status, 401);
    const ok = await post(url, { message: 'open chores' }, 'secret-key');
    assert.equal(ok.status, 200);
    assert.equal((await ok.json()).actions[0].url, '/chores');
  });
  await serve({ bridgeKey: () => null }, async url => {
    assert.equal((await post(url, { message: 'hi' }, 'x')).status, 503);
  });
});

test('open-ended questions go to the model, with a safe fallback', async () => {
  await serve({ bridgeKey: () => 'k', ask: async () => ({ text: 'From the model', actions: [] }) }, async url => {
    const reply = await (await post(url, { message: 'what can you help me with today?' }, 'k')).json();
    assert.equal(reply.text, 'From the model');
  });
  await serve({ bridgeKey: () => 'k', ask: async () => { throw new Error('down'); } }, async url => {
    const reply = await (await post(url, { message: 'what can you help me with today?' }, 'k')).json();
    assert.match(reply.text, /not sure/);
  });
});
