import test from 'node:test';
import assert from 'node:assert/strict';
import { sameProfileIds, mergeConfigPayloads, profileNameKey } from './profile-identity.mjs';

const profiles = [
  { id: 1, name: 'Mykal', deleted: false },
  { id: 4, name: ' mykal ', deleted: false },
  { id: 5, name: 'Rachel', deleted: false },
  { id: 7, name: 'MYKAL', deleted: false },
  { id: 6, name: 'Mykal', deleted: true }
];

test('profiles with the same name are one person', () => {
  assert.deepEqual(sameProfileIds(profiles, 4), [1, 4, 7]);
  assert.deepEqual(sameProfileIds(profiles, 1), [1, 4, 7]);
  assert.deepEqual(sameProfileIds(profiles, 5), [5]);
});

test('an unknown or nameless profile stands alone', () => {
  assert.deepEqual(sameProfileIds(profiles, 99), [99]);
  assert.deepEqual(sameProfileIds([{ id: 2, name: '   ' }], 2), [2]);
  assert.deepEqual(sameProfileIds(undefined, 3), [3]);
  assert.equal(profileNameKey('  Mý  Name '), 'mý name');
});

const entry = (id, at) => ({ sourceId: 's', mediaType: 'movie', mediaId: id, watchedAtUtc: at });

test('history stored under different numbers is combined, newest per title wins', () => {
  const rows = [
    { updated_at: '2026-12-18T02:00:00Z', payload: { sources: [{ id: 'a' }], tmdbApiKey: 'k', profileState: {
      recentMedia: [entry('x', '2026-12-17T10:00:00Z'), entry('y', '2026-12-17T11:00:00Z')],
      videoProgress: { u: { positionMs: 5, updatedAtUtc: '2026-12-17T10:00:00Z' } } } } },
    { updated_at: '2026-12-19T02:00:00Z', payload: { sources: [], tmdbApiKey: '', profileState: {
      recentMedia: [entry('x', '2026-12-19T01:00:00Z'), entry('z', '2026-12-19T00:00:00Z')],
      videoProgress: { u: { positionMs: 900, updatedAtUtc: '2026-12-19T01:00:00Z' } } } } }
  ];
  const merged = mergeConfigPayloads(rows);
  assert.deepEqual(merged.profileState.recentMedia.map(e => e.mediaId), ['x', 'z', 'y']);
  assert.equal(merged.profileState.recentMedia[0].watchedAtUtc, '2026-12-19T01:00:00Z');
  assert.equal(merged.profileState.videoProgress.u.positionMs, 900);
  assert.deepEqual(merged.sources, [{ id: 'a' }]);
  assert.equal(merged.tmdbApiKey, 'k');
});

test('no rows gives an empty config', () => {
  assert.deepEqual(mergeConfigPayloads([]), { sources: [], tmdbApiKey: '', profileState: null });
});
