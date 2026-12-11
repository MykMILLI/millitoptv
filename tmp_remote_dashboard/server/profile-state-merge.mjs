// Server-side counterpart of lib/services/sync_merge.dart.
//
// Each device uploads a whole profile snapshot. Before storing it, the server
// folds it into the stored copy with these rules so that a stale or
// concurrent upload can never erase newer data:
//   * watch history: per title the most recently watched entry wins
//   * playback positions: per item the newest updatedAtUtc wins
//   * theme: the most recently chosen one wins (visualThemeUpdatedAtUtc)
// Everything else in the snapshot is last-writer-wins as before.

const EPOCH = 0;

function ms(value) {
  if (value == null) return null;
  const t = Date.parse(String(value));
  return Number.isFinite(t) ? t : null;
}

export function isNewer(remote, local) {
  const r = ms(remote);
  if (r == null) return false;
  const l = ms(local);
  return l == null || r > l;
}

function isObject(value) {
  return value && typeof value === 'object' && !Array.isArray(value);
}

function recentKey(entry) {
  return `${entry.sourceId}|${entry.mediaType}|${entry.mediaId}`;
}

export function mergeRemoved(a, b, limit = 300) {
  const out = {};
  for (const source of [a, b]) {
    if (!isObject(source)) continue;
    for (const [key, value] of Object.entries(source)) {
      const t = ms(value);
      if (t == null) continue;
      if (out[key] == null || t > ms(out[key])) {
        out[key] = new Date(t).toISOString();
      }
    }
  }
  const entries = Object.entries(out);
  if (entries.length <= limit) return out;
  entries.sort((x, y) => (ms(y[1]) ?? EPOCH) - (ms(x[1]) ?? EPOCH));
  return Object.fromEntries(entries.slice(0, limit));
}

export function mergeRecentMedia(stored, incoming, removed = {}, limit = 80) {
  const byKey = new Map();
  for (const list of [stored, incoming]) {
    if (!Array.isArray(list)) continue;
    for (const entry of list) {
      if (!isObject(entry)) continue;
      const key = recentKey(entry);
      if (removed[key] != null && !isNewer(entry.watchedAtUtc, removed[key])) {
        continue;
      }
      const current = byKey.get(key);
      if (!current || isNewer(entry.watchedAtUtc, current.watchedAtUtc)) {
        byKey.set(key, entry);
      }
    }
  }
  return [...byKey.values()]
    .sort((a, b) => (ms(b.watchedAtUtc) ?? EPOCH) - (ms(a.watchedAtUtc) ?? EPOCH))
    .slice(0, limit);
}

export function mergeStampedMaps(stored, incoming, limit = 1000) {
  const out = {};
  for (const source of [stored, incoming]) {
    if (!isObject(source)) continue;
    for (const [key, value] of Object.entries(source)) {
      if (!isObject(value)) continue;
      if (out[key] == null || isNewer(value.updatedAtUtc, out[key].updatedAtUtc)) {
        out[key] = value;
      }
    }
  }
  const entries = Object.entries(out);
  if (entries.length <= limit) return out;
  entries.sort(
    (x, y) => (ms(y[1].updatedAtUtc) ?? EPOCH) - (ms(x[1].updatedAtUtc) ?? EPOCH)
  );
  return Object.fromEntries(entries.slice(0, limit));
}

/** Folds [incoming] into [stored] and returns the state to store. */
export function mergeProfileState(stored, incoming) {
  if (!isObject(incoming)) return incoming;
  if (!isObject(stored)) return incoming;
  const merged = { ...incoming };

  const removed = mergeRemoved(stored.recentMediaRemoved, incoming.recentMediaRemoved);
  merged.recentMediaRemoved = removed;
  merged.recentMedia = mergeRecentMedia(stored.recentMedia, incoming.recentMedia, removed);
  merged.libraryPlayback = mergeStampedMaps(stored.libraryPlayback, incoming.libraryPlayback);
  merged.videoProgress = mergeStampedMaps(stored.videoProgress, incoming.videoProgress);

  // Theme: keep the stored one unless the upload was chosen later. An upload
  // with no stamp (an older app) can't override a stamped choice.
  if (stored.visualTheme != null) {
    const incomingWins =
      incoming.visualThemeUpdatedAtUtc != null
        ? isNewer(incoming.visualThemeUpdatedAtUtc, stored.visualThemeUpdatedAtUtc)
        : stored.visualThemeUpdatedAtUtc == null;
    if (!incomingWins && incoming.visualTheme !== stored.visualTheme) {
      merged.visualTheme = stored.visualTheme;
      if (stored.visualThemeUpdatedAtUtc != null) {
        merged.visualThemeUpdatedAtUtc = stored.visualThemeUpdatedAtUtc;
      }
    }
  }
  return merged;
}
