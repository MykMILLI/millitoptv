import test from 'node:test';
import assert from 'node:assert/strict';
import { resultsBlock, sourcesFrom, wantsSearch, webSearch } from './mavae-search.mjs';

test('knows when a question needs the web', () => {
  for (const q of ["what's the weather tomorrow", 'who won the Panthers game', 'look up the Target hours', 'latest news on the storm', 'how much is a gallon of gas']) assert.ok(wantsSearch(q), q);
  for (const q of ['add milk to the list', 'who is reading tonight', "what's on the calendar today", 'give Avery a star', 'tell me a joke']) assert.ok(!wantsSearch(q), q);
});

test('reads SearXNG results, skipping junk, with sources for the answer', async () => {
  const seen = [];
  const results = await webSearch('weather raleigh', { baseUrl: 'http://search:8080', fetchImpl: async url => {
    seen.push(url);
    return new Response(JSON.stringify({ answers: ['72°F and sunny'], results: [
      { title: 'Raleigh Weather', url: 'https://www.weather.gov/rah', content: 'Sunny, high near 72.' },
      { title: 'dup', url: 'https://www.weather.gov/rah', content: 'x' },
      { title: 'bad', url: 'javascript:alert(1)', content: 'x' },
      { title: 'News 11', url: 'https://abc11.com/weather', content: 'Warm afternoon.' },
    ] }));
  } });
  assert.match(seen[0], /^http:\/\/search:8080\/search\?q=weather\+raleigh&format=json/);
  assert.deepEqual(results.map(r => r.source), ['search', 'weather.gov', 'abc11.com']);
  assert.deepEqual(sourcesFrom(results).map(s => s.url), ['https://www.weather.gov/rah', 'https://abc11.com/weather']);
  assert.match(resultsBlock('weather raleigh', results), /\[2\] Raleigh Weather \(weather\.gov\): Sunny/);
  assert.match(resultsBlock('x', []), /found nothing useful/);
});
