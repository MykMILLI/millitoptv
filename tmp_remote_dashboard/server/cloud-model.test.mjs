import test from 'node:test';
import assert from 'node:assert/strict';
import { cloudConfig, toCloudRequest, fromCloudReply, modelFetch } from './cloud-model.mjs';

const anthropic = { provider: 'anthropic', keyFile: '/k', model: 'claude-haiku-5-5', baseUrl: 'https://api.anthropic.com' };
const openai = { provider: 'openai', keyFile: '/k', model: 'm', baseUrl: 'https://api.openai.com/v1' };
const quiet = { warn() {} };
const chatBody = (extra = {}) => JSON.stringify({
  model: 'qwen3:8b', stream: false,
  messages: [{ role: 'system', content: 'Be Mavae.' }, { role: 'user', content: 'Hi' }],
  options: { num_predict: 300, temperature: 0.6 }, ...extra
});

test('config needs a provider, a key file, a model and an https endpoint', () => {
  assert.equal(cloudConfig({}), null);
  assert.equal(cloudConfig({ MILLITOP_AI_CLOUD_PROVIDER: 'anthropic' }), null);
  assert.equal(cloudConfig({ MILLITOP_AI_CLOUD_PROVIDER: 'openai', MILLITOP_AI_CLOUD_KEY_FILE: '/k' }), null);
  assert.equal(cloudConfig({ MILLITOP_AI_CLOUD_PROVIDER: 'nope', MILLITOP_AI_CLOUD_KEY_FILE: '/k' }), null);
  assert.equal(cloudConfig({ MILLITOP_AI_CLOUD_PROVIDER: 'anthropic', MILLITOP_AI_CLOUD_KEY_FILE: '/k', MILLITOP_AI_CLOUD_BASE_URL: 'http://x' }), null);
  const ok = cloudConfig({ MILLITOP_AI_CLOUD_PROVIDER: 'Anthropic', MILLITOP_AI_CLOUD_KEY_FILE: '/k' });
  assert.equal(ok.model, 'claude-haiku-5-5');
  assert.equal(ok.baseUrl, 'https://api.anthropic.com');
});

test('anthropic request: system joined, turns alternate, starts with the user', () => {
  const body = JSON.parse(chatBody({ messages: [
    { role: 'system', content: 'A' }, { role: 'assistant', content: 'earlier' },
    { role: 'user', content: 'one' }, { role: 'user', content: 'two' }, { role: 'system', content: 'B' }
  ] }));
  const r = toCloudRequest(body, anthropic, 'KEY');
  assert.equal(r.url, 'https://api.anthropic.com/v1/messages');
  assert.equal(r.headers['x-api-key'], 'KEY');
  assert.equal(r.body.system, 'A\n\nB');
  assert.deepEqual(r.body.messages.map(m => m.role), ['user', 'assistant', 'user']);
  assert.equal(r.body.messages[2].content, 'one\n\ntwo');
  assert.equal(r.body.max_tokens, 300);
});

test('a JSON format asks for JSON in the prompt', () => {
  const r = toCloudRequest(JSON.parse(chatBody({ format: { type: 'object' } })), anthropic, 'K');
  assert.match(r.body.system, /ONLY a single valid JSON/);
  const o = toCloudRequest(JSON.parse(chatBody({ format: 'json' })), openai, 'K');
  assert.deepEqual(o.body.response_format, { type: 'json_object' });
  assert.equal(o.headers.authorization, 'Bearer K');
});

test('replies are read for both providers', () => {
  assert.deepEqual(fromCloudReply({ content: [{ type: 'text', text: 'Hi' }], stop_reason: 'end_turn' }, 'anthropic'), { content: 'Hi', truncated: false });
  assert.equal(fromCloudReply({ content: [{ type: 'text', text: 'x' }], stop_reason: 'max_tokens' }, 'anthropic').truncated, true);
  assert.deepEqual(fromCloudReply({ choices: [{ message: { content: 'Yo' }, finish_reason: 'stop' }] }, 'openai'), { content: 'Yo', truncated: false });
});

test('cloud answers an Ollama chat request in Ollama shape', async () => {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push(String(url));
    return new Response(JSON.stringify({ content: [{ type: 'text', text: 'Hello there' }], stop_reason: 'end_turn' }));
  };
  const res = await modelFetch('http://ollama:11434/api/chat', { method: 'POST', body: chatBody() },
    { fetchImpl, config: anthropic, readKey: async () => 'K', log: quiet });
  const data = await res.json();
  assert.deepEqual(calls, ['https://api.anthropic.com/v1/messages']);
  assert.equal(data.message.content, 'Hello there');
  assert.equal(data.done, true);
  assert.equal(data.done_reason, 'stop');
});

test('streaming callers get NDJSON they can read', async () => {
  const fetchImpl = async () => new Response(JSON.stringify({ content: [{ type: 'text', text: 'Hey' }], stop_reason: 'end_turn' }));
  const res = await modelFetch('http://ollama:11434/api/chat', { method: 'POST', body: chatBody({ stream: true }) },
    { fetchImpl, config: anthropic, readKey: async () => 'K', log: quiet });
  const lines = (await res.text()).trim().split('\n').map(l => JSON.parse(l));
  assert.equal(lines[0].message.content, 'Hey');
  assert.equal(lines.at(-1).done, true);
});

test('JSON answers are cleaned of fences', async () => {
  const fetchImpl = async () => new Response(JSON.stringify({ content: [{ type: 'text', text: 'Sure:\n```json\n{"a":1}\n```' }], stop_reason: 'end_turn' }));
  const res = await modelFetch('http://o/api/chat', { method: 'POST', body: chatBody({ format: 'json' }) },
    { fetchImpl, config: anthropic, readKey: async () => 'K', log: quiet });
  assert.deepEqual(JSON.parse((await res.json()).message.content), { a: 1 });
});

test('without cloud config, tool requests and other paths go to the local model untouched', async () => {
  const seen = [];
  const fetchImpl = async url => { seen.push(String(url)); return new Response('{}'); };
  await modelFetch('http://o/api/chat', { method: 'POST', body: chatBody() }, { fetchImpl, config: null, log: quiet });
  await modelFetch('http://o/api/chat', { method: 'POST', body: chatBody({ tools: [{ type: 'function' }] }) }, { fetchImpl, config: anthropic, readKey: async () => 'K', log: quiet });
  await modelFetch('http://o/api/ps', { method: 'GET' }, { fetchImpl, config: anthropic, log: quiet });
  assert.deepEqual(seen, ['http://o/api/chat', 'http://o/api/chat', 'http://o/api/ps']);
});

test('a failing cloud call falls back to the local model', async () => {
  const seen = [];
  const fetchImpl = async url => {
    seen.push(String(url));
    return String(url).includes('anthropic') ? new Response('no', { status: 500 }) : new Response('{"local":true}');
  };
  const res = await modelFetch('http://o/api/chat', { method: 'POST', body: chatBody() },
    { fetchImpl, config: anthropic, readKey: async () => 'K', log: quiet });
  assert.deepEqual(await res.json(), { local: true });
  assert.equal(seen.length, 2);
});

test('an unreadable key falls back too', async () => {
  const fetchImpl = async () => new Response('{"local":true}');
  const res = await modelFetch('http://o/api/chat', { method: 'POST', body: chatBody() },
    { fetchImpl, config: anthropic, readKey: async () => { throw new Error('nope'); }, log: quiet });
  assert.deepEqual(await res.json(), { local: true });
});
