// One person, one history.
//
// Each device numbers the profiles it creates itself, so the same person
// ("Mykal") can end up as profile 1 on one device and profile 4 on another,
// and each number gets its own watch history. The server therefore treats
// profiles of one household that have the same name as the same person: their
// stored state is folded together on every read and write, newest wins per
// item, and writes go to the lowest number.

import { mergeProfileState } from './profile-state-merge.mjs';

export const profileNameKey = name =>
  String(name ?? '').normalize('NFKC').trim().replace(/\s+/g, ' ').toLowerCase();

/** Ids (lowest first) of every live profile that is the same person as [profileId]. */
export function sameProfileIds(profiles, profileId) {
  const list = Array.isArray(profiles) ? profiles.filter(p => p && !p.deleted) : [];
  const me = list.find(p => p.id === profileId);
  const key = me ? profileNameKey(me.name) : '';
  if (!key) return [profileId];
  const ids = new Set(list.filter(p => profileNameKey(p.name) === key).map(p => p.id));
  ids.add(profileId);
  return [...ids].sort((a, b) => a - b);
}

/**
 * Folds stored config rows ({ payload, updated_at }) into one config:
 * the profile state is merged oldest to newest (so the newest wins where the
 * merge rules say last writer), sources and the TMDB key come from the newest
 * row that has them.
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
