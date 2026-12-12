import { test } from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import { homeContext, hubMavaeAnswer, parseModelAnswer, readBridgeKey, registerHubMavaeRoutes, studyIntent, systemPrompt } from './hub-mavae-routes.mjs';
import { shouldThink } from './hub-mavae-routes.mjs';

test('open requests navigate', () => {
  assert.equal(hubMavaeAnswer('open the calendar').actions[0].url, '/calendar');
  assert.equal(hubMavaeAnswer('take me to chores').actions[0].open, true);
  assert.equal(hubMavaeAnswer('open millitop tv').actions[0].url, '/go/millitop');
});

test('how-to questions explain and offer the page', () => {
  const reply = hubMavaeAnswer('how do I add to the shopping list?');
  assert.match(reply.text, /Shopping/);
  assert.equal(reply.actions[0].url, '/shopping');
  assert.equal(reply.actions[0].open, undefined);
});

test('bridge key from env or secret file', () => {
  assert.equal(readBridgeKey({ env: { HOMEHUB_BRIDGE_KEY: ' k ' }, read: () => '' }), 'k');
  assert.equal(readBridgeKey({ env: {}, read: () => { throw new Error('none'); } }), null);
});

async function serve(options, fn) {
  const app = express();
  app.use(express.json());
  registerHubMavaeRoutes(app, { limiter: () => (req, res, next) => next(), log: { warn() {} }, ...options });
  const server = app.listen(0);
  try { await fn(`http://127.0.0.1:${server.address().port}/api/hub/mavae`); } finally { server.close(); }
}
const post = (url, body, key) => fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', ...(key ? { 'x-hub-key': key } : {}) }, body: JSON.stringify(body) });

test('the route needs the shared key', async () => {
  await serve({ bridgeKey: () => 'secret-key' }, async url => {
    assert.equal((await post(url, { message: 'open chores' })).status, 401);
    assert.equal((await post(url, { message: 'open chores' }, 'wrong-key-x')).status, 401);
    const ok = await post(url, { message: 'open chores' }, 'secret-key');
    assert.equal(ok.status, 200);
    assert.equal((await ok.json()).actions[0].url, '/chores');
  });
  await serve({ bridgeKey: () => null }, async url => {
    assert.equal((await post(url, { message: 'hi' }, 'x')).status, 503);
  });
});

test('open-ended questions go to the model, with a safe fallback', async () => {
  await serve({ bridgeKey: () => 'k', ask: async () => ({ text: 'From the model', actions: [] }) }, async url => {
    const reply = await (await post(url, { message: 'what can you help me with today?' }, 'k')).json();
    assert.equal(reply.text, 'From the model');
  });
  await serve({ bridgeKey: () => 'k', ask: async () => { throw new Error('down'); } }, async url => {
    const reply = await (await post(url, { message: 'what can you help me with today?' }, 'k')).json();
    assert.match(reply.text, /lists|chores|stars/);
  });
});

test('the model can hand Home Hub an action, which never claims to be done', () => {
  const reply = parseModelAnswer('Oh no, out of milk again? I can fix that.\nACTION: {"tool":"shopping.add","items":["milk"],"list":""}');
  assert.equal(reply.text, 'Oh no, out of milk again? I can fix that.');
  assert.deepEqual(reply.intent, { tool: 'shopping.add', items: ['milk'], list: '' });
  assert.equal(parseModelAnswer('Sure!\nACTION: {"tool":"rm -rf"}').intent, undefined);
  assert.equal(parseModelAnswer('Sure!\nACTION: {not json').text, 'Sure!');
  const nav = parseModelAnswer('The calendar has it.\nPAGE: /calendar');
  assert.equal(nav.actions[0].url, '/calendar');
});

test('Mavae knows the family and who may give stars', () => {
  const home = homeContext({ shopping_lists: ['Groceries', 'Costco'], people: ['Mykal', 'Avery'], kids: ['Avery'], can_give_stars: false });
  const prompt = systemPrompt({ name: 'Grandma Jo' }, home);
  assert.match(prompt, /Groceries, Costco/);
  assert.match(prompt, /cannot give gold stars/);
  assert.match(prompt, /talking with Grandma/);
  assert.match(prompt, /warm, upbeat/);
  assert.equal(homeContext(null).lists.length, 0);
});

test('the AI is told about the household it is helping', async () => {
  let seen;
  await serve({ bridgeKey: () => 'k', ask: async (m, h, member, home) => { seen = home; return { text: 'ok', actions: [], intent: { tool: 'star.give', who: 'Avery' } }; } }, async url => {
    const reply = await (await post(url, { message: 'my little one was so kind to her sister today', home: { kids: ['Avery'], can_give_stars: true } }, 'k')).json();
    assert.equal(reply.intent.tool, 'star.give');
  });
  assert.deepEqual(seen.kids, ['Avery']);
  assert.equal(seen.canGiveStars, true);
});

test('corrections teach Mavae, and her lessons reach the AI', async () => {
  let taught = null;
  let lessonsSeen = null;
  await serve({
    bridgeKey: () => 'k',
    teach: async (_body, message) => { taught = message; return { text: 'Thank you!', learned: { status: 'active' }, redo: 'add eggs to the Costco list' }; },
    lessonsFor: async () => 'Things this family has taught you: - Friday is pizza night.',
    ask: async (m, h, member, home, lessons) => { lessonsSeen = lessons; return { text: 'Pizza!', actions: [] }; },
  }, async url => {
    const history = [{ role: 'user', text: 'add eggs to the big list' }, { role: 'assistant', text: 'Which list?' }];
    const fixed = await (await post(url, { message: 'no, the big list is Costco', history }, 'k')).json();
    assert.equal(fixed.learned.status, 'active');
    assert.equal(fixed.redo, 'add eggs to the Costco list');
    assert.equal(taught, 'no, the big list is Costco');
    const chat = await (await post(url, { message: 'what are we doing friday night?' }, 'k')).json();
    assert.equal(chat.text, 'Pizza!');
    assert.match(lessonsSeen, /pizza night/);
  });
});

test('Mavae is told what is happening at home today', () => {
  const home = homeContext({ today: ['Bedtime is 8:30 PM. Rachel reads tonight; Harley picks the book and Avery picks the movie.', 42] });
  assert.equal(home.today.length, 1);
  assert.match(systemPrompt({ name: 'Mykal Mills' }, home), /Rachel reads tonight/);
  assert.doesNotMatch(systemPrompt({ name: 'Mykal' }, homeContext({})), /What's happening at home today/);
});

test('Mavae talks to kids like kids, and knows little things about each person', () => {
  const kid = homeContext({ speaker: { kind: 'child', facts: ['favorite color purple'] } });
  const prompt = systemPrompt({ name: 'Avery' }, kid);
  assert.match(prompt, /one of the kids/);
  assert.match(prompt, /About Avery: favorite color purple/);
  assert.doesNotMatch(systemPrompt({ name: 'Mykal' }, homeContext({ speaker: { kind: 'adult' } })), /one of the kids/);
  assert.equal(homeContext({ speaker: { kind: 'robot' } }).speaker.kind, 'adult');
});


test('Mavae searches the web when she needs to, answers with sources and a mood', async () => {
  const { askModelForTest } = await import('./hub-mavae-routes.mjs');
  const calls = [];
  const fetchImpl = async (_url, init) => {
    const body = JSON.parse(init.body);
    calls.push(body);
    if (calls.length === 1) return new Response(JSON.stringify({ message: { content: '', tool_calls: [{ function: { name: 'web_search', arguments: { query: 'Panthers score' } } }] } }));
    return new Response(JSON.stringify({ message: { content: 'They won 24 to 17! What a game.\nMOOD: excited' } }));
  };
  const search = async q => [{ title: 'Panthers win', url: 'https://espn.com/x', snippet: 'Panthers 24, Saints 17', source: 'espn.com' }];
  const reply = await askModelForTest('did the panthers win', [], { name: 'Mykal' }, undefined, '', { fetchImpl, baseUrl: 'http://ai:11434/', search, canSearch: true });
  assert.equal(reply.text, 'They won 24 to 17! What a game.');
  assert.equal(reply.mood, 'excited');
  assert.deepEqual(reply.sources.map(s => s.source), ['espn.com']);
  // "did the panthers win" isn't an obvious "now" question, so Qwen chose to search with the tool
  assert.ok(calls[0].tools?.length === 1 && !calls[1].tools);
  assert.equal(calls[1].messages.at(-1).role, 'tool');
});

test('a reply can carry its mood before or after ACTION / PAGE lines', () => {
  assert.equal(parseModelAnswer('Done!\nMOOD: playful\nPAGE: /chores').mood, 'playful');
  assert.equal(parseModelAnswer('Sure.\nACTION: {"tool":"memo.add","text":"x","who":""}\nMOOD: calm').intent.tool, 'memo.add');
  assert.equal(parseModelAnswer('Hi there.\nMOOD: furious').mood, undefined);
  assert.equal(parseModelAnswer('Hi there.\nMOOD: furious').text, 'Hi there.');
});

test('asking for a story or a lesson opens the Kids\' corner, other chat does not', () => {
  for (const said of ['Tell me a bedtime story', 'Can you tell Avery a story about dragons?', 'read us a book', 'story time!']) {
    assert.deepEqual(studyIntent(said)?.actions, [{ label: "Open Kids' corner", url: '/mavae/stories', open: true }], said);
  }
  for (const said of ['Teach me fractions', 'make a quiz on the solar system', 'help him study for his spelling test']) {
    assert.equal(studyIntent(said)?.actions[0].url, '/mavae/stories/learn', said);
  }
  for (const said of ['tell me about the book club meeting', 'add milk to the shopping list', 'what is the weather', 'read my messages']) {
    assert.equal(studyIntent(said), null, said);
  }
});
import { streamable, streamModel } from './hub-mavae-routes.mjs';

test('streaming hides control lines and thinking from the visible text', () => {
  assert.equal(streamable('Hello there'), 'Hello there');
  assert.equal(streamable('Hello there\nMOOD: warm'), 'Hello there');
  assert.equal(streamable('Sure.\nACTION: {"tool":"memo.add"}'), 'Sure.');
  assert.equal(streamable('Sure.\nMOO'), 'Sure.');
  assert.equal(streamable('<think>hmm</think>Hi'), 'Hi');
  assert.equal(streamable('<think>still thinking'), '');
  assert.equal(streamable('A moment, let me look.'), 'A moment, let me look.');
});

function ndjson(pieces) {
  const enc = new TextEncoder();
  return new Response(new ReadableStream({ start(c) { for (const p of pieces) c.enqueue(enc.encode(JSON.stringify({ message: { content: p } }) + '\n')); c.close(); } }));
}

test('streamModel yields words as they arrive, then the parsed reply', async () => {
  let sent;
  const fetchImpl = async (_url, init) => { sent = JSON.parse(init.body); return ndjson(['Okay, ', 'the total is ', '$630.', '\nMOOD: ', 'calm']); };
  const events = [];
  for await (const e of streamModel('what is the Akron budget', [], { name: 'Mykal' }, homeContext(), '', { fetchImpl, baseUrl: 'http://ai.local', canSearch: false })) events.push(e);
  assert.equal(sent.stream, true);
  assert.match(sent.messages[0].content, /Work mode/);
  const deltas = events.filter(e => e.type === 'delta').map(e => e.text).join('');
  assert.equal(deltas, 'Okay, the total is $630.');
  const done = events.at(-1);
  assert.equal(done.type, 'done');
  assert.equal(done.reply.text, 'Okay, the total is $630.');
  assert.equal(done.reply.mood, 'calm');
});

test('verified maths reaches the model, and bare sums skip it entirely', async () => {
  let prompt = '';
  const fetchImpl = async (_u, init) => { prompt = JSON.parse(init.body).messages[0].content; return ndjson(['Fine.']); };
  for await (const _ of streamModel('I need to approve 15% of $4,200 for the Akron renovation budget', [], {}, homeContext(), '', { fetchImpl, baseUrl: 'http://ai.local', canSearch: false })) { /* drain */ }
  assert.match(prompt, /Verified maths[\s\S]*= \$630\.00/);
  await serve({ bridgeKey: () => 'k', ask: async () => { throw new Error('model must not be called'); } }, async url => {
    const reply = await (await post(url, { message: "what's 15% of 4200?" }, 'k')).json();
    assert.equal(reply.text, '15% of 4,200 is 630.');
  });
});

test('the stream route sends deltas then a final answer, and needs the key', async () => {
  const stream = async function* () { yield { type: 'delta', text: 'One. ' }; yield { type: 'delta', text: 'Two.' }; yield { type: 'done', reply: { text: 'One. Two.', actions: [], mood: 'warm' } }; };
  await serve({ bridgeKey: () => 'k', stream }, async url => {
    assert.equal((await post(`${url}/stream`, { message: 'what can you help me with today?' }, 'nope')).status, 401);
    const text = await (await post(`${url}/stream`, { message: 'what can you help me with today?' }, 'k')).text();
    const events = text.split('\n\n').filter(Boolean).map(l => JSON.parse(l.replace(/^data: /, '')));
    assert.deepEqual(events.map(e => e.type), ['delta', 'delta', 'done']);
    assert.equal(events.at(-1).text, 'One. Two.');
  });
  await serve({ bridgeKey: () => 'k', stream: async function* () { throw new Error('down'); } }, async url => {
    const text = await (await post(`${url}/stream`, { message: 'what can you help me with today?' }, 'k')).text();
    assert.match(text, /"type":"done"[\s\S]*thoughts are a little slow/);
  });
});

test('connect-Drive route returns the sign-in link, then reports linked', async () => {
  let linked = false;
  const drive = { householdFor: async () => 'h1', tools: { run: async (who, tool) => {
    assert.equal(who.email, 'a@b.co');
    if (tool === 'drive.status') return { linked };
    return { text: 'x', actions: [], linked: false, link: 'https://files.example/connect?x=1' };
  } } };
  await serve({ bridgeKey: () => 'k', drive }, async url => {
    const body = { member: { name: 'A', email: 'a@b.co' } };
    assert.equal((await post(`${url}/drive`, body)).status, 401);
    const first = await (await post(`${url}/drive`, { ...body, action: 'link' }, 'k')).json();
    assert.equal(first.link, 'https://files.example/connect?x=1');
    assert.equal((await (await post(`${url}/drive`, { ...body, action: 'status' }, 'k')).json()).linked, false);
    linked = true;
    assert.equal((await (await post(`${url}/drive`, { ...body, action: 'status' }, 'k')).json()).linked, true);
  });
});

test('the agenda and to-do actions, and the meetings tool, are known and explained to her', () => {
  const todo = parseModelAnswer('On it.\nACTION: {"tool":"todo.add","items":["Order cables"]}');
  assert.equal(todo.intent.tool, 'todo.add');
  const agenda = parseModelAnswer('Done.\nACTION: {"tool":"agenda.add","entries":[{"title":"Walk the annex","date":"2026-12-10","time":"09:30"}]}');
  assert.equal(agenda.intent.entries[0].title, 'Walk the annex');
  assert.equal(parseModelAnswer('Sure.\nACTION: {"tool":"drive.meetings","query":""}').intent.tool, 'drive.meetings');
  const prompt = systemPrompt({ name: 'Mykal Mills' }, homeContext({}), '', { skills: 'Extra depth: Lawyer.' });
  assert.match(prompt, /agenda\.add/);
  assert.match(prompt, /family sees where they are/);
  assert.match(prompt, /drive\.meetings/);
  assert.match(prompt, /Extra depth: Lawyer\./);
});

test('Mavae talks street to a grown-up, clean to a kid, and is told what their slang means', () => {
  const grown = systemPrompt({ name: 'Mykal' }, homeContext({ speaker: { kind: 'adult' } }), '', { heard: 'no cap that slaps' });
  assert.match(grown, /This is a grown-up/); assert.match(grown, /"no cap" = not lying/);
  const kid = systemPrompt({ name: 'Avery' }, homeContext({ speaker: { kind: 'child' } }), '', { heard: 'bro that was sus' });
  assert.match(kid, /This is a child/); assert.match(kid, /No swearing at all/); assert.doesNotMatch(kid, /This is a grown-up/);
});

test('she thinks when a question needs working out, not for quick requests', () => {
  assert.equal(shouldThink('add milk to the list'), false);
  assert.equal(shouldThink('give Avery a star'), false);
  assert.equal(shouldThink('Not the cows, the calves, as in who you can read.'), true);
  assert.equal(shouldThink('why does the dishwasher smell'), true);
  assert.equal(shouldThink('I told you not to say it that way'), true);
});
