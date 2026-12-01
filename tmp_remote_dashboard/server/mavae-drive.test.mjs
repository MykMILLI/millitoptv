import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { DriveClient, DriveLinkStore, DrivePairings, DriveSealer, createDriveTools, isDriveTool } from './mavae-drive.mjs';

const HOUSE = '11111111-1111-4111-8111-111111111111';
const ana = { householdId: HOUSE, email: 'ana@example.com', name: 'Ana' };
const TOKEN = 'mv1.abc.def';

// A tiny in-memory stand-in for the one table the store uses.
function fakePool() {
  const rows = new Map();
  return {
    rows,
    async query(sql, args) {
      if (/^\s*SELECT/i.test(sql)) {
        const row = rows.get(`${args[0]}|${args[1]}`);
        return { rows: row && row.expires_at > new Date() ? [row] : [] };
      }
      if (/INSERT/i.test(sql)) {
        rows.set(`${args[0]}|${args[1]}`, { token_sealed: args[2], drive_user: args[3], expires_at: args[4] });
        return { rows: [] };
      }
      if (/DELETE/i.test(sql)) { rows.delete(`${args[0]}|${args[1]}`); return { rows: [] }; }
      throw new Error('unexpected sql');
    },
  };
}

// A fake Drive that checks PKCE and bearer tokens like the real one.
function fakeDrive({ approve = true } = {}) {
  const calls = [];
  let challenge = null;
  const reply = (status, body) => ({ ok: status < 400, status, json: async () => body });
  const fetchImpl = async (url, init = {}) => {
    const u = new URL(url);
    const body = init.body ? JSON.parse(init.body) : null;
    calls.push({ path: u.pathname + u.search, method: init.method ?? 'GET', auth: init.headers?.Authorization, body, redirect: init.redirect });
    if (u.pathname === '/api/sync/pair/start') {
      challenge = body.challenge;
      assert.equal(body.kind, 'mavae');
      return reply(200, { requestId: 'a'.repeat(32), verificationPath: 'settings/connect-desktop?request=' + 'a'.repeat(32) });
    }
    if (u.pathname === '/api/sync/pair/claim') {
      assert.equal(createHash('sha256').update(body.verifier).digest('base64url'), challenge);
      return approve ? reply(200, { status: 'approved', token: TOKEN, device: { name: 'Mavae assistant', expiresAt: new Date(Date.now() + 86400000).toISOString() } }) : reply(200, { status: 'pending' });
    }
    if (init.headers?.Authorization !== `Bearer ${TOKEN}`) return reply(401, { error: 'no' });
    if (u.pathname === '/api/mavae/search') {
      const q = u.searchParams.get('q');
      if (q === 'both') return reply(200, { results: [{ path: '/a/Both 1.mkv', name: 'Both 1.mkv', kind: 'video' }, { path: '/a/Both 2.mkv', name: 'Both 2.mkv', kind: 'video' }] });
      if (q === 'notes') return reply(200, { results: [{ path: '/Notes/a.md', name: 'a.md', kind: 'text' }, { path: '/Docs', name: 'Docs', kind: 'folder', dir: true }] });
      if (q === 'missing') return reply(200, { results: [] });
      return reply(200, { results: [{ path: '/Movies/Up.mkv', name: 'Up.mkv', kind: 'video', dir: false }] });
    }
    if (u.pathname === '/api/mavae/file') return reply(200, { path: '/Notes/a.md', name: 'a.md', kind: 'text', readable: true, text: 'hello' });
    if (u.pathname === '/api/mavae/stream-url') return reply(200, { url: fakeDrive.streamUrl ?? '/api/mavae/stream?t=x', name: 'Up.mkv', kind: 'video', expiresAt: 'soon' });
    if (u.pathname === '/api/mavae/note') return reply(200, { path: '/Notes/Idea.md' });
    if (u.pathname === '/api/mavae/playlist') return reply(200, { path: '/Playlists/Mix.m3u8', entries: body.items.length });
    return reply(404, { error: 'not here' });
  };
  return { fetchImpl, calls };
}

function setup(options) {
  const drive = fakeDrive(options);
  const pool = fakePool();
  const events = [];
  const tools = createDriveTools({
    links: new DriveLinkStore(pool, new DriveSealer('test-secret-value')),
    client: new DriveClient({ baseUrl: 'https://files.example.net', fetchImpl: drive.fetchImpl }),
    pairings: new DrivePairings(),
    journal: async (house, list) => { events.push(...list); },
    log: { warn() {} },
  });
  return { ...drive, pool, tools, events };
}

test('sealer round-trips and rejects tampering or another secret', () => {
  const a = new DriveSealer('first-secret-value');
  const sealed = a.seal(TOKEN);
  assert.ok(!sealed.includes('mv1'));
  assert.equal(a.open(sealed), TOKEN);
  assert.throws(() => a.open(sealed.slice(0, -2) + 'AA'));
  assert.throws(() => new DriveSealer('other-secret-value').open(sealed));
});

test('Drive must be https', () => {
  assert.throws(() => new DriveClient({ baseUrl: 'http://files.example.net' }));
  assert.doesNotThrow(() => new DriveClient({ baseUrl: 'http://localhost:8080', allowInsecure: true }));
});

test('not linked: asks to link, and never calls Drive routes', async () => {
  const t = setup();
  const r = await t.tools.run(ana, 'drive.search', { query: 'up' });
  assert.match(r.text, /link/i);
  assert.equal(t.calls.length, 0);
});

test('linking: link, approve, then it works as that person; the token is stored sealed', async () => {
  const t = setup();
  const first = await t.tools.run(ana, 'drive.link');
  assert.equal(first.actions[0].type, 'open_link');
  assert.equal(first.actions[0].url, 'https://files.example.net/settings/connect-desktop?request=' + 'a'.repeat(32));
  const found = await t.tools.run(ana, 'drive.search', { query: 'up', kind: 'video' });
  assert.match(found.text, /Up\.mkv/);
  const stored = [...t.pool.rows.values()][0];
  assert.ok(!JSON.stringify(stored).includes(TOKEN));
  assert.equal(t.calls.at(-1).auth, `Bearer ${TOKEN}`);
  assert.equal(t.calls.at(-1).redirect, 'error');
  assert.ok(t.events.every(e => !/Up|mkv|a\.md/.test(e.title)));
});

test('a link waiting for approval stays pending', async () => {
  const t = setup({ approve: false });
  await t.tools.run(ana, 'drive.link');
  const r = await t.tools.run(ana, 'drive.search', { query: 'x' });
  assert.match(r.text, /not linked/i);
});

test("one person's link is never used for another person", async () => {
  const t = setup();
  await t.tools.run(ana, 'drive.link');
  await t.tools.run(ana, 'drive.search', { query: 'up' });
  const ben = { householdId: HOUSE, email: 'ben@example.com', name: 'Ben' };
  const before = t.calls.length;
  const r = await t.tools.run(ben, 'drive.search', { query: 'up' });
  assert.match(r.text, /not linked/i);
  assert.ok(t.calls.slice(before).every(c => !c.auth));
});

test('no person means no Drive', async () => {
  const t = setup();
  for (const who of [null, { householdId: HOUSE }, { householdId: HOUSE, email: 'nope' }, { email: 'ana@example.com' }]) {
    const r = await t.tools.run(who, 'drive.search', { query: 'a' });
    assert.match(r.text, /whose Drive/);
  }
  assert.equal(t.calls.length, 0);
});

test('play returns a link on Drive itself, and refuses one that points elsewhere', async () => {
  const t = setup();
  await t.tools.run(ana, 'drive.link');
  const ok = await t.tools.run(ana, 'drive.play', { path: '/Movies/Up.mkv' });
  assert.equal(ok.actions[0].type, 'play_drive');
  assert.equal(new URL(ok.actions[0].url).origin, 'https://files.example.net');
  // eslint-disable-next-line no-undef
  fakeDrive.streamUrl = 'https://evil.example/x';
  try {
    const bad = await t.tools.run(ana, 'drive.play', { path: '/Movies/Up.mkv' });
    assert.equal(bad.actions.length, 0);
  } finally { delete fakeDrive.streamUrl; }
});

test('about a file returns its text for the model to answer from', async () => {
  const t = setup();
  await t.tools.run(ana, 'drive.link');
  const r = await t.tools.run(ana, 'drive.about', { path: '/Notes/a.md' });
  assert.equal(r.file.text, 'hello');
});

test('notes and playlists are saved; an empty playlist is not', async () => {
  const t = setup();
  await t.tools.run(ana, 'drive.link');
  assert.match((await t.tools.run(ana, 'drive.note', { title: 'Idea', body: 'x' })).text, /Notes\/Idea\.md/);
  const empty = await t.tools.run(ana, 'drive.playlist', { name: 'Mix', items: [] });
  assert.match(empty.text, /nothing in it/);
  const saved = await t.tools.run(ana, 'drive.playlist', { name: 'Mix', items: [{ title: 'Up', ref: '/Movies/Up.mkv' }, { title: '', ref: 'x' }] });
  assert.match(saved.text, /Mix\.m3u8 \(1 items\)/);
});

test('an expired or revoked link is dropped and she asks to relink', async () => {
  const t = setup();
  await t.tools.run(ana, 'drive.link');
  await t.tools.run(ana, 'drive.search', { query: 'a' });
  const sealed = [...t.pool.rows.values()][0];
  sealed.token_sealed = new DriveSealer('test-secret-value').seal('mv1.stale');
  const r = await t.tools.run(ana, 'drive.search', { query: 'a' });
  assert.match(r.text, /expired|removed/i);
  assert.equal(t.pool.rows.size, 0);
});

test('tool names', () => {
  assert.ok(isDriveTool('drive.play'));
  assert.ok(!isDriveTool('drive.delete'));
});

test('play and about can find the file by name, and ask when it is not clear', async () => {
  const t = setup();
  await t.tools.run(ana, 'drive.link');
  const byName = await t.tools.run(ana, 'drive.play', { query: 'Up' });
  assert.equal(byName.actions[0].type, 'play_drive');
  assert.deepEqual(t.calls.at(-1).body, { path: '/Movies/Up.mkv' });
  const several = await t.tools.run(ana, 'drive.play', { query: 'both' });
  assert.match(several.text, /Both 1\.mkv, Both 2\.mkv\. Which one/);
  assert.equal(several.actions.length, 0);
  assert.match((await t.tools.run(ana, 'drive.play', { query: 'missing' })).text, /couldn't find/);
  const about = await t.tools.run(ana, 'drive.about', { query: 'notes' });
  assert.equal(about.file.text, 'hello');
  assert.match((await t.tools.run(ana, 'drive.play', {})).text, /Which file/);
});
