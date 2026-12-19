// One person, one profile number, for the whole household.
//
// The server is the only place that hands out profile numbers, so "Mykal" is
// the same number on every device and under every login of the household.
// Profile numbers are never reused. If older apps already created the same
// person under several numbers, the lowest number is kept, the others become
// tombstones that point at it (`mergedInto`), and everything stored under them
// is folded into it.

import { mergeProfileState } from './profile-state-merge.mjs';

export const profileNameKey = name =>
  String(name ?? '').normalize('NFKC').trim().replace(/\s+/g, ' ').toLowerCase();

const live = list => (Array.isArray(list) ? list : []).filter(p => p && !p.deleted && profileNameKey(p.name));

/** The next unused number. Deleted and merged numbers count as used. */
export function nextProfileId(profiles) {
  const used = (Array.isArray(profiles) ? profiles : []).map(p => Number(p?.id) || 0);
  return Math.max(0, ...used) + 1;
}

/** The live profile with this name, if any. */
export function findLiveByName(profiles, name, exceptId = null) {
  const key = profileNameKey(name);
  if (!key) return null;
  return live(profiles).find(p => p.id !== exceptId && profileNameKey(p.name) === key) ?? null;
}

/**
 * Collapses live profiles that share a name into the lowest number. Returns the
 * new list (the others become tombstones with `mergedInto`) and what was merged.
 */
export function consolidateProfiles(profiles, now = new Date().toISOString()) {
  const list = (Array.isArray(profiles) ? profiles : []).map(p => ({ ...p }));
  const groups = new Map();
  for (const profile of live(list)) {
    const key = profileNameKey(profile.name);
    groups.set(key, [...(groups.get(key) ?? []), profile]);
  }
  const merges = [];
  for (const group of groups.values()) {
    if (group.length < 2) continue;
    group.sort((a, b) => a.id - b.id);
    const [keep, ...dups] = group;
    for (const dup of dups) {
      if (!keep.avatarBase64 && dup.avatarBase64) {
        keep.avatarBase64 = dup.avatarBase64;
        keep.avatarExtension = dup.avatarExtension ?? null;
      }
      Object.assign(dup, {
        name: '', deleted: true, mergedInto: keep.id,
        avatarBase64: null, avatarExtension: null, updatedAtUtc: now
      });
    }
    merges.push({ canonical: keep.id, duplicates: dups.map(d => d.id) });
  }
  return { profiles: list.sort((a, b) => a.id - b.id), merges };
}

/**
 * Which stored numbers hold this person's data: `canonical` is where writes go;
 * `ids` is every number whose stored data must be read with it (canonical first).
 * An older app that still uses a merged number is sent to its canonical one.
 */
export function resolveProfile(profiles, profileId) {
  const list = Array.isArray(profiles) ? profiles : [];
  const me = list.find(p => p?.id === profileId);
  let canonical = profileId;
  if (me?.mergedInto) canonical = me.mergedInto;
  else if (me && !me.deleted) {
    const same = live(list).filter(p => profileNameKey(p.name) === profileNameKey(me.name)).map(p => p.id);
    if (same.length) canonical = Math.min(...same);
  }
  const ids = new Set([canonical, profileId]);
  for (const p of list) {
    if (p?.mergedInto === canonical) ids.add(p.id);
  }
  const rest = [...ids].filter(id => id !== canonical).sort((a, b) => a - b);
  return { canonical, ids: [canonical, ...rest] };
}

/**
 * Folds stored config rows ({ payload, updated_at }) into one config: the
 * profile state oldest to newest, sources and the TMDB key from the newest row
 * that has them.
 */
export function mergeConfigPayloads(rows) {
  const ordered = [...(Array.isArray(rows) ? rows : [])]
    .filter(row => row?.payload && typeof row.payload === 'object')
    .sort((a, b) => new Date(a.updated_at).getTime() - new Date(b.updated_at).getTime());
  let profileState = null;
  let sources = [];
  let tmdbApiKey = '';
  for (const { payload } of ordered) {
    if (payload.profileState && typeof payload.profileState === 'object') {
      profileState = profileState === null
        ? payload.profileState
        : mergeProfileState(profileState, payload.profileState);
    }
    if (Array.isArray(payload.sources) && payload.sources.length) sources = payload.sources;
    if (typeof payload.tmdbApiKey === 'string' && payload.tmdbApiKey.trim()) tmdbApiKey = payload.tmdbApiKey;
  }
  return { sources, tmdbApiKey, profileState };
}
