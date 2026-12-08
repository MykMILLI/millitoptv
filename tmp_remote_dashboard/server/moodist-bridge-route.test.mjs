import assert from 'node:assert/strict';
import { test } from 'node:test';
import { registerMoodistBridgeRoute } from './moodist-bridge-route.mjs';

test('serves the bridge script as javascript that other sites may load', () => {
  let handler;
  registerMoodistBridgeRoute({ get: (path, fn) => { assert.equal(path, '/moodist-bridge.js'); handler = fn; } });
  const headers = {};
  let body = '';
  handler({}, { setHeader: (k, v) => { headers[k] = v; }, send: (b) => { body = b; } });
  assert.match(headers['Content-Type'], /javascript/);
  assert.equal(headers['Cross-Origin-Resource-Policy'], 'cross-origin');
  assert.match(body, /moodist-restore/);
  assert.match(body, /tvadmin\.millitop\.net/);
});
