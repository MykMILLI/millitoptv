import { test } from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import {
  AccountError, checkPassword, digest, isExistingUserError, normalizeEmail,
  optionalName, registerAccountRoutes, serviceRoleKey, smtpSettings
} from './account-routes.mjs';
import { SettingsSealer, composeInvite, composeReset } from './account-mailer.mjs';

test('emails are normalised and validated', () => {
  assert.equal(normalizeEmail('  Mike@Example.COM '), 'mike@example.com');
  assert.throws(() => normalizeEmail('nope'), AccountError);
  assert.throws(() => normalizeEmail(42), AccountError);
});

test('passwords need 8-128 characters', () => {
  assert.equal(checkPassword('12345678'), '12345678');
  assert.throws(() => checkPassword('short'), /at least 8/);
  assert.throws(() => checkPassword('x'.repeat(129)), /128/);
});

test('names are optional and tidied', () => {
  assert.equal(optionalName(''), null);
  assert.equal(optionalName('  Ana   Lee '), 'Ana Lee');
  assert.throws(() => optionalName('x'.repeat(81)), AccountError);
});

test('existing Supabase users are recognised', () => {
  assert.ok(isExistingUserError({ code: 'email_exists' }));
  assert.ok(isExistingUserError({ message: 'User already registered' }));
  assert.ok(!isExistingUserError({ code: 'weak_password' }));
  assert.ok(!isExistingUserError(null));
});

test('service role key comes from env or secret file', () => {
  assert.equal(serviceRoleKey({ env: { SUPABASE_SERVICE_ROLE_KEY: ' k ' }, read: () => '' }), 'k');
  assert.equal(serviceRoleKey({ env: {}, read: () => 'file-key\n' }), 'file-key');
  assert.equal(serviceRoleKey({ env: {}, read: () => { throw new Error('missing'); } }), null);
});

test('SMTP settings validate and keep the password out of storage', () => {
  const value = smtpSettings({ host: 'smtp.office365.com', port: '587', security: 'starttls', fromEmail: 'TV@Millitop.net', password: 'pw' });
  assert.equal(value.port, 587);
  assert.equal(value.fromEmail, 'tv@millitop.net');
  assert.equal(value.password, 'pw');
  assert.equal(smtpSettings({ host: 'h', port: 465, security: 'ssl', fromEmail: 'a@b.co', password: '' }).password, undefined);
  assert.throws(() => smtpSettings({ host: 'h', port: 0, security: 'ssl', fromEmail: 'a@b.co' }), /port/);
  assert.throws(() => smtpSettings({ host: 'h', port: 25, security: 'tls', fromEmail: 'a@b.co' }), /STARTTLS/);
});

test('Home Hub email settings are read from the copied file', async () => {
  const { smtpFromFile } = await import('./account-mailer.mjs');
  const file = JSON.stringify({ host: 'smtp.office365.com', port: 587, security: 'starttls', username: 'tv@x.co', password: 'pw', fromEmail: 'tv@x.co', source: 'Home Hub' });
  const smtp = smtpFromFile({ read: () => file });
  assert.equal(smtp.host, 'smtp.office365.com');
  assert.equal(smtp.fromName, 'MILLITOP TV');
  assert.equal(smtp.password, 'pw');
  assert.equal(smtpFromFile({ read: () => { throw new Error('missing'); } }), null);
  assert.equal(smtpFromFile({ read: () => '{"host":""}' }), null);
  assert.equal(smtpFromFile({ read: () => JSON.stringify({ host: 'h', port: 465 }) }).security, 'ssl');
});

test('sealed settings open with the same key only', () => {
  const sealer = new SettingsSealer('a-long-master-secret');
  const sealed = sealer.seal({ secret: 'smtp-pass' });
  assert.deepEqual(sealer.open(sealed), { secret: 'smtp-pass' });
  assert.equal(new SettingsSealer('another-master-secret').open(sealed), null);
});

test('invite and reset emails are branded and escape names', () => {
  const invite = composeInvite({ name: '<b>Ana</b>', householdName: 'Smith', invitedBy: 'Mike', inviteUrl: 'https://x/join#invite=t', appUrl: 'https://x/app/' });
  assert.match(invite.subject, /Mike invited you to MILLITOP TV/);
  assert.match(invite.html, /MILLITOP TV/);
  assert.ok(!invite.html.includes('<b>Ana</b>'));
  assert.match(invite.text, /https:\/\/x\/join#invite=t/);
  const owner = composeInvite({ householdName: 'Smith', invitedBy: 'MILLITOP TV', inviteUrl: 'u', appUrl: 'a', owner: true });
  assert.match(owner.subject, /account for Smith is ready/);
  assert.match(composeReset({ name: 'Ana', resetUrl: 'r' }).subject, /Reset your MILLITOP TV password/);
});

// ---------------------------------------------------------------- routes
// A tiny fake database: each handler matches a SQL fragment.
function fakePool(state) {
  const run = async (sql, params = []) => {
    const q = sql.replace(/\s+/g, ' ');
    if (q.includes('to_regclass')) return { rows: [{ m: 'x', d: 'x' }], rowCount: 1 };
    if (q.includes('FROM millitop_tv.household_features')) return state.homeHub ? { rows: [{ homehub_enabled: true }], rowCount: 1 } : { rows: [], rowCount: 0 };
    if (/^(BEGIN|COMMIT|ROLLBACK)/.test(q)) return { rows: [], rowCount: 0 };
    if (q.includes('FROM millitop_tv.household_members m JOIN millitop_tv.households h') && q.includes('m.user_id = $1')) {
      const rows = state.members.filter(m => m.user_id === params[0] && m.accepted_at && !m.removed_at)
        .map(m => ({ id: m.id, household_id: m.household_id, role: m.role, display_name: m.display_name, household_name: state.households[m.household_id] }));
      return { rows, rowCount: rows.length };
    }
    if (q.includes('LEFT JOIN LATERAL')) {
      const rows = state.members.filter(m => m.household_id === params[0] && !m.removed_at)
        .map(m => ({ id: m.id, email: m.email, display_name: m.display_name, role: m.role, created_at: new Date(), accepted_at: m.accepted_at, devices: 1 }));
      return { rows, rowCount: rows.length };
    }
    if (q.startsWith('INSERT INTO millitop_tv.devices')) { state.devices.push({ id: params[0], household_id: params[1], name: params[2] }); return { rows: [], rowCount: 1 }; }
    if (q.startsWith('INSERT INTO millitop_tv.device_credentials')) { state.credentials.push({ device_id: params[0], token_hash: params[1] }); return { rows: [], rowCount: 1 }; }
    if (q.startsWith('INSERT INTO millitop_tv.device_sign_ins')) { state.signIns.push({ device_id: params[0], member_id: params[1] }); return { rows: [], rowCount: 1 }; }
    if (q.startsWith('INSERT INTO millitop_tv.audit_log')) { state.audit.push(params[2]); return { rows: [], rowCount: 1 }; }
    if (q.includes('FROM millitop_tv.device_credentials c')) {
      const cred = state.credentials.find(c => c.token_hash === params[0]);
      if (!cred) return { rows: [], rowCount: 0 };
      const device = state.devices.find(d => d.id === cred.device_id);
      const signIn = state.signIns.find(s => s.device_id === device.id);
      const member = signIn && state.members.find(m => m.id === signIn.member_id && !m.removed_at);
      return { rows: [{ device_id: device.id, household_id: device.household_id, household_name: state.households[device.household_id],
        member_id: member?.id ?? null, email: member?.email ?? null, display_name: member?.display_name ?? null, role: member?.role ?? null }], rowCount: 1 };
    }
    if (q.startsWith('SELECT id, accepted_at FROM millitop_tv.household_members')) {
      const m = state.members.find(x => x.id === params[0] && x.household_id === params[1] && !x.removed_at);
      return m ? { rows: [{ id: m.id, accepted_at: m.accepted_at }], rowCount: 1 } : { rows: [], rowCount: 0 };
    }
    if (q.startsWith("UPDATE millitop_tv.household_members SET role = 'member'")) {
      state.members.filter(m => m.household_id === params[0] && m.role === 'owner' && !m.removed_at).forEach(m => { m.role = 'member'; });
      return { rows: [], rowCount: 1 };
    }
    if (q.startsWith("UPDATE millitop_tv.household_members SET role = 'owner'")) {
      state.members.find(m => m.id === params[0]).role = 'owner';
      return { rows: [], rowCount: 1 };
    }
    throw new Error(`Unexpected SQL in test: ${q.slice(0, 120)}`);
  };
  return { query: run, connect: async () => ({ query: run, release() {} }) };
}

async function withServer(state, auth, fn, extra = {}) {
  const app = express();
  app.use(express.json());
  registerAccountRoutes(app, fakePool(state), {
    authClient: () => ({ auth: { signInWithPassword: auth, verifyOtp: extra.verifyOtp } }),
    adminClient: () => extra.admin ?? null,
    homeHubUrl: 'https://hub.example',
    driveUrl: 'https://drive.example',
    mailer: { send: async () => ({ delivered: false, error: 'off' }), configured: async () => false, describe: async () => null },
    settings: { read: async () => ({ value: null }) },
    limiter: () => (req, res, next) => next(),
    log: { warn() {} }
  });
  app.use((error, req, res, next) => res.status(500).json({ error: error.message }));
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  try { await fn(base); } finally { server.close(); }
}

const HOUSE = '11111111-1111-4111-8111-111111111111';
const newState = () => ({
  households: { [HOUSE]: 'Smith household' },
  members: [{ id: '22222222-2222-4222-8222-222222222222', household_id: HOUSE, email: 'ana@x.co', display_name: 'Ana', role: 'owner', user_id: 'user-1', accepted_at: new Date() }],
  devices: [], credentials: [], signIns: [], audit: []
});
const post = (url, body, headers = {}) => fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });

test('sign-in issues a normal device credential linked to the member', async () => {
  const state = newState();
  await withServer(state, async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const response = await post(`${base}/api/device/sign-in`, { email: 'ANA@x.co', password: 'secret123', deviceName: 'Living room TV' });
    assert.equal(response.status, 201);
    const body = await response.json();
    assert.match(body.deviceToken, /^mtv_[A-Za-z0-9_-]{43}$/);
    assert.equal(body.householdId, HOUSE);
    assert.equal(body.deviceName, "Ana's Living room TV");
    assert.equal(body.member.role, 'owner');
    assert.equal(state.credentials[0].token_hash, digest(body.deviceToken));
    assert.equal(state.signIns[0].member_id, state.members[0].id);
    assert.deepEqual(state.audit, ['device.signed_in']);

    const account = await fetch(`${base}/api/device/account`, { headers: { authorization: `Bearer ${body.deviceToken}` } });
    assert.equal(account.status, 200);
    const info = await account.json();
    assert.equal(info.signedIn, true);
    assert.equal(info.member.email, 'ana@x.co');
    assert.equal(info.members[0].status, 'active');
    assert.equal(info.emailConfigured, false);
  });
});

test('wrong password and unknown households get plain answers', async () => {
  await withServer(newState(), async () => ({ data: {}, error: { code: 'invalid_credentials' } }), async base => {
    const response = await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'nope-nope' });
    assert.equal(response.status, 401);
    assert.match((await response.json()).error, /did not match/);
  });
  await withServer(newState(), async () => ({ data: { user: { id: 'stranger' } }, error: null }), async base => {
    const response = await post(`${base}/api/device/sign-in`, { email: 'bob@x.co', password: 'secret123' });
    assert.equal(response.status, 403);
    assert.match((await response.json()).error, /Ask your household owner/);
  });
});

test('people in two households choose one', async () => {
  const state = newState();
  const other = '33333333-3333-4333-8333-333333333333';
  state.households[other] = 'Beach house';
  state.members.push({ id: '44444444-4444-4444-8444-444444444444', household_id: other, email: 'ana@x.co', role: 'member', user_id: 'user-1', accepted_at: new Date() });
  await withServer(state, async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const first = await (await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123' })).json();
    assert.equal(first.chooseHousehold.length, 2);
    assert.equal(state.devices.length, 0);
    const second = await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123', householdId: other });
    assert.equal(second.status, 201);
    assert.equal((await second.json()).householdName, 'Beach house');
  });
});

test('only the owner can manage members', async () => {
  const state = newState();
  state.members[0].role = 'member';
  await withServer(state, async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const { deviceToken } = await (await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123' })).json();
    const response = await post(`${base}/api/device/account/members`, { email: 'new@x.co' }, { authorization: `Bearer ${deviceToken}` });
    assert.equal(response.status, 403);
    assert.match((await response.json()).error, /Only the household owner/);
  });
});

test('Go to Home Hub is only for households that have Home Hub', async () => {
  const state = newState();
  await withServer(state, async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const signedIn = await (await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123' })).json();
    assert.equal(signedIn.homeHub, false);
    const reply = await post(`${base}/api/device/homehub/handoff`, { page: '/' }, { authorization: `Bearer ${signedIn.deviceToken}` });
    assert.equal(reply.status, 403);
  });
});

test('Go to Home Hub hands over a one-time Supabase link for the signed-in person', async () => {
  const state = { ...newState(), homeHub: true };
  const admin = { auth: { admin: { generateLink: async ({ type, email }) => {
    assert.equal(type, 'magiclink');
    assert.equal(email, 'ana@x.co');
    return { data: { properties: { hashed_token: 'abcdefghijklmnopqrstuvwx' } }, error: null };
  } } } };
  await withServer(state, async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const { deviceToken } = await (await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123' })).json();
    const reply = await (await post(`${base}/api/device/homehub/handoff`, { page: '/calendar' }, { authorization: `Bearer ${deviceToken}` })).json();
    assert.equal(reply.signedIn, true);
    assert.equal(reply.url, 'https://hub.example/auth/handoff#token_hash=abcdefghijklmnopqrstuvwx&next=%2Fcalendar');
    assert.ok(state.audit.includes('homehub.handoff'));
  }, { admin });
});

test('Open Drive hands over a one-time Supabase link for the signed-in person', async () => {
  const state = newState();
  const admin = { auth: { admin: { generateLink: async ({ email }) => {
    assert.equal(email, 'ana@x.co');
    return { data: { properties: { hashed_token: 'abcdefghijklmnopqrstuvwx' } }, error: null };
  } } } };
  await withServer(state, async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const { deviceToken } = await (await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123' })).json();
    const reply = await (await post(`${base}/api/device/drive/handoff`, { page: '/meetings' }, { authorization: `Bearer ${deviceToken}` })).json();
    assert.equal(reply.signedIn, true);
    assert.equal(reply.url, 'https://drive.example/login?sso=abcdefghijklmnopqrstuvwx&redirect=%2Fmeetings');
    assert.ok(state.audit.includes('drive.handoff'));
    // Without a one-time link it still opens Drive's sign-in page.
  }, { admin });
  await withServer(newState(), async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const { deviceToken } = await (await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123' })).json();
    const reply = await (await post(`${base}/api/device/drive/handoff`, { page: '../evil' }, { authorization: `Bearer ${deviceToken}` })).json();
    assert.equal(reply.signedIn, false);
    assert.equal(reply.url, 'https://drive.example/login?redirect=%2Ffiles%2F');
  });
});

test('a one-time link from Home Hub signs this device in', async () => {
  const state = newState();
  await withServer(state, async () => ({ data: {}, error: { code: 'x' } }), async base => {
    const bad = await post(`${base}/api/account/sso`, { tokenHash: 'short' });
    assert.equal(bad.status, 400);
    const ok = await post(`${base}/api/account/sso`, { tokenHash: 'abcdefghijklmnopqrstuvwx', deviceName: 'Web browser' });
    assert.equal(ok.status, 201);
    const body = await ok.json();
    assert.equal(body.member.role, 'owner');
    assert.equal(body.deviceName, "Ana's Web browser");
  }, { verifyOtp: async ({ type, token_hash }) => {
    assert.equal(type, 'magiclink');
    return { data: { user: { id: 'user-1', email: 'Ana@x.co' } }, error: null };
  } });
});

test('the owner can hand the household to a member who has joined, but not to someone who has not', async () => {
  const state = newState();
  const BEN = '33333333-3333-4333-8333-333333333333';
  const NEW = '44444444-4444-4444-8444-444444444444';
  state.members.push({ id: BEN, household_id: HOUSE, email: 'ben@x.co', display_name: 'Ben', role: 'member', user_id: 'user-2', accepted_at: new Date() });
  state.members.push({ id: NEW, household_id: HOUSE, email: 'new@x.co', display_name: 'New', role: 'member', user_id: null, accepted_at: null });
  await withServer(state, async () => ({ data: { user: { id: 'user-1' } }, error: null }), async base => {
    const { deviceToken } = await (await post(`${base}/api/device/sign-in`, { email: 'ana@x.co', password: 'secret123' })).json();
    const auth = { authorization: `Bearer ${deviceToken}` };
    assert.equal((await post(`${base}/api/device/account/members/${NEW}/make-owner`, {}, auth)).status, 409);
    assert.equal((await post(`${base}/api/device/account/members/${state.members[0].id}/make-owner`, {}, auth)).status, 400);
    const ok = await post(`${base}/api/device/account/members/${BEN}/make-owner`, {}, auth);
    assert.equal(ok.status, 200);
    assert.equal(state.members.find(m => m.id === BEN).role, 'owner');
    assert.equal(state.members[0].role, 'member');
    // Ana is no longer the owner, so she can no longer manage people.
    assert.equal((await post(`${base}/api/device/account/members`, { email: 'x@x.co' }, auth)).status, 403);
  });
});
