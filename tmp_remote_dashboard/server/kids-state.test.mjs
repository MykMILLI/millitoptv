import test from 'node:test';
import assert from 'node:assert/strict';

import { parseKidsState, newerKids } from './kids-state.mjs';

test('a Kids setup is cleaned into a fixed shape', () => {
  const kids = parseKidsState({
    profileId: '7', sourceProfileId: 4, config: { title: 'Avery & Harley' },
    turn: { current: 'a' }, updatedAtUtc: '2026-12-19T12:00:00Z', extra: 'x',
  });
  assert.deepEqual(kids, {
    profileId: 7, sourceProfileId: 4, config: { title: 'Avery & Harley' },
    turn: { current: 'a' }, updatedAtUtc: '2026-12-19T12:00:00.000Z',
  });
});

test('removing the Kids profile is a normal update', () => {
  const kids = parseKidsState({ profileId: null, updatedAtUtc: '2026-12-19T12:00:00Z' });
  assert.equal(kids.profileId, null);
  assert.equal(kids.config, null);
});

test('bad values are refused or dropped', () => {
  assert.throws(() => parseKidsState('nope'));
  assert.throws(() => parseKidsState({ config: [] }));
  assert.throws(() => parseKidsState({ config: { big: 'x'.repeat(30000) } }));
  assert.equal(parseKidsState({ profileId: -3 }).profileId, null);
});

test('the newer version wins and the stored one wins a tie', () => {
  const old = { profileId: 7, updatedAtUtc: '2026-12-19T10:00:00.000Z' };
  const next = { profileId: null, updatedAtUtc: '2026-12-19T11:00:00.000Z' };
  assert.equal(newerKids(old, next), next);
  assert.equal(newerKids(next, old), next);
  assert.equal(newerKids(old, { ...old, profileId: 9 }), old);
  assert.equal(newerKids(null, old), old);
});
