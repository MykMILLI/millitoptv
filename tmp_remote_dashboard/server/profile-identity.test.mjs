import test from 'node:test';
import assert from 'node:assert/strict';
import {
  nextProfileId, findLiveByName, consolidateProfiles, resolveProfile, mergeConfigPayloads, profileNameKey
} from './profile-identity.mjs';

const p = (id, name, extra = {}) => ({ id, name, deleted: false, avatarBase64: null, avatarExtension: null, ...extra });
const household = [p(1, 'Mykal'), p(4, ' mykal '), p(5, 'Rachel'), p(7, 'MYKAL'), p(6, '', { deleted: true })];

test('numbers are handed out once and never reused', () => {
  assert.equal(nextProfileId([]), 1);
  assert.equal(nextProfileId(household), 8);
  assert.equal(nextProfileId([p(3, 'A', { deleted: true })]), 4);
});

test('finds a live profile by name, ignoring case and spaces', () => {
  assert.equal(findLiveByName(household, 'RACHEL').id, 5);
  assert.equal(findLiveByName(household, 'Mykal', 1).id, 4);
  assert.equal(findLiveByName(household, 'Nobody'), null);
  assert.equal(findLiveByName(household, '   '), null);
  assert.equal(profileNameKey('  Mý  Name '), 'mý name');
});

test('duplicates collapse into the lowest number and leave tombstones', () => {
  const { profiles, merges } = consolidateProfiles(household, '2026-12-19T00:00:00Z');
  assert.deepEqual(merges, [{ canonical: 1, duplicates: [4, 7] }]);
  assert.equal(profiles.find(x => x.id === 1).deleted, false);
  assert.deepEqual(profiles.filter(x => x.mergedInto).map(x => [x.id, x.mergedInto, x.deleted]), [[4, 1, true], [7, 1, true]]);
  assert.equal(profiles.find(x => x.id === 5).name, 'Rachel');
  // Running it again changes nothing.
  assert.deepEqual(consolidateProfiles(profiles).merges, []);
});

test('the kept profile inherits a picture a duplicate had', () => {
  const { profiles } = consolidateProfiles([p(1, 'A'), p(2, 'a', { avatarBase64: 'xx', avatarExtension: 'png' })]);
  assert.equal(profiles[0].avatarBase64, 'xx');
});

test('any number of the same person resolves to one place', () => {
  const { profiles } = consolidateProfiles(household);
  assert.deepEqual(resolveProfile(profiles, 4), { canonical: 1, ids: [1, 4, 7] });
  assert.deepEqual(resolveProfile(profiles, 1), { canonical: 1, ids: [1, 4, 7] });
  assert.deepEqual(resolveProfile(profiles, 5), { canonical: 5, ids: [5] });
  assert.deepEqual(resolveProfile(profiles, 99), { canonical: 99, ids: [99] });
  // Before consolidation ran, names still decide.
  assert.equal(resolveProfile(household, 7).canonical, 1);
});

const entry = (id, at) => ({ sourceId: 's', mediaType: 'movie', mediaId: id, watchedAtUtc: at });

test('history stored under different numbers is combined, newest wins', () => {
  const merged = mergeConfigPayloads([
    { updated_at: '2026-12-18T02:00:00Z', payload: { sources: [{ id: 'a' }], tmdbApiKey: 'k', profileState: {
      recentMedia: [entry('x', '2026-12-17T10:00:00Z'), entry('y', '2026-12-17T11:00:00Z')],
      videoProgress: { u: { positionMs: 5, updatedAtUtc: '2026-12-17T10:00:00Z' } } } } },
    { updated_at: '2026-12-19T02:00:00Z', payload: { sources: [], tmdbApiKey: '', profileState: {
      recentMedia: [entry('x', '2026-12-19T01:00:00Z'), entry('z', '2026-12-19T00:00:00Z')],
      videoProgress: { u: { positionMs: 900, updatedAtUtc: '2026-12-19T01:00:00Z' } } } } }
  ]);
  assert.deepEqual(merged.profileState.recentMedia.map(e => e.mediaId), ['x', 'z', 'y']);
  assert.equal(merged.profileState.videoProgress.u.positionMs, 900);
  assert.deepEqual(merged.sources, [{ id: 'a' }]);
  assert.equal(merged.tmdbApiKey, 'k');
  assert.deepEqual(mergeConfigPayloads([]), { sources: [], tmdbApiKey: '', profileState: null });
});
