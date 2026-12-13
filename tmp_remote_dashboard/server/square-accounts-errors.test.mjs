import test from 'node:test';
import assert from 'node:assert/strict';
import { SquareAccounts, BillingError } from './square-accounts.mjs';

const cfg = () => ({ environment: 'production', token: 'tok', version: null });
const reply = (status, body) => ({
  ok: status >= 200 && status < 300,
  status,
  text: async () => JSON.stringify(body),
});
const quiet = fn => async () => {
  const original = console.error;
  console.error = () => {};
  try { await fn(); } finally { console.error = original; }
};

test('a Square failure reports the Square error code', quiet(async () => {
  const square = new SquareAccounts({
    configuration: cfg,
    fetchImpl: async () => reply(400, { errors: [{ code: 'BAD_REQUEST', detail: 'nope' }] }),
  });
  await assert.rejects(square.call('GET', '/v2/locations'), e => e instanceof BillingError && /400 BAD_REQUEST/.test(e.message));
}));

test('auth failures name the code and ask for attention', quiet(async () => {
  const square = new SquareAccounts({
    configuration: cfg,
    fetchImpl: async () => reply(401, { errors: [{ code: 'UNAUTHORIZED', detail: 'bad token' }] }),
  });
  await assert.rejects(square.call('GET', '/v2/locations'), e => /authorization.*UNAUTHORIZED/.test(e.message));
}));

test('a rejected API version is retried once without the pinned version', quiet(async () => {
  const seen = [];
  const square = new SquareAccounts({
    configuration: cfg,
    fetchImpl: async (url, init) => {
      seen.push(init.headers['Square-Version'] ?? null);
      if (init.headers['Square-Version']) {
        return reply(400, { errors: [{ code: 'INVALID_VALUE', detail: 'Invalid Square-Version header' }] });
      }
      return reply(200, { locations: [] });
    },
  });
  const result = await square.call('GET', '/v2/locations');
  assert.deepEqual(result, { locations: [] });
  assert.equal(seen.length, 2);
  assert.ok(seen[0]);
  assert.equal(seen[1], null);
}));

test('a pinned version set in the secret config is used and never retried', quiet(async () => {
  let calls = 0;
  const square = new SquareAccounts({
    configuration: () => ({ environment: 'production', token: 'tok', version: '2026-01-22' }),
    fetchImpl: async (url, init) => {
      calls++;
      assert.equal(init.headers['Square-Version'], '2026-01-22');
      return reply(400, { errors: [{ code: 'INVALID_VALUE', detail: 'version' }] });
    },
  });
  await assert.rejects(square.call('GET', '/v2/locations'));
  assert.equal(calls, 1);
}));

test('a good response passes through', async () => {
  const square = new SquareAccounts({
    configuration: cfg,
    fetchImpl: async () => reply(200, { merchant: [] }),
  });
  assert.deepEqual(await square.call('GET', '/v2/merchants'), { merchant: [] });
});
