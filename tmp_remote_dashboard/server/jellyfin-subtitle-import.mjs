// Copies the subtitles Jellyfin already has into the household subtitle
// library, so nothing has to be downloaded again.
//
// Reads only titles and text subtitle tracks (embedded or sidecar files) with
// the Jellyfin API key the viewer gives; nothing is written to Jellyfin. A
// subtitle is filed under its title / season / episode, and an entry that is
// already in the library is never replaced. Safe to run again at any time.
import { libraryKeys } from './subtitle-library.mjs';

const MAX_TEXT = 5 * 1024 * 1024;
const PAGE = 100;

const LANGUAGES = {
  eng: 'en', spa: 'es', fre: 'fr', fra: 'fr', ger: 'de', deu: 'de', ita: 'it', por: 'pt', rus: 'ru',
  jpn: 'ja', kor: 'ko', chi: 'zh', zho: 'zh', ara: 'ar', hin: 'hi', dut: 'nl', nld: 'nl', pol: 'pl',
  swe: 'sv', nor: 'no', dan: 'da', fin: 'fi', tur: 'tr', heb: 'he', gre: 'el', ell: 'el', cze: 'cs',
  ces: 'cs', hun: 'hu', rum: 'ro', ron: 'ro', ukr: 'uk', vie: 'vi', tha: 'th', ind: 'id',
};

export class ImportError extends Error {
  constructor(message, status = 400) {
    super(message);
    this.status = status;
  }
}

export function languageTwo(code) {
  const value = String(code ?? '').trim().toLowerCase();
  if (!value || value === 'und') return '';
  if (value.length === 2) return value;
  return LANGUAGES[value] ?? '';
}

/** The Jellyfin base address, or an error saying what is wrong with it. */
export function normalizeBase(input) {
  let text = String(input ?? '').trim();
  if (!text) throw new ImportError('Enter your Jellyfin address, for example http://192.168.1.208:8096');
  if (!/^https?:\/\//i.test(text)) text = `http://${text}`;
  let url;
  try {
    url = new URL(text);
  } catch {
    throw new ImportError('That Jellyfin address is not valid.');
  }
  if (url.username || url.password) throw new ImportError('Leave the login out of the address; use the API key.');
  if (/^169\.254\./.test(url.hostname) || url.hostname === 'metadata.google.internal') {
    throw new ImportError('That address is not allowed.');
  }
  return `${url.protocol}//${url.host}${url.pathname.replace(/\/+$/, '')}`;
}

function hearingImpaired(stream) {
  return stream.IsHearingImpaired === true
    || /\b(sdh|hearing|hi|cc)\b/i.test(`${stream.Title ?? ''} ${stream.DisplayTitle ?? ''}`);
}

/** One text subtitle per language for an item: plain over SDH, default over the rest. */
export function chooseTracks(streams) {
  const text = (Array.isArray(streams) ? streams : []).filter((stream) => (
    stream?.Type === 'Subtitle' && stream.IsTextSubtitleStream !== false && stream.IsForced !== true
    && Number.isInteger(stream.Index)
  ));
  const byLanguage = new Map();
  for (const stream of text) {
    const language = languageTwo(stream.Language);
    if (!language) continue;
    const score = (hearingImpaired(stream) ? 0 : 2) + (stream.IsDefault ? 1 : 0);
    const current = byLanguage.get(language);
    if (!current || score > current.score) byLanguage.set(language, { stream, language, score });
  }
  return [...byLanguage.values()];
}

/** The library keys a Jellyfin item's subtitle is filed under, or null if it cannot be named. */
export function itemKeys(item, language) {
  if (item.Type === 'Episode') {
    if (!item.SeriesName || !item.IndexNumber) return null;
    return libraryKeys({
      title: item.SeriesName, season: item.ParentIndexNumber ?? 1, episode: item.IndexNumber, language,
    });
  }
  if (!item.Name) return null;
  return libraryKeys({ title: item.Name, year: item.ProductionYear ?? 0, language });
}

export class JellyfinImporter {
  constructor({ library, fetchImpl = fetch, log = () => {}, concurrency = 3 }) {
    this.library = library;
    this.fetchImpl = fetchImpl;
    this.log = log;
    this.concurrency = concurrency;
    this.state = { running: false, error: '', total: 0, scanned: 0, imported: 0, skipped: 0, failed: 0, finishedAt: null };
  }

  status() {
    return { ...this.state };
  }

  /** Starts the import in the background; returns at once. */
  async start({ url, apiKey }) {
    if (this.state.running) return this.status();
    const base = normalizeBase(url);
    const key = String(apiKey ?? '').trim();
    if (!key) throw new ImportError('Enter your Jellyfin API key.');
    // Check the address and key before going to the background.
    const probe = await this.get(base, key, '/Items?IncludeItemTypes=Movie,Episode&Recursive=true&Limit=1');
    this.state = {
      running: true, error: '', total: Number(probe?.TotalRecordCount) || 0,
      scanned: 0, imported: 0, skipped: 0, failed: 0, finishedAt: null,
    };
    void this.run(base, key).catch((error) => {
      this.state.error = error?.message || 'The import stopped.';
    }).finally(() => {
      this.state.running = false;
      this.state.finishedAt = new Date().toISOString();
    });
    return this.status();
  }

  async request(base, key, path, accept) {
    let response;
    try {
      response = await this.fetchImpl(`${base}${path}`, {
        headers: { 'X-Emby-Token': key, accept, 'user-agent': 'MillitopTV v2.1' },
        signal: AbortSignal.timeout(30000),
      });
    } catch {
      throw new ImportError(`The dashboard could not reach Jellyfin at ${base}. Check the address and that the server is on.`, 502);
    }
    if (response.status === 401 || response.status === 403) {
      throw new ImportError('Jellyfin rejected the API key. Create a new one in Jellyfin: Dashboard, API Keys.', 400);
    }
    if (!response.ok) throw new ImportError(`Jellyfin answered HTTP ${response.status}.`, 502);
    return response;
  }

  async get(base, key, path) {
    return (await this.request(base, key, path, 'application/json')).json();
  }

  async run(base, key) {
    await this.library.init();
    for (let start = 0; start < this.state.total || start === 0; start += PAGE) {
      const page = await this.get(
        base, key,
        `/Items?IncludeItemTypes=Movie,Episode&Recursive=true&Fields=MediaSources,MediaStreams,ProductionYear`
        + `&SortBy=SortName&StartIndex=${start}&Limit=${PAGE}`
      );
      const items = Array.isArray(page?.Items) ? page.Items : [];
      if (!items.length) break;
      this.state.total = Number(page.TotalRecordCount) || this.state.total;
      const queue = [...items];
      const workers = Array.from({ length: this.concurrency }, async () => {
        while (queue.length) {
          const item = queue.shift();
          try {
            await this.importItem(base, key, item);
          } catch (error) {
            this.state.failed += 1;
            this.log(`jellyfin import: ${item?.Name ?? '?'}: ${error?.message}`);
            if (error instanceof ImportError && error.status === 400) throw error;
          }
          this.state.scanned += 1;
        }
      });
      await Promise.all(workers);
    }
  }

  async importItem(base, key, item) {
    const source = Array.isArray(item.MediaSources) ? item.MediaSources[0] : null;
    const tracks = chooseTracks(source?.MediaStreams ?? item.MediaStreams);
    for (const { stream, language } of tracks) {
      const keys = itemKeys(item, language);
      const providerId = `${item.Id}:${stream.Index}`;
      if (!keys?.title) { this.state.skipped += 1; continue; }
      await this.library.init();
      if (this.library.keys.has(keys.title) || this.library.providerKnown('jellyfin', providerId)) {
        this.state.skipped += 1;
        continue;
      }
      const sourceId = source?.Id ?? item.Id;
      const response = await this.request(
        base, key, `/Videos/${item.Id}/${sourceId}/Subtitles/${stream.Index}/0/Stream.srt`, '*/*'
      );
      const bytes = Buffer.from(await response.arrayBuffer());
      if (!bytes.length || bytes.length > MAX_TEXT) { this.state.skipped += 1; continue; }
      let text;
      try {
        text = new TextDecoder('utf-8', { fatal: true }).decode(bytes).replace(/^﻿/, '');
      } catch {
        text = new TextDecoder('windows-1252').decode(bytes);
      }
      const stored = await this.library.put({
        text, keys: { title: keys.title }, source: 'jellyfin', provider: 'jellyfin', providerId,
        exact: false, language, release: `Jellyfin · ${stream.DisplayTitle || stream.Language || language}`,
      });
      if (stored) this.state.imported += 1;
      else this.state.skipped += 1;
    }
  }
}

/**
 * Runs the import by itself: shortly after the dashboard starts and then every
 * few hours, so new Jellyfin subtitles reach the library with nobody pressing
 * anything. The address and key come from the app-wide settings
 * (JELLYFIN_URL, JELLYFIN_API_KEY); with none set it does nothing.
 */
export function startJellyfinSchedule({
  importer, getSettings, intervalMs = 6 * 60 * 60 * 1000, firstDelayMs = 60 * 1000, log = () => {},
}) {
  const run = async () => {
    try {
      const settings = await getSettings();
      if (!settings.JELLYFIN_URL || !settings.JELLYFIN_API_KEY) return false;
      await importer.start({ url: settings.JELLYFIN_URL, apiKey: settings.JELLYFIN_API_KEY });
      return true;
    } catch (error) {
      log(`jellyfin subtitle import: ${error?.message ?? error}`);
      return false;
    }
  };
  const first = setTimeout(() => { void run(); }, firstDelayMs);
  const every = setInterval(() => { void run(); }, intervalMs);
  first.unref?.();
  every.unref?.();
  return { runNow: run, stop: () => { clearTimeout(first); clearInterval(every); } };
}
