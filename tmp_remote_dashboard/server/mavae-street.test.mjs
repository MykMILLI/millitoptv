import assert from 'node:assert/strict';
import test from 'node:test';
import { slangGloss, spokenSlang, streetSection } from './mavae-street.mjs';

test('she talks differently to a child than to a grown-up', () => {
  assert.match(streetSection('adult'), /grown-up/);
  assert.match(streetSection('adult'), /Mild swearing only if they swear first/);
  assert.match(streetSection('child'), /No swearing at all/);
  assert.doesNotMatch(streetSection('child'), /Mild swearing/);
  assert.match(streetSection('anything else'), /keep the slang light and clean/);
  assert.match(streetSection('extended family'), /clean language/);
});

test('every register says slang is seasoning and to write it as it is spoken', () => {
  for (const kind of ['adult', 'child', 'extended family', 'x']) {
    const s = streetSection(kind);
    assert.match(s, /seasoning, not the meal/);
    assert.match(s, /"for real", "not gonna lie"/);
    assert.match(s, /never use a slur|never use a slur, ever/);
  }
});

test('slang in a message is explained, and ordinary words are left alone', () => {
  const g = slangGloss("no cap, that song slaps and I'm lowkey tired");
  assert.match(g, /"no cap" = not lying/); assert.match(g, /"slaps" = really good/); assert.match(g, /"lowkey" = kind of/);
  assert.equal(slangGloss('Please add milk to the list'), '');
  assert.equal(slangGloss('the capital of Ohio'), '');
  assert.match(slangGloss('that was a W'), /"w" = a win/);
  assert.equal(slangGloss('a lot of w and l in my notes'), '');
  assert.equal(slangGloss(undefined), '');
});

test('at most six terms are explained', () => {
  const g = slangGloss('no cap bet fr ngl lowkey highkey fam bruh sus mid');
  assert.equal((g.match(/" = /g) ?? []).length, 6);
});

test('texting shorthand becomes words her voice can say', () => {
  assert.equal(spokenSlang('ngl that was fire fr'), 'not gonna lie that was fire for real');
  assert.equal(spokenSlang('idk, tbh. Call me rn w/ the news'), "I don't know, to be honest. Call me right now with the news");
  assert.equal(spokenSlang('Frank went home'), 'Frank went home');
});
