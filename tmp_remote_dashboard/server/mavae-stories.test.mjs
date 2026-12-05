import test from 'node:test';
import assert from 'node:assert/strict';
import { scriptedModel } from './mavae-study-model.mjs';
import {
  NARRATOR_VOICE, answerStoryQuestion, bookSegments, castVoices, parseSegments, partsFor, planStory, speakable, spokenMood, writePart
} from './mavae-stories.mjs';

test('story length decides how many parts she writes (a few minutes to about an hour)', () => {
  assert.equal(partsFor(3), 1);
  assert.equal(partsFor(10), 3);
  assert.equal(partsFor(60), 16);
  assert.equal(partsFor(500), 16, 'capped at an hour');
});

test('every character gets a distinct voice that suits them, never the narrator\'s', () => {
  const cast = castVoices([
    { name: 'Fox', voice_type: 'boy' }, { name: 'Owl', voice_type: 'woman' },
    { name: 'Bear', voice_type: 'creature' }, { name: 'fox', voice_type: 'girl' }, { name: 'Queen', voice_type: 'nonsense' }
  ]);
  assert.deepEqual(cast.map(c => c.name), ['Fox', 'Owl', 'Bear', 'Queen']);
  const voices = cast.map(c => c.voice);
  assert.equal(new Set(voices).size, voices.length);
  assert.ok(!voices.includes(NARRATOR_VOICE));
  assert.match(cast[0].voice, /^am_(puck|echo|liam)$/);
});

test('planning asks for one beat per part and keeps the cast', async () => {
  const model = scriptedModel([{
    title: 'Pip and the Moon Lantern', kind: 'original', setting: 'A sleepy harbor town', moral: 'Ask for help',
    characters: [{ name: 'Pip', voice_type: 'girl', description: 'a curious mouse' }, { name: 'Grandpa Gull', voice_type: 'man', description: 'kind old gull' }],
    beats: ['Pip finds a lantern.', 'The lantern goes dark.', 'Grandpa Gull helps.', 'extra beat dropped']
  }]);
  const bible = await planStory(model, { prompt: 'a mouse and a lantern', minutes: 10, listener: 'Avery' });
  assert.equal(bible.beats.length, 3);
  assert.equal(bible.cast.length, 2);
  assert.match(model.calls[0].prompt, /exactly 3 beats/);
  assert.match(model.calls[0].prompt, /Avery/);
  assert.match(model.calls[0].system, /public domain/);
});

test('a modern copyrighted book becomes an original story in its spirit', async () => {
  const model = scriptedModel([{ title: 'A Very Hungry Snail', kind: 'inspired', note: 'Written in the spirit of the book you named.',
    setting: 'A garden', characters: [], beats: ['The snail eats.'] }]);
  const bible = await planStory(model, { prompt: 'read me The Very Hungry Caterpillar', minutes: 3 });
  assert.equal(bible.kind, 'original');
  assert.equal(bible.inspired, true);
  assert.match(bible.note, /spirit/);
});

test('a written part becomes voiced segments plus a running summary', async () => {
  const cast = castVoices([{ name: 'Pip', voice_type: 'girl' }]);
  const bible = { title: 'T', setting: 's', audience: 'kids', cast, beats: ['a', 'b'] };
  const model = scriptedModel(['[Narrator|gentle] The night was soft.\n[Pip|excited] "Hello, moon!"\n[Pip|excited] It glows.\n[Stranger] Who goes there?\nSUMMARY: Pip greets the moon.']);
  const part = await writePart(model, bible, 0);
  assert.deepEqual(part.segments.map(s => s.speaker), ['Narrator', 'Pip', 'Narrator']);
  assert.deepEqual(part.segments.map(s => s.mood), ['gentle', 'excited', 'warm']);
  assert.match(model.calls[0].prompt, /\[Name\|excited\]/);
  assert.equal(part.segments[1].text, 'Hello, moon! It glows.');
  assert.equal(part.segments[1].voice, cast[0].voice);
  assert.equal(part.segments[0].voice, NARRATOR_VOICE);
  assert.equal(part.summary, 'Pip greets the moon.');
  assert.match(model.calls[0].prompt, /part 1 of 2/);
});

test('*actions* in a character\'s line are narrated, not spoken in their voice', () => {
  const cast = castVoices([{ name: 'Finn', voice_type: 'boy' }]);
  const segments = parseSegments('[Finn] *snorts loudly, then sneezes* Oh! Hello there. **yawns**\n[Narrator] The *stars* shone.', cast);
  assert.deepEqual(segments.map(s => [s.speaker, s.text]), [
    ['Narrator', 'Finn snorts loudly, then sneezes.'],
    ['Finn', 'Oh! Hello there.'],
    ['Narrator', 'Finn yawns. The stars shone.']
  ]);
  // Whispered or emphasised words in asterisks are still the character speaking.
  const counting = parseSegments('[Finn|sleepy] *Hmm... one... two... three...*', cast);
  assert.deepEqual(counting.map(s => [s.speaker, s.text]), [['Finn', 'Hmm... one... two... three...']]);
});

test('reading a book aloud gives quoted speech to whoever the text says spoke', () => {
  const { segments, cast } = bookSegments('Fox looked up. \u201cIs it morning?\u201d asked Fox.\n\n"Not yet," said Mother Hen. Owl said, "Go back to sleep."\n\n"Fine," Fox said.');
  assert.deepEqual(segments.map(s => s.speaker), ['Narrator', 'Fox', 'Narrator', 'Mother Hen', 'Narrator', 'Owl', 'Fox', 'Narrator']);
  const fox = cast.find(c => c.name === 'Fox');
  assert.equal(segments[1].voice, fox.voice);
  assert.equal(segments[6].voice, fox.voice, 'same voice every time');
  assert.equal(cast.find(c => c.name === 'Mother Hen').voice_type, 'woman');
  assert.equal(segments[1].text, 'Is it morning?');
});

test('long narration is split into speakable chunks on sentence ends', () => {
  const chunks = speakable('One. '.repeat(200), 100);
  assert.ok(chunks.length > 5 && chunks.every(c => c.length <= 100 && c.endsWith('.')));
});

test('a question mid-story is answered from what was told, without moving on', async () => {
  const model = scriptedModel(['A lantern is a little lamp you can carry. I\u2019ll keep going when you\u2019re ready!']);
  const answer = await answerStoryQuestion(model, { bible: { title: 'Pip', audience: 'kids' }, toldSoFar: 'Pip found a lantern.', question: 'What is a lantern?', listener: 'Harley' });
  assert.match(answer, /little lamp/);
  assert.match(model.calls[0].prompt, /Pip found a lantern\./);
  assert.match(model.calls[0].prompt, /without spoiling/);
  assert.deepEqual(parseSegments('', []), []);
});

test('a book\'s own words decide how a line is said', () => {
  assert.equal(spokenMood('Come here, little one', 'whispered Mother'), 'gentle');
  assert.equal(spokenMood('Run!'), 'excited');
  assert.equal(spokenMood('Where are you going?\u201d'), 'curious');
  assert.equal(spokenMood('It is time for bed.'), 'warm');
  const { segments } = bookSegments('"Wake up!" shouted Peter. The sun was up.');
  assert.deepEqual(segments.map(s => [s.speaker, s.mood]), [['Peter', 'excited'], ['Narrator', 'warm']]);
});