import test from 'node:test';
import assert from 'node:assert/strict';
import { createStudyHub, localParts } from './mavae-study-hub.mjs';

test('due dates are given to Home Hub in the class time zone', () => {
  assert.deepEqual(localParts(new Date('2026-12-08T00:00:00Z'), 'America/New_York'), { date: '2026-12-07', time: '19:00' });
});

test('homework goes on the student\'s to-dos and the family calendar, only with Home Hub switched on', async () => {
  const sent = [];
  const fetchImpl = async (url, init) => { sent.push({ url, body: JSON.parse(init.body), key: init.headers['x-hub-key'] }); return { ok: true }; };
  const allowed = new Set(['mykal@example.com']);
  const hub = createStudyHub({ bridgeKey: () => 'k', hubUrl: 'https://hub.test/', fetchImpl, access: { allows: async (email, app) => app === 'homehub' && allowed.has(email) }, log: {} });
  const due = new Date('2026-12-08T00:00:00Z');
  assert.deepEqual(await hub.homework({ email: 'Mykal@Example.com', course: 'Fractions', title: 'Homework: Practice', due, tz: 'America/New_York' }), { todo: true, calendar: true });
  assert.deepEqual(sent.map(s => s.url).sort(), ['https://hub.test/api/bridge/calendar/create', 'https://hub.test/api/bridge/todo/create']);
  const todo = sent.find(s => s.url.endsWith('/todo/create')).body;
  assert.deepEqual([todo.email, todo.due_date, todo.due_time], ['mykal@example.com', '2026-12-07', '19:00']);
  assert.equal(sent[0].key, 'k');

  sent.length = 0;
  assert.deepEqual(await hub.homework({ email: 'someone@example.com', course: 'Fractions', title: 'x', due }), { todo: false, calendar: false });
  assert.deepEqual(await hub.homework({ email: 'tv-profile-3@tv.invalid', course: 'Fractions', title: 'x', due }), { todo: false, calendar: false });
  assert.equal(sent.length, 0, 'nothing is sent for people without Home Hub, or TV profiles');
});

test('a Home Hub that is down or lacks a route just means it was not added', async () => {
  const hub = createStudyHub({ bridgeKey: () => 'k', fetchImpl: async url => ({ ok: !url.endsWith('/todo/create'), status: 404 }), log: {} });
  assert.deepEqual(await hub.homework({ email: 'a@example.com', course: 'C', title: 'T', due: new Date() }), { todo: false, calendar: true });
  const down = createStudyHub({ bridgeKey: () => 'k', fetchImpl: async () => { throw new Error('offline'); }, log: {} });
  assert.deepEqual(await down.homework({ email: 'a@example.com', course: 'C', title: 'T', due: new Date() }), { todo: false, calendar: false });
});
