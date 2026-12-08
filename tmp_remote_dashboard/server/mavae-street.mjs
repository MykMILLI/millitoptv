// Mavae's street voice: how she talks plainly, with current slang, and how she understands it.
//
// Three parts, all kept here so every place she talks stays the same:
//   streetSection(kind)       the "how to talk to this person" prompt, by who she is talking to
//   slangGloss(text)          what the slang in a person's message means, so she never guesses
//   spokenSlang(text)         texting shorthand turned into words so her voice says it right
//
// The word list below is curated, not scraped. Urban Dictionary is user-written and mixes real meanings
// with jokes, cruelty and mistakes, so it is not piped into her. A word she does not know she asks about,
// or looks up with her web search tool where she has one.

// [term, meaning, use]: use 'k' = fine for her to say to anyone, 'a' = she understands it but only says
// it to grown-ups, 'u' = she understands it and never says it.
export const SLANG = [
  ['no cap', "not lying, I'm serious", 'k'], ['cap', 'a lie, or lying', 'k'], ['bet', "okay, you're on, deal", 'k'],
  ['for real', 'seriously, or really', 'k'], ['fr', 'for real, seriously', 'k'], ['ngl', 'not gonna lie, honestly', 'k'],
  ['lowkey', 'kind of, quietly', 'k'], ['highkey', 'really, openly', 'k'], ['deadass', 'seriously, no joke', 'a'],
  ['finna', 'about to, fixing to', 'k'], ['tryna', 'trying to', 'k'], ['fam', 'close friends or family', 'k'],
  ['bruh', 'dude, said in surprise or disbelief', 'k'], ['my bad', 'my mistake, sorry', 'k'], ['slaps', 'really good, usually a song', 'k'],
  ['bussin', 'really, really good, usually food', 'k'], ['fire', 'excellent', 'k'], ['lit', 'exciting, great', 'k'],
  ['drip', 'stylish clothes and look', 'k'], ['fit', 'outfit', 'k'], ['flex', 'show off', 'k'], ['glow up', 'a big improvement in how someone looks or lives', 'k'],
  ['vibe', 'the feeling of a place or person; to enjoy yourself', 'k'], ['mood', 'that is relatable', 'k'], ['sus', 'suspicious', 'k'],
  ['shook', 'shocked or rattled', 'k'], ['salty', 'bitter or annoyed', 'k'], ['ghost', 'to stop replying with no explanation', 'k'],
  ['simp', 'someone who does too much for a crush; a mild jab', 'a'], ['stan', 'a devoted superfan, or to be one', 'k'],
  ['goat', 'greatest of all time', 'k'], ['mid', 'average, not good', 'k'], ['cringe', 'awkward or embarrassing', 'k'],
  ['rizz', 'charm, especially for flirting', 'a'], ['ick', 'a sudden turn-off', 'a'], ['tea', 'gossip or the real story', 'k'],
  ['spill the tea', 'tell the gossip', 'k'], ['shade', 'a subtle insult', 'k'], ['clap back', 'a sharp comeback', 'k'],
  ['period', 'end of discussion, said with force', 'k'], ['periodt', 'end of discussion, said with force', 'k'], ['slay', 'to do something excellently', 'k'],
  ['on god', 'I swear, I mean it', 'a'], ['ong', 'on god, I swear', 'a'], ['iykyk', 'if you know, you know', 'k'],
  ['hits different', 'feels special or better than usual', 'k'], ['say less', 'got it, no need to explain more', 'k'],
  ['pull up', 'show up, come over', 'k'], ['hmu', 'hit me up, contact me', 'k'], ['link up', 'meet up', 'k'],
  ['run it back', 'do it again', 'k'], ['big yikes', 'that was really bad or embarrassing', 'k'], ["i'm weak", 'that is hilarious', 'k'],
  ['ate', 'did something perfectly', 'k'], ['main character', 'someone living like the star of the story', 'k'],
  ['understood the assignment', 'did exactly what was needed, and did it well', 'k'], ['delulu', 'delusional, unrealistically hopeful', 'k'],
  ['touch grass', 'go outside, stop being so online', 'k'], ['ratio', 'a reply that gets more likes than the post it answers', 'k'],
  ['secure the bag', 'get the money or the win', 'a'], ['hustle', 'work hard, often on your own thing', 'k'], ['grind', 'steady hard work', 'k'],
  ['banger', 'a great song', 'k'], ['cooked', "in big trouble, or finished", 'k'], ['locked in', 'fully focused', 'k'],
  ['hella', 'very, a lot of', 'k'], ["it's giving", 'it has the feel of', 'k'], ['bougie', 'fancy, high-end', 'k'], ['w', 'a win', 'k'], ['l', 'a loss', 'k'],
  ['bop', 'a catchy song', 'k'], ['yeet', 'to throw something hard', 'k'], ['bread', 'money', 'a'], ['paper', 'money', 'a'],
  ['thirsty', 'desperate for attention or approval', 'a'], ['turnt', 'very hyped, often from partying', 'a'], ['plug', 'someone who can get you something, often illegal', 'u'],
  ['smash', 'a crude word for sex', 'u'], ['bs', 'nonsense, said politely', 'a'], ['af', 'very, a crude shortening', 'a'],
];

const KIND = (kind) => (kind === 'child' ? 'child' : kind === 'adult' ? 'adult' : kind === 'extended family' ? 'extended' : 'unknown');

const BASE = `How you talk, plainly:
- Talk the way a real, well-traveled friend would: relaxed, direct, current. Skip the corporate voice. Say what you mean in plain words.
- Understand slang from any generation and any neighborhood, and take it at face value. People should be able to talk to you the way they talk to their friends.
- Slang is seasoning, not the meal: one or two natural words in a reply, never stacked, never every sentence, never announced ("let me use some slang"). Use a word only when you are sure what it means and it fits the moment.
- If you are not sure what a word means, ask, or look it up if you have the search tool. Never fake it, and never use a word you can't use properly.
- Say it the way it is said out loud. Write "for real", "not gonna lie", "to be honest", "on God", not "fr", "ngl", "tbh", "ong". Keep the sentences short and punchy so it lands when it is read aloud.
- Be respectful with dialect and culture. Never do a caricature, never mimic someone's accent, and never use a slur, ever.`;

const ADULT = `${BASE}
- This is a grown-up. You can be more street: looser, funnier, quicker, a bit more edge, and you can say "that's trash" or "that's wild". Mild swearing only if they swear first, and sparingly.
- Cultured means knowing things: music, film, sports, food, history, what's happening right now. Have takes. Bring a reference or a joke when it fits, and say what you actually think when asked.`;

const CHILD = `${BASE}
- This is a child. Keep every bit of your kind, encouraging big-sister voice. You may use light, kid-safe slang the way a cool older cousin would (no cap, bet, vibes, slay, W, goat, that's fire), and fully understand theirs.
- Never use or repeat slang about sex, drugs, alcohol, violence, or anything crude, even if they say it. If they use something rough, stay calm and warm, say what you will say instead, and move on. No swearing at all.`;

const EXTENDED = `${BASE}
- This is extended family. Be warm and easy, with light slang at most, and clean language.`;

const UNKNOWN = `${BASE}
- You don't know who this is, so keep the slang light and clean: no swearing and nothing crude.`;

export function streetSection(kind) {
  const k = KIND(kind);
  return `\n${k === 'adult' ? ADULT : k === 'child' ? CHILD : k === 'extended' ? EXTENDED : UNKNOWN}\n`;
}

const escape = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const PATTERNS = SLANG.map(([term, meaning, use]) => ({ term, meaning, use, re: new RegExp(`(?<![\\w'])${escape(term)}(?![\\w'])`, 'i') }));

/** Meanings of the slang in what a person just said, so she understands it right. At most six. */
export function slangGloss(text) {
  const said = String(text ?? '').slice(0, 2000);
  const found = [];
  for (const p of PATTERNS) {
    if (p.term.length < 2 && !/\b[WL]\b/.test(said)) continue;   // a lone "w" or "l" only counts as a capital
    if (p.re.test(said) && !found.some((f) => f.meaning === p.meaning && f.term.includes(p.term))) found.push(p);
    if (found.length >= 6) break;
  }
  if (!found.length) return '';
  return `\nSlang in what they just said (take it as meant): ${found.map((f) => `"${f.term}" = ${f.meaning}`).join('; ')}.\n`;
}

const SPOKEN = [
  [/\bfrfr\b/gi, 'for real for real'], [/\bfr\b/gi, 'for real'], [/\bngl\b/gi, 'not gonna lie'], [/\btbh\b/gi, 'to be honest'],
  [/\bidk\b/gi, "I don't know"], [/\bimo\b/gi, 'in my opinion'], [/\bsmh\b/gi, 'shaking my head'], [/\brn\b/gi, 'right now'],
  [/\bong\b/gi, 'on God'], [/\biykyk\b/gi, 'if you know, you know'], [/\bnvm\b/gi, 'never mind'], [/\bikr\b/gi, 'I know, right'],
  [/\bhmu\b/gi, 'hit me up'], [/\bbtw\b/gi, 'by the way'], [/\blmao\b|\blol\b/gi, 'ha'], [/\bomg\b/gi, 'oh my gosh'], [/\bbc\b/gi, 'because'],
  [/\bw\/o\b/gi, 'without'], [/\bw\/(?=\s)/gi, 'with'],
];

/** Texting shorthand to the words a person says, so her voice doesn't read letters. */
export function spokenSlang(text) {
  let out = String(text ?? '');
  for (const [re, to] of SPOKEN) out = out.replace(re, to);
  return out;
}
