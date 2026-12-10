import test from 'node:test';
import assert from 'node:assert/strict';
import { scriptedModel } from './mavae-study-model.mjs';
import { MemoryStudyStore, StudyService } from './mavae-study.mjs';
import { bookSpans, collegeLessons, frameworkFor, meetingOn, nextMeeting, normalizePlan, planUnit } from './mavae-curriculum.mjs';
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

const blank = { question: '', answer: '', instructions: '', starter: '', expected: '', hints: [] };
const SLIDES = {
  slides: [
    { ...blank, kind: 'teach', title: 'What is a fraction?', board: '1/2 = one of two equal parts', say: 'A fraction names equal parts.', minutes: 10 },
    { ...blank, kind: 'lab', title: 'Lab: halves', board: 'print(...)', say: 'Your turn.', minutes: 20, instructions: 'Print one half as a decimal.', starter: 'print()', expected: '0.5', hints: ['Use /', 'print(1 / 2)'] },
    { ...blank, kind: 'check', title: 'Quick check', board: '1/4?', say: 'Quick question.', minutes: 5, question: 'How many quarters make a whole?', answer: '4' },
    { ...blank, kind: 'summary', title: 'Summary', board: 'Equal parts', say: 'Great work today.', minutes: 10 },
    { ...blank, kind: 'check', title: 'Answer on the board', board: 'Q: What is 1/2 + 1/2? A: 1 whole', say: 'One half and one half make 1 whole.', minutes: 2 },
    { ...blank, kind: 'lab', title: 'Lab without details', board: 'Print 3/4 as a decimal.', say: 'Try it.', minutes: 5 }
  ],
  exit_ticket: [{ type: 'choice', prompt: 'Which is one half?', choices: ['1/2', '2/1'], answer: '1/2', objective: 'Partition a whole' },
    { type: 'truefalse', prompt: 'Parts of a fraction are equal.', answer: 'true', objective: 'Name the fraction' },
    { type: 'choice', prompt: 'Which is one quarter?', choices: ['1/4', '4/1'], answer: '1/4', objective: 'Name the fraction' }]
};
const plan = { materials: ['Fraction strips'], sequence: [{ phase: 'Opening', minutes: 20, activity: 'Warm-up' }, { phase: 'Practice', minutes: 20, activity: 'Strips' }, { phase: 'Closure', minutes: 20, activity: 'Exit ticket' }],
  differentiation: { iep: ['Manipulatives'], ell: ['Sentence frames'], extension: ['Number line challenge'] }, formative: [{ check: 'Exit ticket', when: 'End' }],
  summative: { task: 'Partition shapes', rubric: [{ criterion: 'Accuracy', exemplary: 'a', proficient: 'b', developing: 'c', beginning: 'd' }, { criterion: 'Reasoning', exemplary: 'a', proficient: 'b', developing: 'c', beginning: 'd' }] },
  evidence: [{ objective: 'Name the fraction', evidence: 'Labels each part' }], teaching_notes: 'A fraction names equal parts [O1] [W1] [X7].' };

function model({ units }) {
  return scriptedModel(({ kind, prompt, schema }) => {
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
    if (need.includes('exit_ticket')) return SLIDES;
    if (need.includes('passed')) return { passed: /print\(1 \/ 2\)/.test(prompt), feedback: 'Nice try.', hint: 'Divide one by two.' };
    if (kind === 'text') return 'A fraction is a part of a whole. Does that make sense?';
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

test('a live class: Mavae knows the class time, teaches from slides, takes questions, coaches labs, then gives the exit ticket', async () => {
  // Wednesday Dec 2 2026, 7:32 PM in Columbus: the 7:00 PM class started 32 minutes ago.
  let now = new Date('2026-12-03T00:32:00Z');
  const study = service(model({ units: [{ title: 'Fractions', topics: ['unit fractions'], lessons: 2, standards: ['3.NF.1'] }] }), { now: () => now });
  const made = await study.run(adult, 'course.create', { subject: 'Fractions', level: '3rd grade' });
  await study.building;
  const scheduled = await study.run(adult, 'course.schedule', { courseId: made.course.id, days: ['mon', 'wed'], time: '19:00', tz: 'America/New_York' });
  assert.equal(scheduled.next_class.lesson.position, 0);
  assert.equal(scheduled.next_class.started, '2026-12-03T00:00:00.000Z', 'class is on now (it began at 7:00 PM)');
  assert.ok(scheduled.lessons.every(l => l.has_slides), 'slides are written in the background with the plans');

  const cls = await study.run(adult, 'class.start', { lessonId: scheduled.lessons[0].id, v: 2 });
  assert.match(cls.greeting, /Class started at 7:00 PM, so you're 32 minutes late/);
  assert.equal(cls.session.late_minutes, 32);
  assert.equal(cls.slides[1].lab.expected, undefined, 'the student never sees the expected result');
  assert.equal(cls.slides[2].check.answer, undefined);
  assert.deepEqual([cls.slides[4].board, cls.slides[4].check.question, /whole/.test(cls.slides[4].say)], ['Q: What is 1/2 + 1/2?', 'What is 1/2 + 1/2?', false], 'a check written with its answer on the board keeps the answer back');
  assert.equal(cls.slides[5].lab.instructions, 'Print 3/4 as a decimal.', 'a lab missing its details gets them from the board');
  assert.equal(cls.exit_ticket[0].answer, undefined);

  const asked = await study.run(adult, 'class.ask', { sessionId: cls.session.id, slide: 0, question: 'Why equal parts?' });
  assert.match(asked.answer, /part of a whole/);
  const first = await study.run(adult, 'class.lab', { sessionId: cls.session.id, slide: 1, code: 'print(2)', output: '2\n' });
  assert.equal(first.passed, false);
  const second = await study.run(adult, 'class.lab', { sessionId: cls.session.id, slide: 1, code: 'print(2 / 1)', output: '2.0\n' });
  assert.equal(second.show_hint, 'Use /', 'after a second try she shows the first hint');
  assert.equal((await study.run(adult, 'class.lab', { sessionId: cls.session.id, slide: 1, code: 'print(1 / 2)', output: '0.5\n' })).passed, true);
  await study.run(adult, 'class.progress', { sessionId: cls.session.id, slide: 3 });

  now = new Date('2026-12-03T00:50:00Z');
  const back = await study.run(adult, 'class.start', { lessonId: scheduled.lessons[0].id, v: 2 });
  assert.equal(back.session.id, cls.session.id, 'leaving and coming back resumes the same class');
  assert.equal(back.position, 3);
  assert.match(back.greeting, /Welcome back/);

  const checked = await study.run(adult, 'class.check', { sessionId: cls.session.id, answers: { q1: '1/2', q2: 'true', q3: '1/4' } });
  assert.equal(checked.score, 100);
  assert.equal(checked.next.action, 'class.start');
  assert.equal(checked.next.lessonId, scheduled.lessons[1].id);
  const grades = await study.run(adult, 'grades', { courseId: made.course.id });
  assert.deepEqual([grades.attendance.classes, grades.attendance.late, grades.attendance.minutes_late], [1, 1, 32]);

  await study.run(adult, 'course.schedule', { courseId: made.course.id, days: ['mon', 'wed'], time: '19:00', tz: 'America/New_York', attendance: false });
  assert.equal((await study.run(adult, 'grades', { courseId: made.course.id })).attendance, null, 'attendance can be turned off');
});

test('class times: the next meeting is found in the class time zone', () => {
  const schedule = { days: ['wed'], time: '19:00', tz: 'America/New_York' };
  assert.equal(nextMeeting(schedule, new Date('2026-12-02T22:00:00Z')).toISOString(), '2026-12-03T00:00:00.000Z');
  assert.equal(nextMeeting(schedule, new Date('2026-12-03T03:00:00Z')).toISOString(), '2026-12-10T00:00:00.000Z');
  assert.equal(meetingOn(new Date('2026-07-01T16:00:00Z'), '19:00', 'America/New_York').toISOString(), '2026-07-01T23:00:00.000Z', 'summer time');
});

test('her voice for a whole class is prepared ahead, and class.prepare says how ready a lesson is', async () => {
  const queued = new Set();
  const voice = {
    async prepare(lines) { for (const l of lines) queued.add(l.text); },
    async ready(lines) { return lines.map(l => ({ ready: queued.has(l.text), seconds: 3 })); }
  };
  const study = service(model({ units: [{ title: 'Fractions', topics: ['unit fractions'], lessons: 1, standards: ['3.NF.1'] }] }), { voice });
  const made = await study.run(adult, 'course.create', { subject: 'Fractions', level: '3rd grade' });
  await study.building;
  const lessonId = (await study.run(adult, 'course.get', { courseId: made.course.id })).lessons[0].id;
  assert.ok(SLIDES.slides.every(s => queued.has(s.say) || /answer/i.test(s.title)), 'every slide line is voiced as soon as the slides are written');
  const prep = await study.run(adult, 'class.prepare', { lessonId });
  assert.deepEqual([prep.ready, prep.slides, prep.voiced, prep.lines], [true, true, prep.lines, prep.lines]);
  const cls = await study.run(adult, 'class.start', { lessonId, v: 2 });
  assert.ok(queued.has(cls.greeting), 'her greeting is voiced as the class opens');
});

test('like a professor: she talks with the student in class, sets homework when the lesson calls for it, and asks about it next class', async () => {
  // Wednesday 7:05 PM: class time.
  let now = new Date('2026-12-03T00:05:00Z');
  const withHomework = scriptedModel(call => {
    const need = call.schema?.required ?? [];
    if (need.includes('assessment_plan')) {
      return { title: 'Course', description: 'A course.', outcomes: ['Analyze', 'Apply', 'Evaluate'], grading: [{ part: 'Tests', percent: 100 }], assessment_plan: 'Tests.',
        credit: 0, graduation_competency: 'Builds toward the math competency.', readiness_seals: [], credit_hours: 3, program_fit: 'Core', general_education: 'Mathematics, statistics and logic',
        specialized_accreditor: 'None', contact_hours: 12, credential: 'None', units: [{ title: 'Fractions', topics: ['unit fractions'], lessons: 2, standards: ['3.NF.1'] }] };
    }
    if (need.includes('unit_title')) {
      const n = Number(/exactly (\d+) lessons/.exec(call.prompt)[1]);
      return { unit_title: 'Unit', lessons: Array.from({ length: n }, (_, i) => ({ title: `Lesson ${i + 1}`, objectives: ['Partition a whole', 'Name the fraction'], standards: ['3.NF.1'] })) };
    }
    if (need.includes('teaching_notes')) return { ...plan, sources_used: call.schema.properties.sources_used.items.enum ?? [] };
    if (need.includes('exit_ticket')) return { ...SLIDES, homework_needed: true, homework: 'Practice naming halves and quarters with 5 shapes.' };
    if (need.includes('rubric')) return { title: 'Fraction practice', instructions: 'Name the fraction for each shape.', rubric: [{ criterion: 'Accuracy', points: 100, description: 'Correct names' }] };
    if (need.includes('results')) return { results: [] };
    if (call.kind === 'text') return 'Close! Think about how many equal parts there are. Try again?';
    throw new Error(`unexpected: ${call.prompt.slice(0, 60)}`);
  });
  const posted = [];
  const hub = { homework: async (h) => { posted.push(h); return { todo: true, calendar: true }; } };
  const study = service(withHomework, { now: () => now, hub });
  const made = await study.run(adult, 'course.create', { subject: 'Fractions', level: '3rd grade' });
  await study.building;
  const course = await study.run(adult, 'course.schedule', { courseId: made.course.id, days: ['mon', 'wed'], time: '19:00', tz: 'America/New_York' });
  const slidesCall = withHomework.calls.find(c => c.schema?.required?.includes('exit_ticket'));
  assert.match(slidesCall.prompt, /good professor runs a class/, 'slides are written to be taught like a professor');
  assert.match(slidesCall.prompt, /homework_needed/);

  const cls = await study.run(adult, 'class.start', { lessonId: course.lessons[0].id, v: 2 });
  assert.doesNotMatch(cls.greeting, /homework/i, 'no homework to ask about in the first class');
  await study.run(adult, 'class.ask', { sessionId: cls.session.id, slide: 2, question: 'Is it 3?' });
  const talk = withHomework.calls.at(-1);
  assert.match(talk.system, /How you talk:/, 'in class she talks the way she does everywhere else');
  assert.match(talk.system, /good professor/);
  assert.match(talk.prompt, /The correct answer: 4/, 'she knows the answer to her own quick check');
  assert.match(talk.prompt, /Mykal just said: "Is it 3\?"/);
  await study.run(adult, 'class.ask', { sessionId: cls.session.id, slide: 2, question: 'Oh, 4!' });
  assert.match(withHomework.calls.at(-1).prompt, /Mykal: Is it 3\?[\s\S]*You: Close!/, 'she remembers what was said earlier in class');

  const checked = await study.run(adult, 'class.check', { sessionId: cls.session.id, answers: { q1: '1/2', q2: 'true', q3: '1/4' } });
  assert.equal(checked.homework.title, 'Homework: Fraction practice');
  assert.equal(checked.homework.due_at, '2026-12-08T00:00:00.000Z', 'due when the next class meets (Monday 7 PM)');
  assert.match(checked.next.say, /For homework: Fraction practice\. It's due Monday[\s\S]*to-dos and the family calendar/);
  assert.equal(posted.length, 1);
  assert.equal(posted[0].email, 'mykal@example.com');
  const again = await study.run(adult, 'class.check', { sessionId: cls.session.id, answers: { q1: '1/2', q2: 'true', q3: '1/4' } });
  assert.equal(again.homework, undefined, 'homework is set once per lesson');

  now = new Date('2026-12-08T00:02:00Z');
  const next = await study.run(adult, 'class.start', { lessonId: course.lessons[1].id, v: 2 });
  assert.match(next.greeting, /how did the homework go, "Homework: Fraction practice"/);
});

test('work handed in as a file is read before grading; pictures and old Word files are turned away kindly', async () => {
  const { submissionText } = await import('./mavae-study.mjs');
  assert.match(await submissionText('essay.md', Buffer.from('# My essay\n\nFractions are parts.')), /^\[Handed in as the file essay\.md\]\n\n# My essay/);
  assert.match(await submissionText('lab.py', Buffer.from('print(1 / 2)\n')), /print\(1 \/ 2\)/);
  await assert.rejects(submissionText('photo.jpg', Buffer.from([0xff, 0xd8, 0xff, 0x00])), /can't read pictures/);
  await assert.rejects(submissionText('old.doc', Buffer.from('x')), /Save it as \.docx/);
  await assert.rejects(submissionText('empty.txt', Buffer.alloc(0)), /empty/);
});
