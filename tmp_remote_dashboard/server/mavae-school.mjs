// The school experience on top of the study engine: a reading for every lesson,
// discussions, a midterm and a final, an audit against the level's standards,
// and a certificate that is earned. Each writer is checked by mavae-standards.mjs
// and rewritten (up to three tries) until it passes; what still fails is stored
// with its issues so the audit can say so honestly instead of calling it done.
import { randomUUID } from 'node:crypto';
import { inBackground } from './model-priority.mjs';
import { writeLessonPlan } from './mavae-curriculum.mjs';
import { TEACHER, makeQuiz, letterGrade } from './mavae-teacher.mjs';
import {
  standardFor, validateLessonPlan, validateCourse, validateLessonPackage, refine, isTechnical, overallGrade,
  certificateStatus, certificateId, certificate
} from './mavae-standards.mjs';

const str = { type: 'string' };
const list = (items = str, minItems = 0) => ({ type: 'array', ...(minItems ? { minItems } : {}), items });
const words = text => (String(text ?? '').match(/\S+/g) ?? []).length;
const HONESTY = 'Write original material in your own words. Use only facts you are sure of or that appear in the sources given; never invent statistics, quotations, citations, command options or settings. If something must be checked against official documentation, say so.';

const levelVoice = std => std.differentiation === 'forbidden'
  ? 'Write for an adult learner or college student: precise and direct, no classroom props, no IEP/ELL sections, no "students" language.'
  : 'Write for this grade level, in vocabulary and sentence length the learner can read independently.';

// ------------------------------------------------------------------ writers
const readingSchema = { type: 'object', required: ['title', 'text', 'key_terms', 'references'], properties: { title: str, text: str, key_terms: list(str, 5), references: list(str, 1) } };

/** The assigned reading: a textbook-style chapter section, not a lesson summary. */
export async function writeReading(model, { course, lesson, plan, std, technical, feedback = '' }) {
  const out = await model.json(TEACHER,
    `Write the assigned reading for lesson ${lesson.position + 1}, "${lesson.title}", of "${course.title}" (${std.label}). It is what the learner reads before and after class, like a textbook chapter section.\n` +
    `Objectives it must teach: ${lesson.objectives.join(' | ')}\n` +
    `Outline from the lesson plan (expand it fully, do not repeat it): ${String(plan?.teaching_notes ?? '').slice(0, 4000)}\n` +
    `Length: at least ${std.minReading} words, in sections with headings. Define each key term where it first appears, give worked examples, name common mistakes, ` +
    `${technical ? 'include real commands, code or configuration with the output to expect, ' : ''}and end with 3 "check your understanding" questions. ${levelVoice(std)} ` +
    `List 5 or more key terms and the references (book chapter or official documentation) the reading draws on. ${HONESTY}` +
    (feedback ? `\nYour previous attempt failed review. Fix every point:\n${feedback}` : ''),
    readingSchema, { words: Math.round(std.minReading * 1.5), temperature: 0.4 });
  return { title: String(out.title).slice(0, 200), text: String(out.text).slice(0, 60000), key_terms: (out.key_terms ?? []).map(String).slice(0, 20), references: (out.references ?? []).map(String).slice(0, 10) };
}

const discussionSchema = { type: 'object', required: ['prompts', 'rubric'], properties: { prompts: list(str, 2), rubric: list({ type: 'object', required: ['criterion', 'description'], properties: { criterion: str, description: str } }, 3) } };

export async function writeDiscussion(model, { course, lesson, plan, std, technical, feedback = '' }) {
  const out = await model.json(TEACHER,
    `Write discussion prompts for lesson ${lesson.position + 1}, "${lesson.title}", of "${course.title}" (${std.label}). Give exactly ${std.prompts} open-ended prompts that make the learner argue, compare, apply to a real situation${technical ? ' or reason through a design/troubleshooting trade-off' : ''} ` +
    `and cite what they read; none can be answered yes or no, and each is at least one full sentence. Then a 3-criterion rubric (substance, use of the reading, reasoning). ${levelVoice(std)} Lesson content: ${String(plan?.teaching_notes ?? '').slice(0, 2500)} ${HONESTY}` +
    (feedback ? `\nYour previous attempt failed review. Fix every point:\n${feedback}` : ''),
    discussionSchema, { words: 400, temperature: 0.5 });
  return { prompts: (out.prompts ?? []).map(String).slice(0, 6), rubric: (out.rubric ?? []).slice(0, 5).map(r => ({ criterion: String(r.criterion).slice(0, 80), description: String(r.description).slice(0, 400) })) };
}

const postSchema = { type: 'object', required: ['score', 'feedback'], properties: { score: { type: 'number' }, feedback: str } };
export async function gradePost(model, { course, prompt, body, rubric = [], std }) {
  const out = await model.json(TEACHER,
    `Grade a discussion post for "${course.title}" (${std.label}). Prompt: ${prompt}\nRubric: ${rubric.map(r => `${r.criterion}: ${r.description}`).join('; ')}\nPost:\n"""\n${body.slice(0, 6000)}\n"""\n` +
    'Score 0-100 against the rubric (a post that only restates the prompt or never uses the reading is below 60). Give two or three sentences of specific feedback: one strength and one thing to add or fix. Be honest and kind.',
    postSchema, { words: 150, temperature: 0.2 });
  return { score: Math.min(100, Math.max(0, Math.round(Number(out.score) || 0))), feedback: String(out.feedback ?? '').slice(0, 800) };
}

// ------------------------------------------------------------------ the actions (merged into the study engine's table)
export function schoolActions({ StudyError }) {
  const need = (v, what) => { const s = String(v ?? '').trim(); if (!s) throw new StudyError(400, `${what} is required.`); return s; };
  const bar = course => ({ std: standardFor(course.level, course.syllabus?.framework?.framework), technical: isTechnical(course.title) });

  async function lessonReading(who, lesson, course) {
    if (lesson.content?.reading) return lesson.content.reading;
    const { std, technical } = bar(course);
    const plan = lesson.content?.plan ?? await this.ensurePlan(course, lesson);
    const done = await refine(
      feedback => writeReading(this.writer, { course, lesson, plan, std, technical, feedback }),
      reading => validateLessonPackage({ plan, reading, discussion: { prompts: Array(std.prompts).fill('x '.repeat(14)) }, quiz: { questions: [] }, lab: true }, { level: course.level, framework: course.syllabus?.framework?.framework, technical })
        .filter(i => ['thin_reading', 'no_key_terms', 'leaked_prompt', 'no_references'].includes(i.code)));
    const reading = { ...done.value, quality: { ok: done.ok, attempts: done.attempts, issues: done.issues.map(i => i.code) } };
    await this.store.setLessonContent(lesson.id, { reading });
    return reading;
  }

  async function lessonDiscussion(lesson, course) {
    if (lesson.content?.discussion) return lesson.content.discussion;
    const { std, technical } = bar(course);
    const plan = lesson.content?.plan ?? await this.ensurePlan(course, lesson);
    const done = await refine(
      feedback => writeDiscussion(this.writer, { course, lesson, plan, std, technical, feedback }),
      d => validateLessonPackage({ plan, reading: { text: 'x '.repeat(std.minReading), key_terms: Array(5).fill('k'), references: ['r'] }, discussion: d, quiz: { questions: [] }, lab: true }, { level: course.level, framework: course.syllabus?.framework?.framework })
        .filter(i => ['few_discussion_prompts', 'weak_prompt', 'closed_prompt'].includes(i.code)));
    const discussion = { ...done.value, posts: [], quality: { ok: done.ok, attempts: done.attempts } };
    await this.store.setLessonContent(lesson.id, { discussion });
    return discussion;
  }


  /**
   * Brings a course written before the standards up to them, lesson by lesson: a plan that fails
   * review is rewritten (its slides are cleared so they are rebuilt from the new plan), then the
   * reading and the discussion are written. Safe to run again: what already passes is left alone.
   */
  async function upgradeCourse(course) {
    const { std, technical } = bar(course);
    const framework = course.syllabus?.framework?.framework ?? 'professional';
    const mark = async patch => {
      const fresh = await this.store.getCourse(course.household_id, course.id);
      if (fresh) await this.store.updateSyllabus(course.id, { ...fresh.syllabus, upgrade: { ...(fresh.syllabus.upgrade ?? {}), ...patch } });
    };
    try {
      let done = 0;
      for (const l of course.lessons) {
        let fresh = (await this.store.getCourse(course.household_id, course.id)).lessons.find(x => x.id === l.id);
        const book = course.material_id ? await this.store.getMaterial(course.household_id, course.material_id) : null;
        await mark({ state: 'running', lesson: l.position + 1, done, total: course.lessons.length });
        const plan = fresh.content?.plan;
        const passes = plan && !validateLessonPlan(plan, { level: course.level, framework, technical }).some(i => i.severity === 'error');
        if (!passes) {
          const standards = (fresh.content?.meta?.standards ?? []).map(code => this.standards.get(code)).filter(Boolean);
          const sources = await this.lessonSources(course, fresh, book, standards);
          const rewritten = await writeLessonPlan(this.writer, { course, framework, lesson: fresh, standards, sources, minutes: course.syllabus?.minutes ?? 60 });
          await this.store.setLessonPlan(fresh.id, rewritten);
          await this.store.setLessonSlides(fresh.id, null);
          await this.store.setLessonContent(fresh.id, { reading: null, discussion: null });
        }
        fresh = (await this.store.getCourse(course.household_id, course.id)).lessons.find(x => x.id === l.id);
        if (!fresh.content?.reading?.text) await lessonReading.call(this, null, fresh, course);
        fresh = (await this.store.getCourse(course.household_id, course.id)).lessons.find(x => x.id === l.id);
        if (!fresh.content?.discussion?.prompts?.length) await lessonDiscussion.call(this, fresh, course);
        done++;
      }
      await mark({ state: 'done', done, total: course.lessons.length, lesson: null, error: null, finished: this.now().toISOString() });
    } catch (error) {
      this.log.warn?.(`Course upgrade stopped (${course.id}): ${error?.message ?? error}`);
      await mark({ state: 'failed', error: String(error?.message ?? error).slice(0, 300) }).catch(() => {});
    } finally {
      this.upgrading?.delete(course.id);
    }
  }


  /**
   * Slow writing (a reading, a discussion, an exam) runs in the background: the first call starts it and
   * answers "preparing"; the page asks again every few seconds until it is done. (A browser request
   * through the tunnel is cut off at about 100 seconds; a good reading takes longer than that.)
   */
  function inTheBackground(key, task, message) {
    this.schoolJobs ??= new Map();
    const job = this.schoolJobs.get(key);
    if (job?.error) { this.schoolJobs.delete(key); throw job.error; }
    if (!job) {
      const entry = {};
      this.schoolJobs.set(key, entry);
      inBackground(task).then(
        () => { this.schoolJobs.delete(key); },
        error => { entry.error = error; setTimeout(() => this.schoolJobs.delete(key), 120000).unref?.(); }
      );
    }
    return { preparing: true, retry_after: 15, message };
  }

  /** Everything needed to audit a course or decide a certificate. */
  async function gather(course, email) {
    const quizzes = await this.store.listQuizzes(course.id);
    const full = await Promise.all(quizzes.map(q => this.store.getQuiz(q.id)));
    const exams = course.syllabus?.exams ?? {};
    const assignments = await this.store.listAssignments(course.id);
    const attempts = email ? await this.store.listAttempts(course.id, email) : [];
    const submissions = email ? await this.store.listSubmissions(course.id, email) : [];
    const progress = email ? await this.store.listProgress(course.id, email) : [];
    return { full, exams, assignments, attempts, submissions, progress };
  }

  return {
    async 'lesson.reading'(who, args) {
      const { course, lesson } = await this.lessonIn(who, need(args.lessonId, 'Lesson'));
      if (!lesson.content?.reading?.text) {
        return inTheBackground.call(this, `reading|${lesson.id}`, () => lessonReading.call(this, who, lesson, course), 'Mavae is writing this reading and checking it against the standard. A full reading takes a few minutes.');
      }
      const reading = lesson.content.reading;
      return { lesson: { id: lesson.id, position: lesson.position, title: lesson.title }, reading };
    },

    async 'lesson.discussion'(who, args) {
      const { course, lesson } = await this.lessonIn(who, need(args.lessonId, 'Lesson'));
      if (!lesson.content?.discussion?.prompts?.length) {
        return inTheBackground.call(this, `discussion|${lesson.id}`, () => lessonDiscussion.call(this, lesson, course), 'Mavae is writing the discussion prompts.');
      }
      const d = lesson.content.discussion;
      const mine = (d.posts ?? []).filter(p => p.email === who.email);
      return { lesson: { id: lesson.id, title: lesson.title }, prompts: d.prompts, rubric: d.rubric, posts: who.kind === 'child' ? mine : d.posts ?? [] };
    },

    async 'discussion.post'(who, args) {
      const { course, lesson } = await this.lessonIn(who, need(args.lessonId, 'Lesson'));
      const d = await lessonDiscussion.call(this, lesson, course);
      const index = Number(args.promptIndex);
      if (!Number.isInteger(index) || !d.prompts[index]) throw new StudyError(400, 'Pick one of the discussion prompts.');
      const body = need(args.body, 'Your post');
      const { std } = bar(course);
      const min = std.differentiation === 'forbidden' ? 60 : 20;
      if (words(body) < min) throw new StudyError(400, `A discussion post needs at least ${min} words: make your case and use the reading.`);
      const graded = await gradePost(this.model, { course, prompt: d.prompts[index], body, rubric: d.rubric, std });
      const post = { id: randomUUID(), email: who.email, name: who.name ?? who.email, prompt: index, body: body.slice(0, 6000), ...graded, at: this.now().toISOString() };
      // Read again just before writing so two posts at once are both kept.
      const fresh = (await this.lessonIn(who, lesson.id)).lesson.content?.discussion ?? d;
      await this.store.setLessonContent(lesson.id, { discussion: { ...fresh, posts: [...(fresh.posts ?? []), post] } });
      return { post };
    },

    /** A midterm (first half of the course) or a final (everything), set once; unlocked by progress. */
    async 'exam.create'(who, args) {
      if (who.kind === 'child') throw new StudyError(403, 'Ask a grown-up to set an exam.');
      const role = args.role === 'midterm' ? 'midterm' : args.role === 'final' ? 'final' : null;
      if (!role) throw new StudyError(400, 'The exam is a "midterm" or a "final".');
      const { course } = await this.course(who, need(args.courseId, 'Course'));
      const { std } = bar(course);
      const done = new Set((await this.store.listProgress(course.id, who.email)).filter(p => p.status === 'done').map(p => p.lesson_id));
      const lessons = role === 'midterm' ? course.lessons.slice(0, Math.ceil(course.lessons.length / 2)) : course.lessons;
      const finished = lessons.filter(l => done.has(l.id)).length;
      if (!args.force && finished < lessons.length) throw new StudyError(409, `Finish the ${role === 'midterm' ? 'first half of the lessons' : 'lessons'} first (${finished} of ${lessons.length} done).`);
      const exams = course.syllabus?.exams ?? {};
      const describe = async quizId => {
        const q = await this.store.getQuiz(quizId);
        return { exam: { role, quizId, questions: q.questions.length, required: std.exam, short: q.questions.length < std.exam } };
      };
      if (exams[role] && !args.replace) return { ...(await describe(exams[role])), existing: true };
      return inTheBackground.call(this, `exam|${course.id}|${role}`, async () => {
        const quiz = await makeQuiz(this.writer, { course, lessons, kind: 'test', count: std.exam, excerpt: '' });
        const row = { id: randomUUID(), course_id: course.id, lesson_id: null, kind: 'test', title: `${course.title}: ${role === 'midterm' ? 'Midterm' : 'Final'} exam`, questions: quiz.questions };
        await this.store.addQuiz(row);
        const fresh = await this.store.getCourse(course.household_id, course.id);
        await this.store.updateSyllabus(course.id, { ...fresh.syllabus, exams: { ...(fresh.syllabus.exams ?? {}), [role]: row.id } });
      }, `Mavae is writing the ${role} exam. It takes a few minutes.`);
    },

    /** Rewrites a course made before the standards (thin plans, no readings or discussions) in the background. */
    async 'course.upgrade'(who, args) {
      if (who.kind === 'child') throw new StudyError(403, 'Ask a grown-up to upgrade a class.');
      const { course } = await this.course(who, need(args.courseId, 'Course'));
      this.upgrading ??= new Set();
      if (!this.upgrading.has(course.id)) {
        if (!course.lessons.length) throw new StudyError(409, 'This class has no lessons yet; let it finish building first.');
        if (course.syllabus?.build && course.syllabus.build.state !== 'done') throw new StudyError(409, 'This class is still being built. Upgrade it when it is done.');
        this.upgrading.add(course.id);
        await this.store.updateSyllabus(course.id, { ...course.syllabus, upgrade: { state: 'running', done: 0, total: course.lessons.length, lesson: 1, started: this.now().toISOString() } });
        inBackground(() => upgradeCourse.call(this, course)).catch(() => {});
      }
      const fresh = await this.store.getCourse(course.household_id, course.id);
      return { upgrade: fresh.syllabus.upgrade };
    },

    /** Checks a built course against the standards for its level. Writes nothing. */
    async 'course.audit'(who, args) {
      const { course } = await this.course(who, need(args.courseId, 'Course'));
      const { std, technical } = bar(course);
      const g = await gather.call(this, course, null);
      const byId = new Map(g.full.filter(Boolean).map(q => [q.id, q]));
      const lessons = course.lessons.map(l => {
        const q = g.full.find(x => x && x.kind === 'quiz' && x.lesson_id === l.id);
        return { plan: l.content?.plan, reading: l.content?.reading, discussion: l.content?.discussion,
          quiz: q ? { questions: q.questions } : null, homework: g.assignments.some(a => a.lesson_id === l.id) };
      });
      const objectivesAsked = [...new Set(g.full.filter(Boolean).flatMap(q => q.questions.map(x => x.objective)).filter(Boolean))];
      const examList = ['midterm', 'final'].filter(r => byId.has(g.exams[r])).map(r => ({ kind: r, questions: byId.get(g.exams[r]).questions, outcomes: objectivesAsked }));
      const allObjectives = course.lessons.flatMap(l => l.objectives ?? []);
      const result = validateCourse({
        level: course.level, framework: course.syllabus?.framework?.framework, technical, outcomes: allObjectives,
        grading: course.syllabus?.grading, lessons, exams: examList,
        projects: g.assignments.filter(a => (a.rubric?.length ?? 0) >= std.rubricMin).map(a => ({ title: a.title, rubric: a.rubric, outcomes: [] }))
      });
      return { upgrade: course.syllabus?.upgrade ?? null, audit: { ...result, lessons: lessons.length, lessonsWithReading: lessons.filter(l => l.reading?.text).length, lessonsWithDiscussion: lessons.filter(l => l.discussion?.prompts?.length).length } };
    },

    /** The certificate, issued only when it has been earned. */
    async 'course.certificate'(who, args) {
      const { course } = await this.course(who, need(args.courseId, 'Course'));
      const email = who.kind === 'child' ? who.email : String(args.email ?? who.email).toLowerCase();
      const student = course.students.find(s => s.student_email === email);
      if (!student) throw new StudyError(404, 'That person is not enrolled in this course.');
      const { std } = bar(course);
      const g = await gather.call(this, course, email);
      const best = id => { const s = g.attempts.filter(a => a.quiz_id === id).map(a => Number(a.score)); return s.length ? Math.max(...s) : null; };
      const midterm = best(g.exams.midterm), final = best(g.exams.final);
      const quizScores = g.attempts.filter(a => a.kind === 'quiz').map(a => Number(a.score));
      const subs = g.submissions.filter(s => s.status === 'returned' && s.score != null).map(s => (Number(s.score) / (Number(s.feedback?.max) || 100)) * 100);
      const talk = course.lessons.filter(l => l.content?.discussion?.prompts?.length);
      const posts = talk.map(l => Math.max(0, ...(l.content.discussion.posts ?? []).filter(p => p.email === email).map(p => p.score)));
      const overall = overallGrade({ quizzes: quizScores, midterm, final, assignments: subs, discussions: posts.filter(p => p > 0) });
      const lessonsDone = g.progress.filter(p => p.status === 'done').length;
      const turnedIn = g.assignments.length ? g.submissions.length / g.assignments.length : 1;
      const status = certificateStatus({
        level: course.level, framework: course.syllabus?.framework?.framework, lessonsTotal: course.lessons.length, lessonsDone,
        exams: [...(midterm != null ? [{ kind: 'midterm', percent: midterm }] : []), ...(final != null ? [{ kind: 'final', percent: final }] : [])],
        overallPercent: overall, discussionsTotal: talk.length, discussionsDone: posts.filter(p => p >= 60).length,
        projectsTotal: g.assignments.length ? 1 : 0, projectsDone: turnedIn >= 0.7 ? 1 : 0
      });
      const summary = { overall, letter: letterGrade(overall), lessonsDone, lessonsTotal: course.lessons.length, midterm, final, passPercent: status.passPercent, standard: std.label };
      if (!status.eligible) return { certificate: null, missing: status.missing, summary };
      const date = this.now().toISOString().slice(0, 10);
      const hours = course.syllabus?.framework?.contact_hours ?? Math.round((course.lessons.length * (course.syllabus?.minutes ?? 60)) / 60);
      const id = certificateId({ courseId: course.id, email, date });
      return { certificate: { id, ...certificate({ courseTitle: course.title, student: student.student_name || student.name || email, level: course.level, framework: course.syllabus?.framework?.framework, hours, percent: overall, letter: letterGrade(overall), date, id }) }, summary };
    }
  };
}
