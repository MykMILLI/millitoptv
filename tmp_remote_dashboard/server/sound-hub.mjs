// Household "rooms" audio hub.
//
// The server is the single source of truth for what every room is playing.
// A room (zone) session is stored as a position anchor, not as a moving
// position:  position(t) = positionMs + (t - anchorMs)  while playing.
// Every player (a MILLITOP device with whatever speaker is attached to it)
// reads the same anchor, converts it with its own estimate of the server
// clock and seeks only when it has drifted, so devices stay together without
// the server streaming any audio.

const LEAD_MS = 900; // time given to every player to load before the start
const MAX_QUEUE = 500;
const ONLINE_MS = 45000;
const WAIT_MS = 25000;

const clean = (v, n) => String(v ?? '').replace(/[\u0000-\u001f]/g, '').trim().slice(0, n);
const num = (v, d = 0) => (Number.isFinite(Number(v)) ? Number(v) : d);
const id12 = () => Math.random().toString(36).slice(2, 10) + Math.random().toString(36).slice(2, 6);

export function cleanTrack(t) {
  if (!t || typeof t !== 'object') return null;
  const id = clean(t.id, 200);
  const title = clean(t.title, 300);
  if (!id || !title) return null;
  return {
    id,
    title,
    artist: clean(t.artist, 300),
    album: clean(t.album, 300),
    durationSeconds: Math.max(0, Math.min(86400, Math.round(num(t.durationSeconds)))),
    coverArtId: t.coverArtId ? clean(t.coverArtId, 200) : null,
    streamUrl: t.streamUrl ? clean(t.streamUrl, 2000) : null,
  };
}

const ACTIONS = new Set([
  'sound.toggle', 'sound.pause', 'sound.resume', 'sound.pause_all', 'sound.transfer',
  'sound.volume', 'sound.next', 'sound.resume_last', 'open',
]);

export function cleanAction(a) {
  if (!a || typeof a !== 'object' || !ACTIONS.has(a.type)) return null;
  const out = { type: a.type };
  if (a.zoneId) out.zoneId = clean(a.zoneId, 80);
  if (a.route) out.route = clean(a.route, 40);
  if (a.value !== undefined) out.value = Math.max(0, Math.min(100, Math.round(num(a.value, 50))));
  return out;
}

export class SoundHub {
  constructor({ now = () => Date.now(), store = null } = {}) {
    this.now = now;
    this.store = store;
    this.homes = new Map();
  }

  async home(hh) {
    let h = this.homes.get(hh);
    if (h) return h;
    h = { rev: 1, players: new Map(), zones: [], tags: [], sessions: new Map(), last: new Map(), waiters: new Set(), persistent: false };
    this.homes.set(hh, h);
    if (this.store) {
      try {
        const doc = await this.store.load(hh);
        if (doc) {
          h.zones = (doc.zones ?? []).map((z) => this.cleanZone(z)).filter(Boolean);
          h.tags = (doc.tags ?? []).map((t) => this.cleanTag(t)).filter(Boolean);
        }
        h.persistent = true;
      } catch {
        h.persistent = false;
      }
    }
    return h;
  }

  cleanZone(z) {
    const name = clean(z?.name, 60);
    if (!name) return null;
    const ids = Array.isArray(z.playerIds) ? z.playerIds.map((p) => clean(p, 120)).filter(Boolean) : [];
    return { id: clean(z.id, 80) || 'z_' + id12(), name, playerIds: [...new Set(ids)].slice(0, 40) };
  }

  cleanTag(t) {
    const name = clean(t?.name, 60);
    if (!name) return null;
    const actions = (Array.isArray(t.actions) ? t.actions : []).map(cleanAction).filter(Boolean).slice(0, 8);
    const given = clean(t.id, 40).toLowerCase();
    return { id: /^[a-z0-9]{6,40}$/.test(given) ? given : id12(), name, actions, lastScannedAt: t.lastScannedAt ?? null };
  }

  bump(h) {
    h.rev += 1;
    for (const wake of [...h.waiters]) wake();
  }

  async save(hh, h) {
    if (!this.store) return;
    try {
      await this.store.save(hh, { zones: h.zones, tags: h.tags });
      h.persistent = true;
    } catch {
      h.persistent = false;
    }
  }

  // --- players -----------------------------------------------------------
  touch(h, deviceId, info = {}) {
    const t = this.now();
    const prev = h.players.get(deviceId);
    const name = clean(info.name, 60) || prev?.name || 'Device';
    const platform = clean(info.platform, 30) || prev?.platform || '';
    const changed = !prev || prev.name !== name || prev.platform !== platform || t - prev.lastSeen > ONLINE_MS;
    h.players.set(deviceId, { id: deviceId, name, platform, kind: 'app', lastSeen: t });
    if (changed) this.bump(h);
  }

  playerList(h) {
    const t = this.now();
    return [...h.players.values()].map((p) => ({ ...p, online: t - p.lastSeen < ONLINE_MS }));
  }

  zoneIdsFor(h, playerId) {
    return ['solo:' + playerId, ...h.zones.filter((z) => z.playerIds.includes(playerId)).map((z) => z.id)];
  }

  zonesView(h) {
    const solos = [...h.players.values()].map((p) => ({ id: 'solo:' + p.id, name: p.name, playerIds: [p.id], solo: true }));
    return [...h.zones.map((z) => ({ ...z, solo: false })), ...solos];
  }

  zoneKnown(h, zoneId) {
    return zoneId.startsWith('solo:') ? h.players.has(zoneId.slice(5)) : h.zones.some((z) => z.id === zoneId);
  }

  position(s, t = this.now()) {
    return s.status === 'playing' ? s.positionMs + Math.max(0, t - s.anchorMs) : s.positionMs;
  }

  assignment(h) {
    const out = {};
    for (const p of h.players.keys()) {
      let best = null;
      for (const zid of this.zoneIdsFor(h, p)) {
        const s = h.sessions.get(zid);
        if (s && (!best || s.updatedAt > best.updatedAt)) best = s;
      }
      if (best) out[p] = best.zoneId;
    }
    return out;
  }

  async snapshot(hh, deviceId, info) {
    const h = await this.home(hh);
    if (deviceId) this.touch(h, deviceId, info);
    return {
      rev: h.rev,
      now: this.now(),
      persistent: h.persistent,
      players: this.playerList(h),
      zones: this.zonesView(h),
      sessions: [...h.sessions.values()],
      assignment: this.assignment(h),
      tags: h.tags,
    };
  }

  /// Resolves when the household changes after `since`, or after ~25 s.
  async wait(hh, deviceId, since, info, ms = WAIT_MS) {
    const h = await this.home(hh);
    if (deviceId) this.touch(h, deviceId, info);
    if (num(since, -1) >= h.rev) {
      await new Promise((resolve) => {
        const done = () => { clearTimeout(timer); h.waiters.delete(done); resolve(); };
        const timer = setTimeout(done, ms);
        h.waiters.add(done);
      });
    }
    return this.snapshot(hh, deviceId, info);
  }

  // --- configuration -----------------------------------------------------
  async setZones(hh, zones) {
    const h = await this.home(hh);
    h.zones = (Array.isArray(zones) ? zones : []).map((z) => this.cleanZone(z)).filter(Boolean).slice(0, 30);
    for (const zid of [...h.sessions.keys()]) if (!this.zoneKnown(h, zid)) h.sessions.delete(zid);
    this.bump(h);
    await this.save(hh, h);
  }

  async saveTag(hh, tag) {
    const h = await this.home(hh);
    const t = this.cleanTag(tag);
    if (!t) throw new SoundError('Give the tag a name.', 400);
    const i = h.tags.findIndex((x) => x.id === t.id);
    if (i >= 0) h.tags[i] = { ...t, lastScannedAt: h.tags[i].lastScannedAt };
    else if (h.tags.length >= 200) throw new SoundError('Too many tags.', 400);
    else h.tags.push(t);
    this.bump(h);
    await this.save(hh, h);
    return t;
  }

  async deleteTag(hh, tagId) {
    const h = await this.home(hh);
    h.tags = h.tags.filter((t) => t.id !== tagId);
    this.bump(h);
    await this.save(hh, h);
  }

  // --- playback ----------------------------------------------------------
  session(h, zoneId, create = false) {
    const s = h.sessions.get(zoneId);
    if (s || !create) return s;
    const fresh = { zoneId, queue: [], index: 0, token: 1, status: 'stopped', positionMs: 0, anchorMs: 0, volume: 80, updatedAt: 0, updatedBy: '' };
    h.sessions.set(zoneId, fresh);
    return fresh;
  }

  touchSession(h, s, by) {
    s.updatedAt = this.now();
    s.updatedBy = by;
    h.last.set(s.zoneId, JSON.parse(JSON.stringify(s)));
    this.bump(h);
  }

  async command(hh, deviceId, cmd) {
    const h = await this.home(hh);
    const t = this.now();
    const action = clean(cmd?.action, 30);
    const zoneId = clean(cmd?.zoneId, 90);
    const needZone = () => {
      if (!zoneId || !this.zoneKnown(h, zoneId)) throw new SoundError('Pick a room first.', 400);
    };
    const live = () => {
      needZone();
      const s = this.session(h, zoneId);
      if (!s || !s.queue.length) throw new SoundError('Nothing is playing in that room.', 409);
      return s;
    };
    switch (action) {
      case 'play': {
        needZone();
        const tracks = (Array.isArray(cmd.tracks) ? cmd.tracks : []).map(cleanTrack).filter(Boolean).slice(0, MAX_QUEUE);
        if (!tracks.length) throw new SoundError('There is nothing to play.', 400);
        const s = this.session(h, zoneId, true);
        s.queue = tracks;
        s.index = Math.max(0, Math.min(tracks.length - 1, Math.round(num(cmd.index))));
        s.token += 1;
        s.status = 'playing';
        s.positionMs = Math.max(0, Math.round(num(cmd.positionMs)));
        s.anchorMs = t + LEAD_MS;
        this.touchSession(h, s, deviceId);
        break;
      }
      case 'pause': {
        const s = live();
        s.positionMs = this.position(s, t);
        s.status = 'paused';
        this.touchSession(h, s, deviceId);
        break;
      }
      case 'resume': {
        const s = live();
        if (s.status !== 'playing') {
          s.status = 'playing';
          s.anchorMs = t + LEAD_MS / 2;
        }
        this.touchSession(h, s, deviceId);
        break;
      }
      case 'toggle': {
        const s = live();
        return this.command(hh, deviceId, { ...cmd, action: s.status === 'playing' ? 'pause' : 'resume' });
      }
      case 'seek': {
        const s = live();
        s.positionMs = Math.max(0, Math.round(num(cmd.positionMs)));
        s.anchorMs = t + LEAD_MS / 2;
        this.touchSession(h, s, deviceId);
        break;
      }
      case 'jump':
      case 'next':
      case 'prev': {
        const s = live();
        const to = action === 'jump' ? Math.round(num(cmd.index)) : s.index + (action === 'next' ? 1 : -1);
        if (to < 0 || to >= s.queue.length) {
          if (action === 'next') {
            s.status = 'stopped';
            s.positionMs = 0;
            s.token += 1;
            this.touchSession(h, s, deviceId);
            break;
          }
          throw new SoundError('No such track.', 400);
        }
        s.index = to;
        s.token += 1;
        s.positionMs = 0;
        if (s.status === 'stopped') s.status = 'playing';
        s.anchorMs = t + LEAD_MS;
        this.touchSession(h, s, deviceId);
        break;
      }
      case 'ended': {
        // Every player in the room reports the end; only the first counts.
        const s = h.sessions.get(zoneId);
        if (s && s.status === 'playing' && s.index === Math.round(num(cmd.index)) && s.token === Math.round(num(cmd.token))) {
          return this.command(hh, deviceId, { action: 'next', zoneId });
        }
        break;
      }
      case 'volume': {
        const s = live();
        s.volume = Math.max(0, Math.min(100, Math.round(num(cmd.value, 80))));
        this.touchSession(h, s, deviceId);
        break;
      }
      case 'queue_add': {
        const s = live();
        const add = (Array.isArray(cmd.tracks) ? cmd.tracks : []).map(cleanTrack).filter(Boolean);
        if (s.queue.length + add.length > MAX_QUEUE) throw new SoundError('The queue is full.', 400);
        s.queue.splice(cmd.next ? s.index + 1 : s.queue.length, 0, ...add);
        this.touchSession(h, s, deviceId);
        break;
      }
      case 'stop': {
        needZone();
        if (h.sessions.delete(zoneId)) this.bump(h);
        break;
      }
      case 'stop_all': {
        if (h.sessions.size) {
          h.sessions.clear();
          this.bump(h);
        }
        break;
      }
      case 'pause_all': {
        for (const s of h.sessions.values()) {
          if (s.status === 'playing') {
            s.positionMs = this.position(s, t);
            s.status = 'paused';
            this.touchSession(h, s, deviceId);
          }
        }
        break;
      }
      case 'transfer': {
        const to = clean(cmd.toZoneId, 90);
        const from = zoneId || [...h.sessions.values()].sort((a, b) => b.updatedAt - a.updatedAt)[0]?.zoneId;
        if (!to || !this.zoneKnown(h, to)) throw new SoundError('Pick where to send it.', 400);
        const src = from ? h.sessions.get(from) : null;
        if (!src || !src.queue.length) throw new SoundError('Nothing is playing to move.', 409);
        if (from === to) break;
        const moved = { ...JSON.parse(JSON.stringify(src)), zoneId: to };
        moved.positionMs = this.position(src, t);
        moved.token += 1;
        moved.anchorMs = t + LEAD_MS;
        h.sessions.delete(from);
        h.sessions.set(to, moved);
        this.touchSession(h, moved, deviceId);
        break;
      }
      case 'resume_last': {
        needZone();
        const last = h.last.get(zoneId) ?? [...h.last.values()].sort((a, b) => b.updatedAt - a.updatedAt)[0];
        if (!last || !last.queue.length) throw new SoundError('There is nothing to resume yet.', 409);
        const s = this.session(h, zoneId, true);
        Object.assign(s, JSON.parse(JSON.stringify(last)), { zoneId, status: 'playing' });
        s.token += 1;
        s.anchorMs = t + LEAD_MS;
        this.touchSession(h, s, deviceId);
        break;
      }
      default:
        throw new SoundError('Unknown sound command.', 400);
    }
    return this.snapshot(hh, deviceId);
  }

  /// Runs a tag's actions on the server and returns whatever the scanning
  /// device itself must do (open a screen).
  async fireTag(hh, deviceId, tagId) {
    const h = await this.home(hh);
    const tag = h.tags.find((x) => x.id === clean(tagId, 40));
    if (!tag) throw new SoundError('This tag is not set up yet.', 404);
    tag.lastScannedAt = new Date(this.now()).toISOString();
    const clientActions = [];
    const notes = [];
    const here = 'solo:' + deviceId;
    for (const a of tag.actions) {
      const zone = !a.zoneId || a.zoneId === 'here' ? here : a.zoneId;
      try {
        if (a.type === 'open') {
          clientActions.push(a);
        } else if (a.type === 'sound.toggle') {
          await this.command(hh, deviceId, { action: 'toggle', zoneId: zone });
        } else if (a.type === 'sound.pause') {
          await this.command(hh, deviceId, { action: 'pause', zoneId: zone });
        } else if (a.type === 'sound.resume') {
          await this.command(hh, deviceId, { action: 'resume', zoneId: zone });
        } else if (a.type === 'sound.next') {
          await this.command(hh, deviceId, { action: 'next', zoneId: zone });
        } else if (a.type === 'sound.pause_all') {
          await this.command(hh, deviceId, { action: 'pause_all' });
        } else if (a.type === 'sound.transfer') {
          await this.command(hh, deviceId, { action: 'transfer', toZoneId: zone });
        } else if (a.type === 'sound.volume') {
          await this.command(hh, deviceId, { action: 'volume', zoneId: zone, value: a.value ?? 50 });
        } else if (a.type === 'sound.resume_last') {
          await this.command(hh, deviceId, { action: 'resume_last', zoneId: zone });
        }
      } catch (e) {
        if (!(e instanceof SoundError)) throw e;
        notes.push(e.message);
      }
    }
    this.bump(h);
    await this.save(hh, h);
    return { tag, clientActions, notes };
  }
}

export class SoundError extends Error {
  constructor(message, status = 400) {
    super(message);
    this.status = status;
  }
}
