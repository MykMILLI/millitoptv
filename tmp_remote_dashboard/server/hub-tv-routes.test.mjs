import assert from 'node:assert/strict';
import test from 'node:test';
import { registerHubTvRoutes } from './hub-tv-routes.mjs';

function setup({ rows, loadChannels, household = 'h1' }) {
  const routes = {};
  const app = { post: (path, _limit, fn) => { routes[path] = fn; } };
  const queries = [];
  const pool = { query: async (sql, params) => { queries.push(params); return { rows }; } };
  registerHubTvRoutes(app, { pool, limiter: () => null, bridgeKey: () => 'k'.repeat(30), sameKey: (a, b) => a === b,
    householdFor: async () => household, loadChannels, log: { warn() {} } });
  const call = async (key, body = {}) => {
    const out = {};
    const res = { set() {}, status(c) { out.code = c; return this; }, json(b) { out.body = b; return this; } };
    await routes['/api/hub/tv/channels']({ get: () => key, body }, res);
    return out;
  };
  return { call, queries };
}

const m3u = { id: 's1', name: 'Living room M3U', type: 'm3u', m3uUrl: 'https://iptv.example/list.m3u' };
const xt = { id: 's2', name: 'Xtream', type: 'xtream', serverUrl: 'https://x.example', username: 'u', password: 'p' };

test('the Hub key is required', async () => {
  const { call } = setup({ rows: [], loadChannels: async () => [] });
  assert.equal((await call('nope')).code, 401);
});

test('channels from every profile, each source once, broken sources reported', async () => {
  let loads = 0;
  const { call, queries } = setup({
    rows: [{ payload: { sources: [m3u, xt] } }, { payload: { sources: [m3u] } }, { payload: { sources: 'junk' } }],
    loadChannels: async (source) => {
      loads++;
      if (source.id === 's2') throw new Error('HTTP 403');
      return [{ id: 'tvg:espn', title: 'ESPN', group: 'Sports', logo: 'https://logo.example/espn.png', streamUrl: 'https://iptv.example/espn.m3u8' },
              { id: 'name:local', title: 'Local 4', group: 'News', logo: 'file:///x', streamUrl: 'https://iptv.example/4.ts' }];
    }
  });
  const out = await call('k'.repeat(30));
  assert.equal(queries[0][1], 'live_tv_config:%:household');
  assert.equal(out.body.channels.length, 2);
  assert.equal(out.body.channels[0].logo, 'https://logo.example/espn.png');
  assert.equal(out.body.channels[1].logo, '');                 // only web logos
  assert.deepEqual(out.body.sources.map(s => [s.id, s.count, Boolean(s.error)]), [['s1', 2, false], ['s2', 0, true]]);
  await call('k'.repeat(30));
  assert.equal(loads, 2);                                      // cached the second time
  await call('k'.repeat(30), { refresh: true });
  assert.equal(loads, 4);
});

test('an unlinked Home Hub is told so', async () => {
  const { call } = setup({ rows: [], loadChannels: async () => [], household: null });
  assert.equal((await call('k'.repeat(30))).code, 404);
});
