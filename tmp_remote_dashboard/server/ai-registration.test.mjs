import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

test('index registers AI routes in runtime path', async () => {
  const source = await readFile(new URL('./index.mjs', import.meta.url), 'utf8');
  const importIndex = source.indexOf("import { registerAiRoutes } from './ai-routes.mjs';");
  const registerIndex = source.indexOf('registerAiRoutes(app, pool);');
  const api404Index = source.indexOf("app.use('/api', (req, res) => {");

  assert.ok(importIndex >= 0, 'index.mjs must import registerAiRoutes');
  assert.ok(registerIndex >= 0, 'index.mjs must call registerAiRoutes(app, pool)');
  assert.ok(api404Index >= 0, 'index.mjs must include API 404 handler');
  assert.ok(
    registerIndex < api404Index,
    'AI routes must be registered before the API 404 handler'
  );
});
