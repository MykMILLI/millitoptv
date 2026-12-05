import test from 'node:test';
import assert from 'node:assert/strict';
import { askOllama } from './ai-provider.mjs';

test('TV Mavae gets the professional skills a question calls for, and plain talk gets none', async () => {
  const seen = [];
  const fetchImpl = async (_url, init) => {
    seen.push(JSON.parse(init.body).messages[0].content);
    return new Response(JSON.stringify({ message: { content: 'ok' }, done: true }));
  };
  const opts = { fetchImpl, baseUrl: 'http://ollama.local:11434/' };
  await askOllama([{ role: 'user', text: 'can you review this vendor contract for termination and liability clauses' }], opts);
  await askOllama([{ role: 'user', text: 'tell me a joke about cats' }], opts);
  assert.match(seen[0], /Lawyer\./);
  assert.doesNotMatch(seen[1], /Extra depth/);
  assert.ok(seen[0].length > seen[1].length);
});
