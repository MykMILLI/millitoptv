import test from 'node:test';
import assert from 'node:assert/strict';
import {askMavaePlan, validateMavaePlan} from './ai-planner.mjs';
const plan = {kind: 'tool', message: 'Search your movie catalogs for Halloween.',
  tool: 'search_media', arguments: {query: 'Halloween', mediaType: 'movie'}};
test('accepts bounded movie search', () => assert.deepEqual(validateMavaePlan(plan), plan));
test('rejects executable tool names', () => assert.throws(() =>
  validateMavaePlan({...plan, tool: 'run_shell'})));
test('rejects extra arguments', () => assert.throws(() => validateMavaePlan({
  ...plan, arguments: {...plan.arguments, url: 'http://untrusted/'}})));
test('rejects invalid timer durations', () => {
  for (const minutes of [0, 721, '45', 1.5]) assert.throws(() => validateMavaePlan({
    kind: 'tool', message: 'Preview a timer.', tool: 'preview_sleep_timer',
    arguments: {operation: 'start', minutes}}));
});
test('accepts timer proposal without executing it', () => {
  const value = {kind: 'tool', message: 'Preview a 45-minute timer.',
    tool: 'preview_sleep_timer', arguments: {operation: 'start', minutes: 45}};
  assert.deepEqual(validateMavaePlan(value), value);
});
test('rejects unsupported schedules', () => assert.throws(() => validateMavaePlan({
  kind: 'tool', message: 'Schedule rain.', tool: 'schedule_sleep_sounds', arguments: {}})));
test('rejects invalid sound IDs and out-of-range volume', () => {
  for (const arguments_ of [{soundId: 'shell', enabled: true, volume: 20},
    {soundId: 'heavy-rain', enabled: true, volume: 101}]) {
    assert.throws(() => validateMavaePlan({kind: 'tool', message: 'Preview mix.',
      tool: 'preview_sound_layer', arguments: arguments_}));
  }
});
test('planner sends constrained JSON and disables thinking', async () => {
  const actual = await askMavaePlan([{role: 'user', text: 'Which Halloween movies do I have?'}], {
    baseUrl: 'http://192.168.1.83:11434', fetchImpl: async (url, init) => {
      assert.equal(url, 'http://192.168.1.83:11434/api/chat');
      const body = JSON.parse(init.body);
      assert.equal(body.think, false);
      assert.equal(body.stream, false);
      assert.ok(body.format.oneOf.length > 2);
      return new Response(JSON.stringify({done: true, done_reason: 'stop',
        message: {content: JSON.stringify(plan)}}));
    }
  });
  assert.deepEqual(actual, plan);
});
test('rejects incomplete model response', async () => {
  await assert.rejects(askMavaePlan([{role: 'user', text: 'Hello'}], {
    baseUrl: 'http://192.168.1.83:11434', fetchImpl: async () => new Response(JSON.stringify({
      done: true, done_reason: 'length', message: {content: JSON.stringify(plan)}}))
  }));
});

test('Drive plans validate, and nothing can delete', async () => {
  const { validateMavaePlan } = await import('./ai-planner.mjs');
  const plan = (tool, args) => ({ kind: 'tool', message: 'On it.', tool, arguments: args });
  assert.equal(validateMavaePlan(plan('drive_play', { query: 'Up' })).tool, 'drive_play');
  assert.equal(validateMavaePlan(plan('drive_search', { query: 'taxes', kind: 'document' })).tool, 'drive_search');
  assert.equal(validateMavaePlan(plan('drive_about', { query: 'trip', question: 'when do we fly?' })).tool, 'drive_about');
  assert.equal(validateMavaePlan(plan('preview_drive_note', { title: 'Pizza', body: 'Friday' })).tool, 'preview_drive_note');
  assert.equal(validateMavaePlan(plan('preview_drive_playlist', { playlistName: 'Road trip' })).tool, 'preview_drive_playlist');
  assert.throws(() => validateMavaePlan(plan('drive_delete', { path: '/a' })));
  assert.throws(() => validateMavaePlan(plan('drive_play', { query: 'Up', path: '/x' })));
  assert.throws(() => validateMavaePlan(plan('drive_search', { query: 'a', kind: 'everything' })));
});
