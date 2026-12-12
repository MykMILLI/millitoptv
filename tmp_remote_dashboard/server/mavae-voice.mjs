import express from 'express';
// Mavae's voice: one voice for MILLITOP TV (Android, Windows, web) and Home Hub.
//
// Speech is made by a local Kokoro TTS server (container `mavae-voice`, set up by
// tools/setup-mavae-voice.ps1) on the same Docker network as the dashboard, so
// nothing she says leaves the house. Clips are cached briefly and served from an
// unguessable URL so every player (media_kit, <audio>) can stream them without
// custom headers.
//
//   POST /api/device/mavae/speech   device credential  {text} -> {url, voice}
//   POST /api/hub/mavae/speech      x-hub-key (Home Hub) {text} -> audio/mpeg
//   GET  /api/mavae/voice/:id.mp3   the clip (10 minutes, then gone)
//   GET  /api/device/mavae/voice    device credential  -> {available, voice}
import { createHash, randomBytes, timingSafeEqual } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { spokenSlang } from './mavae-street.mjs';

export const DEFAULT_VOICE = 'af_heart';
// Moods the expressive voice (mavae-voice-expressive/voice_core.py) knows; stories tag every line with one.
export const STORY_MOODS = ['warm', 'gentle', 'calm', 'sleepy', 'excited', 'playful', 'happy', 'curious', 'sad', 'sympathetic',
  'scared', 'suspense', 'angry', 'proud', 'serious', 'teaching'];
// How each mood changes her delivery. Kokoro has no emotion control, so mood sets the pace;
// a voice (or blend, e.g. "af_heart+af_bella") per mood can be set with MAVAE_TTS_VOICE_<MOOD>.
// Real emotion comes from the expressive voice on the AI server when it is set up.
export const MOOD_PACE = { excited: 1.08, playful: 1.05, warm: 1.0, serious: 0.97, calm: 0.95, gentle: 0.93, sympathetic: 0.92 };
export function moodVoice(mood, base, env = process.env) {
  const m = String(mood ?? '').toLowerCase();
  if (!MOOD_PACE[m]) return { voice: base, pace: 1 };
  const override = String(env[`MAVAE_TTS_VOICE_${m.toUpperCase()}`] ?? '').trim();
  return { voice: /^[a-z0-9_+().]{2,80}$/i.test(override) ? override : base, pace: MOOD_PACE[m] };
}
const CLIP_TTL_MS = 10 * 60 * 1000;
const MAX_CLIPS = 200;
const MAX_TEXT = 600;

// How names are SAID, never how they're written: the written name stays exactly as the family spells it.
export const SAY_AS = { Mykal: 'Michael' };

export function speechText(raw) {
  let text = spokenSlang(String(raw ?? ''));
  for (const [name, said] of Object.entries(SAY_AS)) text = text.replace(new RegExp(`\\b${name}\\b`, 'g'), said);
  return text
    .replace(/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B50}\u{FE0F}]/gu, '')
    .replace(/[*_`#>]+/g, '')
    .replace(/https?:\/\/\S+/g, 'the link')
    .replace(/\s+/g, ' ')
    .trim()
    .slice(0, MAX_TEXT);
}

/** Where the expressive voice is (AI server, set up by tools/setup-mavae-expressive-voice.ps1), if anywhere. */
export function readExpressive({ env = process.env, read = readFileSync } = {}) {
  const fromFile = name => { try { return read(`/run/secrets/${name}`, 'utf8').trim(); } catch { return ''; } };
  const url = (env.MAVAE_EXPRESSIVE_TTS_URL?.trim() || fromFile('mavae_expressive_voice_url')).replace(/\/+$/, '');
  const key = env.MAVAE_EXPRESSIVE_TTS_KEY?.trim() || fromFile('mavae_expressive_voice_key');
  return /^https?:\/\/[^\s]+$/.test(url) && key ? { url, key } : null;
}

export class MavaeVoice {
  constructor({
    baseUrl = process.env.MAVAE_TTS_URL || 'http://mavae-voice:8880',
    voice = process.env.MAVAE_TTS_VOICE || DEFAULT_VOICE,
    speed = Number(process.env.MAVAE_TTS_SPEED || 1.0),
    fetchImpl = fetch,
    now = () => Date.now(),
    expressive = readExpressive,
    log = console,
  } = {}) {
    this.baseUrl = String(baseUrl).replace(/\/+$/, '');
    this.voice = voice;
    this.speed = Number.isFinite(speed) && speed >= 0.7 && speed <= 1.3 ? speed : 1.0;
    this.fetch = fetchImpl;
    this.now = now;
    this.expressiveConfig = expressive;
    this.log = log;
    this.byText = new Map(); // sha -> {id, audio, at}
    this.byId = new Map(); // id -> entry
  }

  expressive() {
    if (!this.expressiveCache || this.now() - this.expressiveCache.at > 60000) {
      this.expressiveCache = { at: this.now(), value: this.expressiveConfig?.() ?? null };
    }
    return this.expressiveCache.value;
  }

  prune() {
    const cutoff = this.now() - CLIP_TTL_MS;
    for (const [sha, entry] of this.byText) {
      if (entry.at < cutoff || this.byText.size > MAX_CLIPS) {
        this.byText.delete(sha);
        this.byId.delete(entry.id);
      }
    }
  }

  async available() {
    try {
      const r = await this.fetch(`${this.baseUrl}/v1/audio/voices`, { signal: AbortSignal.timeout(4000) });
      return r.ok;
    } catch {
      return false;
    }
  }

  /** The voices the voice server has (cached for ten minutes). */
  async voices() {
    if (this.voiceList && this.now() - this.voiceList.at < CLIP_TTL_MS) return this.voiceList.names;
    try {
      const r = await this.fetch(`${this.baseUrl}/v1/audio/voices`, { signal: AbortSignal.timeout(4000) });
      const body = r.ok ? await r.json() : null;
      const raw = Array.isArray(body?.voices) ? body.voices : Array.isArray(body) ? body : [];
      const names = new Set(raw.map(v => (typeof v === 'string' ? v : v?.id ?? v?.name)).filter(v => typeof v === 'string'));
      this.voiceList = { at: this.now(), names };
      return names;
    } catch {
      return new Set();
    }
  }

  /** A character's voice for a story, if the voice server has it; otherwise hers. */
  async pick(requested, fallback) {
    const name = String(requested ?? '').trim();
    if (!/^[a-z]{2}_[a-z]{2,20}$/.test(name)) return fallback;
    const known = await this.voices();
    return !known.size || known.has(name) ? name : fallback;
  }

  /** What the expressive voice is asked for a line: the same for speaking, preparing and checking. */
  expressiveLine(rawText, { mood, voice: requested } = {}) {
    const input = speechText(rawText);
    if (!input) return null;
    const feeling = STORY_MOODS.includes(String(mood ?? '').toLowerCase()) ? String(mood).toLowerCase() : 'warm';
    // Her voice is cloned from the Kokoro voice she uses everywhere else, so she still sounds like Mavae.
    const name = /^[a-z]{2}_[a-z]{2,20}$/.test(String(requested ?? '')) ? requested : /^[a-z]{2}_[a-z]{2,20}$/.test(this.voice) ? this.voice : DEFAULT_VOICE;
    return { input, voice: name, mood: feeling };
  }

  async expressiveCall(path, body, timeout = 15000) {
    const remote = this.expressive();
    if (!remote) return null;
    const response = await this.fetch(`${remote.url}${path}`, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(timeout),
      headers: { 'Content-Type': 'application/json', 'x-voice-key': remote.key }, body: JSON.stringify(body),
    });
    if (!response.ok) throw new Error(`Expressive voice answered ${response.status}`);
    return response.json();
  }

  /** Voices story lines in the background (as soon as a part is written), so they play without waiting. */
  async prepare(segments) {
    const items = segments.map(s => this.expressiveLine(s.text, s)).filter(Boolean);
    if (!items.length) return null;
    try {
      return await this.expressiveCall('/v1/audio/prepare', { items });
    } catch (error) {
      this.log.warn?.(`Could not prepare story lines: ${error?.message ?? error}`);
      return null;
    }
  }

  /**
   * What someone said, from a short recording (webm/ogg/wav/mp4), via Whisper on the AI server.
   * Null when listening isn't set up; throws when the recording can't be understood.
   */
  async listen(audio, { prompt = '', contentType = 'application/octet-stream' } = {}) {
    const remote = this.expressive();
    if (!remote) return null;
    const q = prompt ? `?prompt=${encodeURIComponent(String(prompt).slice(0, 400))}` : '';
    const response = await this.fetch(`${remote.url}/v1/audio/transcriptions${q}`, {
      method: 'POST', redirect: 'error', signal: AbortSignal.timeout(45000),
      headers: { 'Content-Type': contentType, 'x-voice-key': remote.key }, body: audio,
    });
    if (response.status === 503 || response.status === 404) return null;
    if (!response.ok) throw new Error(`Listening answered ${response.status}`);
    const reply = await response.json();
    return { text: String(reply.text ?? '').trim(), seconds: Number(reply.seconds) || 0 };
  }
  /** For each line: voiced already, and how long it is. Null when there is no expressive voice. */
  async ready(segments) {
    const items = segments.map(s => this.expressiveLine(s.text, s) ?? { input: '.', voice: DEFAULT_VOICE, mood: 'warm' });
    try {
      const reply = await this.expressiveCall('/v1/audio/ready', { items });
      return Array.isArray(reply?.items) ? reply.items : null;
    } catch {
      return null;
    }
  }

  async synthesize(rawText, { mood, voice: requested, expressive = false, expressiveTimeout = 120000, expressiveCachedOnly = false } = {}) {
    const text = speechText(rawText);
    if (!text) return null;
    this.prune();
    const remote = expressive ? this.expressive() : null;
    if (remote) {
      const line = this.expressiveLine(text, { mood, voice: requested });
      const sha = createHash('sha256').update(`expressive|${line.voice}|${line.mood}|${line.input}`).digest('hex');
      const cached = this.byText.get(sha);
      if (cached) {
        cached.at = this.now();
        return cached;
      }
      try {
        // A live conversation can't wait ~25 s for the GPU voice to render a new sentence:
        // use it only when this exact line is already voiced, otherwise speak at once in her usual voice.
        if (expressiveCachedOnly) throw new Error('not voiced yet; using her usual voice for speed');
        const response = await this.fetch(`${remote.url}/v1/audio/speech`, {
          method: 'POST',
          redirect: 'error',
          signal: AbortSignal.timeout(expressiveTimeout),
          headers: { 'Content-Type': 'application/json', 'x-voice-key': remote.key },
          body: JSON.stringify({ ...line, response_format: 'mp3' }),
        });
        if (!response.ok) throw new Error(`Expressive voice answered ${response.status}`);
        const audio = Buffer.from(await response.arrayBuffer());
        if (!audio.length || audio.length > 8 * 1024 * 1024) throw new Error('Expressive clip was empty or too large');
        return this.remember(sha, audio);
      } catch (error) {
        // Her everyday voice is still hers: fall back to it rather than go quiet.
        this.log.warn?.(`Mavae's expressive voice unavailable, using her usual voice: ${error?.message ?? error}`);
      }
    }
    const moodChoice = moodVoice(mood, this.voice);
    const pace = moodChoice.pace;
    const voice = requested ? await this.pick(requested, moodChoice.voice) : moodChoice.voice;
    const speed = Math.min(1.3, Math.max(0.7, Math.round(this.speed * pace * 100) / 100));
    const sha = createHash('sha256').update(`${voice}|${speed}|${text}`).digest('hex');
    const cached = this.byText.get(sha);
    if (cached) {
      cached.at = this.now();
      return cached;
    }
    const response = await this.fetch(`${this.baseUrl}/v1/audio/speech`, {
      method: 'POST',
      redirect: 'error',
      signal: AbortSignal.timeout(25000),
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ model: 'kokoro', input: text, voice, response_format: 'mp3', speed, stream: false }),
    });
    if (!response.ok) throw new Error(`Voice server answered ${response.status}`);
    const audio = Buffer.from(await response.arrayBuffer());
    if (!audio.length || audio.length > 8 * 1024 * 1024) throw new Error('Voice clip was empty or too large');
    return this.remember(sha, audio);
  }

  remember(sha, audio) {
    const entry = { id: randomBytes(18).toString('base64url'), audio, at: this.now() };
    this.byText.set(sha, entry);
    this.byId.set(entry.id, entry);
    return entry;
  }

  clip(id) {
    this.prune();
    return this.byId.get(id) ?? null;
  }
}

function sameKey(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  return left.length === right.length && timingSafeEqual(left, right);
}

export function registerMavaeVoiceRoutes(app, { pool, limiter, bridgeKey, driveKey = null, voice = new MavaeVoice(), log = console } = {}) {
  const limit = limiter({ windowMs: 60000, limit: 90, standardHeaders: 'draft-8', legacyHeaders: false, message: { error: 'Mavae needs a moment to catch her breath.' } });

  async function device(req, res, next) {
    const match = /^Bearer (mtv_[A-Za-z0-9_-]{43})$/.exec(req.get('authorization') ?? '');
    if (!match) return res.status(401).json({ error: 'Device authentication required.' });
    try {
      const result = await pool.query(`
        SELECT d.id
        FROM millitop_tv.device_credentials c
        JOIN millitop_tv.devices d ON d.id = c.device_id
        JOIN millitop_tv.households h ON h.id = d.household_id
        WHERE c.token_hash = $1
          AND c.revoked_at IS NULL
          AND (c.expires_at IS NULL OR c.expires_at > now())
          AND d.revoked_at IS NULL AND h.active = true
        LIMIT 1`, [createHash('sha256').update(match[1]).digest('hex')]);
      if (!result.rowCount) return res.status(401).json({ error: 'Device credential is invalid or revoked.' });
      next();
    } catch {
      res.status(503).json({ error: 'Device access could not be verified.' });
    }
  }

  function hub(req, res, next) {
    const key = bridgeKey?.();
    if (!key) return res.status(503).json({ error: 'Home Hub is not connected yet.' });
    if (!sameKey(req.get('x-hub-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    next();
  }

  async function make(req, res) {
    try {
      return await voice.synthesize(req.body?.text, {
        mood: typeof req.body?.mood === 'string' ? req.body.mood : undefined,
        voice: typeof req.body?.voice === 'string' ? req.body.voice : undefined,
        // She always speaks in her expressive voice. A story line may wait for the GPU; a chat
        // reply falls back to her usual voice rather than keep someone waiting.
        expressive: true,
        expressiveTimeout: req.body?.style === 'story' ? 120000 : 45000,
        // Live conversation in the Mavae app: answer instantly rather than wait on the GPU voice.
        expressiveCachedOnly: req.body?.fast === true
      });
    } catch (error) {
      log.warn?.(`Mavae voice unavailable: ${error?.message ?? error}`);
      res.status(503).json({ error: 'Mavae’s voice is resting right now.', fallback: 'device' });
      return undefined;
    }
  }

  app.get('/api/device/mavae/voice', limit, device, async (_req, res) => {
    res.set('Cache-Control', 'no-store');
    res.json({ available: await voice.available(), voice: voice.voice });
  });

  app.post('/api/device/mavae/speech', limit, device, async (req, res) => {
    res.set('Cache-Control', 'no-store');
    const clip = await make(req, res);
    if (clip === undefined) return;
    if (!clip) return res.status(204).end();
    res.json({ url: `/api/mavae/voice/${clip.id}.mp3`, voice: voice.voice });
  });

  // Drive's Study classroom (Drive's server calls with the shared drive key).
  function drive(req, res, next) {
    const key = driveKey?.();
    if (!key) return res.status(503).json({ error: 'Study for Drive is not set up yet.' });
    if (!sameKey(req.get('x-drive-key') ?? '', key)) return res.status(401).json({ error: 'Not allowed.' });
    next();
  }
  app.post('/api/drive/mavae/speech', limit, drive, async (req, res) => {
    const clip = await make(req, res);
    if (clip === undefined) return;
    if (!clip) return res.status(204).end();
    res.set({ 'Content-Type': 'audio/mpeg', 'Cache-Control': 'no-store', 'Content-Length': String(clip.audio.length) });
    res.end(clip.audio);
  });

  // What the student said in Drive's classroom (raw audio from the browser's microphone).
  app.post('/api/drive/mavae/listen', limit, drive, express.raw({ type: () => true, limit: '12mb' }), async (req, res) => {
    res.set('Cache-Control', 'no-store');
    if (!Buffer.isBuffer(req.body) || !req.body.length) return res.status(400).json({ error: 'No recording was sent.' });
    try {
      const heard = await voice.listen(req.body, { prompt: String(req.query.prompt ?? ''), contentType: req.get('content-type') || 'application/octet-stream' });
      if (!heard) return res.status(503).json({ error: 'Listening isn\'t set up yet.', fallback: 'browser' });
      res.json(heard);
    } catch (error) {
      log.warn?.(`Mavae couldn't listen: ${error?.message ?? error}`);
      res.status(422).json({ error: 'I couldn\'t quite hear that. Try again?' });
    }
  });
  app.post('/api/hub/mavae/speech', limit, hub, async (req, res) => {
    const clip = await make(req, res);
    if (clip === undefined) return;
    if (!clip) return res.status(204).end();
    res.set({ 'Content-Type': 'audio/mpeg', 'Cache-Control': 'no-store', 'Content-Length': String(clip.audio.length) });
    res.end(clip.audio);
  });

  app.get('/api/mavae/voice/:id.mp3', (req, res) => {
    const clip = /^[A-Za-z0-9_-]{24}$/.test(req.params.id) ? voice.clip(req.params.id) : null;
    if (!clip) return res.status(404).end();
    res.set({
      'Content-Type': 'audio/mpeg',
      'Cache-Control': 'private, max-age=600',
      'CDN-Cache-Control': 'no-store',
      'Cloudflare-CDN-Cache-Control': 'no-store',
      'Accept-Ranges': 'none',
      'Content-Length': String(clip.audio.length),
      'Access-Control-Allow-Origin': '*',
    });
    res.end(clip.audio);
  });
}
