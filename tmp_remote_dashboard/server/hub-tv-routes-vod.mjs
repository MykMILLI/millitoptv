// Movies, TV shows and video playlists for Home Hub's Music & TV pop-up.
//
// The household's MILLITOP TV sources (M3U lists or Xtream logins) are read the same way as
// Live TV; stream addresses go only to the Home Hub server, which relays them.
//
//   loadVodForSource(source) -> { movies:[{id,title,group,poster,url}], shows:[{id,title,group,poster,seasons?|xtream}] }
//   loadSeriesSeasons(source, seriesId) -> [{ season, episodes:[{id, episode, title, poster, url}] }]   (Xtream)
//   playlistsFrom(rows, profiles)       -> video playlists saved in MILLITOP TV, per profile
import { fetchJson, fetchText, normalizeUrl, parseM3uChannels } from './live-tv-routes.mjs';

export const MAX_MOVIES = 60000;
export const MAX_SHOWS = 20000;
const EPISODE = [/^(.*?)\bS(\d{1,3})[\s._-]*E(\d{1,4})\b(.*)$/i, /^(.*?)\b(\d{1,3})x(\d{1,4})\b(.*)$/i];
const clip = (v, n) => String(v ?? '').trim().slice(0, n);
const https = (v) => (/^https?:\/\//.test(String(v ?? '')) ? clip(v, 600) : '');

/** "The Office S02E05 Halloween" -> { show: 'The Office', season: 2, episode: 5, title: 'Halloween' } */
export function parseEpisode(value) {
  const text = String(value ?? '').trim();
  for (const re of EPISODE) {
    const m = re.exec(text);
    if (!m) continue;
    const show = m[1].replace(/[._]/g, ' ').replace(/\s+/g, ' ').replace(/[\s:—–-]+$/, '').trim();
    if (!show) return null;
    return { show, season: Number(m[2]), episode: Number(m[3]), title: m[4].replace(/^[\s:—–._-]+/, '').trim() };
  }
  return null;
}

/** M3U series lists: one row per episode, grouped into show -> season -> episode. */
export function groupShows(rows) {
  const shows = new Map();
  const loose = [];
  for (const row of rows) {
    const ep = parseEpisode(row.title);
    if (!ep) { loose.push(row); continue; }
    const key = `${row.group ?? ''}\u0000${ep.show.toLowerCase()}`;
    let show = shows.get(key);
    if (!show) {
      show = { id: `m3u-show:${ep.show.toLowerCase()}|${row.group ?? ''}`.slice(0, 200), title: clip(ep.show, 160), group: clip(row.group, 120), poster: https(row.logo), seasons: new Map() };
      shows.set(key, show);
    }
    if (!show.poster) show.poster = https(row.logo);
    const list = show.seasons.get(ep.season) ?? [];
    if (!list.some(e => e.episode === ep.episode && e.url === row.streamUrl)) {
      list.push({ id: clip(row.id, 160), episode: ep.episode, title: clip(ep.title, 160) || `Episode ${ep.episode}`, poster: https(row.logo), url: row.streamUrl });
    }
    show.seasons.set(ep.season, list);
  }
  const out = [...shows.values()].map(s => ({
    ...s,
    seasons: [...s.seasons.entries()].sort((a, b) => a[0] - b[0])
      .map(([season, episodes]) => ({ season, episodes: episodes.sort((a, b) => a.episode - b.episode) }))
  }));
  return { shows: out, loose };
}

function xtreamBase(source) {
  const serverUrl = normalizeUrl(source.serverUrl ?? source.url ?? source.server ?? source.host ?? '');
  const username = String(source.username ?? '').trim();
  const password = String(source.password ?? '').trim();
  if (!serverUrl || !username || !password) throw new Error('Xtream source credentials are incomplete.');
  const base = new URL(serverUrl);
  const root = base.pathname.replace(/\/+$/, '');
  const api = (action, extra = {}) => {
    const u = new URL(base.toString());
    u.pathname = `${root}/player_api.php`;
    u.searchParams.set('username', username);
    u.searchParams.set('password', password);
    u.searchParams.set('action', action);
    for (const [k, v] of Object.entries(extra)) u.searchParams.set(k, String(v));
    return u.toString();
  };
  const file = (kind, id, ext) => {
    const u = new URL(base.toString());
    u.pathname = `${root}/${kind}/${username}/${password}/${id}.${String(ext || 'mp4').replace(/[^a-z0-9]/gi, '') || 'mp4'}`;
    return u.toString();
  };
  return { api, file };
}

const categories = (raw) => Object.fromEntries((Array.isArray(raw) ? raw : [])
  .map(c => [String(c?.category_id ?? ''), String(c?.category_name ?? '').trim()]).filter(([id, name]) => id && name));

export async function loadVodForSource(source, deps = {}) {
  const getText = deps.fetchText ?? fetchText;
  const getJson = deps.fetchJson ?? fetchJson;
  const type = String(source?.type ?? '').trim().toLowerCase();
  if (type === 'm3u') {
    const movies = [];
    const moviesUrl = normalizeUrl(source.m3uMoviesUrl ?? '');
    if (moviesUrl) {
      for (const row of parseM3uChannels(await getText(moviesUrl, 60000))) {
        if (movies.length >= MAX_MOVIES) break;
        movies.push({ id: clip(row.id, 160), title: clip(row.title, 160), group: clip(row.group, 120), poster: https(row.logo), url: row.streamUrl });
      }
    }
    const seriesUrls = (Array.isArray(source.m3uSeriesUrls) ? source.m3uSeriesUrls : []).map(normalizeUrl).filter(Boolean).slice(0, 40);
    const rows = [];
    const pages = await Promise.allSettled(seriesUrls.map(u => getText(u, 60000)));
    for (const page of pages) if (page.status === 'fulfilled') rows.push(...parseM3uChannels(page.value));
    const { shows } = groupShows(rows);
    return { movies, shows: shows.slice(0, MAX_SHOWS) };
  }
  if (type === 'xtream') {
    const { api, file } = xtreamBase(source);
    const [vodCats, vod, seriesCats, series] = await Promise.all([
      getJson(api('get_vod_categories')).catch(() => []),
      getJson(api('get_vod_streams'), 90000).catch(() => []),
      getJson(api('get_series_categories')).catch(() => []),
      getJson(api('get_series'), 90000).catch(() => [])
    ]);
    const vc = categories(vodCats), sc = categories(seriesCats);
    const movies = (Array.isArray(vod) ? vod : []).filter(m => m?.stream_id && m?.name).slice(0, MAX_MOVIES).map(m => ({
      id: clip(m.stream_id, 40), title: clip(m.name, 160), group: clip(m.category_name || vc[String(m.category_id ?? '')], 120),
      poster: https(m.stream_icon), url: file('movie', m.stream_id, m.container_extension)
    }));
    const shows = (Array.isArray(series) ? series : []).filter(s => s?.series_id && s?.name).slice(0, MAX_SHOWS).map(s => ({
      id: `xtream-series:${clip(s.series_id, 40)}`, title: clip(s.name, 160), group: clip(sc[String(s.category_id ?? '')], 120),
      poster: https(s.cover), xtream: clip(s.series_id, 40)
    }));
    return { movies, shows };
  }
  return { movies: [], shows: [] };
}

export async function loadSeriesSeasons(source, seriesId, deps = {}) {
  const getJson = deps.fetchJson ?? fetchJson;
  const { api, file } = xtreamBase(source);
  const info = await getJson(api('get_series_info', { series_id: String(seriesId).replace(/[^0-9a-z_-]/gi, '') }), 45000);
  const episodes = info?.episodes && typeof info.episodes === 'object' ? info.episodes : {};
  return Object.entries(episodes)
    .map(([season, list]) => ({
      season: Number(season) || 0,
      episodes: (Array.isArray(list) ? list : []).filter(e => e?.id).map(e => ({
        id: clip(e.id, 40), episode: Number(e.episode_num) || 0, title: clip(e.title, 160) || `Episode ${e.episode_num}`,
        poster: https(e.info?.movie_image), url: file('series', e.id, e.container_extension)
      })).sort((a, b) => a.episode - b.episode)
    }))
    .filter(s => s.episodes.length)
    .sort((a, b) => a.season - b.season);
}

const VIDEO_TYPES = new Set(['channel', 'movie', 'series', 'episode']);
const item = (raw) => {
  // LiveTvLibraryItem, or a cross-app HubItem whose payload is one.
  const p = raw && typeof raw.payload === 'object' && raw.payload ? { ...raw.payload, mediaType: raw.payload.mediaType ?? raw.type } : raw;
  if (!p || !VIDEO_TYPES.has(String(p.mediaType ?? ''))) return null;
  const url = String(p.streamUrl ?? '');
  return { type: String(p.mediaType), title: clip(p.title, 160), subtitle: clip(p.subtitle, 160), poster: https(p.posterUrl ?? raw?.artwork),
    source_id: clip(p.sourceId, 80), source: clip(p.sourceName, 80), media_id: clip(p.mediaId ?? raw?.id, 200), series_id: clip(p.seriesId, 200),
    url: /^https?:\/\//.test(url) ? url : '' };
};

/** Video playlists from every profile's synced settings (Live TV playlists and cross-app ones). */
export function playlistsFrom(rows, profiles = new Map()) {
  const out = [];
  const seen = new Set();
  for (const row of rows) {
    const m = /:(\d+):household$/.exec(String(row.entity_key ?? ''));
    const profileId = m ? Number(m[1]) : null;
    const state = row.payload?.profileState && typeof row.payload.profileState === 'object' ? row.payload.profileState : {};
    const lists = [];
    for (const p of Array.isArray(state.playlists) ? state.playlists : []) lists.push(p);
    const global = state.globalPlaylists?.playlists && typeof state.globalPlaylists.playlists === 'object' ? state.globalPlaylists.playlists : {};
    for (const p of Object.values(global)) if (p && !p.deleted) lists.push(p);
    for (const p of lists) {
      const items = (Array.isArray(p?.items) ? p.items : []).map(item).filter(Boolean).slice(0, 500);
      const id = clip(p?.id, 80);
      if (!id || !items.length || seen.has(`${profileId}|${id}`)) continue;
      seen.add(`${profileId}|${id}`);
      out.push({ id, name: clip(p.name, 120) || 'Playlist', profile: profiles.get(profileId) ?? '', profile_id: profileId, items });
    }
  }
  return out;
}
