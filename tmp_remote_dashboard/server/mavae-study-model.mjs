// Talking to Mavae's model (Ollama) for teaching and stories.
//
//   const model = createStudyModel();
//   const text = await model.text(system, prompt, { words: 600 });
//   const data = await model.json(system, prompt, schema);
//
// Long things (an hour-long story, a whole course) are made in pieces by the
// callers; each call here is one piece. JSON replies use Ollama's structured
// output and are checked against the schema; a bad reply is retried once.
import { KEEP_ALIVE, NUM_CTX } from './ai-provider.mjs';
import { modelFetch } from './cloud-model.mjs';
import { modelCall } from './model-priority.mjs';

export class ModelError extends Error {
  constructor(message) { super(message); this.status = 502; }
}

/** Very small JSON-schema check: types, required keys, array items, enums. */
export function checkSchema(value, schema, path = 'reply') {
  if (!schema) return;
  const type = schema.type;
  if (type === 'object') {
    if (!value || typeof value !== 'object' || Array.isArray(value)) throw new ModelError(`${path} is not an object`);
    for (const key of schema.required ?? []) {
      if (!(key in value)) throw new ModelError(`${path}.${key} is missing`);
    }
    for (const [key, sub] of Object.entries(schema.properties ?? {})) {
      if (key in value && value[key] !== null) checkSchema(value[key], sub, `${path}.${key}`);
    }
  } else if (type === 'array') {
    if (!Array.isArray(value)) throw new ModelError(`${path} is not a list`);
    if (schema.minItems && value.length < schema.minItems) throw new ModelError(`${path} is too short`);
    value.forEach((item, i) => checkSchema(item, schema.items, `${path}[${i}]`));
  } else if (type === 'string') {
    if (typeof value !== 'string') throw new ModelError(`${path} is not text`);
    if (schema.enum && !schema.enum.includes(value)) throw new ModelError(`${path} is not one of ${schema.enum.join(', ')}`);
  } else if (type === 'number' || type === 'integer') {
    if (typeof value !== 'number' || !Number.isFinite(value)) throw new ModelError(`${path} is not a number`);
  } else if (type === 'boolean') {
    if (typeof value !== 'boolean') throw new ModelError(`${path} is not true/false`);
  }
}

/** Removes a leading <think> block some models add. */
const clean = text => String(text ?? '').replace(/<think>[\s\S]*?<\/think>/gi, '').trim();

export function createStudyModel({
  fetchImpl = modelFetch,
  baseUrl = process.env.MILLITOP_AI_OLLAMA_URL,
  model = process.env.MAVAE_STUDY_MODEL || process.env.MILLITOP_AI_MODEL || 'qwen3:8b',
  timeoutMs = 180000
} = {}) {
  async function chat(system, prompt, { format, words = 400, temperature = 0.7 } = {}) {
    if (!baseUrl) throw new ModelError('Mavae\'s model is not set up on this server (MILLITOP_AI_OLLAMA_URL).');
    const base = new URL(baseUrl);
    if (!['http:', 'https:'].includes(base.protocol) || base.username || base.password) throw new ModelError('Invalid local AI URL');
    // Background writing (lesson plans, stories ahead) gives way to people talking to Mavae.
    const response = await modelCall(signal => fetchImpl(new URL('/api/chat', base).href, {
      method: 'POST',
      redirect: 'error',
      signal: signal ? AbortSignal.any([AbortSignal.timeout(timeoutMs), signal]) : AbortSignal.timeout(timeoutMs),
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model, stream: false, think: false, keep_alive: KEEP_ALIVE,
        ...(format ? { format } : {}),
        messages: [{ role: 'system', content: system }, { role: 'user', content: prompt }],
        options: {
          num_ctx: NUM_CTX,
          // About 1.4 tokens per English word, plus room for tags and JSON.
          num_predict: Math.min(6000, Math.round(words * 1.6) + 200),
          temperature
        }
      })
    }).then(async response => {
      if (!response.ok) {
        await response.body?.cancel?.();
        throw new ModelError('Mavae\'s model did not answer.');
      }
      return response.json();
    }));
    const body = response;
    const content = clean(body?.message?.content);
    // Ran out of room mid-answer: for JSON that means it can't be read at all.
    if (format && body?.done_reason === 'length') throw new TruncatedError(content.length);
    return content;
  }

  return {
    async text(system, prompt, options = {}) {
      const out = await chat(system, prompt, options);
      if (!out) throw new ModelError('Mavae\'s model gave an empty answer.');
      return out;
    },
    async json(system, prompt, schema, options = {}) {
      let lastError;
      let words = options.words ?? 400;
      for (let attempt = 0; attempt < 2; attempt++) {
        try {
          const raw = await chat(system, prompt, { ...options, words, format: schema, temperature: options.temperature ?? 0.4 });
          const value = JSON.parse(raw.replace(/^```(?:json)?\s*|\s*```$/g, ''));
          checkSchema(value, schema);
          return value;
        } catch (error) {
          lastError = error;
          // Cut off: try again with twice the room rather than the same limit.
          if (error instanceof TruncatedError) words *= 2;
        }
      }
      throw lastError instanceof ModelError && !(lastError instanceof TruncatedError)
        ? lastError
        : new ModelError('Mavae\'s model gave an answer she could not use. Please try again.');
    }
  };
}

class TruncatedError extends Error {
  constructor(length) { super(`Answer cut off after ${length} characters`); }
}

/** A fake model for tests: answers come from a queue (or a function). */
export function scriptedModel(answers) {
  const calls = [];
  const next = (kind, system, prompt, schema) => {
    calls.push({ kind, system, prompt, schema });
    const answer = typeof answers === 'function' ? answers({ kind, system, prompt, schema, n: calls.length }) : answers.shift();
    if (answer instanceof Error) throw answer;
    return answer;
  };
  return {
    calls,
    async text(system, prompt) { return String(next('text', system, prompt)); },
    async json(system, prompt, schema) {
      const value = next('json', system, prompt, schema);
      checkSchema(value, schema);
      return value;
    }
  };
}
