import test from 'node:test';
import assert from 'node:assert/strict';
import express from 'express';
import { scriptedModel } from './mavae-study-model.mjs';
import { MemoryStudyStore, StudyService } from './mavae-study.mjs';
import { OhioStandards } from './ohio-standards.mjs';
import { registerMavaeStudyRoutes } from './mavae-study-routes.mjs';

const HOUSE = '11111111-1111-4111-8111-111111111111';
const mom = { householdId: HOUSE, email: 'Rachel@Example.com', name: 'Rachel', kind: 'admin' };
const kid = { householdId: HOUSE, email: 'avery@example.com', name: 'Avery', kind: 'child' };

// A pretend model that answers each kind of request the way the real one would.
function fakeModel() {
  return scriptedModel(({ kind, prompt, schema }) => {
    const need = schema?.required ?? [];
    if (need.includes('assessment_plan')) return { title: 'Fox Tales', description: 'Reading the fox book.', outcomes: ['Retell a story', 'Describe a setting', 'Answer questions about key details'],
      grading: [{ part: 'Quizzes', percent: 100 }], assessment_plan: 'Checks each lesson, a quiz at the end.', credit: 0, graduation_competency: 'Not applicable (grade 2).', readiness_seals: [] };
    if (need.includes('unit_title')) {
      const n = Number(/exactly (\d+) lessons/.exec(prompt)?.[1] ?? 1);
      return { unit_title: 'Fox at Home', lessons: Array.from({ length: n }, (_, i) => ({ title: i ? `The River ${i}` : 'The Den', objectives: ['Describe the den', 'Retell the crossing'] })) };
    }
    if (need.includes('teaching_notes')) return { materials: ['The book'], sequence: [{ phase: 'Opening', minutes: 10, activity: 'Picture walk' }, { phase: 'Read aloud', minutes: 20, activity: 'Read' }, { phase: 'Closure', minutes: 10, activity: 'Share' }],
      differentiation: { iep: ['Extra time'], ell: ['Picture cards'], extension: ['Write a new ending'] }, formative: [{ check: 'Thumbs up', when: 'After reading' }],
      summative: { task: 'Draw and label the den', rubric: [{ criterion: 'Detail', exemplary: 'a', proficient: 'b', developing: 'c', beginning: 'd' }, { criterion: 'Labels', exemplary: 'a', proficient: 'b', developing: 'c', beginning: 'd' }] },
      evidence: [{ objective: 'Describe the den', evidence: 'Labelled drawing' }], teaching_notes: 'Fox lives in a den [B1] and once met a wizard [W9].', sources_used: ['B1'] };
    if (need.includes('hook')) return { hook: 'Imagine a den.', sections: [{ heading: 'Dens', body: 'Foxes live in dens.' }], summary: 'Dens are homes.',
      check: [{ type: 'choice', prompt: 'Where does Fox live?', choices: ['A den', 'A boat'], answer: 'A den', objective: 'Describe the den' },
        { type: 'short', prompt: 'Why a den?', answer: 'To be safe and warm', objective: 'Describe the den' }] };
    if (need.includes('results')) return { results: [{ id: 'q2', credit: 0, feedback: 'Think about safety.' }] };
    if (need.includes('questions')) return { title: 'Quiz 1', questions: [{ type: 'truefalse', prompt: 'Fox is brave.', answer: 'true', objective: 'Retell the crossing' }] };
    if (need.includes('rubric')) return { title: 'Draw the den', instructions: 'Draw it.', rubric: [{ criterion: 'Detail', points: 100, description: 'Details' }] };
    if (need.includes('criteria')) return { criteria: [{ criterion: 'Detail', score: 90, comment: 'Lovely detail.' }], overall: 'Great.', strengths: ['Color'], next_steps: ['Label it'] };
    if (need.includes('focus')) return { comment: 'Avery is growing.', strengths: ['Effort'], focus: ['Retelling'] };
    if (need.includes('beats')) return { title: 'Pip\u2019s Lantern', kind: 'original', setting: 'Harbor', characters: [{ name: 'Pip', voice_type: 'girl', description: 'mouse' }],
      beats: ['Pip finds a lantern.', 'Pip lights the harbor.'] };
    if (kind === 'text' && /Write part (\d+)/.test(prompt)) {
      const n = /Write part (\d+)/.exec(prompt)[1];
      return `[Narrator] Part ${n} begins.\n[Pip] Look!\nSUMMARY: Summary after part ${n}.`;
    }
    if (kind === 'text' && /stopped you to ask/.test(prompt)) return 'A harbor is where boats rest. Shall I carry on?';
    if (kind === 'text') return 'Here is a hint: think about where it sleeps. Where do you think?';
    throw new Error(`unexpected model call: ${prompt.slice(0, 80)}`);
  });
}

function setup() {
  const store = new MemoryStudyStore();
  const model = fakeModel();
  const study = new StudyService({ store, model, standards: new OhioStandards([]), log: { warn() {} } });
  return { store, model, study };
}

const settle = () => new Promise(r => setTimeout(r, 10));

test('a course built from a book teaches, checks, adapts, grades and reports', async () => {
  const { study, model } = setup();
  const added = await study.run(mom, 'book.add_text', { title: 'Brave Fox', text: 'Chapter 1\n\nFox lives in a cozy den.\n\nChapter 2\n\nFox crosses the river.', audience: 'kids' });
  assert.equal(added.material.chapter_count, 2);
  const made = await study.run(mom, 'course.create', { materialId: added.material.id, level: '2nd grade', weeks: 1, students: [{ email: 'avery@example.com', name: 'Avery' }] });
  assert.equal(made.course.level, 'elementary');
  assert.equal(made.course.syllabus.framework.framework, 'k12-ohio', 'a 2nd grade class follows Ohio K-12');
  assert.equal(made.build.state, 'planning', 'the class appears at once; syllabus, lessons and plans are written in the background');
  await study.building;
  const built = await study.run(mom, 'course.get', { courseId: made.course.id });
  assert.equal(built.build.state, 'done');
  assert.equal(built.lessons.length, 2, 'one lesson per chapter of this short book, not a fixed count');
  assert.equal(built.build.plans_ready, 2);
  assert.match(built.syllabus_text, /Ohio K-12[\s\S]*1\. The Den[\s\S]*Students: Avery/);
  const planned = await study.run(mom, 'lesson.plan', { lessonId: built.lessons[0].id });
  assert.deepEqual(planned.plan.sources.map(s => s.id), ['B1'], 'only sources she was given are cited');
  assert.doesNotMatch(planned.plan.teaching_notes, /W9/);
  assert.match(planned.plan_text, /## 4\. Differentiation[\s\S]*### English learners[\s\S]*Picture cards/);
  made.lessons = built.lessons;

  const lesson = await study.run(kid, 'lesson.start', { lessonId: made.lessons[0].id });
  assert.equal(lesson.pace, 'steady');
  assert.ok(!('answer' in lesson.content.check[0]), 'answers are not sent to the student');
  assert.match(model.calls.at(-1).prompt, /Fox lives in a cozy den/, 'taught from the book');

  const asked = await study.run(kid, 'lesson.ask', { lessonId: made.lessons[0].id, question: 'just tell me' });
  assert.match(asked.answer, /hint/);

  const checked = await study.run(kid, 'lesson.check', { lessonId: made.lessons[0].id, answers: { q1: 'A den', q2: '' } });
  assert.equal(checked.score, 50);
  assert.equal(checked.status, 'reteach', 'a half-right check means a gentler second go');
  assert.equal(checked.pace, 'gentle');
  const again = await study.run(kid, 'lesson.start', { lessonId: made.lessons[0].id });
  assert.equal(again.pace, 'gentle');
  assert.match(model.calls.at(-1).prompt, /smaller steps/);

  const quiz = await study.run(mom, 'quiz.create', { courseId: made.course.id, kind: 'quiz' });
  assert.equal(quiz.quiz.questions[0].answer, undefined);
  const scored = await study.run(kid, 'quiz.submit', { quizId: quiz.quiz.id, answers: { q1: 'True' } });
  assert.equal(scored.score, 100);

  const assignment = await study.run(mom, 'assignment.create', { courseId: made.course.id });
  await assert.rejects(study.run(kid, 'assignment.create', { courseId: made.course.id }), /grown-up/);
  const handedIn = await study.run(kid, 'assignment.submit', { assignmentId: assignment.assignment.id, body: 'My den has leaves and a door.' });
  assert.equal(handedIn.submission.status, 'returned');
  assert.equal(handedIn.submission.score, 90);

  const grades = await study.run(mom, 'grades', { courseId: made.course.id, email: 'avery@example.com' });
  assert.equal(grades.submissions.length, 1);
  assert.ok(grades.mastery.some(m => m.objective === 'Describe the den'));
  await assert.rejects(study.run(kid, 'grades', { courseId: made.course.id, email: 'rachel@example.com' }), /your own work/);

  const card = await study.run(mom, 'report.card', { courseId: made.course.id, email: 'avery@example.com' });
  assert.equal(card.report_card.quiz_average, 100, 'lesson checks are not counted as quizzes');
  assert.equal(card.report_card.grade, 'A');
  assert.equal(card.report_card.teacher, 'Mavae');
});

test('a told story is written part by part, remembered, and can be stopped for questions', async () => {
  const { study, model } = setup();
  const started = await study.run(kid, 'story.start', { prompt: 'a mouse with a lantern', minutes: 7, audience: 'adults' });
  assert.equal(started.story.audience, 'kids', 'children always get kids\u2019 stories');
  assert.equal(started.story.parts_total, 2);
  assert.deepEqual(started.part.segments.map(s => s.speaker), ['Narrator', 'Pip']);
  assert.equal(started.has_more, true);
  await settle();
  const writes = model.calls.filter(c => /Write part/.test(c.prompt)).length;
  assert.equal(writes, 2, 'the next part is written ahead of time');

  const question = await study.run(kid, 'story.ask', { storyId: started.story.id, question: 'What is a harbor?' });
  assert.match(question.answer, /boats rest/);
  assert.equal(question.position, 0, 'asking does not move the story on');

  const next = await study.run(kid, 'story.next', { storyId: started.story.id });
  assert.equal(next.part.position, 1);
  assert.match(model.calls.filter(c => /Write part 2/.test(c.prompt))[0].prompt, /Summary after part 1/);
  const end = await study.run(kid, 'story.next', { storyId: started.story.id });
  assert.equal(end.done, true);

  const replay = await study.run(mom, 'story.get', { storyId: started.story.id });
  assert.equal(replay.parts.length, 2);
  assert.equal(model.calls.filter(c => /Write part/.test(c.prompt)).length, 2, 'replay needs no model');
});

test('with her storytelling voice, parts are voiced ahead and the story waits until it can play through', async () => {
  const store = new MemoryStudyStore();
  const voiced = new Map();
  const queued = [];
  const voice = {
    async prepare(segments) { for (const s of segments) queued.push(s.text); },
    async ready(segments) { return segments.map(s => (voiced.has(s.text) ? { ready: true, seconds: voiced.get(s.text) } : { ready: false, seconds: null })); }
  };
  const study = new StudyService({ store, model: fakeModel(), voice, voiceRate: 0.5, log: { warn() {} } });
  const started = await study.run(kid, 'story.start', { prompt: 'a mouse with a lantern', minutes: 10 });
  await settle();
  assert.equal(started.story.parts_total, 3);
  assert.deepEqual(queued, ['Part 1 begins.', 'Look!', 'Part 2 begins.', 'Look!', 'Part 3 begins.', 'Look!'], 'every part queued for her voice, in order');

  const id = started.story.id;
  let audio = await study.run(kid, 'story.audio', { storyId: id, part: 0 });
  assert.equal(audio.can_start, false);
  assert.ok(audio.wait_seconds > 0 && audio.needed_seconds > 0);
  voiced.set('Part 1 begins.', 200).set('Look!', 120);
  voiced.set('Part 2 begins.', 200);
  audio = await study.run(kid, 'story.audio', { storyId: id, part: 0 });
  assert.equal(audio.ready_seconds, 640, 'counts what is ready in a row, up to the first line still being voiced');
  assert.equal(audio.can_start, true, 'enough is ready to play to the end at half speed');

  const lesson = await study.run(kid, 'audio.ready', { segments: [{ text: 'Not voiced yet.', mood: 'teaching' }] });
  assert.equal(lesson.can_start, false);
});

test('a story asked for ahead of bedtime is written and voiced to the end, and shows how ready it is', async () => {
  const store = new MemoryStudyStore();
  const queued = [];
  const voice = {
    async prepare(segments) { queued.push(...segments.map(s => s.text)); },
    async ready(segments) { return segments.map(s => ({ ready: s.text.startsWith('Part 1') || s.text === 'Look!', seconds: 10 })); }
  };
  const study = new StudyService({ store, model: fakeModel(), voice, voiceRate: 0.95, log: { warn() {} } });
  const now = await study.run(kid, 'story.start', { prompt: 'a fox', minutes: 20 });
  await settle();
  const total = now.story.parts_total;
  assert.ok(total > 3);
  assert.ok(queued.filter(t => /^Part \d/.test(t)).length < total, 'a story told now is only prepared a little ahead');
  queued.length = 0;
  const later = await study.run(kid, 'story.start', { prompt: 'a bear', minutes: 20, later: true });
  assert.equal(later.later, true);
  await settle();
  assert.equal(new Set(queued.filter(t => /^Part \d/.test(t))).size, total, 'every part is voiced ahead (the voice service skips repeats)');
  const { stories } = await study.run(kid, 'story.list', { voice: true });
  const badge = stories.find(s => s.id === later.story.id).voice;
  assert.ok(badge.percent > 0 && badge.percent < 100 && badge.ready === false);
});

test('books are read aloud word for word from where the listener left off', async () => {
  const { study } = setup();
  const book = await study.run(mom, 'book.add_text', { title: 'Owl', text: '"Hoo," said Owl.\n\nThe night was long.', audience: 'kids' });
  const first = await study.run(kid, 'book.read', { bookId: book.material.id });
  assert.equal(first.story.kind, 'book');
  assert.deepEqual(first.part.segments.map(s => s.speaker), ['Narrator', 'Owl', 'Narrator']);
  assert.ok(first.story.cast.some(c => c.name === 'Owl'));
  const grown = await study.run(mom, 'book.add_text', { title: 'Taxes', text: 'Rules.' });
  await assert.rejects(study.run(kid, 'book.read', { bookId: grown.material.id }), /for kids/);
  const library = await study.run(kid, 'library');
  assert.deepEqual(library.books.map(b => b.title), ['Owl']);
});

test('routes work out who is asking for Home Hub, Drive and the TV', async () => {
  const seen = [];
  const study = { async run(who, action, args) { seen.push({ who, action, args }); return { ok: true }; }, async addBook(who, f) { seen.push({ who, file: f }); return { material: { id: 'm' } }; } };
  const app = express();
  app.use(express.json());
  const pool = { async query() { return { rowCount: 1, rows: [{ household_id: HOUSE }] }; } };
  registerMavaeStudyRoutes(app, {
    pool, study, limiter: () => (req, res, next) => next(), bridgeKey: () => 'hub-key', sameKey: (a, b) => a === b,
    householdFor: async ({ email }) => (email.endsWith('@example.com') ? HOUSE : null), driveKey: () => 'drive-key', log: { error() {} }
  });
  const server = app.listen(0);
  const base = `http://127.0.0.1:${server.address().port}`;
  try {
    const post = (path, body, headers) => fetch(base + path, { method: 'POST', headers: { 'content-type': 'application/json', ...headers }, body: JSON.stringify(body) });
    assert.equal((await post('/api/hub/mavae/study', { action: 'library' }, { 'x-hub-key': 'nope' })).status, 401);
    assert.equal((await post('/api/hub/mavae/study', { member: { name: 'Avery', email: 'Avery@Example.com', kind: 'child' }, action: 'library' }, { 'x-hub-key': 'hub-key' })).status, 200);
    assert.deepEqual(seen.at(-1).who, { householdId: HOUSE, email: 'avery@example.com', name: 'Avery', kind: 'child' });
    assert.equal((await post('/api/drive/mavae/study', { user: { email: 'rachel@example.com', kind: 'admin' }, action: 'library' }, { 'x-drive-key': 'drive-key' })).status, 200);
    assert.equal(seen.at(-1).who.kind, 'admin');
    assert.equal((await post('/api/device/mavae/study', { profileId: 3, profileName: 'Kids', action: 'library' }, { authorization: 'Bearer mtv_' + 'a'.repeat(43) })).status, 200);
    assert.equal(seen.at(-1).who.email, 'tv-profile-3@tv.invalid');
    const member = Buffer.from(JSON.stringify({ name: 'Rachel', email: 'rachel@example.com', kind: 'admin' })).toString('base64');
    const up = await fetch(`${base}/api/hub/mavae/study/upload?name=fox.epub`, { method: 'POST', headers: { 'x-hub-key': 'hub-key', 'x-mavae-member': member, 'content-type': 'application/epub+zip' }, body: Buffer.from('PK') });
    assert.equal(up.status, 200);
    assert.equal(seen.at(-1).file.name, 'fox.epub');
    assert.equal(seen.at(-1).file.bytes.toString(), 'PK');
  } finally {
    server.close();
  }
});
