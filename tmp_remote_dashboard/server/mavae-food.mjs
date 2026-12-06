// Mavae reads food for Home Hub Fitness: "2 eggs and a slice of toast" or a photo of a plate
// becomes a list of foods with portions, calories and macros the Hub can log.
//
//   POST /api/hub/mavae/food   (Home Hub server, x-hub-key)
//     { text, hour, units }                 a description, typed or said
//     { image: <base64>, mime, hour, note } a meal photo (needs a vision model, see below)
//   -> { is_food, meal, items:[{name, qty, unit, grams, kcal, protein_g, carbs_g, fat_g, fiber_g}], note }
//
// Text uses Mavae's usual model. Photos need an Ollama model that can see:
// MAVAE_VISION_MODEL (default qwen2.5vl:7b): `ollama pull qwen2.5vl:7b` on the AI server.
import { KEEP_ALIVE, NUM_CTX } from './ai-provider.mjs';
import { modelCall } from './model-priority.mjs';
import { checkSchema, ModelError } from './mavae-study-model.mjs';

export const FOOD = `You are Mavae, a nutrition coach who logs food for a family's fitness tracker. Turn what the person ate into a list of foods with realistic portions and nutrition, the way a registered dietitian using USDA FoodData Central values would.

Rules:
- One item per food (split "eggs and toast with butter" into eggs, toast, butter). Keep what they said about amounts ("2 eggs", "a big bowl", "half"). When they don't say, use a normal adult portion and say it in "unit" (e.g. "1 cup", "1 medium", "6 oz").
- "grams" is the weight of that portion. kcal, protein_g, carbs_g, fat_g and fiber_g are for the whole portion, not per 100 g. Restaurant and fast-food items use the chain's published numbers when you know them.
- "meal" is breakfast, lunch, dinner or snack: use what they said, otherwise the time of day you are given.
- If the message is not about something they ate or drank (e.g. "I had a rough day", "I had a great workout"), set is_food to false and return no items.
- "note" is one short, friendly line (under 25 words) a coach would add, or an empty string. Never shame.`;

const item = {
  type: 'object',
  required: ['name', 'qty', 'unit', 'grams', 'kcal', 'protein_g', 'carbs_g', 'fat_g'],
  properties: {
    name: { type: 'string' }, qty: { type: 'number' }, unit: { type: 'string' }, grams: { type: 'number' },
    kcal: { type: 'number' }, protein_g: { type: 'number' }, carbs_g: { type: 'number' }, fat_g: { type: 'number' }, fiber_g: { type: 'number' }
  }
};
export const foodSchema = {
  type: 'object',
  required: ['is_food', 'meal', 'items', 'note'],
  properties: {
    is_food: { type: 'boolean' },
    meal: { type: 'string', enum: ['breakfast', 'lunch', 'dinner', 'snack'] },
    items: { type: 'array', items: item },
    note: { type: 'string' }
  }
};

const MEALS = ['breakfast', 'lunch', 'dinner', 'snack'];
const clamp = (v, lo, hi) => (Number.isFinite(Number(v)) ? Math.min(hi, Math.max(lo, Number(v))) : 0);
export const mealFor = hour => (hour < 11 ? 'breakfast' : hour < 15 ? 'lunch' : hour < 17 ? 'snack' : 'dinner');

/** Keeps the model honest: believable numbers, at most 20 foods, a known meal. */
export function safeFood(raw, hour = 12) {
  const items = (Array.isArray(raw?.items) ? raw.items : []).slice(0, 20).map(x => ({
    name: String(x.name ?? '').trim().slice(0, 150),
    qty: clamp(x.qty, 0.05, 100) || 1,
    unit: String(x.unit ?? 'serving').slice(0, 30),
    grams: Math.round(clamp(x.grams, 0, 5000)),
    kcal: Math.round(clamp(x.kcal, 0, 6000)),
    protein_g: Math.round(clamp(x.protein_g, 0, 500) * 10) / 10,
    carbs_g: Math.round(clamp(x.carbs_g, 0, 1000) * 10) / 10,
    fat_g: Math.round(clamp(x.fat_g, 0, 500) * 10) / 10,
    fiber_g: Math.round(clamp(x.fiber_g, 0, 200) * 10) / 10
  })).filter(x => x.name);
  return {
    is_food: Boolean(raw?.is_food) && items.length > 0,
    meal: MEALS.includes(raw?.meal) ? raw.meal : mealFor(hour),
    items: raw?.is_food === false ? [] : items,
    note: String(raw?.note ?? '').slice(0, 200)
  };
}

export async function readFoodText(model, { text, hour = 12, units = 'imperial' }) {
  const raw = await model.json(FOOD, `It is ${hour}:00 where they are. They use ${units === 'metric' ? 'metric' : 'US'} units.\nThey said: ${String(text).slice(0, 600)}`, foodSchema, { words: 700, temperature: 0.2 });
  return safeFood(raw, hour);
}

/** A model that can look at a photo (Ollama "images"). */
export function createVisionModel({
  fetchImpl = fetch,
  baseUrl = process.env.MILLITOP_AI_OLLAMA_URL,
  model = process.env.MAVAE_VISION_MODEL || 'qwen2.5vl:7b',
  timeoutMs = 150000
} = {}) {
  return {
    name: model,
    async json(system, prompt, schema, image) {
      if (!baseUrl) throw new ModelError('Mavae\'s model is not set up on this server (MILLITOP_AI_OLLAMA_URL).');
      const base = new URL(baseUrl);
      if (!['http:', 'https:'].includes(base.protocol) || base.username || base.password) throw new ModelError('Invalid local AI URL');
      const body = await modelCall(signal => fetchImpl(new URL('/api/chat', base).href, {
        method: 'POST', redirect: 'error',
        signal: signal ? AbortSignal.any([AbortSignal.timeout(timeoutMs), signal]) : AbortSignal.timeout(timeoutMs),
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          model, stream: false, keep_alive: KEEP_ALIVE, format: schema,
          messages: [{ role: 'system', content: system }, { role: 'user', content: prompt, images: [image] }],
          options: { num_ctx: NUM_CTX, num_predict: 1600, temperature: 0.2 }
        })
      }).then(async response => {
        if (response.status === 404) {
          await response.body?.cancel?.();
          throw new ModelError(`Meal photos need a model that can see. On the AI server run: ollama pull ${model}`);
        }
        if (!response.ok) {
          await response.body?.cancel?.();
          throw new ModelError('Mavae\'s photo model did not answer.');
        }
        return response.json();
      }));
      const content = String(body?.message?.content ?? '').replace(/<think>[\s\S]*?<\/think>/gi, '').trim();
      let value;
      try {
        value = JSON.parse(content.replace(/^```(?:json)?\s*|\s*```$/g, ''));
      } catch {
        throw new ModelError('Mavae couldn\'t read that photo. Try one taken from above, in good light.');
      }
      checkSchema(value, schema);
      return value;
    }
  };
}

export async function readFoodPhoto(vision, { image, hour = 12, note = '' }) {
  const raw = await vision.json(FOOD, `It is ${hour}:00 where they are. This is a photo of what they ate. Estimate each food and its portion from what you can see (plate size, utensils and packaging help).${note ? ` They added: ${String(note).slice(0, 200)}` : ''}`, foodSchema, image);
  return safeFood({ ...raw, is_food: raw.is_food !== false }, hour);
}

/** POST /api/hub/mavae/food for the Home Hub server. */
export function registerMavaeFoodRoutes(app, { limiter, bridgeKey, sameKey, model, vision, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 40, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Mavae is busy. Try again in a moment.' } });
  app.post('/api/hub/mavae/food', limit, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const key = bridgeKey();
    if (!key) return res.status(503).json({ error: 'Mavae for Home Hub is not set up yet.' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    const hour = clamp(req.body?.hour, 0, 23);
    const image = typeof req.body?.image === 'string' ? req.body.image : '';
    try {
      if (image) {
        if (image.length > 12_000_000 || !/^[A-Za-z0-9+/=\s]+$/.test(image.slice(0, 2000))) return res.status(400).json({ error: 'That photo could not be read.' });
        return res.json(await readFoodPhoto(vision, { image: image.replace(/\s+/g, ''), hour, note: req.body?.note }));
      }
      const text = String(req.body?.text ?? '').trim();
      if (!text) return res.status(400).json({ error: 'Tell me what you ate.' });
      return res.json(await readFoodText(model, { text, hour, units: req.body?.units }));
    } catch (error) {
      log.warn?.(`Mavae food failed: ${error?.message ?? error}`);
      return res.status(502).json({ error: error instanceof ModelError ? error.message : 'Mavae couldn\'t read that just now.' });
    }
  });
}
