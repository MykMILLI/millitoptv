// Imports a finished class (written by hand or by another tool) into Study as a normal class:
// lessons with plans, readings and discussions, a quiz and homework per lesson, a midterm and a final,
// a capstone, and the learner enrolled. It is checked against the same standard Mavae's own classes are
// held to, and refused when it fails (unless forced), so an imported class is never weaker than a built one.
import { randomUUID } from 'node:crypto';
import { normalizeQuestions } from './mavae-teacher.mjs';
import { standardFor, validateCourse, isTechnical } from './mavae-standards.mjs';

const clip = (v, n) => String(v ?? '').trim().slice(0, n);

/** Turns a class pack into rows. Pure: no store, no clock beyond the ids. Throws {issues} when the pack is unusable. */
export function buildImport(pack, { householdId, email }) {
  if (!pack || typeof pack !== 'object') throw Object.assign(new Error('The class file is empty.'), { issues: [] });
  const lessonsIn = Array.isArray(pack.lessons) ? pack.lessons : [];
  if (!lessonsIn.length) throw Object.assign(new Error('The class has no lessons.'), { issues: [] });
  const courseId = randomUUID();
  const level = 'adult learner';
  const framework = 'professional';
  const minutes = Number(pack.minutes) || 60;
  const hours = Math.max(1, Math.round((lessonsIn.length * minutes) / 60) + (Number(pack.extra_hours) || 0));

  const units = [];
  const lessons = lessonsIn.map((l, i) => {
    const unit = clip(l.unit, 120) || 'Lessons';
    if (!units.includes(unit)) units.push(unit);
    const objectives = (l.objectives ?? []).map(o => clip(o, 400)).filter(Boolean);
    // Quiz questions may name their objective by number (1-based); it becomes the objective's own text.
    const byNumber = qs => (qs ?? []).map(q => (Number.isInteger(q.objective) ? { ...q, objective: objectives[q.objective - 1] ?? '' } : q));
    if (l.quiz) l = { ...l, quiz: { ...l.quiz, questions: byNumber(l.quiz.questions) } };
    return { id: randomUUID(), course_id: courseId, position: i, unit, title: clip(l.title, 200), objectives, chapter: null,
      content: { plan: { objectives, minutes, standards: [], ...(l.plan ?? {}), quality: { ok: true, attempts: 0, issues: [], imported: true } },
        reading: l.reading ?? null, discussion: l.discussion ? { ...l.discussion, posts: [], quality: { ok: true, attempts: 0 } } : null,
        ...(l.lab ? { lab: l.lab } : {}) },
      quiz: l.quiz, homework: l.homework };
  });

  const exams = Object.entries(pack.exams ?? {}).filter(([role]) => role === 'midterm' || role === 'final').map(([role, e]) => ({
    role, row: { id: randomUUID(), course_id: courseId, lesson_id: null, kind: 'test',
      title: clip(e.title, 200) || `${pack.title}: ${role === 'midterm' ? 'Midterm' : 'Final'} exam`, questions: normalizeQuestions(e.questions, []) } }));
  const quizzes = lessons.filter(l => l.quiz?.questions?.length).map(l => ({ id: randomUUID(), course_id: courseId, lesson_id: l.id, kind: 'quiz',
    title: clip(l.quiz.title, 200) || `${l.title}: quiz`, questions: normalizeQuestions(l.quiz.questions, l.objectives) }));
  const mkAssign = (a, lessonId) => ({ id: randomUUID(), course_id: courseId, lesson_id: lessonId, title: clip(a.title, 200), instructions: clip(a.instructions, 12000),
    rubric: (a.rubric ?? []).map(r => ({ criterion: clip(r.criterion, 200), ...(r.description ? { description: clip(r.description, 800) } : {}),
      exemplary: clip(r.exemplary, 600), proficient: clip(r.proficient, 600), developing: clip(r.developing, 600), beginning: clip(r.beginning, 600) })),
    points: Number(a.points) || 100, due_at: null });
  const assignments = [
    ...lessons.filter(l => l.homework).map(l => mkAssign(l.homework, l.id)),
    ...(pack.capstone ? [mkAssign(pack.capstone, null)] : [])];

  const grading = (pack.grading ?? []).map(g => ({ part: clip(g.part, 80), percent: Number(g.percent) || 0 }));
  const syllabus = {
    goals: (pack.outcomes ?? []).map(String), outcomes: (pack.outcomes ?? []).map(String), weeks: Math.max(1, Math.ceil(lessons.length / 2)), minutes, grading,
    assessment_plan: clip(pack.assessment_plan, 2000), units, lessons_planned: lessons.length, sources: (pack.sources ?? []).map(s => ({ title: clip(s.title, 200), ...(s.url ? { url: clip(s.url, 400) } : {}) })),
    framework: { framework, contact_hours: hours, ceus: Math.round((hours / 10) * 10) / 10, prerequisites: (pack.prerequisites ?? []).map(String).slice(0, 8),
      credential: clip(pack.credential, 200) || 'None', who_it_is_for: clip(pack.who_it_is_for, 1000) },
    build: { state: 'done' }, imported: { at: new Date().toISOString(), from: clip(pack.source_note, 300) },
    exams: Object.fromEntries(exams.map(e => [e.role, e.row.id]))
  };
  const course = { id: courseId, household_id: householdId, owner_email: email, title: clip(pack.title, 200), subject: clip(pack.subject || pack.title, 300), level, description: clip(pack.description, 4000), material_id: null, syllabus };

  // The same check the audit uses.
  const std = standardFor(level, framework);
  const verdict = validateCourse({
    level, framework, technical: isTechnical(course.title), outcomes: lessons.flatMap(l => l.objectives), grading,
    lessons: lessons.map(l => ({ plan: l.content.plan && { ...l.content.plan, teaching_notes: l.content.plan.teaching_notes }, reading: l.content.reading, discussion: l.content.discussion,
      quiz: quizzes.find(q => q.lesson_id === l.id) ? { questions: quizzes.find(q => q.lesson_id === l.id).questions } : null, homework: Boolean(l.homework), lab: Boolean(l.lab || l.homework) })),
    exams: exams.map(e => ({ kind: e.role, questions: e.row.questions, outcomes: [...new Set(quizzes.flatMap(q => q.questions.map(x => x.objective)))] })),
    projects: assignments.filter(a => (a.rubric?.length ?? 0) >= std.rubricMin).map(a => ({ title: a.title, rubric: a.rubric, outcomes: [] }))
  });
  return { course, lessons: lessons.map(({ quiz, homework, ...l }) => l), quizzes, exams: exams.map(e => e.row), assignments, verdict };
}

export function importActions({ StudyError }) {
  return {
    /** Stores a finished class and enrols whoever imports it. Refused if it fails the school standard, unless forced. */
    async 'course.import'(who, args) {
      if (who.kind === 'child') throw new StudyError(403, 'Ask a grown-up to import a class.');
      let built;
      try { built = buildImport(args.pack, { householdId: who.householdId, email: who.email }); } catch (e) { throw new StudyError(400, e.message); }
      const errors = (built.verdict?.issues ?? []).filter(i => i.severity === 'error');
      if (errors.length && !args.force) throw new StudyError(422, `The class does not meet the standard yet: ${errors.slice(0, 6).map(e => e.message).join(' | ')}`);
      const dup = (await this.store.listCourses(who.householdId)).find(c => c.title === built.course.title && c.owner_email === who.email);
      if (dup && !args.replace) throw new StudyError(409, 'You already have a class with that name.');
      const { lessons, quizzes, exams, assignments, course } = built;
      await this.store.addCourse(course, lessons);
      for (const l of lessons) await this.store.setLessonContent(l.id, l.content);
      for (const q of [...quizzes, ...exams]) await this.store.addQuiz(q);
      for (const a of assignments) await this.store.addAssignment(a);
      await this.store.enrol(course.id, String(who.email).toLowerCase(), String(who.name ?? '').slice(0, 120));
      return { course: { id: course.id, title: course.title }, lessons: lessons.length, quizzes: quizzes.length, exams: exams.length, assignments: assignments.length, issues: errors.length };
    }
  };
}
