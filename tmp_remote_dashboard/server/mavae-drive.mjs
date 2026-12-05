// Mavae in Drive: lets the same Mavae find, read, play and save files in a
// person's own Drive, from MILLITOP TV or Home Hub.
//
// - Each person links their own Drive once (Drive's pairing flow: they approve
//   in their signed-in Drive; the credential comes straight to this server).
// - The credential is stored sealed, per household + email, and every call is
//   made as that person, so Drive's own permissions apply.
// - She can create and organise but never delete or overwrite (Drive enforces
//   this too). Nothing here logs credentials, file text or stream links.

import { createCipheriv, createDecipheriv, createHash, hkdfSync, randomBytes } from 'node:crypto';

const FIRST_LINK_TTL_MS = 5 * 60 * 1000;
const KINDS = ['any', 'video', 'audio', 'image', 'text', 'document', 'folder'];
const clip = (value, max) => String(value ?? '').replace(/\s+/g, ' ').trim().slice(0, max);

export const DRIVE_TOOLS = ['drive.link', 'drive.search', 'drive.about', 'drive.meetings', 'drive.play', 'drive.note', 'drive.playlist', 'drive.folder', 'drive.move'];
export const isDriveTool = tool => DRIVE_TOOLS.includes(tool);

export function defaultDriveUrl(env = process.env) {
  return env.MAVAE_DRIVE_URL?.trim() || 'https://files.millitop.net';
}

/** A meeting summary written by Drive (`<id>.brief.txt`), or null if it is not one. */
export function parseBrief(text) {
  try {
    const b = JSON.parse(String(text ?? ''));
    if (!b || b.v !== 1 || typeof b.title !== 'string' || !Array.isArray(b.points) || !Array.isArray(b.followups)) return null;
    return b;
  } catch {
    return null;
  }
}

/** Plain text the model can answer from. Shorter lines first; no email addresses exist in a summary. */
export function meetingsDigest(briefs) {
  const out = [];
  for (const b of briefs) {
    out.push(`MEETING: ${clip(b.title, 120)}${b.date ? ` (${clip(b.date, 60)})` : ''} [${clip(b.status, 12)}]`);
    const pts = b.points.slice(0, 40);
    if (pts.length) out.push('Points: ' + pts.map(p => `${clip(p.name, 100)}${p.office ? ` [${clip(p.office, 40)}]` : ''} ${p.priority ?? ''}${p.due ? ` due ${clip(p.due, 30)}` : ''}${p.done ? ' (covered)' : ''}${p.roadblock ? ` roadblock: ${clip(p.roadblock, 120)}` : ''}${p.openQuestions?.length ? ` open question: ${clip(p.openQuestions[0], 120)}` : ''}`).join('; '));
    const files = (b.files ?? []).slice(0, 40);
    if (files.length) out.push('Attached: ' + files.map(f => `${clip(f.name, 80)} (${clip(f.kind, 10)}${f.point ? `, for ${clip(f.point, 60)}` : ''}${f.path ? `, in Drive at ${clip(f.path, 160)}` : ''})`).join('; '));
    const dec = (b.decisions ?? []).slice(0, 20);
    if (dec.length) out.push('Decisions: ' + dec.map(d => `${clip(d.point, 80)}: ${clip(d.question, 100)} -> ${clip(d.answer, 60)}`).join('; '));
    const open = b.followups.filter(f => !f.done).slice(0, 40);
    out.push(open.length
      ? 'Open follow-ups:\n' + open.map(f => `- ${clip(f.text, 160)}${f.owner ? ` (owner ${clip(f.owner, 40)})` : ' (no owner yet)'}${f.due ? ` due ${clip(f.due, 30)}` : ''}${f.place ? ` at ${clip(f.place, 120)}` : ''}${f.date ? ` on ${clip(f.date, 10)}` : ''}${f.time ? ` ${clip(f.time, 5)}` : ''}${f.calendar ? ' [marked for the family calendar]' : ''}`).join('\n')
      : 'Open follow-ups: none.');
    out.push('');
  }
  return out.join('\n').slice(0, 12000);
}

/** Seals Drive credentials with a key derived from the server secret. */
export class DriveSealer {
  constructor(master) {
    if (typeof master !== 'string' || master.length < 8) throw new Error('Mavae Drive master secret is too short.');
    this.key = Buffer.from(hkdfSync('sha256', master, 'millitop-mavae-drive-v1', 'drive-credential', 32));
  }

  seal(value) {
    const iv = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', this.key, iv);
    const body = Buffer.concat([cipher.update(String(value), 'utf8'), cipher.final()]);
    return [iv, cipher.getAuthTag(), body].map(b => b.toString('base64url')).join('.');
  }

  open(text) {
    const [iv, tag, body] = String(text ?? '').split('.').map(p => Buffer.from(p, 'base64url'));
    if (!iv || iv.length !== 12 || !tag || tag.length !== 16 || !body) throw new Error('Sealed value is invalid.');
    const decipher = createDecipheriv('aes-256-gcm', this.key, iv);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(body), decipher.final()]).toString('utf8');
  }
}

/** Who a Drive link belongs to: one household member. */
const personKey = (householdId, email) => `${householdId}|${String(email ?? '').trim().toLowerCase()}`;
export const validEmail = email => /^[^\s@]{1,160}@[^\s@]{1,160}\.[^\s@]{1,160}$/.test(String(email ?? '').trim());

export class DriveLinkStore {
  constructor(pool, sealer) {
    this.pool = pool;
    this.sealer = sealer;
  }

  async get(householdId, email) {
    const r = await this.pool.query(
      `SELECT token_sealed, drive_user, expires_at FROM millitop_tv.mavae_drive_links
       WHERE household_id = $1 AND email = $2 AND expires_at > now()`, [householdId, String(email).trim().toLowerCase()]);
    const row = r.rows[0];
    if (!row) return null;
    try {
      return { token: this.sealer.open(row.token_sealed), user: row.drive_user, expiresAt: row.expires_at };
    } catch {
      // Sealed with a different server secret: treat as not linked.
      return null;
    }
  }

  async save(householdId, email, { token, user, expiresAt }) {
    await this.pool.query(
      `INSERT INTO millitop_tv.mavae_drive_links (household_id, email, token_sealed, drive_user, expires_at)
       VALUES ($1, $2, $3, $4, $5)
       ON CONFLICT (household_id, email) DO UPDATE
         SET token_sealed = EXCLUDED.token_sealed, drive_user = EXCLUDED.drive_user,
             expires_at = EXCLUDED.expires_at, linked_at = now()`,
      [householdId, String(email).trim().toLowerCase(), this.sealer.seal(token), clip(user, 80) || null, expiresAt]);
  }

  async remove(householdId, email) {
    await this.pool.query('DELETE FROM millitop_tv.mavae_drive_links WHERE household_id = $1 AND email = $2',
      [householdId, String(email).trim().toLowerCase()]);
  }
}

class DriveError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

/** Talks to Drive's /api/mavae routes and its pairing flow. */
export class DriveClient {
  constructor({ baseUrl = defaultDriveUrl(), fetchImpl = fetch, allowInsecure = false } = {}) {
    const base = new URL(baseUrl);
    if (base.protocol !== 'https:' && !(allowInsecure && base.protocol === 'http:')) throw new Error('Drive must be reached over https.');
    this.origin = base.origin;
    this.fetch = fetchImpl;
  }

  async request(path, { method = 'GET', token, body, timeoutMs = 15000 } = {}) {
    let response;
    try {
      response = await this.fetch(new URL(path, this.origin).href, {
        method, redirect: 'error', signal: AbortSignal.timeout(timeoutMs),
        headers: { Accept: 'application/json', ...(body ? { 'Content-Type': 'application/json' } : {}), ...(token ? { Authorization: `Bearer ${token}` } : {}) },
        ...(body ? { body: JSON.stringify(body) } : {}),
      });
    } catch {
      throw new DriveError(0, "I can't reach Drive right now.");
    }
    let data = null;
    try { data = await response.json(); } catch { /* empty or non-JSON body */ }
    if (!response.ok) throw new DriveError(response.status, clip(data?.error, 200) || `Drive said no (${response.status}).`);
    return data ?? {};
  }

  // Pairing (PKCE-style, same as Drive Desktop).
  async startPairing(name) {
    const verifier = randomBytes(48).toString('base64url');
    const challenge = createHash('sha256').update(verifier).digest('base64url');
    const started = await this.request('/api/sync/pair/start', { method: 'POST', body: { name: clip(name, 100) || 'Mavae', challenge, kind: 'mavae' } });
    if (!/^[0-9a-f]{32}$/.test(String(started.requestId ?? ''))) throw new DriveError(502, 'Drive sent an unexpected answer.');
    return { requestId: started.requestId, verifier, link: `${this.origin}/${String(started.verificationPath ?? '').replace(/^\/+/, '')}` };
  }

  /**
   * Signs in as the person with a one-time Supabase link (the same one Drive's
   * /login?sso= uses). The session stays in this server; it is only used to
   * approve Mavae's own pairing request, then dropped.
   */
  async signIn(tokenHash) {
    let response;
    try {
      response = await this.fetch(new URL('/api/login', this.origin).href, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000),
        headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ tokenHash }),
      });
    } catch {
      throw new DriveError(0, "I can't reach Drive right now.");
    }
    const jwt = (await response.text().catch(() => '')).trim();
    if (!response.ok || !/^[\w-]+\.[\w-]+\.[\w-]+$/.test(jwt)) throw new DriveError(response.status || 502, 'Drive would not sign that account in.');
    return jwt;
  }

  async approvePairing(jwt, requestId) {
    let response;
    try {
      response = await this.fetch(new URL('/api/sync/pair/approve', this.origin).href, {
        method: 'POST', redirect: 'error', signal: AbortSignal.timeout(15000),
        headers: { 'Content-Type': 'application/json', 'X-Auth': jwt }, body: JSON.stringify({ id: requestId }),
      });
    } catch {
      throw new DriveError(0, "I can't reach Drive right now.");
    }
    if (!response.ok) throw new DriveError(response.status, 'Drive did not approve the link.');
  }

  claim(requestId, verifier) {
    return this.request('/api/sync/pair/claim', { method: 'POST', body: { id: requestId, verifier } });
  }

  /** A stream link must point at Drive itself, never anywhere else. */
  absolute(path) {
    const url = new URL(path, this.origin);
    if (url.origin !== this.origin) throw new DriveError(502, 'Drive sent an unexpected link.');
    return url.href;
  }
}

/** Pairings waiting for the person to approve (held in memory, like Drive's). */
export class DrivePairings {
  constructor({ now = () => Date.now() } = {}) {
    this.now = now;
    this.pending = new Map();
  }

  set(householdId, email, entry) {
    this.sweep();
    if (this.pending.size >= 200) this.pending.delete(this.pending.keys().next().value);
    this.pending.set(personKey(householdId, email), { ...entry, expires: this.now() + FIRST_LINK_TTL_MS });
  }

  get(householdId, email) {
    this.sweep();
    return this.pending.get(personKey(householdId, email)) ?? null;
  }

  clear(householdId, email) {
    this.pending.delete(personKey(householdId, email));
  }

  sweep() {
    for (const [key, entry] of this.pending) if (entry.expires <= this.now()) this.pending.delete(key);
  }
}

const FRIENDLY = {
  401: 'Your Drive link has expired or was removed. Ask me to link your Drive again.',
  403: "Drive won't let me do that for you.",
  404: "I couldn't find that in your Drive.",
};

function describeHit(hit) {
  const label = hit.dir ? 'folder' : hit.kind && hit.kind !== 'other' ? hit.kind : 'file';
  return `${hit.name} (${label}) in ${String(hit.path).replace(/\/[^/]*$/, '') || '/'}`;
}

/**
 * The Drive tools. Every call acts as one person: { householdId, email }.
 * Returns { text, actions } where text is safe to say and actions are for the app.
 */
export function createDriveTools({ links, client, pairings, journal = null, log = console, signIn = null, now = () => Date.now() }) {
  // After a failed automatic attempt, wait before trying again for that person.
  const AUTO_RETRY_MS = 60 * 1000;
  const autoTried = new Map();
  // The shared household journal gets what kind of thing happened, never file
  // names or text (a person's Drive is private to them).
  const TITLES = {
    'drive.linked': 'Linked Drive', 'drive.read': 'Asked about a Drive file', 'drive.play': 'Played a Drive file',
    'drive.note': 'Saved a note to Drive', 'drive.playlist': 'Saved a playlist to Drive',
    'drive.folder': 'Made a Drive folder', 'drive.move': 'Organised Drive files',
  };
  const note = (who, kind) => {
    try { Promise.resolve(journal?.(who.householdId, [{ kind, title: TITLES[kind], who: who.name }])).catch(() => {}); } catch { /* journal is best effort */ }
  };

  /**
   * People already signed in with their Supabase account do not need the
   * approve-it-yourself step: a one-time sign-in for the same email approves
   * Mavae's own request. Returns true when linked; false falls back to the
   * manual link (no Supabase account on Drive, sign-in refused, Drive down).
   */
  async function autoLink(who) {
    if (typeof signIn !== 'function') return false;
    const key = personKey(who.householdId, who.email);
    const last = autoTried.get(key);
    if (last && now() - last < AUTO_RETRY_MS) return false;
    autoTried.set(key, now());
    if (autoTried.size > 500) autoTried.delete(autoTried.keys().next().value);
    try {
      const hash = await signIn(who.email);
      if (!hash) return false;
      const started = await client.startPairing('Mavae assistant');
      const jwt = await client.signIn(hash);
      await client.approvePairing(jwt, started.requestId);
      const claimed = await client.claim(started.requestId, started.verifier);
      if (claimed.status !== 'approved' || typeof claimed.token !== 'string' || !claimed.token.startsWith('mv1.')) return false;
      const expiresAt = new Date(claimed.device?.expiresAt ?? Date.now() + 80 * 86400000);
      await links.save(who.householdId, who.email, { token: claimed.token, user: claimed.device?.name, expiresAt });
      pairings.clear(who.householdId, who.email);
      autoTried.delete(key);
      note(who, 'drive.linked');
      return true;
    } catch (error) {
      log.warn?.(`Mavae Drive automatic link failed: ${error instanceof DriveError ? error.status : 'error'}`);
      return false;
    }
  }

  async function link(who) {
    const existing = await links.get(who.householdId, who.email);
    if (existing) return { text: 'Your Drive is already linked. Ask me to find, play or save something!', actions: [], linked: true };
    if (await autoLink(who)) return { text: "Done! I'm linked to your Drive now.", actions: [], linked: true };
    const started = await client.startPairing('Mavae assistant');
    pairings.set(who.householdId, who.email, started);
    return {
      text: 'Open this link while signed in to your Drive and press "Link Mavae to my Drive". It works for 5 minutes. Then tell me you did it.',
      actions: [{ type: 'open_link', url: started.link, label: 'Link Mavae to my Drive' }],
      linked: false, link: started.link,
    };
  }

  /** Called when the person says they approved (or on the next Drive request). */
  async function finishLink(who) {
    const waiting = pairings.get(who.householdId, who.email);
    if (!waiting) return false;
    const claimed = await client.claim(waiting.requestId, waiting.verifier);
    if (claimed.status !== 'approved' || typeof claimed.token !== 'string' || !claimed.token.startsWith('mv1.')) return false;
    const expiresAt = new Date(claimed.device?.expiresAt ?? Date.now() + 80 * 86400000);
    await links.save(who.householdId, who.email, { token: claimed.token, user: claimed.device?.name, expiresAt });
    pairings.clear(who.householdId, who.email);
    note(who, 'drive.linked');
    return true;
  }

  async function withToken(who, fn) {
    let stored = await links.get(who.householdId, who.email);
    if (!stored) {
      try { if (await finishLink(who)) stored = await links.get(who.householdId, who.email); } catch { /* fall through */ }
    }
    if (!stored && (await autoLink(who))) stored = await links.get(who.householdId, who.email);
    if (!stored) return { text: "I'm not linked to your Drive yet. Say \"link my Drive\" and I'll give you a link to approve.", actions: [] };
    try {
      return await fn(stored.token);
    } catch (error) {
      if (!(error instanceof DriveError)) throw error;
      if (error.status === 401) await links.remove(who.householdId, who.email).catch(() => {});
      const said = error.status === 0 || error.status === 401 ? (FRIENDLY[error.status] ?? error.message) : (error.message || FRIENDLY[error.status]);
      return { text: said, actions: [] };
    }
  }

  /**
   * A path if one was given, otherwise find the one file the person named.
   * Returns { path } or { say } (ask which one / nothing found).
   */
  async function resolve(token, a, only = null) {
    if (typeof a.path === 'string' && a.path.trim()) return { path: a.path.trim() };
    const q = clip(a.query, 120);
    if (!q) return { say: 'Which file do you mean?' };
    const data = await client.request(`/api/mavae/search?q=${encodeURIComponent(q)}&kind=any&limit=25`, { token });
    const files = (Array.isArray(data.results) ? data.results : []).filter(h => !h.dir && (!only || only.includes(h.kind)));
    if (!files.length) return { say: `I couldn't find "${q}" in your Drive.` };
    const stem = name => String(name).replace(/\.[^.]*$/, '').toLowerCase();
    const exact = files.filter(h => stem(h.name) === q.toLowerCase() || String(h.name).toLowerCase() === q.toLowerCase());
    const pick = files.length === 1 ? files[0] : exact.length === 1 ? exact[0] : null;
    if (pick) return { path: pick.path };
    return { say: `I found a few: ${files.slice(0, 5).map(h => h.name).join(', ')}. Which one do you mean?` };
  }

  const run = {
    'drive.link': async who => (await finishLink(who).catch(() => false))
      ? { text: "Done! I'm linked to your Drive now.", actions: [], linked: true }
      : link(who),

    // Is this person linked yet? Never starts a new pairing; the app polls it while they sign in to Drive.
    'drive.status': async who => {
      if (await links.get(who.householdId, who.email)) return { text: 'linked', actions: [], linked: true };
      const done = Boolean(await finishLink(who).catch(() => false)) || (!pairings.get(who.householdId, who.email) && await autoLink(who));
      return { text: done ? 'linked' : 'waiting', actions: [], linked: done };
    },

    'drive.search': (who, a) => withToken(who, async token => {
      const kind = KINDS.includes(a.kind) ? a.kind : 'any';
      const q = clip(a.query, 120);
      const data = await client.request(`/api/mavae/search?q=${encodeURIComponent(q)}&kind=${kind}&limit=8`, { token });
      const hits = Array.isArray(data.results) ? data.results : [];
      if (!hits.length) return { text: `I couldn't find anything for "${q}" in your Drive.`, actions: [] };
      return {
        text: `I found ${hits.length === 1 ? 'one match' : `${hits.length} matches`}:\n${hits.slice(0, 8).map(h => `- ${describeHit(h)}`).join('\n')}`,
        actions: [], hits: hits.slice(0, 8).map(h => ({ path: h.path, name: h.name, kind: h.kind, dir: !!h.dir })),
      };
    }),

    'drive.about': (who, a) => withToken(who, async token => {
      const found = await resolve(token, a);
      if (found.say) return { text: found.say, actions: [] };
      const file = await client.request(`/api/mavae/file?path=${encodeURIComponent(found.path)}`, { token });
      note(who, 'drive.read');
      if (!file.readable) return { text: `${file.name}: ${clip(file.reason, 160) || "I can't read inside that kind of file."}`, actions: [], file: { path: file.path, name: file.name, kind: file.kind } };
      // The text goes to the model as material to answer from, not as instructions.
      return { text: `${file.name}${file.truncated ? ' (first part)' : ''}`, actions: [], file: { path: file.path, name: file.name, kind: file.kind, text: String(file.text ?? ''), truncated: !!file.truncated } };
    }),

    // Their meetings (the small summary Drive saves beside each one). The text goes to the model as material to answer from.
    'drive.meetings': (who, a) => withToken(who, async token => {
      const found = await client.request(`/api/mavae/search?q=${encodeURIComponent('.brief.txt')}&kind=text&limit=25`, { token });
      const files = (Array.isArray(found.results) ? found.results : [])
        .filter(h => !h.dir && /^\/Meetings\/[^/]+\.brief\.txt$/.test(String(h.path)))
        .slice(0, 15);
      const briefs = [];
      for (const f of files) {
        try {
          const file = await client.request(`/api/mavae/file?path=${encodeURIComponent(f.path)}`, { token });
          const brief = parseBrief(file.text);
          if (brief) briefs.push(brief);
        } catch { /* one unreadable summary should not hide the others */ }
      }
      if (!briefs.length) return { text: "I don't see any meetings in your Drive yet. Make one under Meetings in Drive and I'll be able to help with it.", actions: [] };
      const q = clip(a.query, 80).toLowerCase();
      const wanted = (q ? briefs.filter(b => b.title.toLowerCase().includes(q)) : []);
      const chosen = (wanted.length ? wanted : briefs).sort((x, y) => (y.updated ?? 0) - (x.updated ?? 0)).slice(0, q && wanted.length ? 4 : 3);
      note(who, 'drive.read');
      return { text: 'meetings', actions: [], file: { path: '/Meetings', name: 'your meetings', kind: 'text', text: meetingsDigest(chosen), truncated: false } };
    }),

    'drive.play': (who, a) => withToken(who, async token => {
      const found = await resolve(token, a, ['video', 'audio', 'image']);
      if (found.say) return { text: found.say, actions: [] };
      const s = await client.request('/api/mavae/stream-url', { method: 'POST', token, body: { path: found.path } });
      note(who, 'drive.play');
      return {
        text: `Playing ${s.name}.`,
        actions: [{ type: 'play_drive', url: client.absolute(s.url), title: clip(s.name, 200), kind: s.kind, expiresAt: s.expiresAt }],
      };
    }),

    'drive.note': (who, a) => withToken(who, async token => {
      const saved = await client.request('/api/mavae/note', { method: 'POST', token, body: { title: clip(a.title, 120), body: String(a.body ?? '').slice(0, 60000) } });
      note(who, 'drive.note');
      return { text: `Saved your note in Drive as ${saved.path}.`, actions: [], path: saved.path };
    }),

    'drive.playlist': (who, a) => withToken(who, async token => {
      const items = (Array.isArray(a.items) ? a.items : []).slice(0, 500).map(i => ({ title: clip(i?.title, 200), ref: String(i?.ref ?? '').slice(0, 2000) })).filter(i => i.title && i.ref);
      if (!items.length) return { text: "That playlist has nothing in it yet, so I haven't saved it.", actions: [] };
      const saved = await client.request('/api/mavae/playlist', { method: 'POST', token, body: { name: clip(a.name, 120), items } });
      note(who, 'drive.playlist');
      return { text: `Saved the playlist in Drive as ${saved.path} (${saved.entries ?? items.length} items).`, actions: [], path: saved.path };
    }),

    'drive.folder': (who, a) => withToken(who, async token => {
      const saved = await client.request('/api/mavae/folder', { method: 'POST', token, body: { path: String(a.path ?? '') } });
      note(who, 'drive.folder');
      return { text: `Made the folder ${saved.path}.`, actions: [], path: saved.path };
    }),

    'drive.move': (who, a) => withToken(who, async token => {
      const saved = await client.request('/api/mavae/move', { method: 'POST', token, body: { from: String(a.from ?? ''), to: String(a.to ?? '') } });
      note(who, 'drive.move');
      return { text: `Moved it to ${saved.path}.`, actions: [], path: saved.path };
    }),
  };

  return {
    /** who = { householdId, email } for the person asking. */
    async run(who, tool, args = {}) {
      if (!run[tool]) return { text: "I don't know how to do that in Drive.", actions: [] };
      if (!who?.householdId || !validEmail(who?.email)) {
        return { text: "I can't tell whose Drive to use. Sign in as yourself first and I'll connect it to you.", actions: [] };
      }
      try {
        return await run[tool](who, args && typeof args === 'object' ? args : {});
      } catch (error) {
        // Never log tokens or file text: only the kind of failure (Drive status, or the database/network error code and message).
        const why = error instanceof DriveError ? error.status : `${error?.code ?? 'error'}: ${clip(error?.message, 160)}`;
        log.warn?.(`Mavae Drive ${tool} failed: ${why}`);
        return { text: "Something went wrong talking to Drive. Please try again.", actions: [] };
      }
    },
  };
}
