import { test } from 'node:test';
import assert from 'node:assert/strict';
import { HomeAssistant, deviceList, matchEntities, parseCommand, runAction, runCommand } from './home-assistant.mjs';

const STATES = [
  { entity_id: 'light.living_room', state: 'off', attributes: { friendly_name: 'Living Room Lights' } },
  { entity_id: 'light.kids_room', state: 'on', attributes: { friendly_name: 'Kids Room Light', brightness: 128 } },
  { entity_id: 'media_player.samsung_s90h', state: 'off', attributes: { friendly_name: 'Samsung S90H' } },
  { entity_id: 'lock.front_door', state: 'locked', attributes: { friendly_name: 'Front Door' } },
  { entity_id: 'cover.garage', state: 'closed', attributes: { friendly_name: 'Garage Door' } },
  { entity_id: 'sensor.temp', state: '70', attributes: { friendly_name: 'Temp' } },
  { entity_id: 'climate.hallway', state: 'heat', attributes: { friendly_name: 'Hallway', current_temperature: 68, temperature: 70, hvac_modes: ['off', 'heat', 'cool'] } },
];

function fakeHa() {
  const calls = [];
  const ha = new HomeAssistant({
    config: () => ({ url: 'http://ha:8123', token: 't' }),
    fetchImpl: async (url, init) => {
      if (url.endsWith('/api/states')) return new Response(JSON.stringify(STATES));
      calls.push({ url: url.replace('http://ha:8123', ''), body: JSON.parse(init.body) });
      return new Response('[]');
    },
  });
  return { ha, calls };
}

test('understands everyday home commands', () => {
  assert.deepEqual(parseCommand('turn off the living room lights'), { action: 'off', target: 'living room lights' });
  assert.deepEqual(parseCommand('Turn the TV on'), { action: 'on', target: 'tv' });
  assert.deepEqual(parseCommand('dim the kids room light to 20%'), { action: 'brightness', target: 'kids room light', level: 20 });
  assert.deepEqual(parseCommand('kids room light off'), { action: 'off', target: 'kids room light' });
  assert.deepEqual(parseCommand('is the garage door open?'), { action: 'status', target: 'garage door' });
  assert.equal(parseCommand('add milk to the list'), null);
  assert.equal(parseCommand('who is reading tonight'), null);
});

test('finds the right device by name, and the only TV by kind', async () => {
  const { ha } = fakeHa();
  const states = await ha.states();
  assert.deepEqual(matchEntities('living room lights', states).map(s => s.id), ['light.living_room']);
  assert.deepEqual(matchEntities('tv', states).map(s => s.id), ['media_player.samsung_s90h']);
  assert.equal(matchEntities('all the lights', states).length, 2);
  assert.equal(states.some(s => s.id === 'sensor.temp'), false);
});

test('turns things on and off, and dims', async () => {
  const { ha, calls } = fakeHa();
  const on = await runCommand(ha, { text: 'turn on the living room lights', member: { kind: 'adult' } });
  assert.match(on.text, /Living Room Lights/);
  assert.deepEqual(calls[0], { url: '/api/services/light/turn_on', body: { entity_id: 'light.living_room' } });
  await runCommand(ha, { text: 'dim the kids room light to 20%', member: { kind: 'child' } });
  assert.deepEqual(calls[1].body, { entity_id: 'light.kids_room', brightness_pct: 20 });
  const which = await runCommand(ha, { text: 'turn off the lights', member: { kind: 'adult' } });
  assert.match(which.text, /Which one\? I see Living Room Lights and Kids Room Light/);
});

test('kids and grown-ups have different reach; locks and the garage need an admin and a yes', async () => {
  const { ha, calls } = fakeHa();
  assert.match((await runCommand(ha, { text: 'open the garage', member: { kind: 'child' } })).text, /grown-up/);
  assert.match((await runCommand(ha, { text: 'unlock the front door', member: { kind: 'adult' } })).text, /Only Mykal or Rachel/);
  const ask = await runCommand(ha, { text: 'unlock the front door', member: { is_admin: true } });
  assert.equal(ask.confirm, true);
  assert.equal(calls.length, 0);
  await runCommand(ha, { text: 'unlock the front door', member: { is_admin: true }, confirm: true });
  assert.deepEqual(calls[0], { url: '/api/services/lock/unlock', body: { entity_id: 'lock.front_door' } });
  const status = await runCommand(ha, { text: 'is the kids room light on?', member: { kind: 'child' } });
  assert.match(status.text, /Kids Room Light is on at 50%/);
});

test('explains when Home Assistant is not connected', async () => {
  const ha = new HomeAssistant({ config: () => null });
  assert.match((await runCommand(ha, { text: 'turn on the tv', member: {} })).text, /setup-home-assistant/);
  assert.equal(await runCommand(ha, { text: 'hello there', member: {} }), null);
});


test('house controller: lists what each person may control, with state', async () => {
  const { ha } = fakeHa();
  const kid = await deviceList(ha, { kind: 'child' });
  assert.deepEqual(kid.map(d => d.id).sort(), ['light.kids_room', 'light.living_room', 'media_player.samsung_s90h']);
  const admin = await deviceList(ha, { is_admin: true });
  assert.ok(admin.find(d => d.id === 'lock.front_door').sensitive);
  assert.equal(admin.find(d => d.id === 'climate.hallway').attrs.current_temperature, 68);
  assert.ok(!admin.some(d => d.id === 'sensor.temp'));
});

test('house controller: taps become Home Assistant services, within the same rules', async () => {
  const { ha, calls } = fakeHa();
  assert.deepEqual(await runAction(ha, { member: { kind: 'child' }, entityId: 'light.kids_room', action: 'brightness', value: 40 }), { ok: true, did: 'turn_on' });
  assert.deepEqual(calls.at(-1), { url: '/api/services/light/turn_on', body: { entity_id: 'light.kids_room', brightness_pct: 40 } });
  await runAction(ha, { member: { kind: 'adult' }, entityId: 'climate.hallway', action: 'temperature', value: 72 });
  assert.deepEqual(calls.at(-1).body, { entity_id: 'climate.hallway', temperature: 72 });
  assert.ok((await runAction(ha, { member: { kind: 'child' }, entityId: 'climate.hallway', action: 'temperature', value: 80 })).error);
  const ask = await runAction(ha, { member: { is_admin: true }, entityId: 'lock.front_door', action: 'unlock' });
  assert.equal(ask.confirm, true);
  assert.deepEqual(await runAction(ha, { member: { is_admin: true }, entityId: 'lock.front_door', action: 'unlock', confirm: true }), { ok: true, did: 'unlock' });
  assert.ok((await runAction(ha, { member: { kind: 'adult' }, entityId: 'lock.front_door', action: 'unlock', confirm: true })).error);
});
