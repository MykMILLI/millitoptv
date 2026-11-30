import { test } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import express from 'express';
import { createHash } from 'node:crypto';
import { EarsTickets, attachEarsProxy, registerEarsRoutes } from './ears.mjs';

test('tickets work once and expire', () => {
  let now = 0;
  const tickets = new EarsTickets({ ttlMs: 1000, now: () => now });
  const t = tickets.issue({ household: 'h1' });
  assert.equal(tickets.take(t).household, 'h1');
  assert.equal(tickets.take(t), null);
  const late = tickets.issue({ household: 'h1' });
  now = 5000;
  assert.equal(tickets.take(late), null);
  assert.equal(tickets.take('nope'), null);
});

function listen(server) {
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server.address().port)));
}

// A stand-in for the ears: answers the WebSocket upgrade and echoes bytes,
// reporting which household and key the dashboard sent.
function fakeEars() {
  const seen = [];
  const sockets = [];
  const server = http.createServer((req, res) => res.end('{}'));
  server.on('upgrade', (req, socket) => {
    sockets.push(socket);
    seen.push({ key: req.headers['x-ears-key'], household: req.headers['x-household'], path: req.url, wsKey: req.headers['sec-websocket-key'] });
    socket.write('HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: test\r\n\r\n');
    socket.on('data', d => socket.write(Buffer.concat([Buffer.from('echo:'), d])));
  });
  return { server, seen, sockets };
}

function upgrade(port, path) {
  return new Promise((resolve) => {
    const req = http.request({ hostname: '127.0.0.1', port, path, headers: { Connection: 'Upgrade', Upgrade: 'websocket', 'Sec-WebSocket-Key': 'abc==', 'Sec-WebSocket-Version': '13' } });
    req.on('upgrade', (res, socket) => resolve({ status: res.statusCode, socket }));
    req.on('response', res => { res.resume(); resolve({ status: res.statusCode }); req.destroy(); });
    req.end();
  });
}

test('the dashboard relays a ticketed stream to the ears, adding the key and household', async () => {
  const ears = fakeEars();
  const earsPort = await listen(ears.server);
  const tickets = new EarsTickets();
  const dashboard = http.createServer();
  attachEarsProxy(dashboard, { tickets, config: () => ({ url: `http://127.0.0.1:${earsPort}`, key: 'secret-ears-key' }), log: { warn() {} } });
  const port = await listen(dashboard);
  try {
    assert.equal((await upgrade(port, '/api/mavae/ears?ticket=wrong')).status, 401);
    const ticket = tickets.issue({ household: 'house-1' });
    const { status, socket } = await upgrade(port, `/api/mavae/ears?ticket=${ticket}`);
    assert.equal(status, 101);
    assert.deepEqual(ears.seen[0], { key: 'secret-ears-key', household: 'house-1', path: '/listen', wsKey: 'abc==' });
    const echoed = await new Promise(resolve => { socket.once('data', d => resolve(String(d))); socket.write('pcm'); });
    assert.equal(echoed, 'echo:pcm');
    socket.destroy();
    assert.equal((await upgrade(port, `/api/mavae/ears?ticket=${ticket}`)).status, 401, 'a ticket works once');
  } finally {
    ears.sockets.forEach(s => s.destroy());
    dashboard.close();
    ears.server.close();
  }
});

test('devices and Home Hub get tickets; enrollment goes to the ears for the right household', async () => {
  const tickets = new EarsTickets();
  const sent = [];
  const app = express();
  app.use(express.json({ limit: '4mb' }));
  const token = 'mtv_' + 'a'.repeat(43);
  const pool = { query: async (_sql, [hash]) => (hash === createHash('sha256').update(token).digest('hex') ? { rowCount: 1, rows: [{ id: 'dev1', household_id: 'house-1' }] } : { rowCount: 0, rows: [] }) };
  registerEarsRoutes(app, {
    pool, tickets, limiter: () => (_q, _s, n) => n(), bridgeKey: () => 'hub-key', sameKey: (a, b) => a === b,
    householdFor: async ({ email, emails }) => ([email, ...emails].includes('rachel@x.co') ? 'house-1' : null),
    config: () => ({ url: 'http://ears', key: 'k' }),
    fetchImpl: async (url, init) => { sent.push({ url, body: JSON.parse(init.body), key: init.headers['X-Ears-Key'] }); return new Response(JSON.stringify({ ok: true, person: 'Avery' })); },
    log: { warn() {} },
  });
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  const post = (path, body, headers = {}) => fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) }).then(async r => ({ status: r.status, body: await r.json() }));
  try {
    assert.equal((await post('/api/device/mavae/ears/ticket', {})).status, 401);
    const dev = await post('/api/device/mavae/ears/ticket', {}, { authorization: `Bearer ${token}` });
    assert.equal(tickets.take(dev.body.ticket).household, 'house-1');

    assert.equal((await post('/api/hub/ears/ticket', {}, { 'x-hub-key': 'nope' })).status, 401);
    assert.equal((await post('/api/hub/ears/ticket', { member: { email: 'who@else.co' } }, { 'x-hub-key': 'hub-key' })).status, 404);
    const hub = await post('/api/hub/ears/ticket', { member: { name: 'Avery' }, admin_emails: ['rachel@x.co'] }, { 'x-hub-key': 'hub-key' });
    assert.equal(tickets.take(hub.body.ticket).household, 'house-1');

    const enrolled = await post('/api/hub/ears/enroll', { member: { name: 'Avery' }, admin_emails: ['rachel@x.co'], person: 'Avery', samples: ['AA==', 'AA==', 'AA=='] }, { 'x-hub-key': 'hub-key' });
    assert.equal(enrolled.body.ok, true);
    assert.deepEqual({ url: sent[0].url, household: sent[0].body.household, person: sent[0].body.person, key: sent[0].key },
      { url: 'http://ears/enroll', household: 'house-1', person: 'Avery', key: 'k' });
    assert.equal((await post('/api/hub/ears/enroll', { admin_emails: ['rachel@x.co'], person: 'Avery', samples: ['AA=='] }, { 'x-hub-key': 'hub-key' })).status, 400);
  } finally {
    server.closeAllConnections?.();
    server.close();
  }
});
