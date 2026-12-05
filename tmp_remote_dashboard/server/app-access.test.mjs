import test from 'node:test';
import assert from 'node:assert/strict';
import { AppAccess, HOME_HOUSEHOLD, metadataFor, normalizeApps } from './app-access.mjs';

const OTHER = '2d7ea297-b387-4165-9f55-9fcb3f7f4f02';

function fakes(users, members = []) {
  const updates = [];
  const admin = {
    auth: {
      admin: {
        async listUsers() { return { data: { users }, error: null }; },
        async updateUserById(id, { app_metadata }) {
          updates.push({ id, app_metadata });
          const u = users.find(x => x.id === id);
          u.app_metadata = app_metadata;
          return { data: { user: u }, error: null };
        }
      }
    }
  };
  const pool = {
    async query(sql, params) {
      if (sql.includes('household_app_policy')) return { rowCount: 0, rows: [] };
      if (sql.includes('household_members')) {
        const m = members.find(x => x.user_id === params[0] || x.email === params[1]);
        return m ? { rowCount: 1, rows: [{ household_id: m.household_id }] } : { rowCount: 0, rows: [] };
      }
      throw new Error(`unexpected ${sql}`);
    }
  };
  return { access: new AppAccess({ pool, admin: () => admin, log: { warn() {} } }), updates };
}

test('levels are checked: unknown apps and levels are dropped, true means the basic level', () => {
  assert.deepEqual(normalizeApps({ homehub: true, drive: 'admin', mavae: 'yes', millitoptv: true, shell: true, music: false }),
    { homehub: 'basic', drive: 'admin', millitoptv: true });
  const meta = metadataFor({ role: 'admin', homehub_member_name: 'Rachel' }, { homehub: 'basic' });
  assert.equal(meta.homehub_access, true);
  assert.equal(meta.role, 'standard', 'losing Home Hub admin also changes the role Home Hub reads');
  assert.equal(metadataFor({ role: 'child' }, {}).homehub_access, false);
});

test('Mills-Roberts people get their household defaults once (kids without Drive); other tenants get nothing', async () => {
  const users = [
    { id: 'u1', email: 'melody@example.com', app_metadata: { homehub_access: true, role: 'standard' } },
    { id: 'u2', email: 'avery@homehub.local', app_metadata: { homehub_access: true, role: 'child' } },
    { id: 'u3', email: 'tenant@example.com', app_metadata: {} },
    { id: 'u4', email: 'stranger@example.com', app_metadata: {} },
    { id: 'u5', email: 'rachel@example.com', app_metadata: { role: 'admin' } }
  ];
  const { access, updates } = fakes(users, [
    { user_id: 'u3', email: 'tenant@example.com', household_id: OTHER },
    { user_id: 'u5', email: 'rachel@example.com', household_id: HOME_HOUSEHOLD }
  ]);
  assert.deepEqual((await access.appsForEmail('Melody@Example.com')).apps, { homehub: 'basic', millitoptv: true, drive: 'user', mavae: true });
  assert.equal(await access.has('avery@homehub.local', 'drive'), false);
  assert.equal(await access.has('avery@homehub.local', 'mavae'), true);
  assert.deepEqual((await access.appsForEmail('tenant@example.com')).apps, {}, 'a MILLITOP TV tenant gets nothing else automatically');
  assert.deepEqual((await access.appsForEmail('stranger@example.com')).apps, {});
  assert.equal(await access.has('nobody@example.com', 'drive'), false);
  assert.equal((await access.appsForEmail('rachel@example.com')).apps.drive, 'user');
  assert.deepEqual(updates.map(u => u.id).sort(), ['u1', 'u2', 'u5'], 'defaults are saved to the account so every app sees the same');

  // An admin's choice wins from then on, even when it removes something.
  await access.setApps('u1', { homehub: 'basic', millitoptv: true }, 'mykal');
  assert.equal(await access.has('melody@example.com', 'drive'), false);
  await access.setApps('u3', { drive: 'user' }, 'mykal');
  assert.equal(await access.has('tenant@example.com', 'drive'), true, 'switched on by hand for someone outside the household');
});
