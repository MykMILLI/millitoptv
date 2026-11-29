// Mavae for MILLITOP Home Hub. Home Hub's server forwards its members'
// questions here (shared key), so there is one Mavae for both apps.
//
//   POST /api/hub/mavae   header x-hub-key, body { message, page, member }
//   -> { text, actions: [{ label, url, open? }] }
//
// This round Mavae guides and navigates: she explains Home Hub and MILLITOP
// TV and opens pages; she does not change Home Hub data yet.
import { readFileSync } from 'node:fs';
import { timingSafeEqual } from 'node:crypto';

export const HUB_PAGES = [
  { id: 'home', name: 'Home', path: '/', keywords: ['home', 'home page', 'welcome', 'dashboard', 'main page'],
    help: 'Home is the family welcome page with today at a glance. Use the menu to reach every part of Home Hub.' },
  { id: 'home_screen', name: 'Home screen', path: '/home-screen', keywords: ['home screen', 'always on', 'wall screen', 'quick add', 'kiosk'],
    help: 'The Home screen is the always-on view for a wall tablet or TV, with quick-add buttons for the family.' },
  { id: 'calendar', name: 'Calendar', path: '/calendar', keywords: ['calendar', 'events', 'event', 'appointment', 'schedule', 'family calendar'],
    help: 'The family Calendar shows events shared with you. Open Calendar to see what is coming up or add an event.' },
  { id: 'agenda', name: 'Daily agenda', path: '/daily-agenda', keywords: ['agenda', 'daily agenda', 'today', 'my day', 'plan for today'],
    help: "The Daily agenda shows each person's day: events, chores and reminders." },
  { id: 'chores', name: 'Chores', path: '/chores', keywords: ['chores', 'chore', 'to do', 'to-do', 'todo', 'tasks', 'task'],
    help: 'Chores holds family chores and to-dos, including up-for-grabs chores and personal versus family to-dos.' },
  { id: 'shopping', name: 'Shopping', path: '/shopping', keywords: ['shopping', 'shopping list', 'grocery', 'groceries', 'buy'],
    help: 'Shopping keeps the grocery and shopping lists. Open Shopping to add or check off items.' },
  { id: 'meals', name: 'Meal planner', path: '/meal-planner', keywords: ['meal', 'meals', 'meal planner', 'dinner', 'menu', 'what is for dinner'],
    help: 'The Meal planner lays out the week of meals.' },
  { id: 'recipes', name: 'Recipes', path: '/recipes', keywords: ['recipe', 'recipes', 'cookbook', 'cook'],
    help: 'Recipes is the family recipe book.' },
  { id: 'messages', name: 'Messages', path: '/messages', keywords: ['messages', 'message', 'chat', 'family chat'],
    help: 'Messages is the family chat.' },
  { id: 'notifications', name: 'Notifications', path: '/notifications', keywords: ['notifications', 'notification', 'alerts', 'polls', 'poll', 'memo', 'memos'],
    help: 'Notifications collects family messages, polls and memos.' },
  { id: 'timeline', name: 'Timeline', path: '/timeline', keywords: ['timeline', 'posts', 'updates', 'family feed'],
    help: 'The Timeline has family posts and updates.' },
  { id: 'notes', name: 'Notes', path: '/notes', keywords: ['notes', 'note', 'projects', 'shared notes', 'shared projects'],
    help: 'Notes holds shared projects and notes.' },
  { id: 'photos', name: 'Photos', path: '/photos', keywords: ['photos', 'photo', 'pictures', 'album', 'family album'],
    help: 'Photos is the family photo collection.' },
  { id: 'stars', name: 'Gold Star Club', path: '/gold-stars', keywords: ['gold stars', 'gold star', 'stars', 'rewards', 'kids stars', 'reward'],
    help: "The Gold Star Club is the kids' rewards: stars earned for chores and good days." },
  { id: 'money', name: 'Finances', path: '/expenses', keywords: ['money', 'expenses', 'expense', 'budget', 'finances', 'spending', 'bills'],
    help: 'Finances tracks family spending and budgets (for the people who have access).' },
  { id: 'expiry', name: 'Expiry tracker', path: '/expiry', keywords: ['expiry', 'expiration', 'expires', 'use by', 'pantry'],
    help: 'The Expiry tracker reminds you before food or documents expire.' },
  { id: 'smart_home', name: 'Smart home', path: '/home-assistant', keywords: ['smart home', 'home assistant', 'lights', 'thermostat', 'devices'],
    help: 'Smart home has the house controls connected to Home Assistant.' },
  { id: 'cameras', name: 'Cameras', path: '/cameras', keywords: ['cameras', 'camera', 'doorbell', 'security'],
    help: 'Cameras shows the home cameras (for the people who have access).' },
  { id: 'settings', name: 'Settings', path: '/settings', keywords: ['settings', 'admin', 'members', 'invite', 'family members', 'email settings'],
    help: 'Settings is for admins: family members, invites, email and Home Hub options.' },
];

// MILLITOP TV, reached from Home Hub through /go/millitop (signs you in).
const TV = { name: 'MILLITOP TV', path: '/go/millitop' };
export const TV_TOPICS = [
  { keywords: ['millitop', 'millitop tv', 'tv', 'watch', 'watch tv', 'television', 'streaming'],
    help: 'MILLITOP TV is the family TV app: Live TV, Movies & Series, Jellyfin, Music, Podcasts and YouTube, with profiles for everyone. I can open it for you, already signed in.' },
  { keywords: ['live tv', 'channels', 'channel', 'guide', 'tv guide', 'game', 'sports', 'espn'],
    help: 'Live TV is in MILLITOP TV: pick a channel or open the Guide to see what is on now and later. In MILLITOP TV you can also ask me whether a game is on tonight and I can record it.' },
  { keywords: ['movie', 'movies', 'series', 'shows', 'show', 'episode', 'jellyfin', 'continue watching', 'play next'],
    help: 'Movies & Series in MILLITOP TV has everything from your providers and Jellyfin, with Continue watching and Play next for episodes.' },
  { keywords: ['record', 'recording', 'recordings', 'dvr'],
    help: 'Recordings live in MILLITOP TV. Ask me there to record a game or show; it appears under Recordings.' },
  { keywords: ['add user', 'add users', 'add someone', 'invite someone', 'tv login', 'millitop login', 'account owner'],
    help: "In MILLITOP TV the account owner adds people from Account > Household logins (or by asking me there with their email). They sign in with the same email they use for Home Hub." },
];

const howCue = /\b(how|where|why|what|help|explain|can i|can't|cant|show me how)\b/;
const openCue = /\b(open|go to|goto|take me to|bring up|launch|show me|start)\b/;

function score(text, keywords) {
  let total = 0;
  for (const keyword of keywords) {
    if (` ${text} `.includes(` ${keyword} `)) total += keyword.includes(' ') ? 3 : 2;
  }
  return total;
}

function best(text, list) {
  let top = null;
  let topScore = 0;
  for (const item of list) {
    const s = score(text, item.keywords);
    if (s > topScore) { top = item; topScore = s; }
  }
  return topScore >= 2 ? top : null;
}

function pageAction(page) {
  return { label: `Open ${page.name}`, url: page.path };
}

const tvAction = { label: 'Open MILLITOP TV', url: TV.path };

/** Plain answer for a question, without the model. Null when unsure. */
export function hubMavaeAnswer(message) {
  const text = String(message ?? '').toLowerCase().replace(/[^a-z0-9' -]/g, ' ').replace(/\s+/g, ' ').trim();
  if (!text) return { text: 'Ask me about anything in Home Hub or MILLITOP TV.', actions: [] };
  const page = best(text, HUB_PAGES);
  const tv = best(text, TV_TOPICS);
  const tvScore = tv ? score(text, tv.keywords) : 0;
  const pageScore = page ? score(text, page.keywords) : 0;
  if (openCue.test(text) && !howCue.test(text.replace(/show me/, ''))) {
    if (tv && tvScore >= pageScore) {
      return { text: 'Opening MILLITOP TV — you will be signed in automatically.', actions: [{ ...tvAction, open: true }] };
    }
    if (page) return { text: `Opening ${page.name}.`, actions: [{ ...pageAction(page), open: true }] };
  }
  if (tv && tvScore > pageScore) return { text: tv.help, actions: [tvAction], score: tvScore };
  if (page) return { text: page.help, actions: [pageAction(page)], score: pageScore };
  return null;
}

function systemPrompt(member) {
  const pages = HUB_PAGES.map(p => `- ${p.name} (${p.path}): ${p.help}`).join('\n');
  const tv = TV_TOPICS.map(t => `- ${t.help}`).join('\n');
  return `You are Mavae, the friendly assistant for MILLITOP Home Hub (the family hub) and MILLITOP TV.
You are talking to ${member?.name || 'a family member'} inside Home Hub. Keep answers to 1-4 short, plain sentences for non-technical people.
You can explain how things work and point to a page. You cannot change data, see private information, or do anything in the apps yourself yet; say so kindly if asked, and point to the page where they can do it.
Never invent buttons, settings or features that are not described here. If you are not sure, say so and suggest the closest page.
Home Hub pages:
${pages}
MILLITOP TV (opened from Home Hub at ${TV.path}, already signed in):
${tv}
When one page is the right next step, end your answer with a final line exactly like: PAGE: /path`;
}

async function askModel(message, history, member, {
  fetchImpl = fetch,
  baseUrl = process.env.MILLITOP_AI_OLLAMA_URL,
  model = process.env.MILLITOP_AI_MODEL || 'qwen3:8b'
} = {}) {
  if (!baseUrl) throw new Error('Local AI URL not configured');
  const base = new URL(baseUrl);
  const response = await fetchImpl(new URL('/api/chat', base).href, {
    method: 'POST',
    redirect: 'error',
    signal: AbortSignal.timeout(45000),
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      model,
      stream: false,
      think: false,
      keep_alive: '15m',
      options: { num_ctx: 8192, num_predict: 320, temperature: 0.2 },
      messages: [
        { role: 'system', content: systemPrompt(member) },
        ...history.map(m => ({ role: m.role === 'assistant' ? 'assistant' : 'user', content: m.text })),
        { role: 'user', content: message },
      ],
    }),
  });
  if (!response.ok) throw new Error('Local AI request failed');
  const data = await response.json();
  const answer = String(data?.message?.content ?? '').replace(/<think>[\s\S]*?<\/think>/g, '').trim();
  if (!answer) throw new Error('Empty AI answer');
  const pageLine = /\n?\s*PAGE:\s*(\/[A-Za-z0-9/_-]*)\s*$/.exec(answer);
  const text = pageLine ? answer.slice(0, pageLine.index).trim() : answer;
  const path = pageLine?.[1];
  const page = HUB_PAGES.find(p => p.path === path);
  const actions = page ? [pageAction(page)] : path === TV.path ? [tvAction] : [];
  return { text: text.slice(0, 1200), actions };
}

export function readBridgeKey({ env = process.env, read = readFileSync } = {}) {
  const explicit = env.HOMEHUB_BRIDGE_KEY?.trim();
  if (explicit) return explicit;
  try {
    return read('/run/secrets/homehub_bridge_key', 'utf8').trim() || null;
  } catch {
    return null;
  }
}

function sameKey(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  return left.length === right.length && timingSafeEqual(left, right);
}

export function registerHubMavaeRoutes(app, { limiter, bridgeKey = readBridgeKey, ask = askModel, log = console } = {}) {
  const limit = limiter({ windowMs: 60000, limit: 60, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Mavae is busy. Try again in a moment.' } });
  app.post('/api/hub/mavae', limit, async (req, res) => {
    const key = bridgeKey();
    if (!key) return res.status(503).json({ error: 'Mavae for Home Hub is not set up yet (bridge key missing).' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    const message = typeof req.body?.message === 'string' ? req.body.message.trim().slice(0, 800) : '';
    if (!message) return res.status(400).json({ error: 'Ask me something.' });
    const member = typeof req.body?.member === 'object' && req.body.member ? {
      name: String(req.body.member.name ?? '').slice(0, 80),
    } : {};
    const history = Array.isArray(req.body?.history)
      ? req.body.history.slice(-6).filter(m => m && typeof m.text === 'string').map(m => ({ role: m.role, text: m.text.slice(0, 800) }))
      : [];
    const direct = hubMavaeAnswer(message);
    // Answer directly when it's clearly about one page; otherwise ask the model.
    const confident = direct && (
      direct.actions.some(a => a.open) ||
      (direct.score ?? 0) >= 3 ||
      (/\b(how|where)\b/i.test(message) && (direct.score ?? 0) >= 2)
    );
    if (confident) {
      const { score, ...reply } = direct;
      return res.json(reply);
    }
    try {
      return res.json(await ask(message, history, member));
    } catch (error) {
      log.warn?.(`Hub Mavae model unavailable: ${error?.message ?? error}`);
      return res.json({
        text: "I'm not sure about that one yet. Try asking how to use a page, like \u201chow do I add to the shopping list?\u201d, or say \u201copen the calendar\u201d.",
        actions: direct ? direct.actions : [],
      });
    }
  });
}
