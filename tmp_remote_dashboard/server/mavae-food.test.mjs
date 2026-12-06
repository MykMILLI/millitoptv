import assert from 'node:assert/strict';
import test from 'node:test';
import { createVisionModel, foodSchema, mealFor, readFoodPhoto, readFoodText, registerMavaeFoodRoutes, safeFood } from './mavae-food.mjs';
import { scriptedModel } from './mavae-study-model.mjs';

const eggs = { is_food: true, meal: 'breakfast', note: 'Good protein start!', items: [
  { name: 'Eggs', qty: 2, unit: 'large', grams: 100, kcal: 144, protein_g: 12.6, carbs_g: 0.8, fat_g: 9.6, fiber_g: 0 },
  { name: 'Toast', qty: 1, unit: 'slice', grams: 28, kcal: 75, protein_g: 2.6, carbs_g: 14, fat_g: 1, fiber_g: 0.7 }] };

test('meal follows the clock when they do not say', () => {
  assert.equal(mealFor(8), 'breakfast');
  assert.equal(mealFor(12), 'lunch');
  assert.equal(mealFor(16), 'snack');
  assert.equal(mealFor(19), 'dinner');
});

test('safeFood keeps numbers believable and drops non-food', () => {
  const out = safeFood({ is_food: true, meal: 'brunch', note: '', items: [{ name: 'Pizza', qty: 2, unit: 'slice', grams: 200, kcal: 99999, protein_g: -5, carbs_g: 60, fat_g: 20 }] }, 13);
  assert.equal(out.meal, 'lunch');
  assert.equal(out.items[0].kcal, 6000);
  assert.equal(out.items[0].protein_g, 0);
  const notFood = safeFood({ is_food: false, meal: 'snack', note: '', items: [{ name: 'Rough day', qty: 1, unit: 'x', grams: 0, kcal: 0, protein_g: 0, carbs_g: 0, fat_g: 0 }] });
  assert.equal(notFood.is_food, false);
  assert.deepEqual(notFood.items, []);
});

test('text: she splits the meal into foods with portions', async () => {
  const model = scriptedModel([eggs]);
  const out = await readFoodText(model, { text: 'I had 2 eggs and a slice of toast', hour: 8 });
  assert.equal(out.is_food, true);
  assert.equal(out.items.length, 2);
  assert.equal(out.items[0].kcal, 144);
  assert.match(model.calls[0].prompt, /2 eggs and a slice of toast/);
  assert.equal(model.calls[0].schema, foodSchema);
});

test('photo: the vision model gets the picture, and a missing model says how to add it', async () => {
  let sent;
  const ok = createVisionModel({ baseUrl: 'http://ai.local:11434', model: 'qwen2.5vl:7b', fetchImpl: async (url, opts) => {
    sent = JSON.parse(opts.body);
    return { ok: true, status: 200, json: async () => ({ message: { content: JSON.stringify(eggs) } }) };
  } });
  const out = await readFoodPhoto(ok, { image: 'aGVsbG8=', hour: 8 });
  assert.equal(out.items.length, 2);
  assert.deepEqual(sent.messages[1].images, ['aGVsbG8=']);
  const missing = createVisionModel({ baseUrl: 'http://ai.local:11434', fetchImpl: async () => ({ ok: false, status: 404, body: null }) });
  await assert.rejects(readFoodPhoto(missing, { image: 'aGVsbG8=' }), /ollama pull qwen2\.5vl:7b/);
});

test('route checks the Hub key and answers text', async () => {
  const routes = {};
  const app = { post: (path, _limit, fn) => { routes[path] = fn; } };
  registerMavaeFoodRoutes(app, { limiter: () => null, bridgeKey: () => 'k'.repeat(30), sameKey: (a, b) => a === b, model: scriptedModel([eggs]), vision: null });
  const call = async (key, body) => {
    const out = {};
    const res = { set() {}, status(c) { out.code = c; return this; }, json(b) { out.body = b; return this; } };
    await routes['/api/hub/mavae/food']({ get: () => key, body }, res);
    return out;
  };
  assert.equal((await call('nope', { text: 'eggs' })).code, 401);
  assert.equal((await call('k'.repeat(30), {})).code, 400);
  const ok = await call('k'.repeat(30), { text: '2 eggs and toast', hour: 8 });
  assert.equal(ok.body.items[1].name, 'Toast');
});
