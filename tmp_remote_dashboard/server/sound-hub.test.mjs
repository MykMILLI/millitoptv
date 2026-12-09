import test from 'node:test';
import assert from 'node:assert/strict';
import { SoundHub, SoundError } from './sound-hub.mjs';

const tr = (n) => ({ id: 't' + n, title: 'Song ' + n, artist: 'A', album: 'B', durationSeconds: 200, streamUrl: 'http://x/' + n });
function setup() {
  let t = 1_000_000;
  const hub = new SoundHub({ now: () => t });
  return { hub, tick: (ms) => (t += ms), hh: 'h1' };
}

test('play anchors a shared start and position follows the clock', async () => {
  const { hub, tick, hh } = setup();
  await hub.snapshot(hh, 'phone', { name: 'Phone' });
  const snap = await hub.command(hh, 'phone', { action: 'play', zoneId: 'solo:phone', tracks: [tr(1), tr(2)], index: 0 });
  const s = snap.sessions[0];
  assert.equal(s.status, 'playing');
  assert.equal(hub.position(s), 0);
  tick(900 + 5000);
  assert.equal(hub.position(s), 5000);
  assert.equal(snap.assignment.phone, 'solo:phone');
});

test('pause freezes position and resume continues from it', async () => {
  const { hub, tick, hh } = setup();
  await hub.snapshot(hh, 'phone', { name: 'Phone' });
  await hub.command(hh, 'phone', { action: 'play', zoneId: 'solo:phone', tracks: [tr(1)] });
  tick(900 + 7000);
  const paused = (await hub.command(hh, 'phone', { action: 'pause', zoneId: 'solo:phone' })).sessions[0];
  assert.equal(paused.positionMs, 7000);
  tick(60000);
  assert.equal(hub.position(paused), 7000);
});

test('group rooms put every member on the same session', async () => {
  const { hub, hh } = setup();
  for (const [id, name] of [['a', 'TV'], ['b', 'Kitchen'], ['c', 'Phone']]) await hub.snapshot(hh, id, { name });
  await hub.setZones(hh, [{ id: 'down', name: 'Downstairs', playerIds: ['a', 'b'] }]);
  const snap = await hub.command(hh, 'c', { action: 'play', zoneId: 'down', tracks: [tr(1)] });
  assert.equal(snap.assignment.a, 'down');
  assert.equal(snap.assignment.b, 'down');
  assert.equal(snap.assignment.c, undefined);
});

test('transfer moves playback and keeps the position', async () => {
  const { hub, tick, hh } = setup();
  for (const id of ['a', 'b']) await hub.snapshot(hh, id, { name: id });
  await hub.command(hh, 'a', { action: 'play', zoneId: 'solo:a', tracks: [tr(1), tr(2)], index: 1 });
  tick(900 + 12000);
  const snap = await hub.command(hh, 'b', { action: 'transfer', zoneId: 'solo:a', toZoneId: 'solo:b' });
  assert.equal(snap.sessions.length, 1);
  assert.equal(snap.sessions[0].zoneId, 'solo:b');
  assert.equal(snap.sessions[0].index, 1);
  assert.equal(snap.sessions[0].positionMs, 12000);
  assert.equal(snap.assignment.a, undefined);
  assert.equal(snap.assignment.b, 'solo:b');
});

test('track end reported by many players advances once', async () => {
  const { hub, hh } = setup();
  await hub.snapshot(hh, 'a', { name: 'a' });
  let snap = await hub.command(hh, 'a', { action: 'play', zoneId: 'solo:a', tracks: [tr(1), tr(2), tr(3)] });
  const token = snap.sessions[0].token;
  await hub.command(hh, 'a', { action: 'ended', zoneId: 'solo:a', index: 0, token });
  snap = await hub.command(hh, 'a', { action: 'ended', zoneId: 'solo:a', index: 0, token });
  assert.equal(snap.sessions[0].index, 1);
});

test('end of queue stops the room', async () => {
  const { hub, hh } = setup();
  await hub.snapshot(hh, 'a', { name: 'a' });
  let snap = await hub.command(hh, 'a', { action: 'play', zoneId: 'solo:a', tracks: [tr(1)] });
  snap = await hub.command(hh, 'a', { action: 'ended', zoneId: 'solo:a', index: 0, token: snap.sessions[0].token });
  assert.equal(snap.sessions[0].status, 'stopped');
});

test('unknown rooms and empty plays are rejected', async () => {
  const { hub, hh } = setup();
  await assert.rejects(hub.command(hh, 'a', { action: 'play', zoneId: 'nope', tracks: [tr(1)] }), SoundError);
  await hub.snapshot(hh, 'a', { name: 'a' });
  await assert.rejects(hub.command(hh, 'a', { action: 'play', zoneId: 'solo:a', tracks: [] }), SoundError);
  await assert.rejects(hub.command(hh, 'a', { action: 'pause', zoneId: 'solo:a' }), SoundError);
});

test('households are isolated', async () => {
  const { hub } = setup();
  await hub.snapshot('h1', 'a', { name: 'a' });
  await hub.command('h1', 'a', { action: 'play', zoneId: 'solo:a', tracks: [tr(1)] });
  const other = await hub.snapshot('h2', 'x', { name: 'x' });
  assert.equal(other.sessions.length, 0);
  assert.equal(other.players.length, 1);
});

test('wait resolves when something changes', async () => {
  const { hub, hh } = setup();
  const first = await hub.snapshot(hh, 'a', { name: 'a' });
  const pending = hub.wait(hh, 'a', first.rev, {}, 5000);
  await hub.command(hh, 'a', { action: 'play', zoneId: 'solo:a', tracks: [tr(1)] });
  const next = await pending;
  assert.ok(next.rev > first.rev);
  assert.equal(next.sessions.length, 1);
});

test('nfc tag runs room actions and hands back screen actions', async () => {
  const { hub, hh } = setup();
  await hub.snapshot(hh, 'a', { name: 'Bedroom phone' });
  await hub.snapshot(hh, 'b', { name: 'Kitchen' });
  await hub.command(hh, 'b', { action: 'play', zoneId: 'solo:b', tracks: [tr(1)] });
  const tag = await hub.saveTag(hh, {
    name: 'Nightstand',
    actions: [{ type: 'sound.transfer', zoneId: 'here' }, { type: 'sound.volume', zoneId: 'here', value: 30 }, { type: 'open', route: 'music' }, { type: 'bogus' }],
  });
  assert.equal(tag.actions.length, 3);
  const r = await hub.fireTag(hh, 'a', tag.id);
  assert.deepEqual(r.clientActions.map((x) => x.type), ['open']);
  const snap = await hub.snapshot(hh, 'a');
  assert.equal(snap.sessions[0].zoneId, 'solo:a');
  assert.equal(snap.sessions[0].volume, 30);
  await assert.rejects(hub.fireTag(hh, 'a', 'missing'), SoundError);
});

test('tag with nothing to resume reports a note instead of failing', async () => {
  const { hub, hh } = setup();
  await hub.snapshot(hh, 'a', { name: 'a' });
  const tag = await hub.saveTag(hh, { name: 'Pause', actions: [{ type: 'sound.pause', zoneId: 'here' }] });
  const r = await hub.fireTag(hh, 'a', tag.id);
  assert.equal(r.notes.length, 1);
});

test('rooms and tags persist through a store and fall back without one', async () => {
  const saved = {};
  const store = { load: async (h) => saved[h], save: async (h, d) => { saved[h] = JSON.parse(JSON.stringify(d)); } };
  const a = new SoundHub({ store });
  await a.setZones('h', [{ name: 'Up', playerIds: ['x'] }]);
  const b = new SoundHub({ store });
  assert.equal((await b.snapshot('h')).zones.find((z) => !z.solo).name, 'Up');
  const broken = new SoundHub({ store: { load: async () => { throw new Error('no table'); }, save: async () => { throw new Error('no table'); } } });
  await broken.setZones('h', [{ name: 'Up', playerIds: [] }]);
  const snap = await broken.snapshot('h');
  assert.equal(snap.persistent, false);
  assert.equal(snap.zones.length, 1);
});
