// Optional cloud brain for Mavae.
//
// Every place Mavae talks to her model builds an Ollama `/api/chat` request.
// `modelFetch` is a drop-in `fetch` for those places: when a cloud provider is
// configured it answers the request from the cloud model (and hands back an
// Ollama-shaped response, so no caller has to change how it reads it);
// otherwise, or if the cloud call fails, it sends the original request to the
// local Ollama exactly as before.
//
// Setup (all environment, nothing in the repo):
//   MILLITOP_AI_CLOUD_PROVIDER   anthropic | openai   (unset = local model only)
//   MILLITOP_AI_CLOUD_KEY_FILE   path to a file holding only the API key
//   MILLITOP_AI_CLOUD_MODEL      model name (anthropic defaults to claude-haiku-5-5;
//                                openai must be set)
//   MILLITOP_AI_CLOUD_BASE_URL   optional https endpoint, for OpenAI-compatible hosts
//
// Requests that use Ollama tool calling (`tools`) are not translated and stay on
// the local model. Streaming callers get the whole answer as one chunk.

import { readFile } from 'node:fs/promises';

const DEFAULT_MODEL = { anthropic: 'claude-haiku-5-5', openai: '' };
const DEFAULT_BASE = { anthropic: 'https://api.anthropic.com', openai: 'https://api.openai.com/v1' };
const CLOUD_TIMEOUT_MS = 30000;

export function cloudConfig(env = process.env) {
  const provider = String(env.MILLITOP_AI_CLOUD_PROVIDER ?? '').trim().toLowerCase();
  if (!Object.hasOwn(DEFAULT_BASE, provider)) return null;
  const keyFile = String(env.MILLITOP_AI_CLOUD_KEY_FILE ?? '').trim();
  const model = String(env.MILLITOP_AI_CLOUD_MODEL ?? '').trim() || DEFAULT_MODEL[provider];
  if (!keyFile || !model) return null;
  let base;
  try {
    base = new URL(String(env.MILLITOP_AI_CLOUD_BASE_URL ?? '').trim() || DEFAULT_BASE[provider]);
  } catch { return null; }
  if (base.protocol !== 'https:' || base.username || base.password || base.search || base.hash) return null;
  return { provider, keyFile, model, baseUrl: base.href.replace(/\/+$/, '') };
}

export async function readCloudKey(file) {
  const value = (await readFile(file, 'utf8')).trim();
  if (!value || value.length > 2048 || /\s/.test(value)) throw new Error('Invalid cloud AI key');
  return value;
}

const text = value => (typeof value === 'string' ? value : '');

function jsonInstruction(format) {
  const schema = format && typeof format === 'object'
    ? ` that matches this JSON schema: ${JSON.stringify(format)}`
    : '';
  return `\n\nReply with ONLY a single valid JSON value${schema}. No code fences, no commentary.`;
}

/** Turns an Ollama chat body into the cloud provider's request. */
export function toCloudRequest(body, config, key) {
  const maxTokens = Math.min(8192, Math.max(64, Math.round(Number(body?.options?.num_predict) || 1024)));
  const temperature = Number(body?.options?.temperature);
  const messages = Array.isArray(body?.messages) ? body.messages : [];
  const json = body?.format ? jsonInstruction(body.format) : '';

  if (config.provider === 'anthropic') {
    const system = messages.filter(m => m?.role === 'system').map(m => text(m.content)).filter(Boolean).join('\n\n') + json;
    const turns = [];
    for (const m of messages) {
      if (m?.role === 'system') continue;
      const content = text(m?.content).trim();
      if (!content) continue;
      const role = m.role === 'assistant' ? 'assistant' : 'user';
      const last = turns[turns.length - 1];
      if (last && last.role === role) last.content += `\n\n${content}`;
      else turns.push({ role, content });
    }
    if (!turns.length || turns[0].role !== 'user') turns.unshift({ role: 'user', content: '(conversation start)' });
    return {
      url: `${config.baseUrl}/v1/messages`,
      headers: { 'content-type': 'application/json', 'x-api-key': key, 'anthropic-version': '2023-06-01' },
      body: {
        model: config.model, max_tokens: maxTokens, messages: turns,
        ...(system.trim() ? { system: system.trim() } : {}),
        ...(Number.isFinite(temperature) ? { temperature: Math.min(1, Math.max(0, temperature)) } : {})
      }
    };
  }

  // OpenAI-compatible chat completions.
  const out = messages
    .map(m => ({ role: ['system', 'assistant'].includes(m?.role) ? m.role : 'user', content: text(m?.content) }))
    .filter(m => m.content.trim());
  if (json) {
    const at = out.findIndex(m => m.role === 'system');
    if (at >= 0) out[at] = { ...out[at], content: out[at].content + json };
    else out.unshift({ role: 'system', content: json.trim() });
  }
  return {
    url: `${config.baseUrl}/chat/completions`,
    headers: { 'content-type': 'application/json', authorization: `Bearer ${key}` },
    body: {
      model: config.model, messages: out, max_completion_tokens: maxTokens,
      ...(body?.format ? { response_format: { type: 'json_object' } } : {})
    }
  };
}

/** Reads the cloud reply as { content, truncated }. */
export function fromCloudReply(data, provider) {
  if (provider === 'anthropic') {
    const content = (Array.isArray(data?.content) ? data.content : [])
      .filter(part => part?.type === 'text').map(part => text(part.text)).join('');
    return { content, truncated: data?.stop_reason === 'max_tokens' };
  }
  const choice = data?.choices?.[0];
  return { content: text(choice?.message?.content), truncated: choice?.finish_reason === 'length' };
}

// A JSON answer sometimes arrives fenced or with a lead-in sentence.
function cleanJson(content) {
  const unfenced = content.trim().replace(/^```(?:json)?\s*|\s*```$/g, '');
  const start = unfenced.search(/[{[]/);
  const end = Math.max(unfenced.lastIndexOf('}'), unfenced.lastIndexOf(']'));
  return start >= 0 && end > start ? unfenced.slice(start, end + 1) : unfenced;
}

function ollamaShaped(body, { content, truncated }) {
  const reply = body?.format ? cleanJson(content) : content;
  const done_reason = truncated ? 'length' : 'stop';
  if (body?.stream === true) {
    const lines = [
      { model: body.model, message: { role: 'assistant', content: reply }, done: false },
      { model: body.model, message: { role: 'assistant', content: '' }, done: true, done_reason }
    ].map(line => `${JSON.stringify(line)}\n`).join('');
    return new Response(lines, { status: 200, headers: { 'content-type': 'application/x-ndjson' } });
  }
  return new Response(JSON.stringify({
    model: body?.model, message: { role: 'assistant', content: reply }, done: true, done_reason
  }), { status: 200, headers: { 'content-type': 'application/json' } });
}

/**
 * Drop-in for `fetch` at Mavae's model call sites. Cloud first when configured,
 * the original request (the local model) otherwise or on any cloud failure.
 */
export async function modelFetch(input, init = {}, {
  fetchImpl = fetch,
  config = cloudConfig(),
  readKey = readCloudKey,
  log = console
} = {}) {
  let body = null;
  if (config && typeof init?.body === 'string') {
    try {
      const path = new URL(String(input)).pathname;
      if (path === '/api/chat') body = JSON.parse(init.body);
    } catch { body = null; }
  }
  if (!body || (Array.isArray(body.tools) && body.tools.length)) return fetchImpl(input, init);
  try {
    const key = await readKey(config.keyFile);
    const request = toCloudRequest(body, config, key);
    const timeout = AbortSignal.timeout(CLOUD_TIMEOUT_MS);
    const response = await fetchImpl(request.url, {
      method: 'POST', redirect: 'error',
      signal: init.signal ? AbortSignal.any([init.signal, timeout]) : timeout,
      headers: request.headers, body: JSON.stringify(request.body)
    });
    if (!response.ok) {
      await response.body?.cancel?.();
      throw new Error(`cloud model answered ${response.status}`);
    }
    const reply = fromCloudReply(await response.json(), config.provider);
    if (!reply.content.trim()) throw new Error('cloud model gave an empty answer');
    return ollamaShaped(body, reply);
  } catch (error) {
    // Never log request bodies or keys; the local model takes over.
    log.warn?.(`Mavae's cloud model failed (${error?.message ?? 'error'}); using the local model.`);
    return fetchImpl(input, init);
  }
}
