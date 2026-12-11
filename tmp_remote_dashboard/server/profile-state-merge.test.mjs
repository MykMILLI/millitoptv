import assert from 'node:assert/strict';
import test from 'node:test';
import { mergeProfileState, mergeRecentMedia } from './profile-state-merge.mjs';

const ep = (id, at, url) => ({
  sourceId: 's', mediaType: 'series', mediaId: 'show', title: 'Show',
  subtitle: `E${id}`, streamUrl: url, watchedAtUtc: at
});

test('newest watched episode wins per title regardless of upload order', () => {
  const pc = [ep(5, '2026-12-10T20:00:00Z', 'u5')];
  const tablet = [ep(3, '2026-12-09T20:00:00Z', 'u3')];
  assert.equal(mergeRecentMedia(tablet, pc)[0].streamUrl, 'u5');
  assert.equal(mergeRecentMedia(pc, tablet)[0].streamUrl, 'u5');
});

test('a stale upload cannot erase newer history or other titles', () => {
  const stored = { recentMedia: [ep(5, '2026-12-10T20:00:00Z', 'u5'),
    { sourceId: 's', mediaType: 'movie', mediaId: 'm', title: 'M', watchedAtUtc: '2026-12-10T10:00:00Z' }] };
  const stale = { recentMedia: [ep(3, '2026-12-09T20:00:00Z', 'u3')] };
  const out = mergeProfileState(stored, stale);
  assert.equal(out.recentMedia.length, 2);
  assert.equal(out.recentMedia[0].streamUrl, 'u5');
});

test('removed titles stay removed until watched again', () => {
  const stored = { recentMedia: [ep(1, '2026-12-01T00:00:00Z', 'u1')] };
  const incoming = { recentMedia: [], recentMediaRemoved: { 's|series|show': '2026-12-02T00:00:00Z' } };
  assert.equal(mergeProfileState(stored, incoming).recentMedia.length, 0);
  const again = { recentMedia: [ep(2, '2026-12-03T00:00:00Z', 'u2')], recentMediaRemoved: incoming.recentMediaRemoved };
  assert.equal(mergeProfileState(stored, again).recentMedia[0].streamUrl, 'u2');
});

test('playback positions merge per item, newest wins', () => {
  const stored = { videoProgress: { a: { positionMs: 900, updatedAtUtc: '2026-12-10T20:00:00Z' }, b: { positionMs: 1, updatedAtUtc: '2026-12-10T01:00:00Z' } } };
  const incoming = { videoProgress: { a: { positionMs: 100, updatedAtUtc: '2026-12-10T19:00:00Z' }, b: { positionMs: 7, updatedAtUtc: '2026-12-10T02:00:00Z' } } };
  const out = mergeProfileState(stored, incoming).videoProgress;
  assert.equal(out.a.positionMs, 900);
  assert.equal(out.b.positionMs, 7);
});

test('the most recently chosen theme wins', () => {
  const stored = { visualTheme: 'midnight', visualThemeUpdatedAtUtc: '2026-12-10T20:00:00Z' };
  const older = { visualTheme: 'sunrise', visualThemeUpdatedAtUtc: '2026-12-09T20:00:00Z' };
  assert.equal(mergeProfileState(stored, older).visualTheme, 'midnight');
  const newer = { visualTheme: 'forest', visualThemeUpdatedAtUtc: '2026-12-11T08:00:00Z' };
  assert.equal(mergeProfileState(stored, newer).visualTheme, 'forest');
});

test('an unstamped upload cannot override a stamped theme', () => {
  const stored = { visualTheme: 'midnight', visualThemeUpdatedAtUtc: '2026-12-10T20:00:00Z' };
  assert.equal(mergeProfileState(stored, { visualTheme: 'old' }).visualTheme, 'midnight');
});

test('first upload and null state pass through', () => {
  assert.deepEqual(mergeProfileState(null, { visualTheme: 'a' }), { visualTheme: 'a' });
  assert.equal(mergeProfileState({ a: 1 }, null), null);
});
