import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, existsSync } from 'node:fs';
import { scriptedModel } from './mavae-study-model.mjs';
import { MemoryStudyStore, StudyService } from './mavae-study.mjs';
import { OhioStandards } from './ohio-standards.mjs';
import { buildImport } from './mavae-import.mjs';

const HOUSE = '11111111-1111-4111-8111-111111111111';
const me = { householdId: HOUSE, email: 'mykal@example.com', name: 'Mykal', kind: 'admin' };
const kid = { householdId: HOUSE, email: 'kid@example.com', name: 'Kid', kind: 'child' };
const PACK_FILE = new URL('./classes/fortigate-60f-class.json', import.meta.url);
const pack = () => JSON.parse(readFileSync(PACK_FILE, 'utf8'));
const svc = () => {
  const store = new MemoryStudyStore();
  return { store, study: new StudyService({ store, model: scriptedModel(() => { throw new Error('no model calls expected'); }), standards: new OhioStandards([]), log: { warn() {} } }) };
};

test('the shipped FortiGate class meets the professional standard', { skip: !existsSync(PACK_FILE) }, () => {
  const built = buildImport(pack(), { householdId: HOUSE, email: me.email });
  assert.equal(built.verdict.ok, true, JSON.stringify(built.verdict.issues));
  assert.equal(built.lessons.length, 12);
  assert.equal(built.exams.length, 2);
  assert.ok(built.exams.every(e => e.questions.length >= 25));
});

test('course.import stores course, lessons, quizzes, exams, assignments and enrols the importer', { skip: !existsSync(PACK_FILE) }, async () => {
  const { store, study } = svc();
  const r = await study.run(me, 'course.import', { pack: pack() });
  assert.equal(r.lessons, 12);
  assert.equal(r.exams, 2);
  assert.equal(r.quizzes, 12);
  assert.ok(r.assignments >= 13);
  const course = await store.getCourse(HOUSE, r.course.id);
  assert.equal(course.lessons.length, 12);
  assert.equal(course.syllabus.build.state, 'done');
  assert.ok(course.students.some(s => s.student_email === me.email));
  assert.ok(course.lessons.every(l => l.content?.reading?.text && l.content?.plan && l.content?.discussion));
  const quizzes = await store.listQuizzes(r.course.id);
  const ids = course.syllabus.exams;
  assert.equal(quizzes.find(q => q.id === ids.midterm).kind, 'test');
  assert.equal(quizzes.find(q => q.id === ids.final).kind, 'test');
  assert.equal(quizzes.filter(q => q.kind === 'quiz').length, 12);
});

test('a child cannot import a class', { skip: !existsSync(PACK_FILE) }, async () => {
  const { study } = svc();
  await assert.rejects(study.run(kid, 'course.import', { pack: pack() }), e => e.status === 403);
});

test('a pack that fails the standard is refused with 422 unless forced', { skip: !existsSync(PACK_FILE) }, async () => {
  const { study } = svc();
  const p = pack();
  p.lessons[0].reading.text = 'too short to teach anything';
  await assert.rejects(study.run(me, 'course.import', { pack: p }), e => e.status === 422);
  const r = await study.run(me, 'course.import', { pack: p, force: true });
  assert.equal(r.lessons, 12);
});

test('importing the same class twice returns 409', { skip: !existsSync(PACK_FILE) }, async () => {
  const { study } = svc();
  await study.run(me, 'course.import', { pack: pack() });
  await assert.rejects(study.run(me, 'course.import', { pack: pack() }), e => e.status === 409);
});

test('garbage input is a 400, not a crash', async () => {
  const { study } = svc();
  await assert.rejects(study.run(me, 'course.import', { pack: { nope: true } }), e => e.status === 400 || e.status === 422);
  await assert.rejects(study.run(me, 'course.import', {}), e => e.status === 400 || e.status === 422);
});
