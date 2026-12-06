import assert from 'node:assert/strict';
import test from 'node:test';
import { groupShows, loadSeriesSeasons, loadVodForSource, parseEpisode, playlistsFrom } from './hub-tv-routes-vod.mjs';

test('episode titles split into show, season and episode', () => {
  assert.deepEqual(parseEpisode('The.Office.S02E05 Halloween'), { show: 'The Office', season: 2, episode: 5, title: 'Halloween' });
  assert.equal(parseEpisode('Bluey 1x12').episode, 12);
  assert.equal(parseEpisode('Top Gun Maverick (2022)'), null);
});

test('M3U series lists become show > season > episode', () => {
  const rows = [
    { id: 'a', title: 'Bluey S01E02 Hospital', group: 'Kids', logo: 'https://p/1.jpg', streamUrl: 'https://x/2.mp4' },
    { id: 'b', title: 'Bluey S01E01 Magic Xylophone', group: 'Kids', logo: '', streamUrl: 'https://x/1.mp4' },
    { id: 'c', title: 'Bluey S02E01 Dance Mode', group: 'Kids', logo: '', streamUrl: 'https://x/3.mp4' },
    { id: 'd', title: 'Just a movie', group: 'Kids', logo: '', streamUrl: 'https://x/m.mp4' }
  ];
  const { shows, loose } = groupShows(rows);
  assert.equal(shows.length, 1);
  assert.deepEqual(shows[0].seasons.map(s => [s.season, s.episodes.map(e => e.episode)]), [[1, [1, 2]], [2, [1]]]);
  assert.equal(shows[0].poster, 'https://p/1.jpg');
  assert.equal(loose.length, 1);
});

test('an M3U source gives movies and grouped shows', async () => {
  const lists = {
    'https://iptv.example/movies.m3u': '#EXTM3U\n#EXTINF:-1 tvg-logo="https://p/m.jpg" group-title="Action",Top Gun (1986)\nhttps://iptv.example/m/1.mp4\n',
    'https://iptv.example/series1.m3u': '#EXTM3U\n#EXTINF:-1 group-title="Comedy",The Office S01E01 Pilot\nhttps://iptv.example/s/1.mp4\n'
  };
  const out = await loadVodForSource({ type: 'm3u', m3uMoviesUrl: 'https://iptv.example/movies.m3u', m3uSeriesUrls: ['https://iptv.example/series1.m3u'] },
    { fetchText: async (u) => lists[u] });
  assert.equal(out.movies[0].title, 'Top Gun (1986)');
  assert.equal(out.movies[0].url, 'https://iptv.example/m/1.mp4');
  assert.equal(out.shows[0].title, 'The Office');
  assert.equal(out.shows[0].seasons[0].episodes[0].title, 'Pilot');
});

test('an Xtream source gives movies, shows, and seasons on request', async () => {
  const answers = {
    get_vod_categories: [{ category_id: '1', category_name: 'Family' }],
    get_vod_streams: [{ stream_id: 9, name: 'Moana', category_id: '1', stream_icon: 'https://p/moana.jpg', container_extension: 'mkv' }],
    get_series_categories: [], get_series: [{ series_id: 7, name: 'Bluey', cover: 'https://p/b.jpg' }],
    get_series_info: { episodes: { 2: [{ id: 22, episode_num: 1, title: 'Dance Mode', container_extension: 'mp4' }], 1: [{ id: 11, episode_num: 1, title: 'Magic Xylophone' }] } }
  };
  const fetchJson = async (u) => answers[new URL(u).searchParams.get('action')];
  const source = { type: 'xtream', serverUrl: 'https://x.example', username: 'u', password: 'p' };
  const out = await loadVodForSource(source, { fetchJson });
  assert.deepEqual([out.movies[0].title, out.movies[0].group, out.movies[0].url], ['Moana', 'Family', 'https://x.example/movie/u/p/9.mkv']);
  assert.equal(out.shows[0].xtream, '7');
  const seasons = await loadSeriesSeasons(source, '7', { fetchJson });
  assert.deepEqual(seasons.map(s => s.season), [1, 2]);
  assert.equal(seasons[1].episodes[0].url, 'https://x.example/series/u/p/22.mp4');
});

test('video playlists from Live TV and cross-app playlists, music left out', () => {
  const rows = [{ entity_key: 'live_tv_config:3:household', payload: { profileState: {
    playlists: [{ id: 'p1', name: 'Workout shows', items: [{ sourceId: 's1', sourceName: 'IPTV', mediaType: 'episode', mediaId: 'e1', title: 'Bluey S01E01', streamUrl: 'https://x/1.mp4' }] }],
    globalPlaylists: { playlists: { g1: { id: 'g1', name: 'Mixed', items: [
      { type: 'movie', sourceId: 's1', id: 'm1', title: 'Moana', payload: { sourceId: 's1', mediaType: 'movie', mediaId: 'm1', title: 'Moana', streamUrl: 'https://x/m.mp4' } },
      { type: 'song', sourceId: 'music', id: 't1', title: 'A song', payload: {} }] } } } } } }];
  const out = playlistsFrom(rows, new Map([[3, 'Mykal']]));
  assert.deepEqual(out.map(p => [p.name, p.profile, p.items.length]), [['Workout shows', 'Mykal', 1], ['Mixed', 'Mykal', 1]]);
  assert.equal(out[1].items[0].url, 'https://x/m.mp4');
});

test('the Hub routes: movies tagged with their source, playlists with profile names', async () => {
  const { registerHubTvRoutes } = await import('./hub-tv-routes.mjs');
  const routes = {};
  const app = { post: (path, _limit, fn) => { routes[path] = fn; } };
  const src = { id: 's1', name: 'Living room', type: 'm3u', m3uUrl: 'https://iptv.example/l.m3u' };
  const pool = { query: async (sql) => {
    if (sql.includes("live_tv_profiles:household")) return { rows: [{ payload: { profiles: [{ id: 1, name: 'Mykal' }] } }] };
    return { rows: [{ entity_key: 'live_tv_config:1:household', payload: { sources: [src], profileState: { playlists: [
      { id: 'p', name: 'Cardio TV', items: [{ sourceId: 's1', mediaType: 'movie', mediaId: 'm', title: 'Moana', streamUrl: 'https://x/m.mp4' }] }] } } }] };
  } };
  let loads = 0;
  registerHubTvRoutes(app, { pool, limiter: () => null, bridgeKey: () => 'k'.repeat(30), sameKey: (a, b) => a === b, householdFor: async () => 'h1',
    loadChannels: async () => [], loadVod: async () => { loads++; return { movies: [{ id: 'm', title: 'Moana', url: 'https://x/m.mp4' }], shows: [] }; }, log: { warn() {} } });
  const call = async (path, body = {}, key = 'k'.repeat(30)) => {
    const out = {};
    await routes[path]({ get: () => key, body }, { set() {}, status(c) { out.code = c; return this; }, json(b) { out.body = b; return this; } });
    return out;
  };
  assert.equal((await call('/api/hub/tv/vod', {}, 'nope')).code, 401);
  const vod = (await call('/api/hub/tv/vod')).body;
  assert.deepEqual([vod.movies[0].source, vod.movies[0].sid], ['Living room', 's1']);
  await call('/api/hub/tv/vod');
  assert.equal(loads, 1);                                   // cached
  const lists = (await call('/api/hub/tv/playlists')).body.playlists;
  assert.deepEqual([lists[0].name, lists[0].profile], ['Cardio TV', 'Mykal']);
  assert.equal((await call('/api/hub/tv/series', { sid: 'gone' })).code, 404);
});
