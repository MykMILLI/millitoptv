import test from 'node:test';
import assert from 'node:assert/strict';
import { scriptedModel } from './mavae-study-model.mjs';
import { MemoryStudyStore, StudyService } from './mavae-study.mjs';
import { bookSpans, collegeLessons, frameworkFor, normalizePlan, planUnit } from './mavae-curriculum.mjs';
import { OhioStandards, gradeOf, subjectOf } from './ohio-standards.mjs';

const HOUSE = '11111111-1111-4111-8111-111111111111';
const adult = { householdId: HOUSE, email: 'mykal@example.com', name: 'Mykal', kind: 'admin' };

const MATH = {
  subject: 'math', title: 'Ohio\'s Learning Standards: Mathematics', year: 2017, url: 'https://education.ohio.gov/math',
  standards: [
    { code: '3.NF.1', grade: '3', strand: 'Number and Operations - Fractions', text: 'Understand a fraction 1/b as the quantity formed by 1 part when a whole is partitioned into b equal parts.' },
    { code: '3.NF.2', grade: '3', strand: 'Number and Operations - Fractions', text: 'Understand a fraction as a number on the number line.' },
    { code: '4.NF.1', grade: '4', strand: 'Number and Operations - Fractions', text: 'Explain why a fraction a/b is equivalent to a fraction (n x a)/(n x b).' }
  ]
};

const plan = { materials: ['Fraction strips'], sequence: [{ phase: 'Opening', minutes: 20, activity: 'Warm-up' }, { phase: 'Practice', minutes: 20, activity: 'Strips' }, { phase: 'Closure', minutes: 20, activity: 'Exit ticket' }],
  differentiation: { iep: ['Manipulatives'], ell: ['Sentence frames'], extension: ['Number line challenge'] }, formative: [{ check: 'Exit ticket', when: 'End' }],
  summative: { task: 'Partition shapes', rubric: [{ criterion: 'Accuracy', exemplary: 'a', proficient: 'b', developing: 'c', beginning: 'd' }, { criterion: 'Reasoning', exemplary: 'a', proficient: 'b', developing: 'c', beginning: 'd' }] },
  evidence: [{ objective: 'Name the fraction', evidence: 'Labels each part' }], teaching_notes: 'A fraction names equal parts [O1] [W1] [X7].' };

function model({ units }) {
  return scriptedModel(({ prompt, schema }) => {
    const need = schema?.required ?? [];
    if (need.includes('assessment_plan')) {
      return { title: 'Course', description: 'A course.', outcomes: ['Analyze', 'Apply', 'Evaluate'], grading: [{ part: 'Tests', percent: 100 }], assessment_plan: 'Tests.',
        credit: 0, graduation_competency: 'Builds toward the math competency.', readiness_seals: [], credit_hours: 3, program_fit: 'Core', general_education: 'Mathematics, statistics and logic',
        specialized_accreditor: 'None', contact_hours: 12, credential: 'None', units };
    }
    if (need.includes('unit_title')) {
      const n = Number(/exactly (\d+) lessons/.exec(prompt)[1]);
      return { unit_title: 'Unit', lessons: Array.from({ length: n }, (_, i) => ({ title: `Lesson ${i + 1}`, objectives: ['Partition a whole', 'Name the fraction'], standards: ['3.NF.1'] })) };
    }
    if (need.includes('teaching_notes')) return { ...plan, sources_used: schema.properties.sources_used.items.enum ?? [] };
    throw new Error(`unexpected: ${prompt.slice(0, 60)}`);
  });
}

const service = (m, extra = {}) => new StudyService({ store: new MemoryStudyStore(), model: m, standards: new OhioStandards([MATH]), log: { warn() {} }, ...extra });

test('adults choose college or professional; children and graded levels follow Ohio K-12', async () => {
  assert.equal(frameworkFor({ level: '3rd grade' }), 'k12-ohio');
  assert.equal(frameworkFor({ level: 'college' }), 'college');
  assert.equal(frameworkFor({ level: '', kind: 'adult' }), 'ask');
  assert.equal(frameworkFor({ level: '', kind: 'adult', choice: 'professional' }), 'professional');
  const m = model({ units: [] });
  const asked = await service(m).run(adult, 'course.create', { subject: 'Python', v: 2 });
  assert.equal(asked.ask, 'framework');
  assert.deepEqual(asked.options.map(o => o.value), ['college', 'professional']);
  assert.equal(m.calls.length, 0, 'nothing is planned until they choose');
  const older = await service(model({ units: [{ title: 'Basics', topics: ['syntax'], lessons: 2 }] })).run(adult, 'course.create', { subject: 'Python' });
  assert.equal(older.course.syllabus.framework.framework, 'professional', 'apps that cannot ask get a professional course');
});

test('a book sets the size: longer books make more lessons; long chapters split, short ones share', () => {
  const words = n => Array.from({ length: n }, () => 'word').join(' ');
  const short = bookSpans([{ title: 'A', text: words(300) }, { title: 'B', text: words(300) }], 'college');
  assert.equal(short.length, 1);
  const long = bookSpans([{ title: 'A', text: words(300) }, { title: 'Big', text: words(20000) }, { title: 'C', text: words(4000) }], 'college');
  assert.deepEqual(long.map(s => s.chapters[0]), [0, 1, 1, 1, 1, 1, 1, 1, 2], 'a 20,000-word chapter is 7 lessons; its neighbours stay apart');
  assert.ok(bookSpans([{ title: 'Big', text: words(20000) }], 'elementary').length > bookSpans([{ title: 'Big', text: words(20000) }], 'college').length,
    'younger readers cover less per lesson');
});

test('K-12 lessons cite only real Ohio standards for the grade, and plans carry the standard text', async () => {
  const study = service(model({ units: [{ title: 'Fractions', topics: ['unit fractions'], lessons: 2, standards: ['3.NF.1', '3.NF.2'] }] }));
  const made = await study.run(adult, 'course.create', { subject: 'Fractions', level: '3rd grade' });
  assert.equal(made.build.state, 'planning', 'the class appears at once and is planned in the background');
  await study.building;
  const built = await study.run(adult, 'course.get', { courseId: made.course.id });
  assert.match(built.syllabus_text, /Ohio's Learning Standards: Mathematics \(2017\)/);
  assert.equal(built.lessons.length, 2, 'as many lessons as the units need');
  assert.deepEqual(built.lessons[0].standards, ['3.NF.1']);
  const got = await study.run(adult, 'lesson.plan', { lessonId: built.lessons[0].id });
  assert.deepEqual(got.plan.standards, [{ code: '3.NF.1', text: MATH.standards[0].text }]);
  assert.match(got.plan_text, /## 1\. Standards addressed\n- 3\.NF\.1/);
  assert.deepEqual(got.plan.sequence.map(s => s.minutes), [15, 15, 15], 'times add up to the 45-minute class');
});

test('a college course meets for its credit hours; without a book she researches and cites real pages', async () => {
  const searched = [];
  const search = async query => { searched.push(query); return [{ title: 'Fractions explained', url: 'https://example.edu/fractions', snippet: 'A fraction is...', source: 'example.edu' }]; };
  const study = service(model({ units: [{ title: 'One', topics: ['a'], lessons: 1 }, { title: 'Two', topics: ['b'], lessons: 3 }] }), { search });
  const made = await study.run(adult, 'course.create', { subject: 'Discrete math', level: 'college' });
  await study.building;
  const built = await study.run(adult, 'course.get', { courseId: made.course.id });
  assert.equal(built.course.syllabus.framework.credit_hours, 3);
  assert.match(built.course.syllabus.framework.faculty_qualifications, /HLC/);
  assert.equal(built.build.lessons_planned, collegeLessons(3, 75), '3 credit hours = 36 meetings of 75 minutes');
  assert.equal(built.course.syllabus.sources[0].url, 'https://example.edu/fractions');
  const got = await study.run(adult, 'lesson.plan', { lessonId: built.lessons[0].id });
  assert.deepEqual(got.plan.sources.map(s => s.url), ['https://example.edu/fractions']);
  assert.doesNotMatch(got.plan.teaching_notes, /\[X7\]|\[O1\]/, 'citations to sources she was not given are removed');
  assert.ok(searched.length >= 2);
});

test('every objective gets evidence of mastery even if the model skips one', () => {
  const lesson = { objectives: ['Partition a whole', 'Name the fraction'] };
  const out = normalizePlan({ ...plan, evidence: [{ objective: 'partition a whole', evidence: 'Drawing' }] }, { lesson, standards: [], sources: [], minutes: 50 });
  assert.deepEqual(out.evidence.map(e => e.objective), lesson.objectives);
  assert.equal(out.evidence[0].evidence, 'Drawing');
  assert.equal(out.sequence.reduce((n, s) => n + s.minutes, 0), 50);
});

test('grades, high school courses and subjects are read from everyday wording', () => {
  assert.deepEqual(gradeOf('3rd grade'), { grade: '3', course: null });
  assert.deepEqual(gradeOf('high school', 'Algebra 2'), { grade: 'HS', course: 'Algebra 2' });
  assert.deepEqual(gradeOf('kindergarten'), { grade: 'K', course: null });
  assert.equal(gradeOf('adult learner'), null);
  assert.equal(subjectOf('Learn Python in one day'), 'cs');
  assert.equal(subjectOf('American history'), 'social');
  const catalog = new OhioStandards([MATH]);
  assert.deepEqual(catalog.standardsFor('math', { grade: '3' }).map(s => s.code), ['3.NF.1', '3.NF.2']);
  assert.deepEqual(catalog.valid(['3.NF.1', 'made.up', '4.NF.1'], catalog.standardsFor('math', { grade: '3' })), ['3.NF.1']);
});

test('a lesson opened before its plan is written says so at once and has its plan written first', async () => {
  const inner = model({ units: [{ title: 'Fractions', topics: ['unit fractions'], lessons: 3, standards: ['3.NF.1'] }] });
  let release;
  const gate = new Promise(r => { release = r; });
  const gated = { ...inner, async json(system, prompt, schema, options) {
    if (schema?.required?.includes('teaching_notes')) await gate;
    return inner.json(system, prompt, schema, options);
  } };
  const study = service(gated);
  const made = await study.run(adult, 'course.create', { subject: 'Fractions', level: '3rd grade' });
  await new Promise(r => setTimeout(r, 5));
  const listed = await study.run(adult, 'course.get', { courseId: made.course.id });
  const last = listed.lessons.at(-1);
  assert.ok(last && !last.has_plan);
  const first = await study.run(adult, 'lesson.plan', { lessonId: last.id, v: 2 });
  assert.equal(first.preparing, true);
  release();
  await study.building;
  const again = await study.run(adult, 'lesson.plan', { lessonId: last.id });
  assert.ok(again.plan && !again.preparing);
});

test('the shipped Ohio catalog has the official codes and wording for each core subject', () => {
  const ohio = new OhioStandards();
  assert.match(ohio.get('3.NF.1').text, /^Understand a fraction 1\/b as the quantity formed by 1 part when a whole is partitioned into b equal parts/);
  assert.match(ohio.get('RL.3.1').text, /literary text/);
  assert.equal(ohio.get('K.ESS.1').text, 'Weather changes are long-term and short-term.');
  assert.match(ohio.get('SS.2.3').text, /^Maps are created to share information/);
  const algebra1 = ohio.standardsFor('math', gradeOf('high school', 'Algebra 1'));
  assert.ok(algebra1.length > 30 && algebra1.every(s => s.courses.includes('Algebra 1')));
  assert.ok(ohio.standardsFor('social', gradeOf('10th grade', 'American History')).every(s => s.code.startsWith('SS.AH.')));
  for (const subject of ['math', 'ela', 'science', 'social']) assert.match(ohio.source(subject).url, /^https:\/\/education\.ohio\.gov\//);
});

test('the model\'s own lesson numbering is dropped from titles (the course numbers them)', async () => {
  const m = scriptedModel(() => ({ unit_title: 'Data types', lessons: [{ title: 'Lesson 2.1: Lists and Tuples', objectives: ['Use a list', 'Use a tuple'] }, { title: 'Unit 3 - Lesson 1: Dictionaries', objectives: ['Use a dict', 'Loop over it'] }] }));
  const unit = await planUnit(m, { course: { title: 'Python', level: 'adult learner', description: '' }, framework: 'professional', unit: { title: 'Unit 4' }, count: 2 });
  assert.deepEqual(unit.lessons.map(l => l.title), ['Lists and Tuples', 'Dictionaries']);
});
