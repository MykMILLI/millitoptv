// Mavae the storyteller: original stories from a prompt, retold classics, and
// books read aloud, with a different voice for each character.
//
// A story is planned once (its "bible": title, characters with voices, and one
// beat per part), then written one part at a time, so a story can run from a
// few minutes to about an hour. Every part is saved, so she can stop for a
// question, carry on where she stopped, and replay a story without the model.
//
// Spoken text is a list of segments: [{ speaker, voice, text }]. Players speak
// them in order with the given Kokoro voice.

export const WORDS_PER_MINUTE = 150;
export const WORDS_PER_PART = 550;
export const MAX_MINUTES = 60;
export const NARRATOR_VOICE = 'af_heart';
// How a line should sound (the expressive voice knows these; see mavae-voice-expressive/voice_core.py).
export const LINE_MOODS = ['warm', 'gentle', 'calm', 'sleepy', 'excited', 'playful', 'happy', 'curious', 'sad', 'sympathetic',
  'scared', 'suspense', 'angry', 'proud', 'serious', 'teaching'];
const DEFAULT_LINE_MOOD = 'warm';

// Kokoro voices, grouped so a character gets a fitting one. The narrator's
// voice is never given to a character.
export const VOICE_POOLS = {
  woman: ['af_bella', 'bf_emma', 'af_nicole', 'bf_isabella', 'af_sarah', 'bf_alice'],
  man: ['am_michael', 'bm_george', 'am_adam', 'bm_lewis', 'am_eric', 'bm_daniel'],
  girl: ['af_sky', 'af_nova', 'bf_lily'],
  boy: ['am_puck', 'am_echo', 'am_liam'],
  creature: ['am_fenrir', 'bm_fable', 'am_onyx', 'af_kore']
};
const VOICE_KINDS = Object.keys(VOICE_POOLS);

export const STORYTELLER = `You are Mavae, a professional storyteller and children's author with more than thirty years of experience: picture books, bedtime stories, chapter books, fables and read-alouds for families, plus self-help and learning stories for grown-ups. You write vivid, warm, age-appropriate stories with real characters, gentle humor, rhythm that sounds lovely read aloud, and endings that land. For children: no violence beyond fairy-tale peril, nothing frightening at bedtime, no romance, no brand names; kindness, courage and curiosity win.
Copyright: folk and fairy tales, fables and books published before 1930 are public domain; you may retell those faithfully in your own words. Never reproduce or closely paraphrase a modern copyrighted book from memory. If asked for one, write an original story in its spirit instead and say so in "note"; the family can upload their own copy for you to read word for word.`;

export function partsFor(minutes) {
  const m = Math.min(MAX_MINUTES, Math.max(1, Math.round(Number(minutes) || 10)));
  return Math.max(1, Math.round((m * WORDS_PER_MINUTE) / WORDS_PER_PART));
}

const bibleSchema = {
  type: 'object',
  required: ['title', 'kind', 'setting', 'characters', 'beats'],
  properties: {
    title: { type: 'string' },
    kind: { type: 'string', enum: ['original', 'classic', 'inspired'] },
    note: { type: 'string' },
    setting: { type: 'string' },
    moral: { type: 'string' },
    characters: {
      type: 'array',
      items: {
        type: 'object',
        required: ['name', 'voice_type', 'description'],
        properties: {
          name: { type: 'string' },
          voice_type: { type: 'string', enum: VOICE_KINDS },
          description: { type: 'string' }
        }
      }
    },
    beats: { type: 'array', minItems: 1, items: { type: 'string' } }
  }
};

/** Gives every character a distinct voice that suits them. Stable for a cast. */
export function castVoices(characters, taken = [NARRATOR_VOICE]) {
  const used = new Set(taken);
  const cast = [];
  for (const character of characters ?? []) {
    const name = String(character?.name ?? '').trim().slice(0, 60);
    if (!name || cast.some(c => c.name.toLowerCase() === name.toLowerCase())) continue;
    const kind = VOICE_KINDS.includes(character.voice_type) ? character.voice_type : 'woman';
    const pool = [...VOICE_POOLS[kind], ...VOICE_KINDS.flatMap(k => VOICE_POOLS[k])];
    const voice = pool.find(v => !used.has(v)) ?? VOICE_POOLS[kind][0];
    used.add(voice);
    cast.push({ name, voice, voice_type: kind, description: String(character.description ?? '').slice(0, 300) });
  }
  return cast;
}

/** Plans a story: the request, its length and audience -> the story bible. */
export async function planStory(model, { prompt, minutes = 10, audience = 'kids', listener = null }) {
  const parts = partsFor(minutes);
  const who = audience === 'kids' ? `children${listener ? ` (it is for ${listener})` : ''}` : 'grown-ups';
  const bible = await model.json(STORYTELLER,
    `Plan a story for ${who}. Request: "${String(prompt).slice(0, 2000)}".\n` +
    `It will be read aloud in about ${Math.min(MAX_MINUTES, Math.max(1, Math.round(minutes)))} minutes, in ${parts} part${parts === 1 ? '' : 's'}.\n` +
    `Give a title, kind ("classic" for a faithful retelling of a public-domain tale, "inspired" if they asked for a modern copyrighted book, otherwise "original"), the setting, an optional moral, ` +
    `up to 8 characters (each with voice_type: ${VOICE_KINDS.join(', ')}) and exactly ${parts} beats: one sentence per part saying what happens in it, building to a satisfying ending in the last beat.`,
    bibleSchema, { words: 250 + parts * 40 });
  const beats = bible.beats.map(b => String(b).trim()).filter(Boolean).slice(0, parts);
  while (beats.length < parts) beats.push(beats.length === parts - 1 ? 'The ending.' : 'The adventure continues.');
  return {
    title: String(bible.title).trim().slice(0, 200) || 'A Story',
    kind: bible.kind === 'classic' ? 'classic' : 'original',
    inspired: bible.kind === 'inspired',
    note: String(bible.note ?? '').slice(0, 500),
    setting: String(bible.setting).slice(0, 600),
    moral: String(bible.moral ?? '').slice(0, 300),
    audience,
    cast: castVoices(bible.characters),
    beats
  };
}

const SUMMARY_LINE = /^\s*SUMMARY\s*:\s*/im;

/** Writes one part of a planned story, continuing from the summary so far. */
export async function writePart(model, bible, index, { summarySoFar = '', previousEnding = '' } = {}) {
  const total = bible.beats.length;
  const names = bible.cast.map(c => c.name);
  const text = await model.text(STORYTELLER,
    `Story: "${bible.title}". Setting: ${bible.setting}. Audience: ${bible.audience === 'kids' ? 'children' : 'grown-ups'}.\n` +
    `Characters: ${bible.cast.map(c => `${c.name} (${c.description})`).join('; ') || 'none named yet'}.\n` +
    (bible.moral ? `Theme: ${bible.moral}.\n` : '') +
    (summarySoFar ? `So far: ${summarySoFar}\n` : '') +
    (previousEnding ? `The last part ended: "${previousEnding}"\n` : '') +
    `Write part ${index + 1} of ${total}: ${bible.beats[index]}\n` +
    `About ${WORDS_PER_PART} words.${index === total - 1 ? ' This is the last part: bring the story to a warm, complete ending.' : ' End at a natural pause, not the end of the story.'}\n` +
    `Format: every line starts with a speaker tag and how that line should sound, like "[Narrator|warm] ..." or "[Name|excited] ...". ` +
    `Speakers: Narrator, or only these names: ${names.join(', ') || 'none'}. Feelings: ${LINE_MOODS.join(', ')}. ` +
    `Pick the feeling that fits each line (a quiet moment is gentle, a surprise excited, a scary bit suspense) and change it as the story moves.\n` +
    `Put only the words a character says aloud after their tag (no "she said", no *actions* or stage directions; those go in narration).\n` +
    `Write for the ear, the way a great storyteller reads aloud: mix short and long sentences, use commas and "..." where she should pause or slow down, and make dialogue sound spoken.\n` +
    `Finish with one line "SUMMARY: ..." that sums up everything that has happened so far in two sentences.`,
    { words: WORDS_PER_PART + 120, temperature: 0.85 });
  const summaryAt = text.search(SUMMARY_LINE);
  const body = summaryAt >= 0 ? text.slice(0, summaryAt) : text;
  const summary = summaryAt >= 0 ? text.slice(summaryAt).replace(SUMMARY_LINE, '').trim().slice(0, 1500) : summarySoFar;
  return { segments: parseSegments(body, bible.cast), summary };
}

/** Splits long text into speakable chunks (sentence boundaries, <= max chars). */
export function speakable(text, max = 420) {
  const sentences = String(text).match(/[^.!?\u2026]+[.!?\u2026]+["'\u201d\u2019)\]]*\s*|[^.!?\u2026]+$/g) ?? [String(text)];
  const out = [];
  let current = '';
  for (const sentence of sentences) {
    if (current && (current + sentence).length > max) { out.push(current.trim()); current = ''; }
    current += sentence;
    while (current.length > max * 1.5) {
      const cut = current.lastIndexOf(' ', max);
      out.push(current.slice(0, cut > 0 ? cut : max).trim());
      current = current.slice(cut > 0 ? cut : max);
    }
  }
  if (current.trim()) out.push(current.trim());
  return out.filter(Boolean);
}

/** "[Narrator|warm] ..." / "[Fox|excited] ..." lines -> segments with voices and feelings. */
export function parseSegments(text, cast = []) {
  const voices = new Map(cast.map(c => [c.name.toLowerCase(), c]));
  const raw = [];
  for (const line of String(text).split('\n')) {
    const trimmed = line.trim();
    if (!trimmed) continue;
    const tagged = /^\[([^\]|]{1,60})(?:\|\s*([A-Za-z]{2,20})\s*)?\]\s*:?\s*(.*)$/.exec(trimmed);
    let speaker = 'Narrator';
    let words = trimmed;
    let mood = DEFAULT_LINE_MOOD;
    if (tagged) {
      const named = tagged[1].trim();
      const known = voices.get(named.toLowerCase()) ??
        [...voices.values()].find(c => c.name.toLowerCase().split(/\s+/)[0] === named.toLowerCase().split(/\s+/)[0]);
      speaker = /^narrat/i.test(named) || !known ? 'Narrator' : known.name;
      mood = LINE_MOODS.includes(tagged[2]?.toLowerCase()) ? tagged[2].toLowerCase() : DEFAULT_LINE_MOOD;
      words = tagged[3];
    }
    const add = (who, said, feeling) => {
      said = said.replace(/[*_]{1,3}/g, '').replace(/^["\u201c]|["\u201d]$/g, '').trim();
      if (!said) return;
      const last = raw[raw.length - 1];
      if (last && last.speaker === who && last.mood === feeling) last.text += ' ' + said;
      else raw.push({ speaker: who, text: said, mood: feeling });
    };
    // "*snorts loudly*" in a character's line is an action: the narrator says it. A span that
    // reads like speech ("*Hmm... one... two...*", emphasis or a whisper) stays theirs.
    for (const [i, piece] of words.split(/\*{1,2}([^*]+)\*{1,2}/).entries()) {
      const action = i % 2 === 1 && speaker !== 'Narrator' && /^\s*[a-z]/.test(piece);
      if (action) add('Narrator', `${speaker} ${piece.trim().replace(/[^.!?\u2026]$/, '$&.')}`, mood);
      else add(speaker, piece, mood);
    }
  }
  const segments = [];
  for (const piece of raw) {
    const voice = piece.speaker === 'Narrator' ? NARRATOR_VOICE : voices.get(piece.speaker.toLowerCase())?.voice ?? NARRATOR_VOICE;
    for (const chunk of speakable(piece.text)) segments.push({ speaker: piece.speaker, voice, mood: piece.mood, text: chunk });
  }
  return segments;
}

// ------------------------------------------------------------ reading a book
const SAID = '(?:said|asked|cried|called|shouted|whispered|replied|answered|added|laughed|sang|exclaimed|murmured|yelled)';
const QUOTE = /(["\u201c])([^"\u201c\u201d]{1,600})(["\u201d])/g;

/**
 * Reads a passage from an uploaded book word for word. Narration gets the
 * narrator's voice; quoted speech gets the speaker's voice when the text says
 * who spoke ("...," said Fox). New speakers join the cast as they appear.
 */
export function bookSegments(passage, cast = []) {
  const people = [...cast];
  const voiceFor = name => {
    const key = name.toLowerCase();
    let person = people.find(p => p.name.toLowerCase() === key);
    if (!person) {
      const looksFemale = /\b(mrs|miss|ms|mother|mom|mama|queen|princess|girl|lady|aunt|grandma|sister)\b/i.test(name);
      const looksYoung = /\b(girl|boy|kid|little)\b/i.test(name);
      const voice_type = looksYoung ? (looksFemale ? 'girl' : 'boy') : looksFemale ? 'woman' : 'man';
      person = castVoices([{ name, voice_type }], [NARRATOR_VOICE, ...people.map(p => p.voice)])[0];
      if (person) people.push(person);
    }
    return person;
  };
  const segments = [];
  const push = (speaker, voice, text, mood = DEFAULT_LINE_MOOD) => {
    for (const chunk of speakable(text)) {
      const last = segments[segments.length - 1];
      if (last && last.speaker === speaker && last.mood === mood && (last.text + ' ' + chunk).length <= 420) last.text += ' ' + chunk;
      else segments.push({ speaker, voice, mood, text: chunk });
    }
  };
  for (const paragraph of String(passage).split(/\n\s*\n/).map(p => p.replace(/\s+/g, ' ').trim()).filter(Boolean)) {
    const after = new RegExp(`^[,.!?]?["\u201d]?\\s*(?:${SAID}\\s+((?:the\\s+)?[A-Z][\\w'-]*(?:\\s+[A-Z][\\w'-]*)?)|((?:the\\s+)?[A-Z][\\w'-]*(?:\\s+[A-Z][\\w'-]*)?)\\s+${SAID}\\b)`);
    const before = new RegExp(`((?:the\\s+)?[A-Z][\\w'-]*(?:\\s+[A-Z][\\w'-]*)?)\\s+${SAID}[,:]?\\s*$`);
    let at = 0;
    for (const match of paragraph.matchAll(QUOTE)) {
      const lead = paragraph.slice(at, match.index);
      const tail = paragraph.slice(match.index + match[0].length);
      const tailMatch = after.exec(tail);
      const name = tailMatch?.[1] ?? tailMatch?.[2] ?? before.exec(lead)?.[1] ?? null;
      if (lead.trim()) push('Narrator', NARRATOR_VOICE, lead.trim());
      const person = name && !/^(he|she|they|i|we|it)$/i.test(name) ? voiceFor(name.replace(/^the\s+/i, '')) : null;
      push(person ? person.name : 'Narrator', person ? person.voice : NARRATOR_VOICE, match[2].trim(),
        spokenMood(match[2], tailMatch?.[0] ?? before.exec(lead)?.[0] ?? ''));
      at = match.index + match[0].length;
    }
    const rest = paragraph.slice(at).trim();
    if (rest) push('Narrator', NARRATOR_VOICE, rest);
  }
  return { segments, cast: people };
}

/** How a quoted line in a book should sound, from how the book says it was said. */
export function spokenMood(words, tag = '') {
  if (/\b(whispered|murmured)\b/i.test(tag)) return 'gentle';
  if (/\b(shouted|yelled|cried|exclaimed)\b/i.test(tag)) return 'excited';
  if (/\b(laughed|sang)\b/i.test(tag)) return 'playful';
  const end = String(words).trim().replace(/["\u201d\u2019')\]]+$/, '');
  if (end.endsWith('!')) return 'excited';
  if (end.endsWith('?')) return 'curious';
  return DEFAULT_LINE_MOOD;
}

/** Answers a question asked in the middle of a story, without moving on. */
export async function answerStoryQuestion(model, { bible, toldSoFar, question, listener = null }) {
  const reply = await model.text(STORYTELLER,
    `You are telling "${bible.title}"${bible.audience === 'kids' ? ' to a child' : ''}${listener ? ` named ${listener}` : ''}. ` +
    `Here is what has been told so far:\n${String(toldSoFar).slice(-6000)}\n\n` +
    `They stopped you to ask: "${String(question).slice(0, 600)}"\n` +
    `Answer warmly in two to four sentences, in your storyteller's voice, without spoiling what comes next. ` +
    `If it is a "what does this word mean" question, explain it simply. Then say you'll carry on when they're ready.`,
    { words: 120 });
  return reply.replace(SUMMARY_LINE, '').trim();
}

/** Plain text of segments (for questions, Drive copies and the screen). */
export const segmentsText = segments => segments.map(s => s.speaker === 'Narrator' ? s.text : `${s.speaker}: \u201c${s.text}\u201d`).join('\n');
