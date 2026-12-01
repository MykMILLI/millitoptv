// Mavae's hands in the house: Home Assistant.
//
// Home Assistant brings everything together (SmartThings lights and the
// Samsung TV, Reolink cameras, later the doorbell). Mavae only talks to
// Home Assistant, with a long-lived access token saved on this server by
// tools/setup-home-assistant.ps1 (never typed into chat).
//
//   POST /api/hub/home/command   Home Hub (x-hub-key) {text, member:{name,kind,is_admin}, confirm?}
//   POST /api/hub/home/devices   Home Hub (x-hub-key) {member}: what this person may control, with state
//   POST /api/hub/home/action    Home Hub (x-hub-key) {member, entity_id, action, value?, confirm?}
//                                (the Mavae Screen's house controller; same rules as voice)
//   GET  /api/admin/home-assistant/status   dashboard admins: connected? what's there?
//
// Who may do what:
//   - kids: lights, switches, fans and TVs
//   - extended family: lights and TVs
//   - grown-ups: also covers, climate and scenes
//   - locks, garage doors and alarms: Home Hub admins (Mykal, Rachel) only,
//     and Mavae asks first
import { readFileSync } from 'node:fs';

const DOMAINS = ['light', 'switch', 'fan', 'media_player', 'cover', 'lock', 'climate', 'scene', 'script', 'camera', 'alarm_control_panel'];
const ALLOWED = {
  child: new Set(['light', 'switch', 'fan', 'media_player']),
  'extended family': new Set(['light', 'media_player']),
  adult: new Set(['light', 'switch', 'fan', 'media_player', 'cover', 'climate', 'scene', 'script']),
  admin: new Set(DOMAINS),
};
const SENSITIVE = new Set(['lock', 'alarm_control_panel']);
const STOP = new Set('the a an my our please can could you would mavae turn switch set make put to in on off of and all every lights light up down it them is are its'.split(' '));

function readSecret(name, env) {
  const explicit = process.env[env]?.trim();
  if (explicit) return explicit;
  try {
    return readFileSync(`/run/secrets/${name}`, 'utf8').trim() || null;
  } catch {
    return null;
  }
}

export function homeAssistantConfig() {
  const url = readSecret('home_assistant_url', 'HOME_ASSISTANT_URL');
  const token = readSecret('home_assistant_token', 'HOME_ASSISTANT_TOKEN');
  return url && token && /^https?:\/\/[^\s/]+(?::\d+)?\/?$/.test(url) ? { url: url.replace(/\/+$/, ''), token } : null;
}

export class HomeAssistant {
  constructor({ config = homeAssistantConfig, fetchImpl = fetch, cacheMs = 10000 } = {}) {
    Object.assign(this, { config, fetch: fetchImpl, cacheMs });
    this.cached = null;
  }

  configured() {
    return Boolean(this.config());
  }

  async request(path, init = {}) {
    const cfg = this.config();
    if (!cfg) throw Object.assign(new Error('Home Assistant is not connected yet.'), { code: 'not_connected' });
    const response = await this.fetch(`${cfg.url}${path}`, {
      ...init,
      redirect: 'error',
      signal: AbortSignal.timeout(10000),
      headers: { Authorization: `Bearer ${cfg.token}`, 'Content-Type': 'application/json' },
    });
    if (response.status === 401) throw Object.assign(new Error('Home Assistant refused the access token.'), { code: 'bad_token' });
    if (!response.ok) throw new Error(`Home Assistant answered ${response.status}`);
    return response.json();
  }

  async states(fresh = false) {
    if (!fresh && this.cached && Date.now() - this.cached.at < this.cacheMs) return this.cached.rows;
    const rows = (await this.request('/api/states'))
      .filter(s => DOMAINS.includes(String(s.entity_id).split('.')[0]))
      .map(s => ({
        id: s.entity_id,
        domain: s.entity_id.split('.')[0],
        name: String(s.attributes?.friendly_name || s.entity_id.split('.')[1].replace(/_/g, ' ')),
        state: s.state,
        brightness: s.attributes?.brightness,
        // For the house controller (small, plain values only).
        attrs: pickAttrs(s.attributes ?? {}),
      }));
    this.cached = { at: Date.now(), rows };
    return rows;
  }

  async call(domain, service, data) {
    this.cached = null;
    return this.request(`/api/services/${domain}/${service}`, { method: 'POST', body: JSON.stringify(data) });
  }
}

const ATTRS = ['current_temperature', 'temperature', 'target_temp_low', 'target_temp_high', 'hvac_mode', 'hvac_modes', 'hvac_action',
  'min_temp', 'max_temp', 'media_title', 'media_artist', 'app_name', 'source', 'volume_level', 'is_volume_muted',
  'current_position', 'percentage', 'color_mode', 'unit_of_measurement', 'device_class'];
function pickAttrs(a) {
  const out = {};
  for (const k of ATTRS) {
    const v = a[k];
    if (typeof v === 'number' || typeof v === 'boolean') out[k] = v;
    else if (typeof v === 'string') out[k] = v.slice(0, 120);
    else if (Array.isArray(v)) out[k] = v.filter(x => typeof x === 'string').slice(0, 12);
  }
  return out;
}

const roleOf = member => (member?.is_admin === true ? 'admin' : (['child', 'extended family', 'adult'].includes(member?.kind) ? member.kind : 'adult'));

/** What this person may control, with state (the house controller's list). */
export async function deviceList(ha, member) {
  const role = roleOf(member);
  const states = await ha.states();
  return states.filter(s => ALLOWED[role].has(s.domain) || s.domain === 'camera')
    .map(s => ({ id: s.id, domain: s.domain, name: s.name, state: s.state, brightness: s.brightness ?? null, attrs: s.attrs ?? {},
      sensitive: SENSITIVE.has(s.domain) || (s.domain === 'cover' && /garage|gate/i.test(s.name + s.id)),
      control: ALLOWED[role].has(s.domain) }))
    .sort((a, b) => a.domain.localeCompare(b.domain) || a.name.localeCompare(b.name));
}

const num = (v, lo, hi) => { const n = Number(v); return Number.isFinite(n) ? Math.min(hi, Math.max(lo, n)) : null; };

/** One tap on the house controller. Returns { ok, state? } or { error, confirm? }. */
export async function runAction(ha, { member, entityId, action, value, confirm = false }) {
  const role = roleOf(member);
  const states = await ha.states(true);
  const s = states.find(x => x.id === entityId);
  if (!s) return { error: "That device isn't in Home Assistant any more." };
  if (!ALLOWED[role].has(s.domain)) return { error: role === 'child' ? "That one's for a grown-up." : 'Only Mykal or Rachel can change that one.' };
  const sensitive = SENSITIVE.has(s.domain) || (s.domain === 'cover' && /garage|gate/i.test(s.name + s.id));
  if (sensitive && !confirm) return { error: `Are you sure? (${s.name})`, confirm: true };
  const d = s.domain;
  const on = ['on', 'playing', 'open', 'opening', 'unlocked', 'heat', 'cool', 'auto'].includes(s.state);
  const plans = {
    toggle: () => (d === 'scene' || d === 'script') ? ['turn_on', {}]
      : d === 'cover' ? [on ? 'close_cover' : 'open_cover', {}]
      : d === 'lock' ? [s.state === 'locked' ? 'unlock' : 'lock', {}]
      : d === 'media_player' ? [s.state === 'off' ? 'turn_on' : 'turn_off', {}]
      : ['toggle', {}],
    on: () => (d === 'cover' ? ['open_cover', {}] : ['turn_on', {}]),
    off: () => (d === 'cover' ? ['close_cover', {}] : ['turn_off', {}]),
    brightness: () => (d === 'light' && num(value, 1, 100) !== null ? ['turn_on', { brightness_pct: num(value, 1, 100) }] : null),
    temperature: () => (d === 'climate' && num(value, 40, 95) !== null ? ['set_temperature', { temperature: num(value, 40, 95) }] : null),
    hvac_mode: () => (d === 'climate' && (s.attrs?.hvac_modes ?? []).includes(String(value)) ? ['set_hvac_mode', { hvac_mode: String(value) }] : null),
    open: () => (d === 'cover' ? ['open_cover', {}] : null),
    close: () => (d === 'cover' ? ['close_cover', {}] : null),
    stop: () => (d === 'cover' ? ['stop_cover', {}] : null),
    position: () => (d === 'cover' && num(value, 0, 100) !== null ? ['set_cover_position', { position: num(value, 0, 100) }] : null),
    lock: () => (d === 'lock' ? ['lock', {}] : null),
    unlock: () => (d === 'lock' ? ['unlock', {}] : null),
    play_pause: () => (d === 'media_player' ? ['media_play_pause', {}] : null),
    next: () => (d === 'media_player' ? ['media_next_track', {}] : null),
    previous: () => (d === 'media_player' ? ['media_previous_track', {}] : null),
    volume: () => (d === 'media_player' && num(value, 0, 100) !== null ? ['volume_set', { volume_level: num(value, 0, 100) / 100 }] : null),
    mute: () => (d === 'media_player' ? ['volume_mute', { is_volume_muted: !s.attrs?.is_volume_muted }] : null),
    speed: () => (d === 'fan' && num(value, 0, 100) !== null ? ['set_percentage', { percentage: num(value, 0, 100) }] : null),
  };
  const plan = plans[action]?.();
  if (!plan) return { error: `I can't do that with ${s.name}.` };
  await ha.call(d, plan[0], { entity_id: s.id, ...plan[1] });
  return { ok: true, did: plan[0] };
}

// ------------------------------------------------------------- understanding
const words = text => String(text ?? '').toLowerCase().replace(/['’]s\b/g, 's').match(/[a-z0-9]+/g)?.filter(w => !STOP.has(w)) ?? [];

/** What someone wants done, or null if it isn't a home-control request. */
export function parseCommand(text) {
  const t = String(text ?? '').trim().toLowerCase().replace(/[.!]+$/, '');
  let m;
  if ((m = /^(?:is|are)\s+(?:the\s+)?(.+?)\s+(on|off|open|closed|locked|unlocked|playing)\??$/.exec(t))) {
    return { action: 'status', target: m[1] };
  }
  if ((m = /\b(?:dim|brighten|set|turn)\s+(?:the\s+)?(.+?)\s+(?:to|at)\s+(\d{1,3})\s*(?:%|percent)/.exec(t))) {
    return { action: 'brightness', target: m[1], level: Math.max(1, Math.min(100, Number(m[2]))) };
  }
  if ((m = /^(?:please\s+)?dim\s+(?:the\s+)?(.+)$/.exec(t))) return { action: 'brightness', target: m[1], level: 30 };
  if ((m = /^(?:please\s+)?brighten\s+(?:the\s+)?(.+)$/.exec(t))) return { action: 'brightness', target: m[1], level: 100 };
  if ((m = /\b(?:turn|switch|shut|power|flip)\s+(on|off)\s+(?:the\s+)?(.+)$/.exec(t))) return { action: m[1], target: m[2] };
  if ((m = /\b(?:turn|switch|shut|power|flip)\s+(?:the\s+)?(.+?)\s+(on|off|down|up)$/.exec(t))) {
    return { action: ['on', 'up'].includes(m[2]) ? 'on' : 'off', target: m[1] };
  }
  if ((m = /^(?:the\s+)?(.+?\b(?:lights?|lamps?|tv|television|fan))\s+(on|off)$/.exec(t))) return { action: m[2], target: m[1] };
  if ((m = /^(lock|unlock)\s+(?:the\s+)?(.+)$/.exec(t))) return { action: m[1], target: m[2] };
  if ((m = /^(open|close)\s+(?:the\s+)?(.+?\b(?:garage|door|blinds?|shades?|curtains?|gate))$/.exec(t))) return { action: m[1], target: m[2] };
  return null;
}

export function kindOf(target) {
  const t = String(target ?? '').toLowerCase();
  return /\b(?:lights?|lamps?)\b/.test(t) ? 'light' : /\b(?:tv|television)\b/.test(t) ? 'media_player'
    : /\bfans?\b/.test(t) ? 'fan' : /\b(?:garage|blinds?|shades?|curtains?|gate)\b/.test(t) ? 'cover' : /\b(?:door|lock)\b/.test(t) ? 'lock' : null;
}

export function matchEntities(target, states) {
  const want = words(target);
  const everything = /\b(all|every|everything|whole house)\b/.test(String(target).toLowerCase());
  const kind = kindOf(target);
  const pool = kind ? states.filter(s => s.domain === kind) : states;
  if (everything && kind) return pool;
  const scored = pool.map(s => {
    const name = words(s.name).concat(words(s.id.split('.')[1].replace(/_/g, ' ')));
    const hits = want.filter(w => name.includes(w) || name.includes(w.replace(/s$/, ''))).length;
    return { s, score: hits / Math.max(1, want.length) };
  }).filter(x => x.score > 0).sort((a, b) => b.score - a.score);
  if (!scored.length) return kind && pool.length === 1 ? pool : [];
  const best = scored[0].score;
  return scored.filter(x => x.score === best).map(x => x.s).slice(0, 8);
}

const listNames = names => (names.length <= 2 ? names.join(' and ') : `${names.slice(0, -1).join(', ')} and ${names.at(-1)}`);
const pick = list => list[Math.floor(Math.random() * list.length)];

function serviceFor(action, domain) {
  if (action === 'lock' || action === 'unlock') return domain === 'lock' ? [action, {}] : null;
  if (action === 'open' || action === 'close') return domain === 'cover' ? [`${action}_cover`, {}] : domain === 'lock' ? [action === 'open' ? 'unlock' : 'lock', {}] : null;
  if (action === 'brightness') return domain === 'light' ? ['turn_on', {}] : null;
  if (action === 'on' || action === 'off') {
    if (domain === 'scene' || domain === 'script') return action === 'on' ? ['turn_on', {}] : null;
    if (domain === 'cover') return [action === 'on' ? 'open_cover' : 'close_cover', {}];
    if (domain === 'lock') return [action === 'on' ? 'lock' : 'unlock', {}];
    return [`turn_${action}`, {}];
  }
  return null;
}

/**
 * Runs a home command for someone. Returns { text, confirm? } where confirm
 * means Mavae is asking before doing something sensitive.
 */
export async function runCommand(ha, { text, member = {}, confirm = false }) {
  const cmd = parseCommand(text);
  if (!cmd) return null;
  if (!ha.configured()) {
    return { text: "I can't control the house yet. Home Assistant still needs to be connected (tools\\setup-home-assistant.ps1)." };
  }
  const role = member.is_admin ? 'admin' : (['child', 'extended family', 'adult'].includes(member.kind) ? member.kind : 'adult');
  const states = await ha.states();
  const found = matchEntities(cmd.target, states);
  if (!found.length) {
    const kind = kindOf(cmd.target);
    const options = kind ? states.filter(s => s.domain === kind).map(s => s.name) : [];
    if (options.length > 1) {
      return { text: `Which one? I see ${listNames(options.slice(0, 6))}${options.length > 6 ? ', and more' : ''}.` };
    }
    return { text: pick([`Hmm, I couldn't find "${cmd.target}" in Home Assistant. What is it called there?`, `I don't see anything called "${cmd.target}". Want to try its name from Home Assistant?`]) };
  }
  const names = found.map(f => f.name);
  if (cmd.action === 'status') {
    const parts = found.map(f => `${f.name} is ${f.state === 'on' && f.brightness ? `on at ${Math.round(f.brightness / 2.55)}%` : f.state.replace(/_/g, ' ')}`);
    return { text: `${parts.join('; ')}.` };
  }
  const allowed = found.filter(f => ALLOWED[role].has(f.domain));
  if (!allowed.length) {
    return { text: role === 'child'
      ? "That's one for a grown-up. Want me to let Mom or Dad know?"
      : `Only Mykal or Rachel can do that one.` };
  }
  const sensitive = allowed.some(f => SENSITIVE.has(f.domain) || (f.domain === 'cover' && /garage|gate/i.test(f.name + f.id)));
  if (sensitive && !confirm) {
    const verb = { lock: 'lock', unlock: 'unlock', open: 'open', close: 'close', on: 'turn on', off: 'turn off' }[cmd.action] ?? 'change';
    return { text: `Just to be sure: ${verb} ${listNames(allowed.map(f => f.name))}?`, confirm: true };
  }
  let done = 0;
  for (const f of allowed) {
    const svc = serviceFor(cmd.action, f.domain);
    if (!svc) continue;
    const data = { entity_id: f.id, ...(cmd.action === 'brightness' ? { brightness_pct: cmd.level } : {}) };
    await ha.call(f.domain, svc[0], data);
    done += 1;
  }
  if (!done) return { text: `I can't ${cmd.action} ${listNames(names)}, but I can turn things on and off.` };
  const what = listNames(allowed.map(f => f.name));
  const lines = {
    on: [`Done! ${what} ${allowed.length > 1 ? 'are' : 'is'} on.`, `There you go, ${what} on.`],
    off: [`Done, ${what} off.`, `Okay! ${what} ${allowed.length > 1 ? 'are' : 'is'} off now.`],
    brightness: [`Set ${what} to ${cmd.level}%.`, `${what} at ${cmd.level}%. Better?`],
    lock: [`Locked ${what}.`], unlock: [`Unlocked ${what}.`], open: [`Opening ${what}.`], close: [`Closing ${what}.`],
  };
  return { text: pick(lines[cmd.action] ?? [`Done.`]) };
}

export function registerHomeAssistantRoutes(app, { ha = new HomeAssistant(), limiter, bridgeKey, sameKey, log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 60, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Slow down a little, please.' } });

  app.post('/api/hub/home/command', limit, async (req, res) => {
    const key = bridgeKey?.();
    if (!key) return res.status(503).json({ error: 'Home Hub is not connected yet.' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    const text = typeof req.body?.text === 'string' ? req.body.text.slice(0, 300) : '';
    const member = req.body?.member && typeof req.body.member === 'object' ? req.body.member : {};
    try {
      const reply = await runCommand(ha, { text, member: { kind: member.kind, is_admin: member.is_admin === true }, confirm: req.body?.confirm === true });
      res.json(reply ?? { handled: false });
    } catch (error) {
      log.warn?.(`Home Assistant command failed: ${error?.message ?? error}`);
      res.json({ text: error?.code === 'bad_token'
        ? 'Home Assistant turned me away. The access token may have been removed; run tools\\setup-home-assistant.ps1 again.'
        : "I couldn't reach Home Assistant just now. Try again in a moment?" });
    }
  });

  const hubOnly = (req, res) => {
    const key = bridgeKey?.();
    if (!key) { res.status(503).json({ error: 'Home Hub is not connected yet.' }); return false; }
    if (!sameKey(req.get('x-hub-key') ?? '', key)) { res.status(401).json({ error: 'Not allowed.' }); return false; }
    return true;
  };
  const memberOf = req => {
    const m = req.body?.member && typeof req.body.member === 'object' ? req.body.member : {};
    return { kind: m.kind, is_admin: m.is_admin === true };
  };
  const haError = error => (error?.code === 'not_connected' ? 'Home Assistant is not connected yet (tools\\setup-home-assistant.ps1).'
    : error?.code === 'bad_token' ? 'Home Assistant refused the access token. Run tools\\setup-home-assistant.ps1 again.'
      : "Couldn't reach Home Assistant just now.");

  app.post('/api/hub/home/devices', limit, async (req, res) => {
    if (!hubOnly(req, res)) return;
    try {
      res.json({ connected: true, devices: await deviceList(ha, memberOf(req)) });
    } catch (error) {
      res.json({ connected: false, error: haError(error), devices: [] });
    }
  });

  app.post('/api/hub/home/action', limit, async (req, res) => {
    if (!hubOnly(req, res)) return;
    const b = req.body ?? {};
    const entityId = typeof b.entity_id === 'string' && /^[a-z_]+\.[a-z0-9_]+$/.test(b.entity_id) ? b.entity_id : '';
    const action = typeof b.action === 'string' ? b.action.slice(0, 20) : '';
    if (!entityId || !action) return res.status(400).json({ error: 'Which device, and what should it do?' });
    try {
      const out = await runAction(ha, { member: memberOf(req), entityId, action, value: b.value, confirm: b.confirm === true });
      res.status(out.error ? (out.confirm ? 409 : 403) : 200).json(out);
    } catch (error) {
      log.warn?.(`Home Assistant action failed: ${error?.message ?? error}`);
      res.status(502).json({ error: haError(error) });
    }
  });

  app.get('/api/admin/home-assistant/status', async (_req, res) => {
    if (!ha.configured()) return res.json({ connected: false, reason: 'Run tools\\setup-home-assistant.ps1 to connect Home Assistant.' });
    try {
      const states = await ha.states(true);
      const counts = {};
      for (const s of states) counts[s.domain] = (counts[s.domain] ?? 0) + 1;
      res.json({ connected: true, counts, devices: states.slice(0, 300).map(s => ({ id: s.id, name: s.name, state: s.state })) });
    } catch (error) {
      res.json({ connected: false, reason: error?.message ?? 'Home Assistant did not answer.' });
    }
  });
}
