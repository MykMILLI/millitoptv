import { test } from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import {
  LessonNotifier, applyShortcuts, extractLesson, learn, lessonsBlock, looksLikeTeaching, mentionsSecret,
  notice, registerMavaeLessonRoutes, scoreLesson, shortcutFrom,
} from './mavae-lessons.mjs';
import { composeLessonDigest } from './account-mailer.mjs';

test('spots corrections, not everyday "no thanks"', () => {
  assert.equal(looksLikeTeaching('no, I meant the Costco list'), true);
  assert.equal(looksLikeTeaching("that's not what I asked for"), true);
  assert.equal(looksLikeTeaching('remember that Harley is allergic to peanuts'), true);
  assert.equal(looksLikeTeaching('when I say the big list I mean Costco'), true);
  assert.equal(looksLikeTeaching('from now on call me Mike'), true);
  for (const t of ['no', 'no thanks', 'nope', 'no problem', 'never mind', 'add milk to groceries', 'what is on tonight?']) {
    assert.equal(looksLikeTeaching(t), false, t);
  }
  // "No, ..." only counts right after she said something.
  assert.equal(looksLikeTeaching('no, I meant the Costco list', { afterReply: false }), false);
  assert.equal(looksLikeTeaching('remember that the dog eats at 6', { afterReply: false }), true);
});

test('shortcuts and secrets', () => {
  assert.deepEqual(shortcutFrom('When I say the big list I mean Costco'), { phrase: 'the big list', means: 'Costco' });
  assert.deepEqual(shortcutFrom('remember that "dog chores" means Feed the dog'), { phrase: 'dog chores', means: 'Feed the dog' });
  assert.equal(shortcutFrom('no, I meant Costco'), null);
  assert.equal(applyShortcuts('add eggs to the big list please', [{ phrase: 'the big list', means: 'Costco' }]), 'add eggs to Costco please');
  assert.equal(applyShortcuts('the big listing', [{ phrase: 'the big list', means: 'Costco' }]), 'the big listing');
  assert.equal(mentionsSecret('remember my PIN is 4321'), true);
  assert.equal(mentionsSecret('remember Harley likes pizza'), false);
});

test('relevant lessons score by the words used', () => {
  const lesson = { lesson: 'Friday is pizza night at the Mills house.', trigger_text: 'pizza night' };
  assert.ok(scoreLesson(lesson, 'what should we do friday?') >= 1);
  assert.equal(scoreLesson(lesson, 'play cartoons'), 0);
  assert.equal(scoreLesson({ lesson: 'x', phrase: 'the big list' }, 'add to the big list'), 10);
  assert.match(lessonsBlock(['A', 'B']), /never override/);
  assert.equal(lessonsBlock([]), '');
});

test('the AI writes the lesson; without it the words are kept', async () => {
  const ask = async () => JSON.stringify({ lesson: 'When Rachel says "the big list" she means the Costco list.', trigger: 'big list', phrase: 'the big list', means: 'Costco', redo: 'add eggs to the Costco list', replaces_last: true, reply: 'Ahh, Costco! Thanks, Rachel.' });
  const found = await extractLesson({ message: 'no, the big list is Costco', name: 'Rachel', ask });
  assert.equal(found.means, 'Costco');
  assert.equal(found.redo, 'add eggs to the Costco list');
  assert.equal(found.replaces_last, true);
  const offline = await extractLesson({ message: 'when I say the big list I mean Costco', name: 'Rachel', ask: async () => { throw new Error('down'); } });
  assert.equal(offline.phrase, 'the big list');
  assert.match(offline.lesson, /Rachel says "the big list"/);
});

function fakeStore({ trainers = ['owner@x.co'] } = {}) {
  const rows = [];
  return {
    rows,
    async isTrainer(_h, email) { return trainers.includes(email); },
    async approverNames() { return ['Mykal', 'Rachel']; },
    async add(row) { rows.push(row); return { id: String(rows.length), status: row.status }; },
    async householdFor({ email, emails }) { return [email, ...(emails ?? [])].some(e => e?.endsWith('@x.co')) ? 'h1' : null; },
    async relevant() { return { lessons: ['Friday is pizza night.'], shortcuts: [{ phrase: 'the big list', means: 'Costco' }] }; },
  };
}

test('trainers teach at once; everyone else waits for approval (and the trainers hear about it)', async () => {
  const store = fakeStore();
  let nudged = 0;
  const notifier = { soon: () => { nudged += 1; } };
  const ask = async () => JSON.stringify({ lesson: 'Harley is allergic to peanuts.', reply: "Oh, thank you for telling me. I'll keep that in mind." });

  const fromOwner = await learn({ store, notifier, ask, householdId: 'h1', person: { name: 'Mykal Mills', email: 'owner@x.co' }, message: 'remember that Harley is allergic to peanuts' });
  assert.equal(fromOwner.learned.status, 'active');
  assert.match(fromOwner.text, /thank you/i);
  assert.equal(nudged, 0);

  const fromKid = await learn({ store, notifier, ask, householdId: 'h1', person: { name: 'Avery', email: null }, message: 'remember that Harley is allergic to peanuts' });
  assert.equal(fromKid.learned.status, 'pending');
  assert.match(fromKid.text, /check that with Mykal or Rachel/);
  assert.equal(nudged, 1);

  const hubAdmin = await learn({ store, notifier, ask, householdId: 'h1', person: { name: 'Rachel', trainer: true }, message: 'remember that Harley is allergic to peanuts' });
  assert.equal(hubAdmin.learned.status, 'active');

  const secret = await learn({ store, notifier, ask, householdId: 'h1', person: { name: 'Mykal' }, message: 'remember that my PIN is 1234' });
  assert.equal(secret.learned, null);
  assert.equal(store.rows.length, 3);
});

test('an undo becomes a suggestion to review', async () => {
  const store = fakeStore();
  let nudged = 0;
  const saved = await notice({ store, notifier: { soon: () => { nudged += 1; } }, householdId: 'h1', person: { name: 'Rachel' }, said: 'add paper towels', did: 'Added paper towels to Groceries' });
  assert.equal(saved.status, 'pending');
  assert.equal(store.rows[0].source, 'noticed');
  assert.equal(nudged, 1);
});

test('reminder emails go to the trainers, at most once per sweep per household', async () => {
  const sent = [];
  let marked = 0;
  const store = {
    async due() { return [{ household_id: 'h1', household_name: 'Mills' }]; },
    async pendingFor() { return [{ lesson: 'Harley is allergic to peanuts.', source: 'taught', taught_by_name: 'Avery', created_at: new Date().toISOString(), notified_at: null }]; },
    async reviewerEmails() { return ['owner@x.co']; },
    async markNotified() { marked += 1; },
  };
  const notifier = new LessonNotifier({ store, mailer: { send: async m => { sent.push(m); return { delivered: true }; } }, compose: composeLessonDigest, extraRecipients: 'admin@x.co' });
  assert.equal(await notifier.sweep(), 1);
  assert.equal(sent[0].to, 'owner@x.co, admin@x.co');
  assert.match(sent[0].subject, /new lesson/);
  assert.match(sent[0].text, /Avery taught: Harley is allergic/);
  assert.equal(marked, 1);
});

test('the digest says how long suggestions have waited', () => {
  const old = new Date(Date.now() - 3 * 86400000).toISOString();
  const mail = composeLessonDigest({ household: 'Mills', link: 'https://x/#lessons', pending: [{ lesson: 'L', source: 'noticed', taught_by_name: 'Rachel', created_at: old, notified_at: old }] });
  assert.match(mail.subject, /Reminder: 1 Mavae lesson waiting/);
  assert.match(mail.text, /waiting for 3 days/);
  assert.match(mail.html, /Review lessons/);
});

test('routes: devices teach and read lessons; Home Hub needs its key; admins review', async () => {
  const store = Object.assign(fakeStore(), {
    async list() { return { lessons: [{ id: '1' }], counts: { pending: 1 } }; },
    async trainers() { return []; },
    async review(id, fields) { return { id, status: fields.action === 'approve' ? 'active' : 'rejected' }; },
  });
  const pool = { query: async () => ({ rowCount: 1, rows: [{ household_id: 'h1', email: 'owner@x.co', display_name: 'Mykal', role: 'owner' }] }) };
  const app = express();
  app.use(express.json());
  app.use('/api/admin', (req, _res, next) => { req.admin = { email: 'admin@x.co' }; next(); });
  const routes = registerMavaeLessonRoutes(app, {
    pool, store, notifier: { soon() {} }, limiter: () => (_q, _s, n) => n(), bridgeKey: () => 'k', sameKey: (a, b) => a === b,
    ask: async () => JSON.stringify({ lesson: 'Friday is pizza night.', reply: 'Pizza Fridays, love it!' }), log: { warn() {} },
  });
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  const post = (path, body, headers = {}) => fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) }).then(async r => ({ status: r.status, body: await r.json() }));
  const device = { authorization: `Bearer mtv_${'a'.repeat(43)}` };
  try {
    assert.equal((await post('/api/device/mavae/teach', { message: 'remember that friday is pizza night' })).status, 401);
    const taught = await post('/api/device/mavae/teach', { message: 'remember that friday is pizza night' }, device);
    assert.equal(taught.body.learned.status, 'active');
    const got = await post('/api/device/mavae/lessons', { text: 'what is for dinner friday' }, device);
    assert.deepEqual(got.body.shortcuts, [{ phrase: 'the big list', means: 'Costco' }]);
    assert.match(got.body.block, /pizza night/);

    assert.equal((await post('/api/hub/mavae/notice', { said: 'x' }, { 'x-hub-key': 'no' })).status, 401);
    const noticed = await post('/api/hub/mavae/notice', { said: 'add paper towels', did: 'Added', member: { name: 'Rachel', email: 'rachel@x.co' } }, { 'x-hub-key': 'k' });
    assert.equal(noticed.body.saved, true);
    const block = await routes.hubLessons({ member: { email: 'rachel@x.co' } }, 'friday');
    assert.match(block, /pizza night/);

    const approved = await post('/api/admin/mavae/lessons/1', { action: 'approve', lesson: 'Friday is pizza night.' });
    assert.equal(approved.body.lesson.status, 'active');
    assert.equal((await post('/api/admin/mavae/lessons/abc', { action: 'approve' })).status, 400);
    assert.equal((await post('/api/admin/mavae/lessons', { household_id: '00000000-0000-0000-0000-000000000001', lesson: 'my password is x' })).status, 400);
  } finally {
    server.close();
  }
});

test('Home Hub household: emails first, else the only household with Home Hub on; clear reasons otherwise', async () => {
  const { LessonStore } = await import('./mavae-lessons.mjs');
  const make = (members, enabled) => new LessonStore({
    async query(sql, p = []) {
      const q = sql.replace(/\s+/g, ' ');
      if (q.includes('FROM millitop_tv.household_members m JOIN millitop_tv.household_features')) {
        const hit = members.find(m => p[0].includes(m.email) && enabled.includes(m.household));
        return { rows: hit ? [{ household_id: hit.household }] : [] };
      }
      if (q.includes('SELECT household_id FROM millitop_tv.household_features WHERE homehub_enabled')) return { rows: enabled.slice(0, 2).map(h => ({ household_id: h })) };
      if (q.includes('count(*)::int AS n FROM millitop_tv.household_features')) return { rows: [{ n: enabled.length }] };
      if (q.includes('SELECT h.name FROM millitop_tv.household_members')) {
        const hit = members.find(m => p[0].includes(m.email));
        return { rows: hit ? [{ name: hit.name }] : [] };
      }
      return { rows: [] };
    },
  });
  const members = [{ email: 'rachel@x.co', household: 'h1', name: 'Mills-Roberts' }, { email: 'pat@y.co', household: 'h2', name: 'Other' }];
  assert.equal(await make(members, ['h1', 'h2']).householdFor({ email: 'rachel@x.co' }), 'h1');
  assert.equal(await make(members, ['h1']).householdFor({ email: 'pin-only@nowhere.co' }), 'h1');   // the one Home Hub household
  assert.equal(await make(members, ['h1']).householdFor({}), 'h1');
  assert.equal(await make(members, ['h1', 'h2']).householdFor({ email: 'stranger@z.co' }), null); // two: can't guess
  assert.match(await make(members, []).householdProblem({ email: 'rachel@x.co' }), /isn't turned on for the Mills-Roberts household/);
  assert.match(await make(members, []).householdProblem({ email: 'a@b.co' }), /isn't turned on for any MILLITOP household/);
  assert.match(await make(members, ['h1', 'h2']).householdProblem({ email: 'stranger@z.co' }), /s•••@z\.co/);
});


test('Home Hub household when the Home Hub switch table was never created', async () => {
  const { LessonStore } = await import('./mavae-lessons.mjs');
  const missing = () => Object.assign(new Error('relation "millitop_tv.household_features" does not exist'), { code: '42P01' });
  const make = (households, members) => new LessonStore({
    async query(sql, p = []) {
      const q = sql.replace(/\s+/g, ' ');
      if (q.includes('household_features')) throw missing();
      if (q.includes('FROM millitop_tv.household_members m WHERE')) {
        const hit = members.find(m => p[0].includes(m.email));
        return { rows: hit ? [{ household_id: hit.household }] : [] };
      }
      if (q.includes('SELECT id FROM millitop_tv.households')) return { rows: households.slice(0, 2).map(id => ({ id })) };
      if (q.includes('SELECT h.name FROM millitop_tv.household_members')) return { rows: [] };
      return { rows: [] };
    },
  });
  const members = [{ email: 'mykal.mills@millitop.net', household: 'h1' }, { email: 'pat@y.co', household: 'h2' }];
  assert.equal(await make(['h1', 'h2'], members).householdFor({ email: null, emails: ['rroberts0831@gmail.com', 'mykal.mills@millitop.net'] }), 'h1');
  assert.equal(await make(['h1'], members).householdFor({ email: 'pin@x.co' }), 'h1');        // the only household
  assert.equal(await make(['h1', 'h2'], members).householdFor({ email: 'pin@x.co' }), null);  // can't guess between two
  assert.match(await make(['h1', 'h2'], members).householdProblem({ email: 'pin@x.co' }), /is a member of a MILLITOP household/);
});
