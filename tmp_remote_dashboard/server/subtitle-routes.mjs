// Online subtitle lookup for the apps (OpenSubtitles and SubDL).
//
// Provider video files usually carry no subtitles, and browsers cannot read
// the ones that are embedded, so the player asks the dashboard instead. The
// dashboard makes the provider calls (a browser can't: CORS, no custom
// headers), so the web app, phones and TVs all share one code path.
//
// API keys come from the request (the viewer's own keys, saved in their
// profile) or from the server environment (OPENSUBTITLES_API_KEY,
// OPENSUBTITLES_USERNAME, OPENSUBTITLES_PASSWORD, SUBDL_API_KEY).
import { inflateRawSync } from 'node:zlib';
import { libraryKeys, pickBest } from './subtitle-library.mjs';
import { ImportError, JellyfinImporter } from './jellyfin-subtitle-import.mjs';

const USER_AGENT = 'MillitopTV v2.1';
const MAX_SUBTITLE_BYTES = 5 * 1024 * 1024;
const SUBTITLE_EXTENSIONS = ['.srt', '.vtt', '.ass', '.ssa'];

export class SubtitleError extends Error {
  constructor(message, status = 502) {
    super(message);
    this.status = status;
  }
}

function clean(value, max = 200) {
  return String(value ?? '').trim().slice(0, max);
}

export function resolveKeys(body, env = process.env) {
  const given = body?.keys && typeof body.keys === 'object' ? body.keys : {};
  return {
    openSubtitlesApiKey: clean(given.openSubtitlesApiKey) || clean(env.OPENSUBTITLES_API_KEY),
    openSubtitlesUsername: clean(given.openSubtitlesUsername) || clean(env.OPENSUBTITLES_USERNAME),
    openSubtitlesPassword: clean(given.openSubtitlesPassword, 400) || clean(env.OPENSUBTITLES_PASSWORD, 400),
    subdlApiKey: clean(given.subdlApiKey) || clean(env.SUBDL_API_KEY)
  };
}

function languageCode(value) {
  const code = clean(value, 12).toLowerCase().replace(/[^a-z-]/g, '');
  return code.length >= 2 ? code : 'en';
}

async function getJson(fetchImpl, url, headers) {
  const response = await fetchImpl(url, {
    headers: { 'user-agent': USER_AGENT, accept: 'application/json', ...headers },
    signal: AbortSignal.timeout(15000)
  });
  if (!response.ok) {
    throw new SubtitleError(`Provider answered HTTP ${response.status}.`);
  }
  return response.json();
}

export async function searchOpenSubtitles(fetchImpl, keys, { query, season, episode, language, year, hash }) {
  if (!keys.openSubtitlesApiKey) return [];
  const url = new URL('https://api.opensubtitles.com/api/v1/subtitles');
  url.searchParams.set('languages', language);
  url.searchParams.set('order_by', 'download_count');
  if (hash) {
    // A hash search asks "which subtitles were made for this exact file?".
    url.searchParams.set('moviehash', hash);
  } else {
    url.searchParams.set('query', query);
    if (season) url.searchParams.set('season_number', String(season));
    if (episode) url.searchParams.set('episode_number', String(episode));
    if (year && !season && !episode) url.searchParams.set('year', String(year));
  }
  const data = await getJson(fetchImpl, url, { 'api-key': keys.openSubtitlesApiKey });
  const rows = Array.isArray(data?.data) ? data.data : [];
  const results = [];
  for (const row of rows) {
    const attributes = row?.attributes ?? {};
    const file = Array.isArray(attributes.files) ? attributes.files[0] : null;
    if (!file?.file_id) continue;
    const details = attributes.feature_details ?? {};
    results.push({
      provider: 'opensubtitles',
      id: String(file.file_id),
      title: clean(details.title || details.movie_name || attributes.release || query, 160),
      language: clean(attributes.language || language, 12),
      release: clean(attributes.release, 160),
      hearingImpaired: attributes.hearing_impaired === true,
      forced: attributes.foreign_parts_only === true,
      machineTranslated: attributes.machine_translated === true || attributes.ai_translated === true,
      exact: hash ? attributes.moviehash_match === true : false,
      downloads: Number(attributes.download_count) || 0
    });
  }
  return hash ? results.filter((item) => item.exact) : results;
}

export async function searchSubdl(fetchImpl, keys, { query, season, episode, language, year }) {
  if (!keys.subdlApiKey) return [];
  const url = new URL('https://api.subdl.com/api/v1/subtitles');
  url.searchParams.set('api_key', keys.subdlApiKey);
  url.searchParams.set('film_name', query);
  url.searchParams.set('languages', language.toUpperCase());
  url.searchParams.set('type', season || episode ? 'tv' : 'movie');
  url.searchParams.set('subs_per_page', '20');
  if (season) url.searchParams.set('season_number', String(season));
  if (episode) url.searchParams.set('episode_number', String(episode));
  if (year && !season && !episode) url.searchParams.set('year', String(year));
  const data = await getJson(fetchImpl, url, {});
  const rows = Array.isArray(data?.subtitles) ? data.subtitles : [];
  return rows
    .filter((row) => typeof row?.url === 'string' && row.url.startsWith('/subtitle/'))
    .map((row) => ({
      provider: 'subdl',
      id: row.url,
      title: clean(row.name || row.release_name || query, 160),
      language: clean(row.lang || row.language || language, 12),
      release: clean(row.release_name, 160),
      hearingImpaired: row.hi === true,
      forced: false,
      downloads: 0
    }));
}

/** Minimal zip reader: the first subtitle file inside [zip] (stored or deflated). */
export function extractFirstSubtitle(zip) {
  let end = -1;
  for (let i = zip.length - 22; i >= Math.max(0, zip.length - 65557); i--) {
    if (zip.readUInt32LE(i) === 0x06054b50) {
      end = i;
      break;
    }
  }
  if (end < 0) throw new SubtitleError('The subtitle download was not a valid zip file.');
  const count = zip.readUInt16LE(end + 10);
  let offset = zip.readUInt32LE(end + 16);
  for (let n = 0; n < count; n++) {
    if (zip.readUInt32LE(offset) !== 0x02014b50) break;
    const method = zip.readUInt16LE(offset + 10);
    const compressed = zip.readUInt32LE(offset + 20);
    const size = zip.readUInt32LE(offset + 24);
    const nameLength = zip.readUInt16LE(offset + 28);
    const extraLength = zip.readUInt16LE(offset + 30);
    const commentLength = zip.readUInt16LE(offset + 32);
    const local = zip.readUInt32LE(offset + 42);
    const name = zip.toString('utf8', offset + 46, offset + 46 + nameLength);
    offset += 46 + nameLength + extraLength + commentLength;
    if (!SUBTITLE_EXTENSIONS.some((ext) => name.toLowerCase().endsWith(ext))) continue;
    if (size > MAX_SUBTITLE_BYTES) throw new SubtitleError('Subtitle file is too large.');
    const dataStart = local + 30 + zip.readUInt16LE(local + 26) + zip.readUInt16LE(local + 28);
    const raw = zip.subarray(dataStart, dataStart + compressed);
    if (method === 0) return { name, bytes: raw };
    if (method === 8) return { name, bytes: inflateRawSync(raw, { maxOutputLength: MAX_SUBTITLE_BYTES }) };
    throw new SubtitleError('Unsupported zip compression.');
  }
  throw new SubtitleError('No subtitle file was found in the download.');
}

export function decodeSubtitle(bytes) {
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes).replace(/^﻿/, '');
  } catch {
    // Older subtitle files are often Windows-1252.
    return new TextDecoder('windows-1252').decode(bytes);
  }
}

async function readLimited(response) {
  if (!response.ok) {
    throw new SubtitleError(`Download failed (HTTP ${response.status}).`);
  }
  const bytes = Buffer.from(await response.arrayBuffer());
  if (bytes.length === 0) throw new SubtitleError('The provider returned an empty file.');
  if (bytes.length > MAX_SUBTITLE_BYTES * 2) throw new SubtitleError('Subtitle download is too large.');
  return bytes;
}

export async function downloadOpenSubtitles(fetchImpl, keys, id) {
  if (!keys.openSubtitlesApiKey) throw new SubtitleError('OpenSubtitles needs an API key.', 400);
  const headers = {
    'api-key': keys.openSubtitlesApiKey,
    'user-agent': USER_AGENT,
    'content-type': 'application/json',
    accept: 'application/json'
  };
  if (keys.openSubtitlesUsername && keys.openSubtitlesPassword) {
    const login = await fetchImpl('https://api.opensubtitles.com/api/v1/login', {
      method: 'POST',
      headers,
      body: JSON.stringify({ username: keys.openSubtitlesUsername, password: keys.openSubtitlesPassword }),
      signal: AbortSignal.timeout(15000)
    });
    if (!login.ok) throw new SubtitleError(`OpenSubtitles login failed (HTTP ${login.status}).`);
    const token = (await login.json())?.token;
    if (token) headers.authorization = `Bearer ${token}`;
  }
  const link = await fetchImpl('https://api.opensubtitles.com/api/v1/download', {
    method: 'POST',
    headers,
    body: JSON.stringify({ file_id: Number(id) || id }),
    signal: AbortSignal.timeout(15000)
  });
  if (!link.ok) {
    throw new SubtitleError(
      link.status === 401 || link.status === 406
        ? 'OpenSubtitles needs your username and password to download (or the daily limit is used up).'
        : `OpenSubtitles download failed (HTTP ${link.status}).`
    );
  }
  const url = (await link.json())?.link;
  if (typeof url !== 'string' || !url.startsWith('https://')) {
    throw new SubtitleError('OpenSubtitles gave no download link.');
  }
  const file = await fetchImpl(url, { signal: AbortSignal.timeout(20000) });
  return decodeSubtitle(await readLimited(file));
}

export async function downloadSubdl(fetchImpl, id) {
  if (typeof id !== 'string' || !id.startsWith('/subtitle/') || id.includes('..')) {
    throw new SubtitleError('Not a SubDL subtitle.', 400);
  }
  const file = await fetchImpl(`https://dl.subdl.com${id}`, {
    headers: { 'user-agent': USER_AGENT },
    signal: AbortSignal.timeout(20000)
  });
  const { bytes } = extractFirstSubtitle(await readLimited(file));
  return decodeSubtitle(bytes);
}

function contextFields(source) {
  const number = (value) => Math.max(0, Number.parseInt(value, 10) || 0);
  const year = number(source?.year);
  return {
    title: clean(source?.query ?? source?.title, 200),
    year: year >= 1900 && year <= 2100 ? year : 0,
    season: number(source?.season),
    episode: number(source?.episode)
  };
}

export function registerSubtitleRoutes(app, pool, deviceLimit, {
  authenticateDevice,
  fetchImpl = fetch,
  env = process.env,
  library = null,
  hashProbe = null
}) {
  if (typeof deviceLimit !== 'function') throw new Error('Device rate limiter required.');

  async function authorized(req, res) {
    const connection = await pool.connect();
    try {
      const device = await authenticateDevice(connection, req);
      if (!device) {
        res.status(401).json({ error: 'Device authentication required.' });
        return false;
      }
      return true;
    } finally {
      connection.release();
    }
  }

  function fail(res, next, error) {
    if (error instanceof SubtitleError || error instanceof ImportError) {
      return res.status(error.status).json({ error: error.message });
    }
    return next(error);
  }

  app.post('/api/device/subtitles/search', deviceLimit, async (req, res, next) => {
    try {
      if (!(await authorized(req, res))) return;
      const query = clean(req.body?.query, 200);
      if (!query) return res.status(400).json({ error: 'A title is required.' });
      const keys = resolveKeys(req.body, env);
      if (!keys.openSubtitlesApiKey && !keys.subdlApiKey) {
        return res.status(400).json({
          error: 'No subtitle provider is set up. Add a free OpenSubtitles or SubDL API key.',
          needsKey: true
        });
      }
      const search = {
        query,
        language: languageCode(req.body?.language),
        season: Math.max(0, Number.parseInt(req.body?.season, 10) || 0),
        episode: Math.max(0, Number.parseInt(req.body?.episode, 10) || 0),
        year: (() => { const y = Number.parseInt(req.body?.year, 10); return y >= 1900 && y <= 2100 ? y : 0; })()
      };
      const settled = await Promise.allSettled([
        searchOpenSubtitles(fetchImpl, keys, search),
        searchSubdl(fetchImpl, keys, search)
      ]);
      const results = settled.flatMap((item) => (item.status === 'fulfilled' ? item.value : []));
      const failures = settled.filter((item) => item.status === 'rejected');
      if (!results.length && failures.length === settled.length) {
        throw failures[0].reason instanceof SubtitleError
          ? failures[0].reason
          : new SubtitleError('Subtitle providers could not be reached.');
      }
      results.sort((a, b) => b.downloads - a.downloads);
      res.json({ results: results.slice(0, 30) });
    } catch (error) {
      fail(res, next, error);
    }
  });

  app.post('/api/device/subtitles/download', deviceLimit, async (req, res, next) => {
    try {
      if (!(await authorized(req, res))) return;
      const keys = resolveKeys(req.body, env);
      const provider = clean(req.body?.provider, 20);
      const id = clean(req.body?.id, 300);
      let text;
      if (provider === 'opensubtitles') text = await downloadOpenSubtitles(fetchImpl, keys, id);
      else if (provider === 'subdl') text = await downloadSubdl(fetchImpl, id);
      else return res.status(400).json({ error: 'Unknown subtitle provider.' });
      if (text.length > MAX_SUBTITLE_BYTES) throw new SubtitleError('Subtitle file is too large.');
      if (library) {
        // Keep what the viewer picked so every device reuses it; their choice
        // replaces any earlier guess for this title.
        const context = req.body?.context && typeof req.body.context === 'object' ? req.body.context : null;
        if (context) {
          const language = languageCode(context.language);
          await library.put({
            text,
            keys: libraryKeys({ ...contextFields(context), language }),
            source: 'viewer',
            provider,
            providerId: id,
            chosen: true,
            language,
            release: clean(context.release, 160)
          }).catch(() => {});
        }
        library.recordDownload();
      }
      res.json({ text });
    } catch (error) {
      fail(res, next, error);
    }
  });

  // One call that does what a media server does on its own: use the library
  // if the subtitle is already there, otherwise find the one made for this
  // exact file, keep it, and hand it back.
  app.post('/api/device/subtitles/auto', deviceLimit, async (req, res, next) => {
    try {
      if (!(await authorized(req, res))) return;
      const query = clean(req.body?.query, 200);
      if (!query) return res.status(400).json({ error: 'A title is required.' });
      if (!library) return res.json({ found: false, reason: 'library-off' });
      const fields = contextFields(req.body);
      const language = languageCode(req.body?.language);
      const streamUrl = clean(req.body?.streamUrl, 2000);
      let hash = null;
      if (hashProbe && /^https?:\/\//i.test(streamUrl)) {
        hash = await hashProbe(streamUrl).catch(() => null);
      }
      const keys = libraryKeys({ ...fields, title: query, language, hash });

      const stored = await library.find({ hash: keys.hash, title: keys.title });
      if (stored) {
        return res.json({
          found: true,
          text: stored.text,
          source: 'library',
          exact: stored.via === 'hash' || stored.meta.exact === true,
          release: stored.meta.release
        });
      }

      const providerKeys = resolveKeys(req.body, env);
      if (!providerKeys.openSubtitlesApiKey && !providerKeys.subdlApiKey) {
        return res.json({ found: false, reason: 'no-provider' });
      }
      const search = { query, language, ...fields, hash: null };
      let pick = null;
      if (hash && providerKeys.openSubtitlesApiKey) {
        const exact = await searchOpenSubtitles(fetchImpl, providerKeys, { ...search, hash }).catch(() => []);
        pick = pickBest(exact, language);
      }
      if (!pick) {
        const settled = await Promise.allSettled([
          searchOpenSubtitles(fetchImpl, providerKeys, search),
          searchSubdl(fetchImpl, providerKeys, search)
        ]);
        const results = settled.flatMap((item) => (item.status === 'fulfilled' ? item.value : []));
        pick = pickBest(results, language);
      }
      if (!pick) return res.json({ found: false, reason: 'no-match' });
      const exact = pick.exact === true;
      if (library.providerKnown(pick.provider, pick.id)) {
        // Already downloaded for another title or file: reuse it for free.
        const known = await library.find({ hash: `p:${pick.provider}:${pick.id}` });
        if (known) {
          await library.put({
            text: known.text, keys, source: pick.provider, provider: pick.provider,
            providerId: pick.id, exact, language, release: pick.release
          });
          return res.json({ found: true, text: known.text, source: 'library', exact, release: pick.release });
        }
      }
      if (!library.canDownload({ exact })) {
        return res.json({ found: false, reason: 'daily-limit', candidate: pick });
      }
      const text = pick.provider === 'opensubtitles'
        ? await downloadOpenSubtitles(fetchImpl, providerKeys, pick.id)
        : await downloadSubdl(fetchImpl, pick.id);
      library.recordDownload();
      await library.put({
        text, keys, source: pick.provider, provider: pick.provider, providerId: pick.id,
        exact, language, release: pick.release
      });
      return res.json({ found: true, text, source: pick.provider, exact, release: pick.release });
    } catch (error) {
      fail(res, next, error);
    }
  });

  // Copy the subtitles Jellyfin already has into the library (runs in the
  // background; poll the status route for progress).
  const importer = library ? new JellyfinImporter({ library, fetchImpl }) : null;
  app.post('/api/device/subtitles/import/jellyfin', deviceLimit, async (req, res, next) => {
    try {
      if (!(await authorized(req, res))) return;
      if (!importer) return res.status(400).json({ error: 'The subtitle library is not turned on.' });
      const given = req.body?.jellyfin && typeof req.body.jellyfin === 'object' ? req.body.jellyfin : {};
      res.json(await importer.start({ url: given.url, apiKey: given.apiKey }));
    } catch (error) {
      fail(res, next, error);
    }
  });

  app.post('/api/device/subtitles/import/jellyfin/status', deviceLimit, async (req, res, next) => {
    try {
      if (!(await authorized(req, res))) return;
      res.json(importer ? importer.status() : { running: false, error: 'The subtitle library is not turned on.' });
    } catch (error) {
      next(error);
    }
  });

  app.get('/api/device/subtitles/library', deviceLimit, async (req, res, next) => {
    try {
      if (!(await authorized(req, res))) return;
      if (!library) return res.json({ enabled: false });
      await library.init();
      res.json({ enabled: true, ...library.stats() });
    } catch (error) {
      next(error);
    }
  });
}
