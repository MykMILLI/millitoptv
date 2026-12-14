import test from 'node:test';
import assert from 'node:assert/strict';
import {
  bandOf, standardFor, isHigherOrder, validateLessonPlan, validateLessonPackage, validateCourse,
  planFromMarkdown, certificateStatus, certificateId, certificate, revisionBrief
} from './mavae-standards.mjs';
import { lessonPlanText } from './mavae-curriculum.mjs';

const words = n => Array.from({ length: n }, (_, i) => `word${i}`).join(' ');

// Python Lesson 1 as Mavae actually produced it (adult learner, professional framework).
const PY1 = {
  objectives: ['Students will be able to define Python in their own words.', 'Students will be able to list three reasons why Python is a good language to learn.', 'Students will be able to explain what a programming language is using a simple example.'],
  materials: ['Whiteboard or projector', 'Printed handouts with key terms and definitions', 'Markers or colored pens for visual learners', 'Sentence frames and vocabulary list for ELL students'],
  sequence: [{ phase: 'Direct Instruction', minutes: 20, activity: "Teach the definition of Python using [B1]. Use the example of printing 'Hello, World!'." }],
  differentiation: { iep: ['Provide sentence frames'], ell: ['Use visual aids'], extension: ['Compare to JavaScript'] },
  formative: [{ check: 'Define Python', when: 'during instruction' }],
  summative: { task: 'Write a paragraph.', rubric: [
    { criterion: 'Definition', exemplary: 'Student clearly defines Python using accurate and complete information.', proficient: 'Student provides a clear definition with some minor inaccuracies.', developing: 'Student provides a vague or incomplete definition.', beginning: 'Student does not provide a definition.' },
    { criterion: 'Example', exemplary: 'Student uses a clear example.', proficient: 'Student uses a relevant example with minor inaccuracies.', developing: 'Student uses an unclear example.', beginning: 'Student does not use an example.' }
  ] },
  evidence: [{ objective: 'Students will be able to define Python in their own words.', evidence: 'paragraph' }],
  teaching_notes: 'This lesson introduces Python as a high-level programming language. Use [B1] to explain that Python was created by Guido van Rossum. Emphasize that Python code must be interpreted. Use the Hello World example. Avoid inventing any statistics or dates not found in [B1].'
};

test('levels map to bands', () => {
  assert.equal(bandOf('college'), 'college');
  assert.equal(bandOf('adult learner'), 'professional');
  assert.equal(bandOf('9th grade high school'), 'high');
  assert.equal(bandOf('college', 'professional'), 'professional');
  assert.equal(standardFor('college').minReading, 2000);
});

test('the Python Lesson 1 fails the adult-learner bar, for the reasons found in review', () => {
  const codes = validateLessonPlan(PY1, { level: 'adult learner', framework: 'professional', technical: true }).map(i => i.code);
  for (const c of ['thin_content', 'low_rigor', 'objective_without_evidence', 'thin_rubric', 'generic_rubric', 'leaked_prompt', 'wrong_template', 'no_hands_on']) assert.ok(codes.includes(c), `expected ${c}, got ${codes}`);
});

test('a complete adult technical lesson passes', () => {
  const plan = {
    objectives: ['Learners will write a Python script that prints formatted output.', 'Learners will configure a working Python install and run a file.', 'Learners will diagnose a syntax error from its message.'],
    materials: ['Python 3.12', 'a text editor'], sequence: [{ phase: 'Lab', minutes: 30, activity: 'Run `python hello.py`' }],
    differentiation: { iep: [], ell: [], extension: [] }, formative: [{ check: 'run it', when: 'lab' }],
    summative: { task: 'Build a greeter.', rubric: ['Runs', 'Handles input', 'Readable'].map(c => ({ criterion: c, exemplary: `${c}: runs on first try with edge cases handled`, proficient: `${c}: runs, one edge case missed`, developing: `${c}: runs only for the sample input`, beginning: `${c}: does not run` })) },
    evidence: ['Learners will write a Python script that prints formatted output.', 'Learners will configure a working Python install and run a file.', 'Learners will diagnose a syntax error from its message.'].map(o => ({ objective: o, evidence: 'script in repo' })),
    teaching_notes: `${words(1100)}\n\`\`\`python\nprint("hi")\n\`\`\``
  };
  assert.deepEqual(validateLessonPlan(plan, { level: 'adult learner', framework: 'professional', technical: true }), []);
});

test('K-12 lessons must keep IEP and ELL supports; adult lessons must not use them', () => {
  const base = { ...structuredClone(PY1), teaching_notes: words(1000), objectives: ['Students will analyze a graph.', 'Students will evaluate a claim.', 'Students will apply the formula.'] };
  base.evidence = base.objectives.map(o => ({ objective: o, evidence: 'x' }));
  base.summative.rubric.push({ criterion: 'c', exemplary: 'a', proficient: 'b', developing: 'c', beginning: 'd' });
  assert.ok(!validateLessonPlan(base, { level: '10th grade high school' }).some(i => i.code === 'no_differentiation'));
  assert.ok(validateLessonPlan({ ...base, differentiation: { iep: [], ell: [], extension: [] } }, { level: '10th grade high school' }).some(i => i.code === 'no_differentiation'));
});

test('verbs: apply/configure are higher order, define/list are not', () => {
  assert.ok(isHigherOrder('Learners will configure a firewall policy.'));
  assert.ok(isHigherOrder('Students will be able to troubleshoot a failed VPN tunnel.'));
  assert.ok(!isHigherOrder('Students will be able to define a VLAN.'));
});

test('a lesson package needs a reading, discussion, quiz and practice', () => {
  const issues = validateLessonPackage({ plan: PY1 }, { level: 'college' }).map(i => i.code);
  for (const c of ['no_reading', 'few_discussion_prompts', 'short_quiz', 'no_practice']) assert.ok(issues.includes(c), c);
  const pkg = {
    plan: PY1, reading: { text: words(300), key_terms: ['a'] },
    discussion: { prompts: ['Is it a good idea to learn Python before learning anything else about computers?', 'Describe how a compiler differs from an interpreter and when each matters for deployment.', 'x'] },
    quiz: { questions: Array.from({ length: 10 }, () => ({ type: 'choice', objective: 'nope' })) }
  };
  const c2 = validateLessonPackage(pkg, { level: 'college' }).map(i => i.code);
  for (const c of ['thin_reading', 'closed_prompt', 'weak_prompt', 'one_question_type', 'quiz_misses_objective']) assert.ok(c2.includes(c), c);
});

test('a course needs exams, a project, graded outcomes and discussions', () => {
  const r = validateCourse({ level: 'adult learner', framework: 'professional', outcomes: ['O1', 'O2'], grading: [{ component: 'x', percent: 50 }], lessons: [{ plan: PY1 }], exams: [], projects: [] });
  const codes = r.issues.map(i => i.code);
  for (const c of ['grading_total', 'no_final', 'no_project', 'outcome_not_assessed']) assert.ok(codes.includes(c), c);
  assert.equal(r.ok, false);
  assert.match(revisionBrief(r.issues), /final exam/);
});

test('an empty course reports no lessons, a whole 19-lesson course with one lesson written reports unwritten', () => {
  assert.ok(validateCourse({ level: 'college', lessons: [] }).issues.some(i => i.code === 'no_lessons'));
  const lessons = [{ plan: PY1 }, ...Array.from({ length: 18 }, () => ({}))];
  assert.ok(validateCourse({ level: 'college', lessons }).issues.some(i => i.code === 'unwritten_lessons'));
});

test('Drive markdown copy round-trips into a plan that can be audited', () => {
  const plan = { ...PY1, minutes: 60, standards: [], sources: [{ id: 'B1', title: 'Book' }] };
  const md = lessonPlanText({ title: 'Python' }, { position: 0, title: 'What is Python' }, plan);
  const back = planFromMarkdown(md);
  assert.equal(back.objectives.length, 3);
  assert.equal(back.differentiation.iep.length, 1);
  assert.equal(back.summative.rubric.length, 2);
  assert.match(back.teaching_notes, /^This lesson introduces/);
  assert.ok(validateLessonPlan(back, { level: 'adult learner', framework: 'professional' }).some(i => i.code === 'wrong_template'));
});

test('certificate is earned: all lessons, final passed, overall grade met', () => {
  const ok = { level: 'adult learner', framework: 'professional', lessonsTotal: 10, lessonsDone: 10, exams: [{ kind: 'midterm', percent: 90 }, { kind: 'final', percent: 85 }], overallPercent: 88, discussionsDone: 5, discussionsTotal: 5, projectsDone: 1, projectsTotal: 1 };
  assert.deepEqual(certificateStatus(ok), { eligible: true, missing: [], passPercent: 80 });
  const bad = certificateStatus({ ...ok, lessonsDone: 8, exams: [{ kind: 'final', percent: 70 }], overallPercent: 79, discussionsDone: 3, projectsDone: 0 });
  assert.equal(bad.eligible, false);
  assert.equal(bad.missing.length, 6);
});

test('certificate text never claims accreditation and the id is stable', () => {
  const id = certificateId({ courseId: 'c1', email: 'A@x.com', date: '2026-12-14' });
  assert.equal(id, certificateId({ courseId: 'c1', email: 'a@x.com', date: '2026-12-14' }));
  const c = certificate({ courseTitle: 'FortiGate <40F> Administration', student: 'Mykal', level: 'adult learner', framework: 'professional', hours: 40, percent: 91.4, letter: 'A-', date: '2026-12-14', id });
  assert.match(c.text, /not an accredited/);
  assert.ok(!c.html.includes('<40F>'));
});

import { overallGrade, refine, isTechnical } from './mavae-standards.mjs';

test('overall grade re-weights missing categories', () => {
  assert.equal(overallGrade({ final: 80 }), 80);
  assert.equal(overallGrade({ midterm: 100, final: 80, assignments: [90], quizzes: [70], discussions: [100] }), 87.5);
  assert.equal(overallGrade({}), null);
});

test('refine retries with feedback and keeps the best attempt', async () => {
  const seen = [];
  const r = await refine(async fb => { seen.push(fb); return seen.length; }, n => (n < 3 ? [{ severity: 'error', message: `bad ${n}` }] : []));
  assert.equal(r.ok, true); assert.equal(r.attempts, 3); assert.match(seen[2], /bad 2/);
  const never = await refine(async () => 1, () => [{ severity: 'error', message: 'x' }], { tries: 2 });
  assert.equal(never.ok, false); assert.equal(never.attempts, 1);
});

test('technical subjects are recognised', () => {
  assert.ok(isTechnical('FortiGate 40F Administration')); assert.ok(!isTechnical('Medieval Poetry'));
});
