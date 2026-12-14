import test from 'node:test';
import assert from 'node:assert/strict';
import { scriptedModel } from './mavae-study-model.mjs';
import { MemoryStudyStore, StudyService, STUDY_ACTIONS } from './mavae-study.mjs';
import { OhioStandards } from './ohio-standards.mjs';

const HOUSE = '11111111-1111-4111-8111-111111111111';
const me = { householdId: HOUSE, email: 'mykal@example.com', name: 'Mykal', kind: 'admin' };
const U = n => `00000000-0000-4000-8000-00000000000${n}`;
const w = n => Array.from({ length: n }, (_, i) => `term${i}`).join(' ');

const OBJ = ['Learners will configure a firewall policy.', 'Learners will diagnose a failed tunnel.', 'Learners will evaluate a log entry.'];
const goodPlan = () => ({
  materials: ['FortiGate lab VM'], sequence: [{ phase: 'Lab', minutes: 60, activity: 'Run `get system status`' }, { phase: 'Direct', minutes: 0, activity: 'x' }, { phase: 'Close', minutes: 0, activity: 'y' }],
  differentiation: { iep: [], ell: [], extension: [] }, formative: [{ check: 'run', when: 'lab' }],
  summative: { task: 'Build policy', rubric: ['a', 'b', 'c', 'd'].map(c => ({ criterion: c, exemplary: `${c} works with logging`, proficient: `${c} works`, developing: `${c} partial`, beginning: `${c} absent` })) },
  evidence: OBJ.map(objective => ({ objective, evidence: 'config export' })), teaching_notes: `${w(1250)}\n\`\`\`\nget system status\n\`\`\``, sources_used: []
});

// Slow actions answer "preparing" at first; ask again until done, as the page does.
async function ready(study, who, action, args) {
  for (let i = 0; i < 500; i++) {
    const r = await study.run(who, action, args);
    if (!r.preparing) return r;
    await new Promise(res => setTimeout(res, 5));
  }
  throw new Error(`${action} never finished`);
}

function model(log = []) {
  return scriptedModel(({ prompt, schema }) => {
    const need = schema?.required ?? [];
    log.push(need.join(','));
    if (need.includes('teaching_notes')) return goodPlan();
    if (need.includes('key_terms')) return { title: 'Reading', text: w(2100), key_terms: ['a', 'b', 'c', 'd', 'e'], references: ['FortiOS Administration Guide'] };
    if (need.includes('prompts')) return { prompts: ['Compare policy-based and zone-based designs for a dental office and defend your choice using the reading.', 'Describe a log entry you would escalate and explain the reasoning behind your decision.', 'Argue for or against enabling deep inspection on patient-facing traffic.'], rubric: [{ criterion: 'Substance', description: 'x' }, { criterion: 'Reading', description: 'y' }, { criterion: 'Reasoning', description: 'z' }] };
    if (need.includes('score')) return { score: 88, feedback: 'Good use of the reading; add a log example.' };
    if (need.includes('questions')) return { title: 'Exam', questions: Array.from({ length: 25 }, (_, i) => ({ type: i % 2 ? 'truefalse' : 'choice', prompt: `Q${i}`, ...(i % 2 ? { answer: 'true' } : { choices: ['a', 'b'], answer: 'a' }), objective: OBJ[i % 3] })) };
    throw new Error(`unexpected: ${need}`);
  });
}

async function setup(level = 'adult learner') {
  const store = new MemoryStudyStore();
  const log = [];
  const study = new StudyService({ store, model: model(log), standards: new OhioStandards([]), log: { warn() {} } });
  const lessons = [0, 1].map(i => ({ id: U(i + 1), position: i, title: `Lesson ${i + 1}`, objectives: OBJ, chapter: null, course_id: U(9), content: null }));
  await store.addCourse({ id: U(9), household_id: HOUSE, owner_email: me.email, title: 'FortiGate 40F Administration', level, syllabus: { framework: { framework: 'professional', contact_hours: 2 }, minutes: 60, grading: [{ part: 'Exams', percent: 100 }] } }, lessons);
  await store.enrol(U(9), me.email, 'Mykal');
  return { store, study, log };
}

test('school actions are registered', () => {
  for (const a of ['lesson.reading', 'lesson.discussion', 'discussion.post', 'exam.create', 'course.audit', 'course.certificate']) assert.ok(STUDY_ACTIONS.includes(a), a);
});

test('a reading is written to the level and saved with its quality record', async () => {
  const { study } = await setup();
  const r = await ready(study, me, 'lesson.reading', { lessonId: U(1) });
  assert.ok(r.reading.text.split(/\s+/).length >= 2000);
  assert.equal(r.reading.quality.ok, true);
  assert.equal((await ready(study, me, 'lesson.reading', { lessonId: U(1) })).reading.title, 'Reading');
});

test('discussion posts must be substantial, are graded, and are kept', async () => {
  const { study } = await setup();
  const d = await ready(study, me, 'lesson.discussion', { lessonId: U(1) });
  assert.equal(d.prompts.length, 3);
  await assert.rejects(study.run(me, 'discussion.post', { lessonId: U(1), promptIndex: 0, body: 'too short' }), /at least 60 words/);
  const { post } = await study.run(me, 'discussion.post', { lessonId: U(1), promptIndex: 0, body: w(80) });
  assert.equal(post.score, 88);
  assert.equal((await ready(study, me, 'lesson.discussion', { lessonId: U(1) })).posts.length, 1);
});

test('exams unlock with progress and are set once', async () => {
  const { study, store } = await setup();
  await assert.rejects(ready(study, me, 'exam.create', { courseId: U(9), role: 'final' }), /Finish the lessons first/);
  for (const id of [U(1), U(2)]) await store.setProgress(id, me.email, { status: 'done' });
  const made = await ready(study, me, 'exam.create', { courseId: U(9), role: 'final' });
  assert.equal(made.exam.questions, 25);
  assert.equal(made.exam.short, false);
  assert.equal((await ready(study, me, 'exam.create', { courseId: U(9), role: 'final' })).existing, true);
});

test('the audit says honestly what a half-built course lacks', async () => {
  const { study } = await setup();
  const { audit } = await study.run(me, 'course.audit', { courseId: U(9) });
  const codes = audit.issues.map(i => i.code);
  assert.equal(audit.ok, false);
  for (const c of ['no_final', 'no_project']) assert.ok(codes.includes(c), c);
  assert.ok(codes.includes('unwritten_lessons'));
});

test('no certificate until it is earned; then it is issued once everything is met', async () => {
  const { study, store } = await setup();
  const none = await study.run(me, 'course.certificate', { courseId: U(9) });
  assert.equal(none.certificate, null);
  assert.ok(none.missing.some(m => /lesson/.test(m)));
  for (const id of [U(1), U(2)]) await store.setProgress(id, me.email, { status: 'done' });
  const { exam } = await ready(study, me, 'exam.create', { courseId: U(9), role: 'final' });
  await ready(study, me, 'exam.create', { courseId: U(9), role: 'midterm' });
  for (const id of [U(1), U(2)]) { await ready(study, me, 'lesson.discussion', { lessonId: id }); await study.run(me, 'discussion.post', { lessonId: id, promptIndex: 1, body: w(90) }); }
  const q = await store.getQuiz(exam.quizId);
  const answers = Object.fromEntries(q.questions.map(x => [x.id, x.answer]));
  await store.addAttempt({ id: U(5), quiz_id: q.id, student_email: me.email, answers, score: 90, feedback: [] });
  const mid = (await store.listQuizzes(U(9))).find(x => x.id !== q.id);
  await store.addAttempt({ id: U(6), quiz_id: mid.id, student_email: me.email, answers: {}, score: 85, feedback: [] });
  const got = await study.run(me, 'course.certificate', { courseId: U(9) });
  assert.deepEqual(got.missing, undefined);
  assert.match(got.certificate.text, /FortiGate 40F Administration/);
  assert.match(got.certificate.text, /not an accredited/);
  assert.equal(got.summary.letter, 'B+');
});

test('a thin lesson plan is rewritten with the reviewer\'s notes, then kept with its failures recorded', async () => {
  const prompts = [];
  const thin = { ...goodPlan(), teaching_notes: 'Python is a language.' };
  const study = new StudyService({ store: new MemoryStudyStore(), model: scriptedModel(({ prompt }) => { prompts.push(prompt); return thin; }), standards: new OhioStandards([]), log: { warn() {} } });
  const { writeLessonPlan } = await import('./mavae-curriculum.mjs');
  const plan = await writeLessonPlan(study.model, { course: { title: 'Python', level: 'adult learner' }, framework: 'professional', lesson: { position: 0, title: 'L', objectives: OBJ }, minutes: 60 });
  assert.equal(prompts.length, 3);
  assert.match(prompts[1], /previous attempt failed review[\s\S]*Teaching content is 4 words/);
  assert.equal(plan.quality.ok, false);
  assert.ok(plan.quality.issues.includes('thin_content'));
});

test('upgrading an old course rewrites thin plans, adds readings and discussions, and can run again', async () => {
  const { study, store } = await setup();
  await store.setLessonPlan(U(1), { ...goodPlan(), objectives: OBJ, teaching_notes: 'Thin.' });
  await store.setLessonSlides(U(1), [{ id: 'old' }]);
  await store.setLessonPlan(U(2), { ...goodPlan(), objectives: OBJ }); // already good
  await assert.rejects(study.run({ ...me, kind: 'child' }, 'course.upgrade', { courseId: U(9) }), /grown-up/);
  const started = await study.run(me, 'course.upgrade', { courseId: U(9) });
  assert.equal(started.upgrade.state, 'running');
  for (let i = 0; i < 200 && (await study.run(me, 'course.audit', { courseId: U(9) })).upgrade?.state === 'running'; i++) await new Promise(r => setTimeout(r, 10));
  const { upgrade, audit } = await study.run(me, 'course.audit', { courseId: U(9) });
  assert.equal(upgrade.state, 'done');
  assert.equal(upgrade.done, 2);
  const course = await store.getCourse(HOUSE, U(9));
  assert.ok(course.lessons[0].content.plan.teaching_notes.split(/\s+/).length > 1000, 'thin plan rewritten');
  assert.equal(course.lessons[0].content.slides, null, 'old slides cleared so they are rebuilt from the new plan');
  assert.ok(course.lessons.every(l => l.content.reading?.text && l.content.discussion?.prompts.length === 3));
  assert.equal(audit.lessonsWithReading, 2);
  assert.equal((await study.run(me, 'course.upgrade', { courseId: U(9) })).upgrade.state, 'running', 'running again starts a fresh pass');
});

test('slow writing answers "preparing" first, then the finished work, and reports a failed draft', async () => {
  const { study } = await setup();
  const first = await study.run(me, 'lesson.reading', { lessonId: U(1) });
  assert.equal(first.preparing, true);
  assert.equal(first.retry_after, 15);
  assert.equal((await ready(study, me, 'lesson.reading', { lessonId: U(1) })).reading.title, 'Reading');
  study.writer = scriptedModel(() => new Error('model offline'));
  const again = await study.run(me, 'lesson.discussion', { lessonId: U(2) });
  assert.equal(again.preparing, true);
  await new Promise(r => setTimeout(r, 30));
  await assert.rejects(study.run(me, 'lesson.discussion', { lessonId: U(2) }), /model offline/);
});
