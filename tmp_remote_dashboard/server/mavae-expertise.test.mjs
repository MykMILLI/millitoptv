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

import { MAVAE_SKILLS, skillsFor } from './mavae-expertise.mjs';

test('each profession switches on by its own words, and when she is asked for it by name', () => {
  assert.match(skillsFor('can you review this vendor contract for termination and liability clauses'), /Lawyer\./);
  assert.match(skillsFor('what will the carrier ask on the cyber insurance questionnaire'), /Underwriter\./);
  assert.match(skillsFor('can you proofread this email and make the tone clearer'), /English teacher\./);
  assert.match(skillsFor('help me with the negotiation strategy for the renewal'), /Business executive\./);
  assert.match(skillsFor('reschedule my agenda and draft the follow-up email'), /Executive assistant\./);
  assert.match(skillsFor('as my lawyer, what should I watch for?'), /Lawyer\./);
  assert.match(skillsFor('act as my underwriter'), /Underwriter\./);
});

test('family chat gets nothing extra, and a short follow-up stays in the topic', () => {
  assert.equal(skillsFor('add milk to the shopping list'), '');
  assert.equal(skillsFor('Avery got a gold star today!'), '');
  assert.match(skillsFor('and the exit cost?', [{ role: 'user', text: 'review the contract termination terms' }]), /Lawyer\./);
  assert.equal(skillsFor('and the exit cost?', [{ role: 'user', text: 'what is for dinner' }]), '');
});

test('the legal skill is honest about what she is, and none run past three at once', () => {
  assert.match(MAVAE_SKILLS.lawyer.text, /not their licensed attorney/);
  assert.match(MAVAE_SKILLS.lawyer.text, /Never invent a statute/);
  assert.match(MAVAE_SKILLS.underwriter.text, /do not bind or quote/);
  const many = skillsFor('contract insurance proofread strategy schedule');
  assert.ok((many.match(/more than thirty years/g) || []).length <= 3);
  for (const s of Object.values(MAVAE_SKILLS)) assert.match(s.text, /thirty years/);
});
