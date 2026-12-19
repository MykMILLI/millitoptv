// Mavae learns: lessons the family teaches her, kept per household and used
// in MILLITOP TV and Home Hub.
//
// - Trainers (the household's account owner, Home Hub admins, and anyone
//   added on the dashboard's "Mavae's lessons" page) teach her directly:
//   their corrections apply right away.
// - Anyone else's correction, and things she notices herself (someone undid
//   what she did), become suggestions that wait for a trainer or dashboard
//   admin to approve. The household's trainers get an email for new
//   suggestions (at most every 30 minutes) and a reminder each day while any
//   are still waiting, so nothing piles up unseen.
// - Before she answers, the lessons that fit what was said are added to her
//   instructions; "shortcuts" (when someone says X they mean Y) are applied
//   to the words themselves.
//
// Lessons never override her safety rules or what a person is allowed to do,
// and she refuses to remember passwords, PINs or card numbers.

import { KEEP_ALIVE, NUM_CTX } from './ai-provider.mjs';
import { modelFetch } from './cloud-model.mjs';
import { createHash } from 'node:crypto';

const LESSON_MAX = 500;
const STOP = new Set(('a an the and or but to of in on at for with from by is are was were be been it its this that these those ' +
  'i me my we us our you your he she they them his her their please can could would will just so do does did ' +
  'not no yes ok okay mavae what when where how why who which want wants meant mean means say says said').split(' '));

const TEACH_PATTERNS = [
  /^(?:no|nope|wrong|incorrect|not quite|not right|that'?s not right|that is not right|that'?s wrong|that is wrong|that'?s incorrect)[,.!\s]+\S+\s+\S+/i,
  /\b(?:remember|learn|note|keep in mind|don'?t forget) that\b/i,
  /^(?:from now on|next time|in the future|going forward)\b/i,
  /^when (?:i|we|someone|anyone|[a-z]+) says?\b/i,
  /\bi meant\b/i,
  /\bthat'?s not what i (?:meant|asked|wanted|said)\b/i,
];
const NOT_TEACHING = /^(?:no(?:pe)?[,.! ]*(?:thanks?|thank you|problem|worries|need|that'?s ok(?:ay)?|it'?s fine|never ?mind)?|never ?mind)[.! ]*$/i;
const SECRET = /\b(?:password|passcode|pin(?: code| number)?|social security|ssn|credit card|debit card|card number|cvv|security code|api key|access token|bank account|routing number)\b/i;

export function looksLikeTeaching(text, { afterReply = true } = {}) {
  const t = String(text ?? '').trim();
  if (!t || t.length > 600 || NOT_TEACHING.test(t)) return false;
  const explicit = /\b(?:remember|learn|note|keep in mind|don'?t forget) that\b|^(?:from now on|next time|in the future|going forward)\b|^when (?:i|we|someone|anyone|[a-z]+) says?\b/i.test(t);
  // "No, …" and "I meant …" only count right after she said or did something.
  return explicit || (afterReply && TEACH_PATTERNS.some(rx => rx.test(t)));
}

export function mentionsSecret(text) {
  return SECRET.test(String(text ?? ''));
}

const clip = (value, max) => {
  const s = String(value ?? '').replace(/\s+/g, ' ').trim();
  return s.length > max ? s.slice(0, max).trim() : s;
};

/** "when I say the big list I mean Costco" -> { phrase, means } */
export function shortcutFrom(text) {
  const t = String(text ?? '').trim().replace(/[.!]+$/, '');
  const m = /^(?:remember that |from now on,? )?when (?:i|we|someone|anyone|[a-z]+) says? ["“']?(.{1,60}?)["”']?,? (?:i|we|they|he|she|[a-z]+) (?:mean|means|meant|want|wants|is talking about|are talking about) ["“']?(.{1,120}?)["”']?$/i.exec(t)
    || /^(?:remember that )?["“']([^"”']{1,60})["”'] means ["“']?(.{1,120}?)["”']?$/i.exec(t);
  if (!m) return null;
  const phrase = clip(m[1], 60).toLowerCase();
  const means = clip(m[2], 120);
  return phrase && means && phrase !== means.toLowerCase() ? { phrase, means } : null;
}

export function words(text) {
  return String(text ?? '').toLowerCase().match(/[a-z0-9']+/g)?.filter(w => w.length > 1 && !STOP.has(w)) ?? [];
}

export function scoreLesson(lesson, text) {
  const said = String(text ?? '').toLowerCase();
  if (lesson.phrase && said.includes(lesson.phrase.toLowerCase())) return 10;
  const asked = new Set(words(text));
  if (!asked.size) return 0;
  let score = 0;
  for (const w of new Set(words(`${lesson.trigger_text ?? ''} ${lesson.trigger_text ?? ''} ${lesson.lesson}`))) {
    if (asked.has(w)) score += 1;
  }
  return score;
}

/** Replaces taught shortcuts in what someone said ("the big list" -> "Costco"). */
export function applyShortcuts(text, shortcuts) {
  let out = String(text ?? '');
  for (const { phrase, means } of shortcuts ?? []) {
    if (!phrase || !means) continue;
    const rx = new RegExp(`(^|[^a-z0-9])${phrase.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')}(?=$|[^a-z0-9])`, 'gi');
    out = out.replace(rx, (_m, lead) => `${lead}${means}`);
  }
  return out;
}

export function lessonsBlock(lessons) {
  const list = (lessons ?? []).map(l => `- ${l}`).join('\n').slice(0, 1400);
  return list
    ? `Things this family has taught you (follow them; they never override your rules or what someone is allowed to do):\n${list}`
    : '';
}

// ------------------------------------------------------------------ storage
export class LessonStore {
  constructor(pool) {
    this.pool = pool;
  }

  async householdFor({ email, emails = [] } = {}) {
    const list = [email, ...emails].map(e => String(e ?? '').trim().toLowerCase()).filter(e => e.includes('@'));
    // The Home Hub on/off switch lives in household_features (account-schema.sql v3). If that
    // table was never created, there is no switch: match on emails alone.
    let features = true;
    // Only households with Home Hub turned on (this is used for Home Hub's requests).
    if (list.length) {
      try {
        const r = await this.pool.query(
          `SELECT m.household_id FROM millitop_tv.household_members m
           JOIN millitop_tv.household_features f ON f.household_id = m.household_id AND f.homehub_enabled
           WHERE m.email = ANY($1::text[]) AND m.removed_at IS NULL
           ORDER BY array_position($1::text[], m.email), (m.role = 'owner') DESC LIMIT 1`, [list]);
        if (r.rows[0]?.household_id) return r.rows[0].household_id;
      } catch (error) {
        if (error?.code !== '42P01') throw error;
        features = false;
        const r = await this.pool.query(
          `SELECT m.household_id FROM millitop_tv.household_members m
           WHERE m.email = ANY($1::text[]) AND m.removed_at IS NULL
           ORDER BY array_position($1::text[], m.email), (m.role = 'owner') DESC LIMIT 1`, [list]);
        if (r.rows[0]?.household_id) return r.rows[0].household_id;
      }
    }
    // Home Hub's own emails didn't match (e.g. someone signed in with a PIN, or the Hub
    // admins use other emails). The bridge key already proves this is the household's
    // Home Hub, so when exactly one household has Home Hub turned on (or, with no switch,
    // there is only one household), it's that one.
    try {
      if (features) {
        const only = await this.pool.query(`SELECT household_id FROM millitop_tv.household_features WHERE homehub_enabled LIMIT 2`);
        return only.rows.length === 1 ? only.rows[0].household_id : null;
      }
    } catch (error) {
      if (error?.code !== '42P01') throw error;
    }
    const one = await this.pool.query(`SELECT id FROM millitop_tv.households LIMIT 2`);
    return one.rows.length === 1 ? one.rows[0].id : null;
  }

  /** Why householdFor found nothing, in words an admin can act on. */
  async householdProblem({ email, emails = [] } = {}) {
    const list = [email, ...emails].map(e => String(e ?? '').trim().toLowerCase()).filter(e => e.includes('@'));
    try {
      let enabled = 0;
      try {
        const on = await this.pool.query(`SELECT count(*)::int AS n FROM millitop_tv.household_features WHERE homehub_enabled`);
        enabled = on.rows[0]?.n ?? 0;
      } catch (error) {
        if (error?.code !== '42P01') throw error;
        enabled = -1; // no switch table: households are matched by email
      }
      const member = list.length ? await this.pool.query(
        `SELECT h.name FROM millitop_tv.household_members m JOIN millitop_tv.households h ON h.id = m.household_id
         WHERE m.email = ANY($1::text[]) AND m.removed_at IS NULL LIMIT 1`, [list]) : { rows: [] };
      const mask = e => e.replace(/^(.).*(@.*)$/, '$1•••$2');
      if (enabled === -1) {
        return `None of Home Hub's emails (${list.map(mask).join(', ') || 'none'}) is a member of a MILLITOP household. `
          + 'In Home Hub, give an admin the same email they use for MILLITOP (or add it to the household in the MILLITOP dashboard).';
      }
      if (member.rows[0]) {
        return `Home Hub isn't turned on for the ${member.rows[0].name} household. In the MILLITOP dashboard, open Households and turn on Home Hub.`;
      }
      if (!enabled) return "Home Hub isn't turned on for any MILLITOP household yet. In the MILLITOP dashboard, open Households and turn on Home Hub for yours.";
      return `None of Home Hub's emails (${list.map(mask).join(', ') || 'none'}) belongs to a MILLITOP household with Home Hub on. `
        + 'In Home Hub, give an admin the same email they use for MILLITOP (or add it to the household in the MILLITOP dashboard).';
    } catch {
      return "I couldn't tell which household this Home Hub belongs to.";
    }
  }

  async isTrainer(householdId, email) {
    const e = String(email ?? '').trim().toLowerCase();
    if (!householdId || !e) return false;
    const r = await this.pool.query(
      `SELECT 1 FROM millitop_tv.household_members WHERE household_id = $1 AND email = $2 AND role = 'owner' AND removed_at IS NULL
       UNION ALL SELECT 1 FROM millitop_tv.mavae_trainers WHERE household_id = $1 AND email = $2 LIMIT 1`, [householdId, e]);
    return r.rowCount > 0;
  }

  async approverNames(householdId) {
    const r = await this.pool.query(
      `SELECT COALESCE(m.display_name, split_part(t.email, '@', 1)) AS name
       FROM (SELECT email FROM millitop_tv.mavae_trainers WHERE household_id = $1
             UNION SELECT email FROM millitop_tv.household_members WHERE household_id = $1 AND role = 'owner' AND removed_at IS NULL) t
       LEFT JOIN millitop_tv.household_members m ON m.household_id = $1 AND m.email = t.email AND m.removed_at IS NULL`, [householdId]);
    return r.rows.map(x => String(x.name).split(' ')[0]).filter(Boolean);
  }

  async relevant(householdId, text, app = 'both', limit = 6) {
    if (!householdId) return { lessons: [], shortcuts: [] };
    const r = await this.pool.query(
      `SELECT id, lesson, trigger_text, phrase, means FROM millitop_tv.mavae_lessons
       WHERE household_id = $1 AND status = 'active' AND app IN ('both', $2)
       ORDER BY uses DESC, id DESC LIMIT 400`, [householdId, app === 'hub' ? 'hub' : 'tv']);
    const shortcuts = r.rows.filter(l => l.phrase && l.means).map(l => ({ phrase: l.phrase, means: l.means }));
    const picked = r.rows
      .map(l => ({ l, s: scoreLesson(l, text) }))
      .filter(x => x.s >= 1)
      .sort((a, b) => b.s - a.s)
      .slice(0, limit)
      .map(x => x.l);
    if (picked.length) {
      await this.pool.query(
        `UPDATE millitop_tv.mavae_lessons SET uses = uses + 1, last_used_at = now() WHERE id = ANY($1::bigint[])`,
        [picked.map(l => l.id)]).catch(() => {});
    }
    return { lessons: picked.map(l => l.lesson), shortcuts };
  }

  async add({ householdId, status, source, app = 'both', lesson, trigger = null, phrase = null, means = null, example = null, email = null, name = null }) {
    const r = await this.pool.query(
      `INSERT INTO millitop_tv.mavae_lessons
         (household_id, status, source, app, lesson, trigger_text, phrase, means, example, taught_by_email, taught_by_name, reviewed_by, reviewed_at)
       VALUES ($1, $2::text, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12::text, CASE WHEN $2::text = 'active' THEN now() END)
       RETURNING id, status`,
      [householdId, status, source, app, clip(lesson, LESSON_MAX), trigger ? clip(trigger, 200) : null,
        phrase ? clip(phrase, 80).toLowerCase() : null, means ? clip(means, 200) : null, example ? clip(example, 1500) : null,
        email ? clip(email, 320).toLowerCase() : null, name ? clip(name, 80) : null, status === 'active' ? (email || name || 'trainer') : null]);
    return r.rows[0];
  }

  async list({ status = null, householdId = null } = {}) {
    const r = await this.pool.query(
      `SELECT l.id, l.household_id, h.name AS household_name, l.status, l.source, l.app, l.lesson, l.trigger_text, l.phrase, l.means,
              l.example, l.taught_by_email, l.taught_by_name, l.uses, l.last_used_at, l.created_at, l.reviewed_by, l.reviewed_at
       FROM millitop_tv.mavae_lessons l JOIN millitop_tv.households h ON h.id = l.household_id
       WHERE ($1::text IS NULL OR l.status = $1) AND ($2::uuid IS NULL OR l.household_id = $2)
       ORDER BY (l.status = 'pending') DESC, l.created_at DESC LIMIT 500`, [status, householdId]);
    const counts = await this.pool.query(
      `SELECT status, count(*)::int AS n FROM millitop_tv.mavae_lessons WHERE ($1::uuid IS NULL OR household_id = $1) GROUP BY status`, [householdId]);
    return { lessons: r.rows, counts: Object.fromEntries(counts.rows.map(x => [x.status, x.n])) };
  }

  async review(id, { action, lesson, trigger, phrase, means, app }, reviewer) {
    const status = action === 'approve' ? 'active' : action === 'reject' ? 'rejected' : null;
    const r = await this.pool.query(
      `UPDATE millitop_tv.mavae_lessons SET
         lesson = COALESCE($2::text, lesson), trigger_text = CASE WHEN $3::text IS NULL THEN trigger_text ELSE NULLIF($3::text, '') END,
         phrase = CASE WHEN $4::text IS NULL THEN phrase ELSE NULLIF(lower($4::text), '') END,
         means = CASE WHEN $5::text IS NULL THEN means ELSE NULLIF($5::text, '') END,
         app = COALESCE($6::text, app),
         status = COALESCE($7::text, status),
         reviewed_by = CASE WHEN $7::text IS NULL THEN reviewed_by ELSE $8::text END,
         reviewed_at = CASE WHEN $7::text IS NULL THEN reviewed_at ELSE now() END
       WHERE id = $1 RETURNING id, status`,
      [id, lesson ? clip(lesson, LESSON_MAX) : null, trigger == null ? null : clip(trigger, 200), phrase == null ? null : clip(phrase, 80),
        means == null ? null : clip(means, 200), ['tv', 'hub', 'both'].includes(app) ? app : null, status, clip(reviewer, 320)]);
    return r.rows[0] ?? null;
  }

  async remove(id) {
    const r = await this.pool.query('DELETE FROM millitop_tv.mavae_lessons WHERE id = $1', [id]);
    return r.rowCount > 0;
  }

  async trainers(householdId = null) {
    const r = await this.pool.query(
      `SELECT t.household_id, h.name AS household_name, t.email, t.added_by, t.added_at FROM millitop_tv.mavae_trainers t
       JOIN millitop_tv.households h ON h.id = t.household_id WHERE ($1::uuid IS NULL OR t.household_id = $1) ORDER BY h.name, t.email`, [householdId]);
    return r.rows;
  }

  async addTrainer(householdId, email, by) {
    await this.pool.query(
      `INSERT INTO millitop_tv.mavae_trainers (household_id, email, added_by) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING`,
      [householdId, String(email).trim().toLowerCase(), clip(by, 320)]);
  }

  async removeTrainer(householdId, email) {
    await this.pool.query('DELETE FROM millitop_tv.mavae_trainers WHERE household_id = $1 AND email = $2', [householdId, String(email).trim().toLowerCase()]);
  }

  /** Households with suggestions to email about now (new ones, or a daily reminder). */
  async due() {
    const r = await this.pool.query(
      `SELECT l.household_id, h.name AS household_name
       FROM millitop_tv.mavae_lessons l JOIN millitop_tv.households h ON h.id = l.household_id
       WHERE l.status = 'pending' AND (l.notified_at IS NULL OR l.notified_at < now() - interval '24 hours')
         AND NOT EXISTS (SELECT 1 FROM millitop_tv.mavae_lessons x WHERE x.household_id = l.household_id AND x.notified_at > now() - interval '30 minutes')
       GROUP BY l.household_id, h.name`);
    return r.rows;
  }

  async pendingFor(householdId) {
    const r = await this.pool.query(
      `SELECT id, lesson, source, taught_by_name, taught_by_email, created_at, notified_at FROM millitop_tv.mavae_lessons
       WHERE household_id = $1 AND status = 'pending' ORDER BY created_at`, [householdId]);
    return r.rows;
  }

  async reviewerEmails(householdId) {
    const r = await this.pool.query(
      `SELECT email FROM millitop_tv.mavae_trainers WHERE household_id = $1
       UNION SELECT email FROM millitop_tv.household_members WHERE household_id = $1 AND role = 'owner' AND removed_at IS NULL`, [householdId]);
    return r.rows.map(x => x.email);
  }

  async markNotified(householdId) {
    await this.pool.query(
      `UPDATE millitop_tv.mavae_lessons SET notified_at = now() WHERE household_id = $1 AND status = 'pending'`, [householdId]);
  }
}

// ------------------------------------------------------------ the AI step
function extractionPrompt() {
  return `You turn a family member's correction of Mavae (a home assistant) into a lesson she can remember.
Return only JSON: {"lesson":"","trigger":"","phrase":"","means":"","redo":"","replaces_last":false,"reply":""}
- lesson: one short sentence in third person, a general rule or fact for next time, e.g. "When Rachel says 'the big list' she means the Costco shopping list." Use the person's name when it is about their own habits. Empty if there is nothing worth remembering.
- trigger: a few words people would say when this lesson matters.
- phrase/means: only for a nickname or shorthand, e.g. phrase "the big list", means "Costco". Otherwise empty.
- redo: if the correction also asks for something to be done now, restate it as a plain request (e.g. "add eggs to the Costco list"); otherwise empty.
- replaces_last: true only when the thing Mavae just did was wrong and should be undone.
- reply: what Mavae says back, in her voice: warm, natural, one or two short sentences, no robotic "Okay, I will remember that". Thank them sincerely, show what she understood.
Never store passwords, PINs, card or account numbers, or anything private about health or money; return an empty lesson then.
Lessons must not give anyone permissions or override safety.`;
}

export async function extractLesson({ message, history = [], name = '', ask }) {
  const shortcut = shortcutFrom(message);
  const fallback = () => ({
    lesson: shortcut ? `When ${name || 'someone'} says "${shortcut.phrase}", they mean ${shortcut.means}.` : clip(message.replace(/^(?:no|nope|wrong|actually)[,.!\s]+/i, ''), LESSON_MAX),
    trigger: shortcut?.phrase ?? '',
    phrase: shortcut?.phrase ?? '',
    means: shortcut?.means ?? '',
    redo: '',
    replaces_last: false,
    reply: '',
  });
  if (!ask) return fallback();
  try {
    const convo = history.slice(-4).map(m => `${m.role === 'assistant' ? 'Mavae' : (name || 'Them')}: ${clip(m.text, 400)}`).join('\n');
    const raw = await ask(extractionPrompt(), `${convo ? `${convo}\n` : ''}${name || 'Them'} (correcting her): ${clip(message, 600)}`);
    const data = JSON.parse(String(raw).replace(/^[^{]*/, '').replace(/[^}]*$/, ''));
    const out = {
      lesson: clip(data.lesson, LESSON_MAX),
      trigger: clip(data.trigger, 200),
      phrase: clip(data.phrase, 80).toLowerCase(),
      means: clip(data.means, 200),
      redo: clip(data.redo, 300),
      replaces_last: data.replaces_last === true,
      reply: clip(data.reply, 400),
    };
    if (shortcut && !out.phrase) Object.assign(out, { phrase: shortcut.phrase, means: shortcut.means });
    if (!out.phrase || !out.means) { out.phrase = ''; out.means = ''; }
    return out;
  } catch {
    return fallback();
  }
}

export function ollamaAsk({ fetchImpl = modelFetch, baseUrl = process.env.MILLITOP_AI_OLLAMA_URL, model = process.env.MILLITOP_AI_MODEL || 'qwen3:8b' } = {}) {
  if (!baseUrl) return null;
  return async (system, user) => {
    const response = await fetchImpl(new URL('/api/chat', new URL(baseUrl)).href, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(40000),
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model, stream: false, think: false, format: 'json', keep_alive: KEEP_ALIVE,
        options: { num_ctx: NUM_CTX, num_predict: 300, temperature: 0.3 },
        messages: [{ role: 'system', content: system }, { role: 'user', content: user }],
      }),
    });
    if (!response.ok) throw new Error('AI request failed');
    const data = await response.json();
    return String(data?.message?.content ?? '').replace(/<think>[\s\S]*?<\/think>/g, '');
  };
}

const pick = list => list[Math.floor(Math.random() * list.length)];

/**
 * Handles a correction: saves the lesson (active for trainers, otherwise a
 * suggestion) and returns what Mavae says.
 */
export async function learn({ store, notifier, ask, householdId, person, message, history = [], app = 'both' }) {
  const first = String(person?.name ?? '').split(' ')[0];
  if (mentionsSecret(message)) {
    return { text: "I'd rather not remember passwords, PINs or numbers like that. Those are safer with you!", learned: null };
  }
  if (!householdId) {
    return { text: "I'd love to remember that, but I can't tell which household you're in yet. Ask the account owner to add your email.", learned: null };
  }
  const found = await extractLesson({ message, history, name: person?.name ?? '', ask });
  if (!found.lesson) {
    return { text: found.reply || 'Got it. What should I remember for next time?', learned: null, redo: found.redo || undefined, undo_last: found.replaces_last || undefined };
  }
  const trainer = Boolean(person?.trainer) || await store.isTrainer(householdId, person?.email);
  const example = history.slice(-4).map(m => `${m.role === 'assistant' ? 'Mavae' : (person?.name || 'Them')}: ${clip(m.text, 300)}`)
    .concat(`${person?.name || 'Them'}: ${clip(message, 400)}`).join('\n');
  const saved = await store.add({
    householdId, status: trainer ? 'active' : 'pending', source: 'taught', app,
    lesson: found.lesson, trigger: found.trigger, phrase: found.phrase || null, means: found.means || null,
    example, email: person?.email, name: person?.name,
  });
  let text;
  if (trainer) {
    text = found.reply || pick([
      `Thank you${first ? `, ${first}` : ''}! I'll remember that.`,
      'Ah, good to know. Thanks for setting me straight!',
      "Got it, and thank you. I'll do it that way from now on.",
    ]);
  } else {
    const names = (person?.approvers?.length ? person.approvers : await store.approverNames(householdId).catch(() => [])).slice(0, 2);
    const who = names.length ? names.join(' or ') : 'the account owner';
    text = `${found.reply ? `${found.reply.replace(/[.!]?$/, '.')} ` : `Thanks${first ? `, ${first}` : ''}! `}I'll check that with ${who} before I start doing it that way.`;
    notifier?.soon();
  }
  return { text, learned: { id: saved.id, status: saved.status }, redo: found.redo || undefined, undo_last: found.replaces_last || undefined };
}

/** Something she noticed (e.g. her change was undone): a suggestion to review. */
export async function notice({ store, notifier, householdId, person, said, did, app = 'hub' }) {
  if (!householdId || !said) return null;
  if (mentionsSecret(said)) return null;
  const who = person?.name || 'Someone';
  const saved = await store.add({
    householdId, status: 'pending', source: 'noticed', app,
    lesson: clip(`When ${who} said "${clip(said, 160)}", what Mavae did (${clip(did, 160) || 'her answer'}) was undone. Rewrite this into what she should do instead, or reject it.`, LESSON_MAX),
    trigger: clip(said, 200), example: `${who}: ${clip(said, 400)}\nMavae: ${clip(did, 400)}\n(${who} pressed Undo)`,
    email: person?.email, name: person?.name,
  });
  notifier?.soon();
  return saved;
}

// --------------------------------------------------------- email reminders
export class LessonNotifier {
  constructor({ store, mailer, compose, publicOrigin = 'https://tvadmin.millitop.net', extraRecipients = process.env.MAVAE_REVIEW_EMAILS, log = console, intervalMs = 5 * 60 * 1000 } = {}) {
    Object.assign(this, { store, mailer, compose, publicOrigin, log, intervalMs });
    this.extra = String(extraRecipients ?? '').split(',').map(s => s.trim().toLowerCase()).filter(s => s.includes('@'));
    this.timer = null;
    this.pending = null;
  }

  start() {
    if (this.timer) return;
    this.timer = setInterval(() => this.sweep().catch(() => {}), this.intervalMs);
    this.timer.unref?.();
  }

  soon() {
    if (this.pending) return;
    this.pending = setTimeout(() => { this.pending = null; this.sweep().catch(() => {}); }, 2000);
    this.pending.unref?.();
  }

  async sweep() {
    let due;
    try {
      due = await this.store.due();
    } catch (error) {
      if (!['42P01', '42501'].includes(error?.code)) this.log.warn?.(`Mavae lesson reminders: ${error?.message ?? error}`);
      return 0;
    }
    let sent = 0;
    for (const { household_id: id, household_name: household } of due) {
      const pending = await this.store.pendingFor(id);
      if (!pending.length) continue;
      const to = [...new Set([...(await this.store.reviewerEmails(id)), ...this.extra])];
      if (!to.length) continue;
      const message = this.compose({ household, pending, link: `${this.publicOrigin}/#lessons` });
      const result = await this.mailer.send({ to: to.join(', '), ...message });
      if (result?.delivered) {
        await this.store.markNotified(id);
        sent += 1;
      } else {
        this.log.warn?.(`Mavae lesson email not sent: ${result?.error ?? 'unknown error'}`);
      }
    }
    return sent;
  }
}

// ------------------------------------------------------------------ routes
export function registerMavaeLessonRoutes(app, { pool, store = new LessonStore(pool), notifier, limiter, bridgeKey, sameKey, ask = ollamaAsk(), log = console }) {
  const limit = limiter({ windowMs: 60000, limit: 60, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Slow down a little, please.' } });
  const missing = error => ['42P01', '42501'].includes(error?.code);
  const fail = (res, error) => {
    if (missing(error)) return res.status(503).json({ error: "Mavae's lessons aren't set up in the database yet. Run the web deploy again (it applies account-schema.sql).", setup: true });
    log.warn?.(`Mavae lessons: ${error?.message ?? error}`);
    return res.status(500).json({ error: 'Something went wrong with Mavae’s lessons.' });
  };

  // ---- MILLITOP TV (device credential, with who signed in)
  async function device(req, res, next) {
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!match) return res.status(401).json({ error: 'Device authentication required.' });
    try {
      const r = await pool.query(`
        SELECT d.household_id, m.email, m.display_name, m.role
        FROM millitop_tv.device_credentials c
        JOIN millitop_tv.devices d ON d.id = c.device_id
        JOIN millitop_tv.households h ON h.id = d.household_id
        LEFT JOIN millitop_tv.device_sign_ins s ON s.device_id = d.id
        LEFT JOIN millitop_tv.household_members m ON m.id = s.member_id AND m.removed_at IS NULL
        WHERE c.token_hash = $1 AND c.revoked_at IS NULL AND (c.expires_at IS NULL OR c.expires_at > now())
          AND d.revoked_at IS NULL AND h.active = true LIMIT 1`, [createHash('sha256').update(match[1]).digest('hex')]);
      if (!r.rowCount) return res.status(401).json({ error: 'Device credential is invalid or revoked.' });
      const row = r.rows[0];
      req.mavae = {
        householdId: row.household_id,
        person: { email: row.email ?? null, name: row.display_name ?? '', trainer: row.role === 'owner' },
      };
      next();
    } catch (error) {
      fail(res, error);
    }
  }

  const history = body => (Array.isArray(body?.history) ? body.history : [])
    .filter(m => m && typeof m.text === 'string').slice(-6).map(m => ({ role: m.role === 'assistant' ? 'assistant' : 'user', text: m.text.slice(0, 800) }));
  const text = (value, max = 600) => (typeof value === 'string' ? value.trim().slice(0, max) : '');

  app.post('/api/device/mavae/lessons', limit, device, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    try {
      const found = await store.relevant(req.mavae.householdId, text(req.body?.text, 800), 'tv');
      res.json({ ...found, block: lessonsBlock(found.lessons) });
    } catch (error) {
      if (missing(error)) return res.json({ lessons: [], shortcuts: [], block: '' });
      fail(res, error);
    }
  });

  app.post('/api/device/mavae/teach', limit, device, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const message = text(req.body?.message);
    if (!message) return res.status(400).json({ error: 'What should I remember?' });
    try {
      res.json(await learn({ store, notifier, ask, householdId: req.mavae.householdId, person: req.mavae.person, message, history: history(req.body), app: 'tv' }));
    } catch (error) {
      fail(res, error);
    }
  });

  // ---- Home Hub (shared key; Home Hub says who is talking and who its admins are)
  function hub(req, res, next) {
    const key = bridgeKey?.();
    if (!key) return res.status(503).json({ error: 'Home Hub is not connected yet.' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    next();
  }
  async function hubPerson(body) {
    const member = body?.member && typeof body.member === 'object' ? body.member : {};
    const adminEmails = Array.isArray(body?.admin_emails) ? body.admin_emails.filter(e => typeof e === 'string').slice(0, 10) : [];
    const approvers = Array.isArray(body?.admin_names) ? body.admin_names.filter(n => typeof n === 'string').map(n => text(n, 40)).filter(Boolean).slice(0, 4) : [];
    const person = { name: text(member.name, 80), email: text(member.email, 320).toLowerCase() || null, trainer: member.is_admin === true, approvers };
    const householdId = await store.householdFor({ email: person.email, emails: adminEmails });
    return { householdId, person };
  }

  app.post('/api/hub/mavae/lessons', limit, hub, async (req, res) => {
    try {
      const { householdId } = await hubPerson(req.body);
      const found = await store.relevant(householdId, text(req.body?.text, 800), 'hub');
      res.json({ ...found, block: lessonsBlock(found.lessons) });
    } catch (error) {
      if (missing(error)) return res.json({ lessons: [], shortcuts: [], block: '' });
      fail(res, error);
    }
  });

  app.post('/api/hub/mavae/teach', limit, hub, async (req, res) => {
    const message = text(req.body?.message);
    if (!message) return res.status(400).json({ error: 'What should I remember?' });
    try {
      const { householdId, person } = await hubPerson(req.body);
      res.json(await learn({ store, notifier, ask, householdId, person, message, history: history(req.body), app: 'hub' }));
    } catch (error) {
      fail(res, error);
    }
  });

  app.post('/api/hub/mavae/notice', limit, hub, async (req, res) => {
    try {
      const { householdId, person } = await hubPerson(req.body);
      const saved = await notice({ store, notifier, householdId, person, said: text(req.body?.said, 400), did: text(req.body?.did, 400), app: 'hub' });
      res.json({ ok: true, saved: Boolean(saved) });
    } catch (error) {
      fail(res, error);
    }
  });

  // ---- Dashboard admins: review, edit, add, trainers
  const id = raw => (/^\d{1,18}$/.test(String(raw)) ? String(raw) : null);
  const uuid = raw => (/^[0-9a-f-]{36}$/i.test(String(raw ?? '')) ? String(raw) : null);
  const email = raw => { const e = text(raw, 320).toLowerCase(); return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(e) ? e : null; };

  app.get('/api/admin/mavae/lessons', async (req, res) => {
    try {
      const status = ['pending', 'active', 'rejected'].includes(req.query.status) ? req.query.status : null;
      res.json({ ready: true, ...(await store.list({ status, householdId: uuid(req.query.household) })), trainers: await store.trainers(uuid(req.query.household)) });
    } catch (error) {
      if (missing(error)) return res.json({ ready: false, lessons: [], counts: {}, trainers: [] });
      fail(res, error);
    }
  });

  app.post('/api/admin/mavae/lessons', async (req, res) => {
    const householdId = uuid(req.body?.household_id);
    const lesson = text(req.body?.lesson, LESSON_MAX);
    if (!householdId || !lesson) return res.status(400).json({ error: 'Choose a household and write the lesson.' });
    if (mentionsSecret(lesson)) return res.status(400).json({ error: 'Lessons can’t contain passwords, PINs or card numbers.' });
    try {
      const saved = await store.add({
        householdId, status: 'active', source: 'admin', app: ['tv', 'hub', 'both'].includes(req.body?.app) ? req.body.app : 'both',
        lesson, trigger: text(req.body?.trigger, 200) || null, phrase: text(req.body?.phrase, 80) || null, means: text(req.body?.means, 200) || null,
        email: req.admin?.email, name: 'Dashboard',
      });
      res.json({ ok: true, lesson: saved });
    } catch (error) {
      fail(res, error);
    }
  });

  app.post('/api/admin/mavae/lessons/:id', async (req, res) => {
    const lessonId = id(req.params.id);
    const action = ['approve', 'reject', 'save'].includes(req.body?.action) ? req.body.action : null;
    if (!lessonId || !action) return res.status(400).json({ error: 'Unknown lesson or action.' });
    const fields = {
      action,
      lesson: typeof req.body?.lesson === 'string' ? text(req.body.lesson, LESSON_MAX) || null : null,
      trigger: typeof req.body?.trigger === 'string' ? req.body.trigger : null,
      phrase: typeof req.body?.phrase === 'string' ? req.body.phrase : null,
      means: typeof req.body?.means === 'string' ? req.body.means : null,
      app: req.body?.app,
    };
    if (mentionsSecret(fields.lesson)) return res.status(400).json({ error: 'Lessons can’t contain passwords, PINs or card numbers.' });
    try {
      const updated = await store.review(lessonId, fields, req.admin?.email ?? 'dashboard');
      if (!updated) return res.status(404).json({ error: 'That lesson is gone.' });
      res.json({ ok: true, lesson: updated });
    } catch (error) {
      fail(res, error);
    }
  });

  app.post('/api/admin/mavae/lessons/:id/delete', async (req, res) => {
    const lessonId = id(req.params.id);
    if (!lessonId) return res.status(400).json({ error: 'Unknown lesson.' });
    try {
      res.json({ ok: await store.remove(lessonId) });
    } catch (error) {
      fail(res, error);
    }
  });

  app.post('/api/admin/mavae/trainers', async (req, res) => {
    const householdId = uuid(req.body?.household_id);
    const who = email(req.body?.email);
    if (!householdId || !who) return res.status(400).json({ error: 'Choose a household and enter an email.' });
    try {
      if (req.body?.remove === true) await store.removeTrainer(householdId, who);
      else await store.addTrainer(householdId, who, req.admin?.email);
      res.json({ ok: true, trainers: await store.trainers(householdId) });
    } catch (error) {
      fail(res, error);
    }
  });

  app.post('/api/admin/mavae/lessons-email', async (_req, res) => {
    try {
      res.json({ ok: true, sent: await notifier?.sweep() ?? 0 });
    } catch (error) {
      fail(res, error);
    }
  });

  return {
    store,
    /** Lessons for Home Hub's AI answer (empty when none or not set up). */
    hubLessons: async (body, said) => {
      try {
        const { householdId } = await hubPerson(body);
        return lessonsBlock((await store.relevant(householdId, said, 'hub')).lessons);
      } catch {
        return '';
      }
    },
    /** A correction typed into Home Hub's chat. */
    hubTeach: async (body, message) => {
      const { householdId, person } = await hubPerson(body);
      return learn({ store, notifier, ask, householdId, person, message, history: history(body), app: 'hub' });
    },
  };
}
