import { test } from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import { MavaeVoice, readExpressive, registerMavaeVoiceRoutes, speechText } from './mavae-voice.mjs';

test('speech text drops emoji, markdown and links', () => {
  assert.equal(speechText('Yay! ⭐ **Avery** got a star 🎉 https://x.y/z'), 'Yay! Avery got a star the link');
  assert.equal(speechText('   '), '');
  assert.equal(speechText('a'.repeat(900)).length, 600);
});

function fakeTts() {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push({ url, body: init?.body ? JSON.parse(init.body) : null });
    if (url.endsWith('/v1/audio/voices')) return new Response('{"voices":[]}', { status: 200 });
    return new Response(Buffer.from('ID3-fake-mp3'), { status: 200, headers: { 'content-type': 'audio/mpeg' } });
  };
  return { calls, fetchImpl };
}

test('one voice, cached clips, unguessable ids', async () => {
  const { calls, fetchImpl } = fakeTts();
  const voice = new MavaeVoice({ baseUrl: 'http://tts:8880/', fetchImpl });
  const a = await voice.synthesize('Hi Mykal!');
  const b = await voice.synthesize('Hi Mykal!');
  assert.equal(a.id, b.id);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].url, 'http://tts:8880/v1/audio/speech');
  assert.deepEqual({ voice: calls[0].body.voice, format: calls[0].body.response_format }, { voice: 'af_heart', format: 'mp3' });
  assert.match(a.id, /^[A-Za-z0-9_-]{24}$/);
  assert.equal(voice.clip(a.id).audio.toString(), 'ID3-fake-mp3');
  assert.equal(await voice.synthesize('🎉'), null);
});

test('clips expire after ten minutes', async () => {
  let now = 0;
  const { fetchImpl } = fakeTts();
  const voice = new MavaeVoice({ fetchImpl, now: () => now });
  const clip = await voice.synthesize('Hello');
  now = 11 * 60 * 1000;
  assert.equal(voice.clip(clip.id), null);
});

async function serve(options, fn) {
  const app = express();
  app.use(express.json());
  registerMavaeVoiceRoutes(app, { limiter: () => (req, res, next) => next(), log: { warn() {} }, ...options });
  const server = app.listen(0);
  try { await fn(`http://127.0.0.1:${server.address().port}`); } finally { server.close(); }
}

const goodToken = 'mtv_' + 'a'.repeat(43);
const pool = { query: async (_sql, [hash]) => ({ rowCount: hash ? 1 : 0, rows: [{ id: 'd1' }] }) };

test('devices get a playable URL; Home Hub gets audio with its key', async () => {
  const { fetchImpl } = fakeTts();
  const voice = new MavaeVoice({ fetchImpl });
  await serve({ pool, voice, bridgeKey: () => 'hub-key' }, async base => {
    const post = (path, body, headers = {}) => fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });
    assert.equal((await post('/api/device/mavae/speech', { text: 'Hi' })).status, 401);
    const made = await (await post('/api/device/mavae/speech', { text: 'Hi there' }, { authorization: `Bearer ${goodToken}` })).json();
    assert.match(made.url, /^\/api\/mavae\/voice\/[A-Za-z0-9_-]{24}\.mp3$/);
    const clip = await fetch(base + made.url);
    assert.equal(clip.headers.get('content-type'), 'audio/mpeg');
    assert.equal(clip.headers.get('cloudflare-cdn-cache-control'), 'no-store');
    assert.equal((await fetch(base + '/api/mavae/voice/' + 'x'.repeat(24) + '.mp3')).status, 404);

    assert.equal((await post('/api/hub/mavae/speech', { text: 'Hi' }, { 'x-hub-key': 'nope-nope' })).status, 401);
    const hub = await post('/api/hub/mavae/speech', { text: 'Hi Rachel' }, { 'x-hub-key': 'hub-key' });
    assert.equal(hub.status, 200);
    assert.equal(Buffer.from(await hub.arrayBuffer()).toString(), 'ID3-fake-mp3');
    assert.equal((await post('/api/hub/mavae/speech', { text: '' }, { 'x-hub-key': 'hub-key' })).status, 204);
  });
});

test('when the voice server is down, apps are told to use the device voice', async () => {
  const voice = new MavaeVoice({ fetchImpl: async () => { throw new Error('connection refused'); } });
  await serve({ pool, voice, bridgeKey: () => 'hub-key' }, async base => {
    const res = await fetch(base + '/api/device/mavae/speech', { method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${goodToken}` }, body: JSON.stringify({ text: 'Hi' }) });
    assert.equal(res.status, 503);
    assert.equal((await res.json()).fallback, 'device');
    const status = await (await fetch(base + '/api/device/mavae/voice', { headers: { authorization: `Bearer ${goodToken}` } })).json();
    assert.equal(status.available, false);
  });
});


test('mood changes how Mavae says it (pace, and an optional voice per mood)', async () => {
  const { MavaeVoice, moodVoice } = await import('./mavae-voice.mjs');
  assert.deepEqual(moodVoice('excited', 'af_heart', {}), { voice: 'af_heart', pace: 1.08 });
  assert.deepEqual(moodVoice('gentle', 'af_heart', { MAVAE_TTS_VOICE_GENTLE: 'af_heart+af_nicole' }), { voice: 'af_heart+af_nicole', pace: 0.93 });
  assert.deepEqual(moodVoice('nonsense', 'af_heart', {}), { voice: 'af_heart', pace: 1 });
  const bodies = [];
  const v = new MavaeVoice({ baseUrl: 'http://tts', fetchImpl: async (_u, init) => { bodies.push(JSON.parse(init.body)); return new Response(Buffer.alloc(5000)); } });
  await v.synthesize('Yay, you did it!', { mood: 'excited' });
  await v.synthesize('Yay, you did it!', { mood: 'calm' });
  await v.synthesize('Yay, you did it!', { mood: 'calm' }); // cached
  assert.deepEqual(bodies.map(b => b.speed), [1.08, 0.95]);
});

test('story characters can speak in their own voice, if the voice server has it', async () => {
  const { MavaeVoice } = await import('./mavae-voice.mjs');
  const bodies = [];
  const v = new MavaeVoice({ baseUrl: 'http://tts', fetchImpl: async (url, init) => {
    if (String(url).endsWith('/v1/audio/voices')) return Response.json({ voices: ['af_heart', 'am_puck', 'bf_emma'] });
    bodies.push(JSON.parse(init.body));
    return new Response(Buffer.alloc(5000));
  } });
  await v.synthesize('Hello, moon!', { voice: 'am_puck' });
  await v.synthesize('Hello, moon!', { voice: 'zz_unknown' });
  await v.synthesize('Hello, moon!', { voice: 'af_heart; rm -rf' });
  assert.deepEqual(bodies.map(b => b.voice), ['am_puck', 'af_heart']);
});

test('story lines use her expressive voice with the line\'s mood', async () => {
  const calls = [];
  const fetchImpl = async (url, init) => { calls.push({ url, headers: init.headers, body: JSON.parse(init.body) }); return new Response(Buffer.alloc(3000)); };
  const v = new MavaeVoice({ baseUrl: 'http://tts', voice: 'af_heart', fetchImpl, expressive: () => ({ url: 'http://gpu:8795', key: 'k' }) });
  await v.synthesize('"Did you see that?" he gasped!', { mood: 'excited', voice: 'am_puck', expressive: true });
  assert.equal(calls[0].url, 'http://gpu:8795/v1/audio/speech');
  assert.equal(calls[0].headers['x-voice-key'], 'k');
  assert.deepEqual(calls[0].body, { input: '"Did you see that?" he gasped!', voice: 'am_puck', mood: 'excited', response_format: 'mp3' });
  await v.synthesize('Once upon a time.', { mood: 'nonsense', expressive: true });
  assert.equal(calls[1].body.voice, 'af_heart');
  assert.equal(calls[1].body.mood, 'warm');
});

test('chat replies from the TV and Home Hub are spoken in her expressive voice too', async () => {
  const seen = [];
  const voice = { synthesize: async (text, options) => { seen.push(options); return { id: 'x'.repeat(24), audio: Buffer.from('ID3') }; } };
  await serve({ pool, voice, bridgeKey: () => 'hub-key' }, async base => {
    const post = (path, body, headers) => fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });
    await post('/api/device/mavae/speech', { text: 'Sure, added milk.' }, { authorization: `Bearer ${goodToken}` });
    await post('/api/hub/mavae/speech', { text: 'Once upon a time.', style: 'story' }, { 'x-hub-key': 'hub-key' });
  });
  assert.deepEqual(seen.map(o => [o.expressive, o.expressiveTimeout]), [[true, 45000], [true, 120000]]);
});

test('if the expressive voice is down she still reads in her usual voice, never another', async () => {
  const urls = [];
  const fetchImpl = async url => { urls.push(url); if (url.startsWith('http://gpu')) throw new Error('down'); return new Response(Buffer.alloc(3000)); };
  const v = new MavaeVoice({ baseUrl: 'http://tts', fetchImpl, expressive: () => ({ url: 'http://gpu:8795', key: 'k' }), log: {} });
  const clip = await v.synthesize('The end.', { mood: 'gentle', expressive: true });
  assert.ok(clip.audio.length);
  assert.deepEqual(urls, ['http://gpu:8795/v1/audio/speech', 'http://tts/v1/audio/speech']);
  assert.equal(readExpressive({ env: { MAVAE_EXPRESSIVE_TTS_URL: 'http://gpu:8795/', MAVAE_EXPRESSIVE_TTS_KEY: 'k' } }).url, 'http://gpu:8795');
  assert.equal(readExpressive({ env: {}, read: () => { throw new Error('none'); } }), null);
});

test('fast conversation lines skip the slow GPU voice unless that exact line is already voiced', async () => {
  const calls = [];
  const fetchImpl = async (url, init) => {
    calls.push(String(url));
    return { ok: true, arrayBuffer: async () => new TextEncoder().encode('ID3audio').buffer, json: async () => ({ voices: [] }) };
  };
  const v = new MavaeVoice({ baseUrl: 'http://tts', voice: 'af_heart', fetchImpl, expressive: () => ({ url: 'http://gpu:8795', key: 'k' }), log: {} });
  const clip = await v.synthesize('Sure thing.', { mood: 'warm', expressive: true, expressiveCachedOnly: true });
  assert.ok(clip);
  assert.ok(calls.every(u => !u.startsWith('http://gpu:8795')), 'the GPU voice must not be called');
  assert.ok(calls.some(u => u.startsWith('http://tts')), 'her usual voice answers');
});
