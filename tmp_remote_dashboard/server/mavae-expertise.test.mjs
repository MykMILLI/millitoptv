import test from 'node:test';
import assert from 'node:assert/strict';
import { isWorkTalk, MAVAE_EXPERTISE } from './mavae-expertise.mjs';

test('work, IT and money talk switches expertise on', () => {
  assert.ok(isWorkTalk('Can you check the Locust server migration plan?'));
  assert.ok(isWorkTalk('what is 15% of $4,200'));
  assert.ok(isWorkTalk('and for three years?', [{ role: 'user', text: 'the CDW quote renewal' }]));
});

test('family talk does not', () => {
  assert.ok(!isWorkTalk('add milk to the shopping list'));
  assert.ok(!isWorkTalk('Avery got a gold star today!'));
  assert.ok(!isWorkTalk('and for three years?', [{ role: 'user', text: 'what is for dinner' }]));
});

test('expertise teaches the key habits', () => {
  for (const must of ['calculate tool', 'one-time and recurring', 'owner and a date', 'question that changes the answer', 'thirty years']) {
    assert.ok(MAVAE_EXPERTISE.includes(must), must);
  }
});
