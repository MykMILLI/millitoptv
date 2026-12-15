// Mavae's study service: courses, lessons, quizzes, assignments, grades,
// report cards and stories, for one household member at a time.
//
//   const study = new StudyService({ store: new PgStudyStore(pool), model: createStudyModel() });
//   await study.run(who, 'course.create', { subject: 'Fractions', level: '3rd grade' });
//
// who = { householdId, email, name, kind } where kind is 'child', 'adult' or
// 'admin' (from Home Hub; TV profiles and Drive users count as adults).
// Home Hub, the TV app and Drive's Study section all call run() through
// mavae-study-routes.mjs.
import { randomUUID } from 'node:crypto';
import { decodeEntities, excerpt, ingestBook, passages, readZip } from './mavae-books.mjs';
import {
  LINE_MOODS, answerStoryQuestion, bookSegments, partsFor, planStory, segmentsText, writePart
} from './mavae-stories.mjs';
import {
  gradeQuiz, gradeSubmission, makeAssignment, makeQuiz, nextPace, planCourse, reportCard, syllabusText,
  teachLesson, tutor, updateMastery, levelOf, classTalk
} from './mavae-teacher.mjs';
import {
  FRAMEWORK_QUESTION, LESSON_MINUTES, bookSpans, coachLab, collegeLessons, frameworkDetails, frameworkFor, frameworkText, gradeOf, lessonPlanText,
  meetingOn, nextMeeting, planFrame, planUnit, slideForStudent, subjectOf, unitsOfSpans, writeLessonPlan, writeSlides
} from './mavae-curriculum.mjs';
import { OhioStandards } from './ohio-standards.mjs';
import { schoolActions } from './mavae-school.mjs';
import { importActions } from './mavae-import.mjs';
import { inBackground } from './model-priority.mjs';

/** How many lessons ahead Mavae keeps fully scripted and voiced. */
export const AHEAD = 3;

export class StudyError extends Error {
  constructor(status, message) { super(message); this.status = status; }
}

const BOOK_PASSAGE_WORDS = 380;
const text = (value, max, label, { optional = false } = {}) => {
  const v = typeof value === 'string' ? value.trim() : '';
  if (!v && !optional) throw new StudyError(400, `${label} is needed.`);
  return v.slice(0, max);
};
const isId = value => typeof value === 'string' && /^[0-9a-f-]{36}$/i.test(value);
const id = (value, label) => { if (!isId(value)) throw new StudyError(400, `${label} is not valid.`); return value.toLowerCase(); };
const lower = email => String(email ?? '').trim().toLowerCase();

// ===================================================================== stores
/** In-memory store with the same methods as PgStudyStore (tests, and a fallback). */
export class MemoryStudyStore {
  constructor() {
    this.materials = new Map(); this.courses = new Map(); this.lessons = new Map(); this.enrolments = [];
    this.progress = new Map(); this.quizzes = new Map(); this.attempts = []; this.assignments = new Map();
    this.submissions = new Map(); this.mastery = new Map(); this.cards = []; this.stories = new Map();
    this.parts = new Map(); this.positions = new Map();
  }
  async ready() { return true; }
  async addMaterial(m) { this.materials.set(m.id, { ...m, created_at: new Date() }); }
  async getMaterial(householdId, materialId) { const m = this.materials.get(materialId); return m?.household_id === householdId ? m : null; }
  async listMaterials(householdId) { return [...this.materials.values()].filter(m => m.household_id === householdId).map(({ chapters, ...m }) => ({ ...m, chapter_count: chapters.length })); }
  async addCourse(course, lessons) { this.courses.set(course.id, { ...course, created_at: new Date(), updated_at: new Date() }); for (const l of lessons) this.lessons.set(l.id, { ...l, content: null }); }
  async getCourse(householdId, courseId) {
    const c = this.courses.get(courseId);
    if (!c || c.household_id !== householdId) return null;
    return { ...c, lessons: [...this.lessons.values()].filter(l => l.course_id === courseId).sort((a, b) => a.position - b.position),
      students: this.enrolments.filter(e => e.course_id === courseId) };
  }
  async listCourses(householdId) {
    return [...this.courses.values()].filter(c => c.household_id === householdId)
      .map(c => ({ ...c, students: this.enrolments.filter(e => e.course_id === c.id) }));
  }
  async enrol(courseId, email, name) { if (!this.enrolments.some(e => e.course_id === courseId && e.student_email === email)) this.enrolments.push({ course_id: courseId, student_email: email, student_name: name }); }
  async setLessonContent(lessonId, content) { const l = this.lessons.get(lessonId); l.content = { ...(l.content ?? {}), ...content }; }
  async setLessonPlan(lessonId, plan) { const l = this.lessons.get(lessonId); l.content = { ...(l.content ?? {}), plan }; }
  async setLessonSlides(lessonId, slides) { const l = this.lessons.get(lessonId); l.content = { ...(l.content ?? {}), slides }; }
  async addSession(s) { (this.sessions ??= new Map()).set(s.id, { status: 'in_class', state: {}, ended_at: null, ...s, started_at: s.started_at ?? new Date() }); }
  async getSession(sessionId) { return this.sessions?.get(sessionId) ?? null; }
  async updateSession(sessionId, patch) { Object.assign(this.sessions.get(sessionId), patch); }
  async listSessions(courseId, email) { return [...(this.sessions?.values() ?? [])].filter(s => s.course_id === courseId && (!email || s.student_email === email)).sort((a, b) => b.started_at - a.started_at); }
  async addLessons(courseId, lessons) { for (const l of lessons) this.lessons.set(l.id, { ...l, course_id: courseId, content: l.content ?? null }); }
  async updateSyllabus(courseId, syllabus) { const c = this.courses.get(courseId); c.syllabus = syllabus; c.updated_at = new Date(); }
  async updateCourseMeta(courseId, { title, description }) { Object.assign(this.courses.get(courseId), { title, description, updated_at: new Date() }); }
  async listBuilding() { return [...this.courses.values()].filter(c => ['planning', 'lessons', 'plans'].includes(c.syllabus?.build?.state)).map(c => ({ id: c.id, household_id: c.household_id })); }
  async getProgress(lessonId, email) { return this.progress.get(`${lessonId}|${email}`) ?? null; }
  async setProgress(lessonId, email, p) { this.progress.set(`${lessonId}|${email}`, { lesson_id: lessonId, student_email: email, ...p }); }
  async listProgress(courseId, email) { const ids = new Set([...this.lessons.values()].filter(l => l.course_id === courseId).map(l => l.id)); return [...this.progress.values()].filter(p => ids.has(p.lesson_id) && p.student_email === email); }
  async addQuiz(q) { this.quizzes.set(q.id, { ...q, created_at: new Date() }); }
  async getQuiz(quizId) { return this.quizzes.get(quizId) ?? null; }
  async listQuizzes(courseId) { return [...this.quizzes.values()].filter(q => q.course_id === courseId); }
  async addAttempt(a) { this.attempts.push({ ...a, created_at: new Date() }); }
  async listAttempts(courseId, email) {
    return this.attempts.filter(a => this.quizzes.get(a.quiz_id)?.course_id === courseId && (!email || a.student_email === email))
      .map(a => ({ ...a, title: this.quizzes.get(a.quiz_id).title, kind: this.quizzes.get(a.quiz_id).kind }));
  }
  async addAssignment(a) { this.assignments.set(a.id, { ...a, created_at: new Date() }); }
  async getAssignment(assignmentId) { return this.assignments.get(assignmentId) ?? null; }
  async listAssignments(courseId) { return [...this.assignments.values()].filter(a => a.course_id === courseId); }
  async addSubmission(s) { this.submissions.set(s.id, { ...s, submitted_at: new Date() }); }
  async returnSubmission(submissionId, score, feedback) { Object.assign(this.submissions.get(submissionId), { status: 'returned', score, feedback, returned_at: new Date() }); }
  async listSubmissions(courseId, email) { const ids = new Set([...this.assignments.values()].filter(a => a.course_id === courseId).map(a => a.id)); return [...this.submissions.values()].filter(s => ids.has(s.assignment_id) && (!email || s.student_email === email)); }
  async getMastery(courseId, email) { return [...this.mastery.values()].filter(m => m.course_id === courseId && m.student_email === email); }
  async setMastery(courseId, email, objective, score) { const k = `${courseId}|${email}|${objective}`; const old = this.mastery.get(k); this.mastery.set(k, { course_id: courseId, student_email: email, objective, score, evidence: (old?.evidence ?? 0) + 1 }); }
  async addReportCard(card) { this.cards.push({ ...card, created_at: new Date() }); }
  async listReportCards(courseId, email) { return this.cards.filter(c => c.course_id === courseId && (!email || c.student_email === email)); }
  async addStory(s) { this.stories.set(s.id, { ...s, created_at: new Date() }); }
  async getStory(householdId, storyId) { const s = this.stories.get(storyId); return s?.household_id === householdId ? s : null; }
  async updateStoryBible(storyId, bible) { this.stories.get(storyId).bible = bible; }
  async listStories(householdId) { return [...this.stories.values()].filter(s => s.household_id === householdId).sort((a, b) => b.created_at - a.created_at); }
  async getPart(storyId, position) { return this.parts.get(`${storyId}|${position}`) ?? null; }
  async addPart(storyId, position, segments, summary) { const k = `${storyId}|${position}`; if (!this.parts.has(k)) this.parts.set(k, { story_id: storyId, position, segments, summary }); return this.parts.get(k); }
  async listParts(storyId) { return [...this.parts.values()].filter(p => p.story_id === storyId).sort((a, b) => a.position - b.position); }
  async setPosition(householdId, email, storyId, part) { this.positions.set(`${householdId}|${email}|${storyId}`, part); }
  async getPosition(householdId, email, storyId) { return this.positions.get(`${householdId}|${email}|${storyId}`) ?? 0; }
}

const MISSING = new Set(['42P01', '3F000']);

/** Postgres store (tables in mavae-study-schema.sql). */
export class PgStudyStore {
  constructor(pool) { this.pool = pool; this.isReady = false; }
  async q(sql, params = []) { return (await this.pool.query(sql, params)).rows; }
  async ready() {
    if (this.isReady) return true;
    try {
      const r = await this.q("SELECT to_regclass('millitop_tv.study_schema') AS s, to_regclass('millitop_tv.mavae_reading_positions') AS p");
      this.isReady = Boolean(r[0]?.s && r[0]?.p);
    } catch { this.isReady = false; }
    return this.isReady;
  }
  async addMaterial(m) {
    await this.q(`INSERT INTO millitop_tv.study_materials (id, household_id, owner_email, title, author, kind, audience, chapters, chars)
      VALUES ($1,$2,$3,$4,$5,$6,$7,$8::jsonb,$9)`, [m.id, m.household_id, m.owner_email, m.title, m.author, m.kind, m.audience, JSON.stringify(m.chapters), m.chars]);
  }
  async getMaterial(householdId, materialId) { return (await this.q('SELECT * FROM millitop_tv.study_materials WHERE id=$1 AND household_id=$2', [materialId, householdId]))[0] ?? null; }
  async listMaterials(householdId) {
    return this.q(`SELECT id, owner_email, title, author, kind, audience, chars, jsonb_array_length(chapters) AS chapter_count, created_at
      FROM millitop_tv.study_materials WHERE household_id=$1 ORDER BY created_at DESC LIMIT 200`, [householdId]);
  }
  async addCourse(course, lessons) {
    const client = await this.pool.connect();
    try {
      await client.query('BEGIN');
      await client.query(`INSERT INTO millitop_tv.study_courses (id, household_id, owner_email, title, subject, level, description, syllabus, material_id)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8::jsonb,$9)`, [course.id, course.household_id, course.owner_email, course.title, course.subject, course.level, course.description, JSON.stringify(course.syllabus), course.material_id]);
      for (const l of lessons) {
        await client.query(`INSERT INTO millitop_tv.study_lessons (id, course_id, position, unit, title, objectives, chapter)
          VALUES ($1,$2,$3,$4,$5,$6::jsonb,$7)`, [l.id, l.course_id, l.position, l.unit, l.title, JSON.stringify(l.objectives), l.chapter]);
      }
      await client.query('COMMIT');
    } catch (error) {
      await client.query('ROLLBACK').catch(() => {});
      throw error;
    } finally { client.release(); }
  }
  async getCourse(householdId, courseId) {
    const course = (await this.q('SELECT * FROM millitop_tv.study_courses WHERE id=$1 AND household_id=$2', [courseId, householdId]))[0];
    if (!course) return null;
    course.lessons = await this.q('SELECT * FROM millitop_tv.study_lessons WHERE course_id=$1 ORDER BY position', [courseId]);
    course.students = await this.q('SELECT * FROM millitop_tv.study_enrolments WHERE course_id=$1 ORDER BY enrolled_at', [courseId]);
    return course;
  }
  async listCourses(householdId) {
    return this.q(`SELECT c.id, c.owner_email, c.title, c.subject, c.level, c.description, c.status, c.created_at, c.updated_at, c.material_id,
      COALESCE((SELECT jsonb_agg(jsonb_build_object('student_email', e.student_email, 'student_name', e.student_name)) FROM millitop_tv.study_enrolments e WHERE e.course_id=c.id), '[]'::jsonb) AS students
      FROM millitop_tv.study_courses c WHERE c.household_id=$1 AND c.status='active' ORDER BY c.updated_at DESC LIMIT 200`, [householdId]);
  }
  async enrol(courseId, email, name) {
    await this.q(`INSERT INTO millitop_tv.study_enrolments (course_id, student_email, student_name) VALUES ($1,$2,$3)
      ON CONFLICT (course_id, student_email) DO UPDATE SET student_name=EXCLUDED.student_name`, [courseId, email, name ?? '']);
  }
  async setLessonContent(lessonId, content) {
    // Merged, so a lesson taught at one pace never drops the plan (or another pace) written meanwhile.
    await this.q("UPDATE millitop_tv.study_lessons SET content=COALESCE(content, '{}'::jsonb) || $2::jsonb WHERE id=$1", [lessonId, JSON.stringify(content)]);
    await this.q('UPDATE millitop_tv.study_courses SET updated_at=now() WHERE id=(SELECT course_id FROM millitop_tv.study_lessons WHERE id=$1)', [lessonId]);
  }
  async setLessonPlan(lessonId, plan) {
    await this.q("UPDATE millitop_tv.study_lessons SET content=jsonb_set(COALESCE(content, '{}'::jsonb), '{plan}', $2::jsonb) WHERE id=$1", [lessonId, JSON.stringify(plan)]);
  }
  async setLessonSlides(lessonId, slides) {
    await this.q("UPDATE millitop_tv.study_lessons SET content=jsonb_set(COALESCE(content, '{}'::jsonb), '{slides}', $2::jsonb) WHERE id=$1", [lessonId, JSON.stringify(slides)]);
  }
  async addSession(s) {
    await this.q(`INSERT INTO millitop_tv.study_sessions (id, course_id, lesson_id, student_email, scheduled_for, late_minutes, state)
      VALUES ($1,$2,$3,$4,$5,$6,$7::jsonb)`, [s.id, s.course_id, s.lesson_id, s.student_email, s.scheduled_for, s.late_minutes, JSON.stringify(s.state ?? {})]);
  }
  async getSession(sessionId) { return (await this.q('SELECT * FROM millitop_tv.study_sessions WHERE id=$1', [sessionId]))[0] ?? null; }
  async updateSession(sessionId, patch) {
    const cols = Object.keys(patch).filter(k => ['state', 'status', 'ended_at'].includes(k));
    if (!cols.length) return;
    const sets = cols.map((k, i) => `${k}=$${i + 2}${k === 'state' ? '::jsonb' : ''}`).join(', ');
    await this.q(`UPDATE millitop_tv.study_sessions SET ${sets} WHERE id=$1`, [sessionId, ...cols.map(k => (k === 'state' ? JSON.stringify(patch[k]) : patch[k]))]);
  }
  async listSessions(courseId, email) {
    return this.q(`SELECT id, lesson_id, student_email, scheduled_for, started_at, ended_at, late_minutes, status, state FROM millitop_tv.study_sessions
      WHERE course_id=$1 AND ($2::text IS NULL OR student_email=$2) ORDER BY started_at DESC LIMIT 500`, [courseId, email ?? null]);
  }
  async addLessons(courseId, lessons) {
    for (const l of lessons) {
      await this.q(`INSERT INTO millitop_tv.study_lessons (id, course_id, position, unit, title, objectives, chapter, content)
        VALUES ($1,$2,$3,$4,$5,$6::jsonb,$7,$8::jsonb) ON CONFLICT DO NOTHING`,
        [l.id, courseId, l.position, l.unit, l.title, JSON.stringify(l.objectives), l.chapter, l.content ? JSON.stringify(l.content) : null]);
    }
    await this.q('UPDATE millitop_tv.study_courses SET updated_at=now() WHERE id=$1', [courseId]);
  }
  async updateSyllabus(courseId, syllabus) {
    await this.q('UPDATE millitop_tv.study_courses SET syllabus=$2::jsonb, updated_at=now() WHERE id=$1', [courseId, JSON.stringify(syllabus)]);
  }
  async updateCourseMeta(courseId, { title, description }) {
    await this.q('UPDATE millitop_tv.study_courses SET title=$2, description=$3, updated_at=now() WHERE id=$1', [courseId, title, description]);
  }
  async listBuilding() {
    return this.q(`SELECT id, household_id FROM millitop_tv.study_courses
      WHERE status='active' AND syllabus->'build'->>'state' IN ('planning','lessons','plans') ORDER BY created_at`);
  }
  async getProgress(lessonId, email) { return (await this.q('SELECT * FROM millitop_tv.study_lesson_progress WHERE lesson_id=$1 AND student_email=$2', [lessonId, email]))[0] ?? null; }
  async setProgress(lessonId, email, p) {
    await this.q(`INSERT INTO millitop_tv.study_lesson_progress (lesson_id, student_email, status, pace, questions) VALUES ($1,$2,$3,$4,$5)
      ON CONFLICT (lesson_id, student_email) DO UPDATE SET status=EXCLUDED.status, pace=EXCLUDED.pace, questions=EXCLUDED.questions, updated_at=now()`,
      [lessonId, email, p.status, p.pace, p.questions ?? 0]);
  }
  async listProgress(courseId, email) {
    return this.q(`SELECT p.* FROM millitop_tv.study_lesson_progress p JOIN millitop_tv.study_lessons l ON l.id=p.lesson_id
      WHERE l.course_id=$1 AND p.student_email=$2`, [courseId, email]);
  }
  async addQuiz(q) {
    await this.q(`INSERT INTO millitop_tv.study_quizzes (id, course_id, lesson_id, kind, title, questions) VALUES ($1,$2,$3,$4,$5,$6::jsonb)`,
      [q.id, q.course_id, q.lesson_id, q.kind, q.title, JSON.stringify(q.questions)]);
  }
  async getQuiz(quizId) { return (await this.q('SELECT * FROM millitop_tv.study_quizzes WHERE id=$1', [quizId]))[0] ?? null; }
  async listQuizzes(courseId) { return this.q('SELECT id, course_id, lesson_id, kind, title, jsonb_array_length(questions) AS question_count, created_at FROM millitop_tv.study_quizzes WHERE course_id=$1 ORDER BY created_at', [courseId]); }
  async addAttempt(a) {
    await this.q(`INSERT INTO millitop_tv.study_attempts (id, quiz_id, student_email, answers, score, feedback) VALUES ($1,$2,$3,$4::jsonb,$5,$6::jsonb)`,
      [a.id, a.quiz_id, a.student_email, JSON.stringify(a.answers), a.score, JSON.stringify(a.feedback)]);
  }
  async listAttempts(courseId, email) {
    return this.q(`SELECT a.id, a.quiz_id, a.student_email, a.score, a.created_at, q.title, q.kind FROM millitop_tv.study_attempts a
      JOIN millitop_tv.study_quizzes q ON q.id=a.quiz_id WHERE q.course_id=$1 AND ($2::text IS NULL OR a.student_email=$2) ORDER BY a.created_at`, [courseId, email ?? null]);
  }
  async addAssignment(a) {
    await this.q(`INSERT INTO millitop_tv.study_assignments (id, course_id, lesson_id, title, instructions, rubric, points, due_at) VALUES ($1,$2,$3,$4,$5,$6::jsonb,$7,$8)`,
      [a.id, a.course_id, a.lesson_id, a.title, a.instructions, JSON.stringify(a.rubric), a.points, a.due_at]);
  }
  async getAssignment(assignmentId) { return (await this.q('SELECT * FROM millitop_tv.study_assignments WHERE id=$1', [assignmentId]))[0] ?? null; }
  async listAssignments(courseId) { return this.q('SELECT * FROM millitop_tv.study_assignments WHERE course_id=$1 ORDER BY created_at', [courseId]); }
  async addSubmission(s) {
    await this.q(`INSERT INTO millitop_tv.study_submissions (id, assignment_id, student_email, body, file_name) VALUES ($1,$2,$3,$4,$5)`,
      [s.id, s.assignment_id, s.student_email, s.body, s.file_name]);
  }
  async returnSubmission(submissionId, score, feedback) {
    await this.q(`UPDATE millitop_tv.study_submissions SET status='returned', score=$2, feedback=$3::jsonb, returned_at=now() WHERE id=$1`, [submissionId, score, JSON.stringify(feedback)]);
  }
  async listSubmissions(courseId, email) {
    return this.q(`SELECT s.* FROM millitop_tv.study_submissions s JOIN millitop_tv.study_assignments a ON a.id=s.assignment_id
      WHERE a.course_id=$1 AND ($2::text IS NULL OR s.student_email=$2) ORDER BY s.submitted_at`, [courseId, email ?? null]);
  }
  async getMastery(courseId, email) { return this.q('SELECT * FROM millitop_tv.study_mastery WHERE course_id=$1 AND student_email=$2', [courseId, email]); }
  async setMastery(courseId, email, objective, score) {
    await this.q(`INSERT INTO millitop_tv.study_mastery (course_id, student_email, objective, score, evidence) VALUES ($1,$2,$3,$4,1)
      ON CONFLICT (course_id, student_email, objective) DO UPDATE SET score=EXCLUDED.score, evidence=millitop_tv.study_mastery.evidence+1, updated_at=now()`,
      [courseId, email, objective, score]);
  }
  async addReportCard(card) {
    await this.q('INSERT INTO millitop_tv.study_report_cards (id, course_id, student_email, body) VALUES ($1,$2,$3,$4::jsonb)', [card.id, card.course_id, card.student_email, JSON.stringify(card.body)]);
  }
  async listReportCards(courseId, email) {
    return this.q('SELECT * FROM millitop_tv.study_report_cards WHERE course_id=$1 AND ($2::text IS NULL OR student_email=$2) ORDER BY created_at DESC', [courseId, email ?? null]);
  }
  async addStory(s) {
    await this.q(`INSERT INTO millitop_tv.mavae_stories (id, household_id, owner_email, title, kind, prompt, audience, minutes, bible, material_id, parts_total)
      VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9::jsonb,$10,$11)`,
      [s.id, s.household_id, s.owner_email, s.title, s.kind, s.prompt, s.audience, s.minutes, JSON.stringify(s.bible), s.material_id, s.parts_total]);
  }
  async getStory(householdId, storyId) { return (await this.q('SELECT * FROM millitop_tv.mavae_stories WHERE id=$1 AND household_id=$2', [storyId, householdId]))[0] ?? null; }
  async updateStoryBible(storyId, bible) { await this.q('UPDATE millitop_tv.mavae_stories SET bible=$2::jsonb WHERE id=$1', [storyId, JSON.stringify(bible)]); }
  async listStories(householdId) {
    return this.q(`SELECT id, owner_email, title, kind, audience, minutes, parts_total, created_at, bible->>'note' AS note
      FROM millitop_tv.mavae_stories WHERE household_id=$1 ORDER BY created_at DESC LIMIT 200`, [householdId]);
  }
  async getPart(storyId, position) { return (await this.q('SELECT * FROM millitop_tv.mavae_story_parts WHERE story_id=$1 AND position=$2', [storyId, position]))[0] ?? null; }
  async addPart(storyId, position, segments, summary) {
    await this.q(`INSERT INTO millitop_tv.mavae_story_parts (story_id, position, segments, summary) VALUES ($1,$2,$3::jsonb,$4)
      ON CONFLICT (story_id, position) DO NOTHING`, [storyId, position, JSON.stringify(segments), summary ?? '']);
    return this.getPart(storyId, position);
  }
  async listParts(storyId) { return this.q('SELECT * FROM millitop_tv.mavae_story_parts WHERE story_id=$1 ORDER BY position', [storyId]); }
  async setPosition(householdId, email, storyId, part) {
    await this.q(`INSERT INTO millitop_tv.mavae_reading_positions (household_id, email, story_id, part) VALUES ($1,$2,$3,$4)
      ON CONFLICT (household_id, email, story_id) DO UPDATE SET part=EXCLUDED.part, updated_at=now()`, [householdId, email, storyId, part]);
  }
  async getPosition(householdId, email, storyId) {
    return (await this.q('SELECT part FROM millitop_tv.mavae_reading_positions WHERE household_id=$1 AND email=$2 AND story_id=$3', [householdId, email, storyId]))[0]?.part ?? 0;
  }
}

// ==================================================================== service
// Her storytelling voice makes speech a little slower than real time (MAVAE_VOICE_RATE, audio
// seconds per second of work), so stories are voiced ahead in the background and only start
// playing once enough is ready to carry on to the end without stopping.
// Measured Dec 4 on the A2000 while the model writes the next parts at the same time: ~0.55x.
const VOICE_RATE = Math.min(4, Math.max(0.2, Number(process.env.MAVAE_VOICE_RATE) || 0.55));
const PART_SECONDS = 220;

export class StudyService {
  constructor({ store, model, writer = null, voice = null, voiceRate = VOICE_RATE, standards = new OhioStandards(), search = null, hub = null, now = () => new Date(), log = console }) {
    this.now = now;
    // Home Hub (to-dos and the family calendar) for homework due dates; null when not set up.
    this.hub = hub;
    this.store = store; this.model = model; this.voice = voice;
    // Writes the courses (plans, readings, discussions, exams): slower and larger than the model that chats in class.
    this.writer = writer ?? model; this.voiceRate = voiceRate; this.log = log;
    this.standards = standards; this.search = search;
    this.making = new Map();
    this.planning = new Map();
    this.buildQueue = [];
    this.building = null;
  }

  // ------------------------------------------------------------ course building (background)
  /** Picks up courses whose lessons or plans were still being written when the server stopped. */
  async resumeBuilds() {
    if (!(await this.store.ready())) return;
    for (const c of await this.store.listBuilding()) this.queueBuild(c.id, c.household_id);
  }

  queueBuild(courseId, householdId) {
    if (!this.buildQueue.some(j => j.courseId === courseId)) this.buildQueue.push({ courseId, householdId });
    if (!this.building) {
      // Background work: it waits whenever someone is talking to Mavae.
      this.building = inBackground(async () => {
        while (this.buildQueue.length) {
          const job = this.buildQueue.shift();
          try { await this.build(job); } catch (error) {
            this.log.warn?.(`Course build stopped (${job.courseId}): ${error?.message ?? error}`);
            await this.markBuild(job, { state: 'failed', error: String(error?.message ?? error).slice(0, 300) }).catch(() => {});
          }
        }
      }).finally(() => { this.building = null; });
    }
    return this.building;
  }

  async markBuild({ courseId, householdId }, patch) {
    const course = await this.store.getCourse(householdId, courseId);
    if (!course) return;
    await this.store.updateSyllabus(courseId, { ...course.syllabus, build: { ...course.syllabus.build, ...patch } });
  }

  /** A: the syllabus (framework, outcomes, units and their size), from what was asked. */
  async planSyllabus(course) {
    const req = course.syllabus.build.request;
    const framework = course.syllabus.framework.framework;
    const lvl = course.level;
    const material = course.material_id ? await this.store.getMaterial(course.household_id, course.material_id) : null;
    const { topic, levelText, subjectKey, goals } = req;
    const gradeInfo = framework === 'k12-ohio' ? gradeOf(levelText, topic) : null;
    // Financial literacy is taught in Ohio's Economics and Financial Literacy course (social studies standards).
    const catalogSubject = subjectKey === 'financial' && !this.standards.has('financial') ? 'social' : subjectKey;
    const standards = framework === 'k12-ohio' && catalogSubject && gradeInfo
      ? this.standards.standardsFor(catalogSubject, subjectKey === 'financial' && gradeInfo.grade === 'HS' ? { ...gradeInfo, course: 'Economics and Financial Literacy' } : gradeInfo)
      : [];
    const spans = material ? bookSpans(material.chapters, lvl, subjectKey) : null;
    const minutes = LESSON_MINUTES[lvl] ?? 60;
    const research = material ? [] : await this.research(`${topic} ${lvl} course syllabus`, 5);
    const frame = await planFrame(this.writer, {
      framework, subject: topic, level: lvl, goals, material, spans, standards, gradeInfo, subjectKey, sources: research,
      credits: req.credits, contactHours: req.hours
    });

    // Units and how many lessons each: the book's chapters, or what the course needs.
    let units;
    if (spans) {
      units = unitsOfSpans(spans).map((group, i) => ({
        title: `Unit ${i + 1}`, lessons: group.length, spans: group,
        topics: [...new Set(group.flatMap(s => s.chapters.map(c => material.chapters[c]?.title).filter(Boolean)))].slice(0, 12),
        standards: []
      }));
      // A K-12 book course still teaches standards: spread the grade's standards over its units.
      if (standards.length) {
        const per = Math.ceil(standards.length / units.length);
        units.forEach((u, i) => { u.standards = standards.slice(i * per, (i + 1) * per).map(s => s.code); });
      }
    } else {
      units = (frame.units ?? []).map(u => ({
        title: String(u.title).slice(0, 200), topics: (u.topics ?? []).map(String).slice(0, 12),
        lessons: Math.min(20, Math.max(1, Math.round(Number(u.lessons) || 1))),
        standards: standards.length ? this.standards.valid(u.standards, standards) : []
      })).filter(u => u.title);
      if (!units.length) throw new Error('Mavae couldn\'t plan the units for that class');
      // College courses meet for their credit hours: scale the units to that many class meetings.
      if (framework === 'college') {
        const target = collegeLessons(Number(frame.credit_hours) || 3, minutes);
        const total = units.reduce((n, u) => n + u.lessons, 0);
        units.forEach(u => { u.lessons = Math.max(1, Math.round((u.lessons / total) * target)); });
      }
      let total = units.reduce((n, u) => n + u.lessons, 0);
      while (total > 180) { const big = units.reduce((a, b) => (b.lessons > a.lessons ? b : a)); big.lessons--; total--; }
    }

    let grading = (frame.grading ?? []).filter(g => g.percent > 0).map(g => ({ part: String(g.part).slice(0, 80), percent: g.percent }));
    const sum = grading.reduce((n, g) => n + g.percent, 0);
    grading = grading.length && sum > 0 ? grading.map(g => ({ ...g, percent: Math.round((g.percent / sum) * 100) }))
      : [{ part: 'Quizzes', percent: 40 }, { part: 'Assignments', percent: 40 }, { part: 'Final test', percent: 20 }];
    const lessonCount = units.reduce((n, u) => n + u.lessons, 0);
    const perWeek = framework === 'k12-ohio' ? 5 : framework === 'college' ? Math.max(1, Math.round(lessonCount / 15)) : 2;
    const details = frameworkDetails(framework, frame, { gradeInfo, subjectKey, standardsSource: standards.length ? this.standards.source(catalogSubject) : null });
    if (framework === 'professional' && spans) {
      // A book course's contact time is its lessons, not a guess.
      details.contact_hours = Math.max(1, Math.round((lessonCount * minutes) / 60));
      details.ceus = Math.round((details.contact_hours / 10) * 10) / 10;
    }
    await this.store.updateCourseMeta(course.id, {
      title: String(frame.title).trim().slice(0, 200) || topic.slice(0, 200), description: String(frame.description ?? '').slice(0, 4000)
    });
    const syllabus = {
      goals: (frame.outcomes ?? []).map(String).slice(0, 10), outcomes: (frame.outcomes ?? []).map(String).slice(0, 10),
      weeks: Math.max(1, Math.ceil(lessonCount / perWeek)), minutes, grading, assessment_plan: String(frame.assessment_plan ?? '').slice(0, 2000),
      framework: details, units: units.map(u => u.title), lessons_planned: lessonCount,
      sources: research.map(s => ({ id: s.id, title: s.title, url: s.url })),
      build: { state: 'lessons', next_unit: 0, units }
    };
    await this.store.updateSyllabus(course.id, syllabus);
  }

  /** B: each unit's lessons, then C: every lesson's plan, in order. Safe to run again after a restart. */
  async build({ courseId, householdId }) {
    let course = await this.store.getCourse(householdId, courseId);
    if (!course?.syllabus?.build) return;
    if (course.syllabus.build.state === 'planning' || !course.syllabus.build.units) {
      await this.planSyllabus(course);
      course = await this.store.getCourse(householdId, courseId);
    }
    const build = course.syllabus.build;
    const framework = course.syllabus.framework?.framework;
    const material = course.material_id ? await this.store.getMaterial(householdId, course.material_id) : null;
    for (let i = build.next_unit ?? 0; i < build.units.length; i++) {
      const unit = build.units[i];
      if (course.lessons.some(l => l.content?.meta?.unit_index === i)) { build.next_unit = i + 1; continue; }
      const allowed = (unit.standards ?? []).map(code => this.standards.get(code)).filter(Boolean);
      const made = await planUnit(this.writer, {
        course, framework, unit, count: unit.lessons, standards: allowed, material, spans: unit.spans ?? null,
        previous: course.lessons.map(l => l.title)
      });
      const start = course.lessons.length;
      const lessons = made.lessons.map((l, j) => {
        const span = unit.spans?.[j] ?? null;
        const codes = this.standards.valid(l.standards, allowed);
        return {
          id: randomUUID(), course_id: courseId, position: start + j, unit: made.title, title: l.title || `Lesson ${start + j + 1}`,
          objectives: l.objectives.length ? l.objectives : ['Explain the main ideas of this lesson.'],
          chapter: span?.chapter ?? null,
          content: { meta: { unit_index: i, standards: codes.length ? codes : allowed.slice(0, 1).map(s => s.code), span } }
        };
      });
      await this.store.addLessons(courseId, lessons);
      build.units[i] = { ...unit, title: made.title };
      build.next_unit = i + 1;
      await this.store.updateSyllabus(courseId, { ...course.syllabus, build: { ...build, state: 'lessons' } });
      course = await this.store.getCourse(householdId, courseId);
    }
    await this.store.updateSyllabus(courseId, { ...course.syllabus, build: { ...build, state: 'plans' } });
    course = await this.store.getCourse(householdId, courseId);
    // The first lessons are fully scripted first (plan, then her slides and lines), so class can
    // start before the rest of the course is written.
    for (const lesson of course.lessons.slice(0, AHEAD)) {
      if (!lesson.content?.plan) await this.ensurePlan(course, lesson, material);
      course = await this.store.getCourse(householdId, courseId);
      const fresh = course.lessons.find(l => l.id === lesson.id);
      if (!fresh.content?.slides) await this.ensureSlides(course, fresh, material).catch(error => this.log.warn?.(`Slides failed (${lesson.id}): ${error?.message ?? error}`));
    }
    course = await this.store.getCourse(householdId, courseId);
    for (const lesson of course.lessons) {
      if (lesson.content?.plan) continue;
      await this.ensurePlan(course, lesson, material);
    }
    // Then each lesson's live-class slides, so any lesson can start straight away.
    course = await this.store.getCourse(householdId, courseId);
    for (const lesson of course.lessons) {
      if (lesson.content?.slides) continue;
      // Slides can also be written when the class starts, so one failure doesn't fail the course.
      await this.ensureSlides(course, lesson, material).catch(error => this.log.warn?.(`Slides failed (${lesson.id}): ${error?.message ?? error}`));
    }
    course = await this.store.getCourse(householdId, courseId);
    await this.store.updateSyllabus(courseId, { ...course.syllabus, build: { ...course.syllabus.build, state: 'done' } });
  }

  /** C: a lesson's full plan, written once (a lesson opened early is written right away). */
  async ensurePlan(course, lesson, material = undefined) {
    if (lesson.content?.plan) return lesson.content.plan;
    if (!this.planning.has(lesson.id)) {
      const job = (async () => {
        const book = material === undefined && course.material_id ? await this.store.getMaterial(course.household_id, course.material_id) : material;
        const framework = course.syllabus?.framework?.framework ?? 'professional';
        const standards = (lesson.content?.meta?.standards ?? []).map(code => this.standards.get(code)).filter(Boolean);
        const sources = await this.lessonSources(course, lesson, book, standards);
        const plan = await writeLessonPlan(this.writer, { course, framework, lesson, standards, sources, minutes: course.syllabus?.minutes ?? 60 });
        await this.store.setLessonPlan(lesson.id, plan);
        return plan;
      })().finally(() => this.planning.delete(lesson.id));
      this.planning.set(lesson.id, job);
    }
    return this.planning.get(lesson.id);
  }

  /** Queues her voice for everything she says in a class (in slide order), on the AI server. */
  prepareClassVoice(slides, extra = []) {
    const lines = [...extra, ...(slides?.slides ?? []).map(s => s.say), ...CLASS_LINES].filter(Boolean).map(text => ({ text, mood: 'warm' }));
    if (lines.length) this.voice?.prepare?.(lines)?.catch?.(() => {});
  }

  /** Attendance for a student, when the class takes it (null otherwise). */
  async attendanceFor(course, email) {
    const schedule = course.syllabus?.schedule;
    if (!schedule?.days?.length || schedule.attendance === false) return null;
    const sessions = (await this.store.listSessions(course.id, email)).filter(s => s.scheduled_for);
    const titles = new Map(course.lessons.map(l => [l.id, l.title]));
    return {
      classes: sessions.length, on_time: sessions.filter(s => (s.late_minutes ?? 0) <= 5).length, late: sessions.filter(s => (s.late_minutes ?? 0) > 5).length,
      minutes_late: sessions.reduce((n, s) => n + (s.late_minutes ?? 0), 0),
      sessions: sessions.slice(0, 100).map(s => ({ lesson: titles.get(s.lesson_id) ?? '', scheduled_for: s.scheduled_for, started_at: s.started_at, late_minutes: s.late_minutes, status: s.status }))
    };
  }

  /** A class session this person is in, with its course, lesson and slides. */
  async inClass(who, sessionId) {
    const session = await this.store.getSession(id(sessionId, 'Class'));
    if (!session || session.student_email !== who.email) throw new StudyError(404, 'I couldn\'t find that class.');
    const { course, lesson } = await this.lessonIn(who, session.lesson_id);
    const slides = lesson.content?.slides;
    if (!slides) throw new StudyError(409, 'This lesson\'s slides aren\'t ready yet.');
    return { session, course, lesson, slides };
  }

  /** Marks a check of understanding, updates mastery and decides: on to the next lesson, or re-teach this one. */
  async checkUnderstanding(who, course, lesson, questions, answers, startAction) {
    const graded = await gradeQuiz(this.model, { course, questions, answers });
    const quizId = randomUUID();
    await this.store.addQuiz({ id: quizId, course_id: course.id, lesson_id: lesson.id, kind: 'check', title: `Check: ${lesson.title}`.slice(0, 200), questions });
    await this.store.addAttempt({ id: randomUUID(), quiz_id: quizId, student_email: who.email, answers: answers ?? {}, score: graded.score, feedback: graded.results });
    const mastery = await applyMastery.call(this, course.id, who.email, graded.results);
    const next = nextPace(lesson.objectives.map(o => mastery.get(o)));
    const status = next === 'gentle' ? 'reteach' : 'done';
    const progress = await this.store.getProgress(lesson.id, who.email);
    await this.store.setProgress(lesson.id, who.email, { status, pace: next, questions: progress?.questions ?? 0 });
    const following = course.lessons.find(l => l.position === lesson.position + 1);
    return {
      score: graded.score, results: graded.results.map(r => ({ ...r, answer: questions.find(q => q.id === r.id)?.answer })),
      status, pace: next,
      next: status === 'reteach'
        ? { action: startAction, lessonId: lesson.id, say: 'Let\'s go over this one again a different way.' }
        : following ? { action: startAction, lessonId: following.id, title: following.title, say: `Great work! Next up: ${following.title}.` }
          : { action: 'final', say: 'That was the last lesson. You\'re ready for the final exam!' }
    };
  }

  /**
   * Keeps the next AHEAD lessons for this student fully scripted and voiced (slides written, every
   * line she says ready to play), so class just plays and her attention goes to questions.
   * One background job per course at a time.
   */
  prepareAhead(course, fromPosition) {
    const key = `ahead|${course.id}`;
    if (this.planning.has(key)) return;
    const upcoming = course.lessons.filter(l => l.position >= fromPosition).sort((a, b) => a.position - b.position).slice(0, AHEAD);
    if (!upcoming.length || !course.syllabus?.framework) return;
    for (const l of upcoming) if (l.content?.slides) this.prepareClassVoice(l.content.slides);
    const missing = upcoming.filter(l => !l.content?.slides);
    if (!missing.length) return;
    const job = inBackground(async () => {
      for (const lesson of missing) {
        await this.ensureSlides(course, lesson).catch(error => this.log.warn?.(`Slides failed (${lesson.id}): ${error?.message ?? error}`));
      }
    }).catch(() => {}).finally(() => this.planning.delete(key));
    this.planning.set(key, job);
  }

  /** Homework from an earlier lesson that this student hasn't handed in yet (asked about at the start of class). */
  async homeworkOwed(course, lesson, email) {
    const earlier = new Set(course.lessons.filter(l => l.position < lesson.position).map(l => l.id));
    const [assignments, submissions] = await Promise.all([this.store.listAssignments(course.id), this.store.listSubmissions(course.id, email)]);
    const handed = new Set(submissions.map(s => s.assignment_id));
    const owed = assignments.filter(a => a.lesson_id && earlier.has(a.lesson_id) && a.due_at && !handed.has(a.id));
    return owed.sort((a, b) => new Date(b.due_at) - new Date(a.due_at))[0] ?? null;
  }

  /**
   * Sets this lesson's homework (once per lesson), due when the next class meets (or in two days
   * with no class times), and puts the due date on the student's Home Hub to-dos and the family
   * calendar. Returns what she tells the student.
   */
  async assignHomework(who, course, lesson, request) {
    const existing = (await this.store.listAssignments(course.id)).find(a => a.lesson_id === lesson.id);
    if (existing) return null;
    const made = await makeAssignment(this.model, { course, lessons: [lesson], request });
    const now = this.now();
    const schedule = course.syllabus?.schedule;
    const tz = schedule?.tz || 'America/New_York';
    let due = nextMeeting(schedule, new Date(now.getTime() + 3600000));
    if (!due) {
      due = meetingOn(new Date(now.getTime() + 2 * 86400000), '20:00', tz);
    }
    const row = { id: randomUUID(), course_id: course.id, lesson_id: lesson.id, ...made, title: `Homework: ${made.title}`.slice(0, 200), due_at: due.toISOString() };
    await this.store.addAssignment(row);
    const posted = this.hub ? await this.hub.homework({ email: who.email, course: course.title, title: row.title, due, tz }).catch(error => {
      this.log.warn?.(`Homework not added to Home Hub: ${error?.message ?? error}`);
      return { todo: false, calendar: false };
    }) : { todo: false, calendar: false };
    const when = due.toLocaleString('en-US', { weekday: 'long', hour: 'numeric', minute: '2-digit', timeZone: tz });
    const where = posted.todo && posted.calendar ? ' I\'ve put it on your to-dos and the family calendar, so the family will see it there.'
      : posted.todo ? ' I\'ve put it on your to-dos.'
        : posted.calendar ? ' I\'ve put it on the family calendar, so the family will see it there.' : '';
    return {
      id: row.id, title: row.title, due_at: row.due_at, todo: posted.todo, calendar: posted.calendar,
      say: `For homework: ${made.title}. It's due ${when}, and you'll find it under Assignments.${where}`
    };
  }

  /**
   * Work handed in as a file (PDF, Word, or a text or code file): its text is read out, then it is
   * graded like typed work.
   */
  async submitFile(who, { assignmentId, name = '', bytes }) {
    const body = await submissionText(name, bytes);
    return ACTIONS['assignment.submit'].call(this, who, { assignmentId, body, fileName: String(name).slice(0, 300) });
  }

  /** D: the live-class slides for a lesson (written once; needs its plan). */
  async ensureSlides(course, lesson, material = undefined) {
    if (lesson.content?.slides) return lesson.content.slides;
    const key = `slides|${lesson.id}`;
    if (!this.planning.has(key)) {
      const job = (async () => {
        const plan = lesson.content?.plan ?? await this.ensurePlan(course, lesson, material);
        const technical = subjectOf(`${course.subject} ${course.title}`) === 'cs' || /\b(python|javascript|programming|coding|sql|html|css)\b/i.test(`${course.subject} ${course.title}`);
        const previous = course.lessons.find(l => l.position === lesson.position - 1) ?? null;
        const following = course.lessons.find(l => l.position === lesson.position + 1) ?? null;
        const slides = await writeSlides(this.model, { course, lesson, plan, technical, previous, following });
        await this.store.setLessonSlides(lesson.id, slides);
        // Her voice for every slide is prepared now, so no slide waits for her to get ready to speak.
        this.prepareClassVoice(slides);
        return slides;
      })().finally(() => this.planning.delete(key));
      this.planning.set(key, job);
    }
    return this.planning.get(key);
  }

  /** Starts writing a lesson's plan now (ahead of the background queue) and says to check back. */
  preparing(course, lesson) {
    inBackground(() => this.ensurePlan(course, lesson)).catch(error => this.log.warn?.(`Lesson plan failed (${lesson.id}): ${error?.message ?? error}`));
    return { preparing: true, retry_after: 15, lesson: { id: lesson.id, position: lesson.position, title: lesson.title },
      message: 'Mavae is writing this lesson plan first (standards, activities, assessment). It takes a minute or two.' };
  }

  /** What a lesson may cite: its part of the book, the standards document, and web pages found for it. */
  async lessonSources(course, lesson, material, standards) {
    const sources = [];
    const span = lesson.content?.meta?.span;
    if (material && span) {
      const chapters = span.chapters?.length ? span.chapters : [span.chapter];
      let textOf = chapters.map(c => `${material.chapters[c]?.title ?? ''}\n${material.chapters[c]?.text ?? ''}`).join('\n\n');
      if (span.parts > 1) {
        const size = Math.ceil(textOf.length / span.parts);
        textOf = textOf.slice((span.part - 1) * size, span.part * size);
      }
      const titles = chapters.map(c => material.chapters[c]?.title).filter(Boolean).join('; ');
      sources.push({ id: 'B1', title: `${material.title}${material.author ? `, ${material.author}` : ''}: ${titles}`, text: textOf.slice(0, 7000),
        cite: `${material.author ? `${material.author}. ` : ''}${material.title}. ${titles}${span.parts > 1 ? ` (part ${span.part} of ${span.parts})` : ''}.` });
    }
    if (standards.length) {
      const doc = this.standards.source(standards[0].subject);
      if (doc) sources.push({ id: 'O1', title: `${doc.title} (${doc.year})`, url: doc.url, cite: `Ohio Department of Education and Workforce. ${doc.title} (${doc.year}).` });
    }
    if (!material && this.search) {
      const found = await this.research(`${lesson.title} ${course.subject} ${course.level}`, 4);
      sources.push(...found);
    }
    return sources;
  }

  /** Web pages for a topic, as citable sources W1..Wn (none if search is off or fails). */
  async research(query, limit = 4) {
    if (!this.search) return [];
    try {
      const results = (await this.search(query, { limit })).filter(r => r.url);
      return results.slice(0, limit).map((r, i) => ({ id: `W${i + 1}`, title: r.title, url: r.url, text: r.snippet, snippet: r.snippet, cite: `${r.title}. ${r.source ?? ''}. ${r.url}` }));
    } catch (error) {
      this.log.warn?.(`Lesson research failed: ${error?.message ?? error}`);
      return [];
    }
  }

  /** How many parts to keep written (and voicing) ahead of the listener. */
  partsAhead(story) {
    const behind = story.minutes * 60 * Math.max(0, 1 - this.voiceRate);
    return Math.min(story.parts_total, Math.max(2, Math.ceil(behind / PART_SECONDS) + 1));
  }

  /** Writes the next parts and queues their lines for her voice, in order, in the background
   *  (`all`: the whole story, for one asked for ahead of bedtime). */
  prepareAhead(who, story, position, { all = false } = {}) {
    const last = all ? story.parts_total - 1 : Math.min(story.parts_total - 1, position + this.partsAhead(story));
    const job = inBackground(async () => {
      for (let p = position; p <= last; p++) {
        const part = await this.ensurePart(who, story, p);
        await this.voice?.prepare?.(part.segments);
      }
    });
    job.catch(error => this.log.warn?.(`Story preparation stopped: ${error?.message ?? error}`));
    return job;
  }

  /** Runs one action for one person. Returns plain JSON. */
  async run(who, action, args = {}) {
    if (!who?.householdId) throw new StudyError(403, 'I couldn\'t tell which household you belong to.');
    if (!/^[^\s@]{1,160}@[^\s@]{1,160}$/.test(lower(who.email))) throw new StudyError(403, 'I need to know who is studying.');
    if (!(await this.store.ready())) throw new StudyError(503, 'Study isn\'t set up on the server yet (database tables missing). Run the web deploy again.');
    const person = { householdId: who.householdId, email: lower(who.email), name: String(who.name ?? '').trim().slice(0, 120) || lower(who.email).split('@')[0], kind: ['child', 'admin'].includes(who.kind) ? who.kind : 'adult' };
    const handler = ACTIONS[action];
    if (!handler) throw new StudyError(400, 'Unknown study action.');
    return handler.call(this, person, args && typeof args === 'object' ? args : {});
  }

  /** Adds an uploaded EPUB/PDF/text file to the household's library. */
  async addBook(who, { name, bytes, audience }) {
    if (!(await this.store.ready())) throw new StudyError(503, 'Study isn\'t set up on the server yet (database tables missing).');
    const book = await ingestBook({ name, bytes });
    const material = {
      id: randomUUID(), household_id: who.householdId, owner_email: lower(who.email),
      title: book.title, author: book.author, kind: book.kind, audience: audience === 'kids' || who.kind === 'child' ? 'kids' : 'all',
      chapters: book.chapters, chars: book.chars
    };
    await this.store.addMaterial(material);
    return { material: { id: material.id, title: material.title, author: material.author, kind: material.kind, audience: material.audience,
      chapter_count: book.chapters.length, chapters: book.chapters.map(c => c.title) } };
  }

  // ------------------------------------------------------------- helpers
  async course(who, courseId) {
    const course = await this.store.getCourse(who.householdId, id(courseId, 'Course'));
    if (!course) throw new StudyError(404, 'I couldn\'t find that course.');
    const enrolled = course.students.some(s => s.student_email === who.email);
    if (who.kind === 'child' && course.owner_email !== who.email && !enrolled) throw new StudyError(403, 'That course belongs to someone else.');
    return { course, enrolled, teacherView: who.kind !== 'child' };
  }

  /** Whose work to look at: yourself, or (grown-ups) a student in the course. */
  studentFor(who, course, email) {
    const wanted = lower(email);
    if (!wanted || wanted === who.email) return { email: who.email, name: who.name };
    if (who.kind === 'child') throw new StudyError(403, 'You can only see your own work.');
    const student = course.students.find(s => s.student_email === wanted);
    if (!student) throw new StudyError(404, 'That student isn\'t in this course.');
    return { email: student.student_email, name: student.student_name || student.student_email };
  }

  async lessonIn(who, lessonId) {
    const lid = id(lessonId, 'Lesson');
    const courses = await this.store.listCourses(who.householdId);
    for (const c of courses) {
      const { course } = await this.course(who, c.id).catch(() => ({}));
      const lesson = course?.lessons.find(l => l.id === lid);
      if (lesson) return { course, lesson };
    }
    throw new StudyError(404, 'I couldn\'t find that lesson.');
  }

  async courseExcerpt(course, chapter, max = 12000) {
    if (!course.material_id || chapter === null || chapter === undefined) return '';
    const material = await this.store.getMaterial(course.household_id, course.material_id);
    return material ? excerpt(material.chapters, chapter, max) : '';
  }

  /** Makes a part of a story once, even if two requests ask at the same time. */
  async ensurePart(who, story, position) {
    const existing = await this.store.getPart(story.id, position);
    if (existing) return existing;
    const key = `${story.id}|${position}`;
    if (!this.making.has(key)) {
      const job = this.makePart(who, story, position).finally(() => this.making.delete(key));
      this.making.set(key, job);
    }
    return this.making.get(key);
  }

  async makePart(who, story, position) {
    if (story.kind === 'book') {
      const material = await this.store.getMaterial(story.household_id, story.material_id);
      if (!material) throw new StudyError(404, 'That book is no longer in the library.');
      const index = story.bible.passages?.[position];
      if (!index) throw new StudyError(404, 'That is the end of the book.');
      const passage = passages(material.chapters[index[0]].text, BOOK_PASSAGE_WORDS)[index[1]] ?? '';
      const lead = index[1] === 0 ? `${material.chapters[index[0]].title}.\n\n` : '';
      const { segments, cast } = bookSegments(lead + passage, story.bible.cast ?? []);
      if (cast.length !== (story.bible.cast ?? []).length) {
        story.bible = { ...story.bible, cast };
        await this.store.updateStoryBible(story.id, story.bible);
      }
      return this.store.addPart(story.id, position, segments, '');
    }
    const previous = position > 0 ? await this.ensurePart(who, story, position - 1) : null;
    const prevText = previous ? segmentsText(previous.segments) : '';
    const made = await writePart(this.model, story.bible, position, {
      summarySoFar: previous?.summary ?? '', previousEnding: prevText.slice(-300)
    });
    return this.store.addPart(story.id, position, made.segments, made.summary);
  }

  /** Writes the next part in the background so "keep going" is instant. */
  prefetch(who, story, position) {
    if (position >= story.parts_total) return;
    inBackground(() => this.ensurePart(who, story, position)).catch(error => this.log.warn?.(`Story part prefetch failed: ${error?.message ?? error}`));
  }

  storyDto(story) {
    return { id: story.id, title: story.title, kind: story.kind, audience: story.audience, minutes: story.minutes,
      parts_total: story.parts_total, note: story.bible?.note || null, cast: (story.bible?.cast ?? []).map(c => ({ name: c.name, voice: c.voice })) };
  }

  async storyOf(who, storyId) {
    const story = await this.store.getStory(who.householdId, id(storyId, 'Story'));
    if (!story) throw new StudyError(404, 'I couldn\'t find that story.');
    if (who.kind === 'child' && story.audience !== 'kids' && story.owner_email !== who.email) throw new StudyError(403, 'That story isn\'t one for kids.');
    return story;
  }
}

const quizForStudent = quiz => ({
  id: quiz.id, title: quiz.title, kind: quiz.kind, lesson_id: quiz.lesson_id,
  questions: quiz.questions.map(({ id: qid, type, prompt, choices }) => ({ id: qid, type, prompt, choices }))
});

const DAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
const WEEKDAY = ['sun', 'mon', 'tue', 'wed', 'thu', 'fri', 'sat'];

/** Today's scheduled class time, if the class meets today and it is within three hours of it. */
export function meetingNow(schedule, now = new Date()) {
  if (!schedule?.days?.length || !schedule.time) return null;
  const tz = schedule.tz || 'America/New_York';
  const slot = meetingOn(now, schedule.time, tz);
  const day = WEEKDAY[new Date(slot.toLocaleString('en-US', { timeZone: tz })).getDay()];
  return schedule.days.includes(day) && Math.abs(now - slot) <= 3 * 3600000 ? slot : null;
}

/** The next class: when it meets (if it has class times) and which lesson is next for this student. */
function nextClass(course, status, now) {
  const lesson = course.lessons.find(l => status.get(l.id)?.status !== 'done');
  const schedule = course.syllabus?.schedule;
  const at = nextMeeting(schedule, now);
  // A class that began within the last 3 hours is still on: join now (late, if attendance is taken).
  const slot = meetingNow(schedule, now);
  const started = slot && slot <= now ? slot.toISOString() : null;
  return {
    lesson: lesson ? { id: lesson.id, position: lesson.position, title: lesson.title } : null,
    at: at ? at.toISOString() : null, started, schedule: schedule ?? null, complete: !lesson && course.lessons.length > 0
  };
}
const clock = (date, tz) => date.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit', timeZone: tz || 'America/New_York' });

/** How Mavae opens class: she knows when it was meant to start. */
/** Things she says in every class (the classroom asks for exactly these, so they're voiced once and reused). */
export const CLASS_LINES = [
  'Time for your exit ticket. Answer these on your own, then hand it in.',
  'Yes? Go ahead, I\'m listening.',
  'Take your time. Tell me your answer when you\'re ready.',
  'Alright, let\'s keep going.',
  'Good question. Let me think about that.',
  'Let me take a look at your work.'
];

export function classGreeting({ who, lesson, slides, schedule, slot, now, resumed, attendance, homework = null }) {
  // Drive sends the email's first part ("mykal.mills"): greet them as "Mykal".
  const first = String(who.name || '').split(/[\s._@-]+/).find(Boolean) ?? '';
  const name = first ? first[0].toUpperCase() + first.slice(1) : 'there';
  const title = String(lesson.title).trim();
  // Like a professor, she asks about the homework before starting something new.
  const due = homework ? ` Before we start: how did the homework go, "${String(homework.title).trim()}"? If it's done, hand it in under Assignments and I'll grade it.` : '';
  const intro = `Today is lesson ${lesson.position + 1}: ${title}${/[.?!]$/.test(title) ? '' : '.'} We'll take about ${slides.minutes} minutes.${due}`;
  if (resumed) return `Welcome back, ${name}! Let's pick up right where we left off. ${intro}`;
  if (!slot) return `Hi ${name}, welcome to class! ${intro}`;
  const late = Math.round((now - slot) / 60000);
  const at = clock(slot, schedule?.tz);
  if (late < -5) return `Hi ${name}, you're early: class is at ${at}, but we can start now. ${intro}`;
  if (late <= 5) return `Hi ${name}, right on time for our ${at} class! ${intro}`;
  return `Hi ${name}! Class started at ${at}, so you're ${late} minutes late${attendance ? ' (I\'ll note it on the attendance)' : ''}. No worries, let's jump in. ${intro}`;
}

// ==================================================================== actions
const ACTIONS = {
  /** Everything this person can open: courses, books and stories. */
  async library(who) {
    const [courses, materials, stories] = await Promise.all([
      this.store.listCourses(who.householdId), this.store.listMaterials(who.householdId), this.store.listStories(who.householdId)
    ]);
    const mine = c => c.owner_email === who.email || (c.students ?? []).some(s => s.student_email === who.email);
    return {
      courses: courses.filter(c => who.kind !== 'child' || mine(c)).map(c => ({ ...c, mine: mine(c) })),
      books: materials.filter(m => who.kind !== 'child' || m.audience === 'kids' || m.owner_email === who.email),
      stories: stories.filter(s => who.kind !== 'child' || s.audience === 'kids' || s.owner_email === who.email)
    };
  },

  /** Pasted text becomes a book in the library. */
  async 'book.add_text'(who, args) {
    return this.addBook(who, { name: `${text(args.title, 200, 'A title')}.txt`, bytes: Buffer.from(text(args.text, 2_000_000, 'The text')), audience: args.audience });
  },

  /**
   * Plans a course to the standard its learner needs (Ohio K-12, college, or professional; adults
   * are asked which). Its size comes from the context: the book's length, the standards it
   * teaches, or its credit/contact hours. Returns the syllabus right away; the lessons and full
   * lesson plans are written in the background (build status in course.get).
   */
  async 'course.create'(who, args) {
    const subject = text(args.subject, 600, 'A subject', { optional: Boolean(args.materialId) });
    let material = null;
    if (args.materialId) {
      material = await this.store.getMaterial(who.householdId, id(args.materialId, 'Book'));
      if (!material) throw new StudyError(404, 'I couldn\'t find that book.');
    }
    const levelText = text(args.level, 80, 'Level', { optional: true }) || (who.kind === 'child' ? 'elementary' : 'adult learner');
    const lvl = levelOf(levelText);
    let framework = frameworkFor({ level: levelText, kind: who.kind, choice: args.framework });
    // Apps from before this question (v < 2) can't show it: they get a professional course.
    if (framework === 'ask' && args.v !== 2) framework = 'professional';
    if (framework === 'ask') return { ...FRAMEWORK_QUESTION };
    const topic = subject || material.title;
    const subjectKey = subjectOf(`${topic} ${material?.title ?? ''}`);
    const spans = material ? bookSpans(material.chapters, lvl, subjectKey) : null;
    if (spans && !spans.length) throw new StudyError(400, 'That book has no text Mavae can teach from.');
    // The syllabus, lessons and lesson plans are all written in the background (it can take a while
    // for a big course); the class appears now and fills in.
    const courseId = randomUUID();
    await this.store.addCourse({
      id: courseId, household_id: who.householdId, owner_email: who.email, title: topic.slice(0, 200), subject: topic.slice(0, 300), level: lvl,
      description: '', material_id: material?.id ?? null,
      syllabus: {
        framework: { framework }, minutes: LESSON_MINUTES[lvl] ?? 60, lessons_planned: spans?.length ?? null,
        build: { state: 'planning', request: {
          topic, levelText, subjectKey, goals: text(args.goals, 3000, 'Goals', { optional: true }),
          credits: Number(args.credits) || null, hours: Number(args.hours) || null
        } }
      }
    }, []);
    // Who is taking it: named students (grown-ups choosing), otherwise the person asking.
    const students = Array.isArray(args.students) && who.kind !== 'child' && args.students.length
      ? args.students.filter(s => s && typeof s.email === 'string').slice(0, 30)
      : [{ email: who.email, name: who.name }];
    for (const s of students) await this.store.enrol(courseId, lower(s.email), String(s.name ?? '').slice(0, 120));
    this.queueBuild(courseId, who.householdId);
    return ACTIONS['course.get'].call(this, who, { courseId });
  },
  async 'course.get'(who, args) {
    const { course, teacherView } = await this.course(who, args.courseId);
    const [assignments, quizzes, progress] = await Promise.all([
      this.store.listAssignments(course.id), this.store.listQuizzes(course.id), this.store.listProgress(course.id, who.email)
    ]);
    const status = new Map(progress.map(p => [p.lesson_id, p]));
    const upNext = course.lessons.find(l => status.get(l.id)?.status !== 'done');
    // Once the course is written, the next lessons stay scripted and voiced ahead of this student.
    if (upNext && (course.syllabus?.build?.state ?? 'done') === 'done') this.prepareAhead(course, upNext.position);
    const plan = { title: course.title, level: course.level, weeks: course.syllabus?.weeks, description: course.description, goals: course.syllabus?.goals ?? [],
      grading: course.syllabus?.grading ?? [], units: [], framework: course.syllabus?.framework ?? null, assessment_plan: course.syllabus?.assessment_plan ?? '',
      minutes: course.syllabus?.minutes ?? null, sources: course.syllabus?.sources ?? [] };
    for (const l of course.lessons) {
      let unit = plan.units.find(u => u.title === l.unit);
      if (!unit) plan.units.push(unit = { title: l.unit, lessons: [] });
      unit.lessons.push({ position: l.position, title: l.title, objectives: l.objectives, standards: l.content?.meta?.standards ?? [] });
    }
    const { build, ...syllabus } = course.syllabus ?? {};
    const plansReady = course.lessons.filter(l => l.content?.plan).length;
    return {
      course: { id: course.id, title: course.title, subject: course.subject, level: course.level, description: course.description, owner_email: course.owner_email,
        material_id: course.material_id, syllabus, students: teacherView ? course.students : course.students.filter(s => s.student_email === who.email) },
      build: build ? {
        state: build.state, lessons_planned: syllabus.lessons_planned ?? course.lessons.length, lessons_written: course.lessons.length, plans_ready: plansReady,
        ...(build.error ? { error: build.error } : {})
      } : { state: 'done', lessons_planned: course.lessons.length, lessons_written: course.lessons.length, plans_ready: plansReady },
      syllabus_text: syllabusText(plan, { studentNames: course.students.map(s => s.student_name || s.student_email), frameworkLines: frameworkText(plan.framework) }),
      next_class: nextClass(course, status, this.now()),
      lessons: course.lessons.map(l => ({ id: l.id, position: l.position, unit: l.unit, title: l.title, objectives: l.objectives, chapter: l.chapter,
        standards: l.content?.meta?.standards ?? [], has_plan: Boolean(l.content?.plan), has_slides: Boolean(l.content?.slides),
        status: status.get(l.id)?.status ?? 'not started', pace: status.get(l.id)?.pace ?? 'steady' })),
      assignments: assignments.map(a => ({ id: a.id, title: a.title, instructions: a.instructions, rubric: a.rubric, points: a.points, due_at: a.due_at, lesson_id: a.lesson_id })),
      quizzes: quizzes.map(q => ({ id: q.id, title: q.title, kind: q.kind, lesson_id: q.lesson_id }))
    };
  },

  /** A build that stopped (an error) starts again from where it was. */
  async 'course.rebuild'(who, args) {
    const { course } = await this.course(who, args.courseId);
    if (!course.syllabus?.build) return ACTIONS['course.get'].call(this, who, { courseId: course.id });
    const b = course.syllabus.build;
    const state = !b.units ? 'planning' : b.next_unit >= b.units.length ? 'plans' : 'lessons';
    await this.store.updateSyllabus(course.id, { ...course.syllabus, build: { ...b, state, error: undefined } });
    this.queueBuild(course.id, course.household_id);
    return ACTIONS['course.get'].call(this, who, { courseId: course.id });
  },

  /** The full lesson plan. If the background hasn't reached it, it is written now (first in line) and the app checks back. */
  async 'lesson.plan'(who, args) {
    const { course, lesson } = await this.lessonIn(who, args.lessonId);
    if (!course.syllabus?.framework) throw new StudyError(409, 'This class was planned before lesson plans existed. Plan it again to get full lesson plans.');
    let plan = lesson.content?.plan;
    if (!plan) {
      if (args.v === 2) return this.preparing(course, lesson);
      plan = await this.ensurePlan(course, lesson); // older apps wait instead of checking back
    }
    return { lesson: { id: lesson.id, position: lesson.position, title: lesson.title }, course: { id: course.id, title: course.title },
      plan, plan_text: lessonPlanText(course, lesson, plan) };
  },
  async 'course.enrol'(who, args) {
    if (who.kind === 'child') throw new StudyError(403, 'Ask a grown-up to add students.');
    const { course } = await this.course(who, args.courseId);
    const email = lower(args.email);
    if (!/^[^\s@]+@[^\s@]+$/.test(email)) throw new StudyError(400, 'That email doesn\'t look right.');
    await this.store.enrol(course.id, email, String(args.name ?? '').slice(0, 120));
    return { enrolled: true };
  },

  /** Teaches a lesson at this student's current pace (written once per pace, then reused). */
  async 'lesson.start'(who, args) {
    const { course, lesson } = await this.lessonIn(who, args.lessonId);
    const progress = await this.store.getProgress(lesson.id, who.email);
    const pace = ['gentle', 'steady', 'stretch'].includes(args.pace) ? args.pace : progress?.pace ?? 'steady';
    const saved = lesson.content ?? {};
    let content = saved[pace];
    if (!content && course.syllabus?.framework && !saved.plan) {
      if (args.v === 2) return this.preparing(course, lesson);
      saved.plan = await this.ensurePlan(course, lesson); // older apps wait instead of checking back
    }
    if (!content) {
      const mastery = await this.store.getMastery(course.id, who.email);
      const weakSpots = mastery.filter(m => m.score < 0.6 && lesson.objectives.includes(m.objective)).map(m => m.objective);
      // Standards-based classes teach from the lesson plan.
      const plan = saved.plan ?? null;
      content = await teachLesson(this.model, { course, lesson, pace, student: who.name, weakSpots, plan,
        excerpt: await this.courseExcerpt(course, lesson.chapter) });
      await this.store.setLessonContent(lesson.id, { [pace]: content });
    }
    if (!progress) await this.store.setProgress(lesson.id, who.email, { status: 'started', pace, questions: 0 });
    return { course: { id: course.id, title: course.title, level: course.level },
      lesson: { id: lesson.id, position: lesson.position, title: lesson.title, objectives: lesson.objectives,
        standards: (lesson.content?.meta?.standards ?? []).map(code => this.standards.get(code)).filter(Boolean).map(s => ({ code: s.code, text: s.text })) },
      pace, content: { ...content, check: content.check.map(({ id: qid, type, prompt, choices }) => ({ id: qid, type, prompt, choices })) } };
  },

  async 'lesson.ask'(who, args) {
    const { course, lesson } = await this.lessonIn(who, args.lessonId);
    const progress = await this.store.getProgress(lesson.id, who.email);
    const pace = progress?.pace ?? 'steady';
    const answer = await tutor(this.model, { course, lesson, content: lesson.content?.[pace] ?? null, question: text(args.question, 4000, 'A question'),
      history: Array.isArray(args.history) ? args.history.filter(m => m && typeof m.text === 'string') : [], pace, student: who.name,
      excerpt: await this.courseExcerpt(course, lesson.chapter, 6000) });
    await this.store.setProgress(lesson.id, who.email, { status: progress?.status ?? 'started', pace, questions: (progress?.questions ?? 0) + 1 });
    return { answer };
  },

  /** The end-of-lesson check: marks it, updates mastery and decides whether to move on or re-teach. */
  async 'lesson.check'(who, args) {
    const { course, lesson } = await this.lessonIn(who, args.lessonId);
    const progress = await this.store.getProgress(lesson.id, who.email);
    const content = lesson.content?.[progress?.pace ?? 'steady'];
    if (!content) throw new StudyError(409, 'Start the lesson first.');
    return this.checkUnderstanding(who, course, lesson, content.check, args.answers, 'lesson.start');
  },

  /** Class times (days and a time) and whether attendance is taken. Grown-ups set them. */
  async 'course.schedule'(who, args) {
    if (who.kind === 'child') throw new StudyError(403, 'Ask a grown-up to change class times.');
    const { course } = await this.course(who, args.courseId);
    const days = [...new Set((Array.isArray(args.days) ? args.days : []).map(d => String(d).slice(0, 3).toLowerCase()).filter(d => DAYS.includes(d)))];
    const time = /^([01]\d|2[0-3]):[0-5]\d$/.test(String(args.time ?? '')) ? args.time : null;
    const tz = typeof args.tz === 'string' && args.tz.length < 60 ? args.tz : course.syllabus?.schedule?.tz ?? 'America/New_York';
    try { new Intl.DateTimeFormat('en-US', { timeZone: tz }); } catch { throw new StudyError(400, 'That time zone isn\'t one I know.'); }
    if ((days.length && !time) || (!days.length && time)) throw new StudyError(400, 'Pick the days and a time for the class (or neither).');
    const schedule = { days: DAYS.filter(d => days.includes(d)), time, tz, attendance: args.attendance !== false };
    await this.store.updateSyllabus(course.id, { ...course.syllabus, schedule });
    return ACTIONS['course.get'].call(this, who, { courseId: course.id });
  },

  /**
   * Starts (or picks back up) a live class for a lesson: Mavae greets the student knowing the time
   * (early, on time, or late for the scheduled class), then teaches from her slides.
   */
  async 'class.start'(who, args) {
    const { course, lesson } = await this.lessonIn(who, args.lessonId);
    if (!course.syllabus?.framework) throw new StudyError(409, 'This class was planned before live lessons existed. Plan it again to take it live.');
    let slides = lesson.content?.slides;
    if (!slides) {
      if (args.v === 2) {
        inBackground(() => this.ensureSlides(course, lesson)).catch(error => this.log.warn?.(`Slides failed (${lesson.id}): ${error?.message ?? error}`));
        return { preparing: true, retry_after: 15, lesson: { id: lesson.id, position: lesson.position, title: lesson.title },
          message: 'Mavae is getting the whiteboard and slides ready for this lesson. It takes a minute or two.' };
      }
      slides = await this.ensureSlides(course, lesson);
    }
    const now = this.now();
    const schedule = course.syllabus?.schedule;
    const attendance = Boolean(schedule?.days?.length) && schedule.attendance !== false;
    const sessions = await this.store.listSessions(course.id, who.email);
    let session = sessions.find(s => s.lesson_id === lesson.id && s.status === 'in_class' && now - new Date(s.started_at) < 6 * 3600000);
    const resumed = Boolean(session);
    if (!session) {
      const slot = meetingNow(schedule, now);
      session = {
        id: randomUUID(), course_id: course.id, lesson_id: lesson.id, student_email: who.email, scheduled_for: slot ? slot.toISOString() : null,
        late_minutes: attendance && slot ? Math.max(0, Math.round((now - slot) / 60000)) : null, state: { slide: 0, questions: 0, labs: {} }, started_at: now
      };
      await this.store.addSession(session);
    }
    if (!(await this.store.getProgress(lesson.id, who.email))) await this.store.setProgress(lesson.id, who.email, { status: 'started', pace: 'steady', questions: 0 });
    // While this class runs, she gets the next lesson's whiteboard ready so it starts straight away.
    // While this class runs, she has the next lessons scripted and voiced so they start straight away.
    this.prepareAhead(course, lesson.position + 1);
    const homework = resumed ? null : await this.homeworkOwed(course, lesson, who.email).catch(() => null);
    const greeting = classGreeting({ who, lesson, slides, schedule, slot: session.scheduled_for ? new Date(session.scheduled_for) : null, now, resumed, attendance, homework });
    this.prepareClassVoice(slides, [greeting]);
    return {
      session: { id: session.id, scheduled_for: session.scheduled_for, late_minutes: session.late_minutes, attendance, resumed, started_at: session.started_at },
      greeting,
      course: { id: course.id, title: course.title },
      lesson: { id: lesson.id, position: lesson.position, title: lesson.title, objectives: lesson.objectives,
        standards: (lesson.content?.meta?.standards ?? []).map(code => this.standards.get(code)).filter(Boolean).map(s => ({ code: s.code, text: s.text })) },
      minutes: slides.minutes, technical: slides.technical === true,
      slides: slides.slides.map(slideForStudent),
      exit_ticket: slides.exit_ticket.map(({ id: qid, type, prompt, choices }) => ({ id: qid, type, prompt, choices })),
      position: Math.min(Number(session.state?.slide) || 0, slides.slides.length - 1),
      lessons_total: course.lessons.length
    };
  },

  /**
   * Gets a lesson ready before anyone presses Start (opening the class page calls this for the next
   * lesson): slides written and every line voiced. Says how ready it is.
   */
  async 'class.prepare'(who, args) {
    const { course, lesson } = await this.lessonIn(who, args.lessonId);
    if (!course.syllabus?.framework) return { ready: false, slides: false };
    const slides = lesson.content?.slides;
    if (!slides) {
      inBackground(() => this.ensureSlides(course, lesson)).catch(error => this.log.warn?.(`Slides failed (${lesson.id}): ${error?.message ?? error}`));
      return { ready: false, slides: false, voiced: 0, lines: 0 };
    }
    this.prepareClassVoice(slides);
    const states = this.voice?.ready ? await this.voice.ready(slides.slides.map(s => ({ text: s.say, mood: 'warm' }))) : null;
    const voiced = states ? states.filter(s => s?.ready).length : slides.slides.length;
    return { ready: voiced >= Math.min(3, slides.slides.length), slides: true, voiced, lines: slides.slides.length };
  },

  /** A raised hand: Mavae answers about what is on the board, then the class carries on. */
  async 'class.ask'(who, args) {
    const { session, course, lesson, slides } = await this.inClass(who, args.sessionId);
    const position = Math.max(0, Math.min(slides.slides.length - 1, Number(args.slide) || 0));
    const slide = slides.slides[position];
    const said = text(args.question, 4000, 'A question');
    // What has been said in this class (kept with the session, so a reload or another device has it too).
    const kept = Array.isArray(session.state?.talk) ? session.state.talk : [];
    const sent = Array.isArray(args.history) ? args.history.filter(m => m && typeof m.text === 'string').slice(-16) : [];
    const history = kept.length ? kept : sent;
    const answer = await classTalk(this.model, {
      course, lesson, slide, next: slides.slides[position + 1] ?? null, position, total: slides.slides.length,
      said, history, student: who.name, excerpt: await this.courseExcerpt(course, lesson.chapter, 5000)
    });
    const talk = [...history, { role: 'student', text: said.slice(0, 1000), slide: position }, { role: 'assistant', text: String(answer).slice(0, 1500), slide: position }].slice(-30);
    await this.store.updateSession(session.id, { state: { ...session.state, talk, questions: (session.state?.questions ?? 0) + 1 } });
    return { answer };
  },

  /** A lab attempt: the student's code (and what it printed in their browser) or written answer. */
  async 'class.lab'(who, args) {
    const { session, course, lesson, slides } = await this.inClass(who, args.sessionId);
    const index = Number(args.slide);
    const slide = slides.slides[index];
    if (!slide || slide.kind !== 'lab') throw new StudyError(400, 'That slide isn\'t a lab.');
    const labs = { ...(session.state?.labs ?? {}) };
    const attempt = (labs[slide.id]?.attempts ?? 0) + 1;
    const coached = await coachLab(this.model, { course, lesson, slide, attempt,
      code: text(args.code, 20000, 'Your work'), output: String(args.output ?? '').slice(0, 8000), error: String(args.error ?? '').slice(0, 4000) });
    labs[slide.id] = { attempts: attempt, passed: coached.passed || labs[slide.id]?.passed === true };
    await this.store.updateSession(session.id, { state: { ...session.state, labs } });
    return { ...coached, attempt, show_hint: attempt >= 2 ? slide.lab?.hints?.[Math.min(attempt - 2, (slide.lab?.hints?.length ?? 1) - 1)] ?? null : null };
  },

  /** Where the class is (so it can be picked back up). */
  async 'class.progress'(who, args) {
    const { session, slides } = await this.inClass(who, args.sessionId);
    const slide = Math.max(0, Math.min(slides.slides.length - 1, Number(args.slide) || 0));
    await this.store.updateSession(session.id, { state: { ...session.state, slide } });
    return { slide };
  },

  /** The exit ticket at the end of class: marked, mastery updated, then the next lesson (or a gentler re-teach). */
  async 'class.check'(who, args) {
    const { session, course, lesson, slides } = await this.inClass(who, args.sessionId);
    const result = await this.checkUnderstanding(who, course, lesson, slides.exit_ticket, args.answers, 'class.start');
    await this.store.updateSession(session.id, { status: 'done', ended_at: this.now(), state: { ...session.state, score: result.score } });
    // Homework, when the lesson calls for it (and only once the lesson is learned: a re-teach comes first).
    if (result.status === 'done' && slides.homework) {
      const homework = await this.assignHomework(who, course, lesson, slides.homework).catch(error => {
        this.log.warn?.(`Homework not set (${lesson.id}): ${error?.message ?? error}`);
        return null;
      });
      if (homework) {
        result.homework = homework;
        result.next = { ...result.next, say: `${result.next?.say ?? ''} ${homework.say}`.trim() };
      }
    }
    return result;
  },

  async 'quiz.create'(who, args) {
    if (who.kind === 'child' && args.kind === 'test') throw new StudyError(403, 'Ask a grown-up to set a test.');
    const { course } = await this.course(who, args.courseId);
    const wanted = Array.isArray(args.lessonIds) ? new Set(args.lessonIds) : null;
    const lessons = course.lessons.filter(l => !wanted || wanted.has(l.id));
    if (!lessons.length) throw new StudyError(400, 'Pick at least one lesson.');
    const kind = args.kind === 'test' ? 'test' : 'quiz';
    const quiz = await makeQuiz(this.writer, { course, lessons, kind, count: Number(args.count) || (kind === 'test' ? 15 : 8),
      excerpt: await this.courseExcerpt(course, lessons[0].chapter, 8000) });
    const row = { id: randomUUID(), course_id: course.id, lesson_id: lessons.length === 1 ? lessons[0].id : null, kind, title: quiz.title, questions: quiz.questions };
    await this.store.addQuiz(row);
    return { quiz: quizForStudent(row) };
  },

  async 'quiz.get'(who, args) {
    const quiz = await this.store.getQuiz(id(args.quizId, 'Quiz'));
    if (!quiz) throw new StudyError(404, 'I couldn\'t find that quiz.');
    await this.course(who, quiz.course_id);
    return { quiz: quizForStudent(quiz) };
  },

  async 'quiz.submit'(who, args) {
    const quiz = await this.store.getQuiz(id(args.quizId, 'Quiz'));
    if (!quiz) throw new StudyError(404, 'I couldn\'t find that quiz.');
    const { course } = await this.course(who, quiz.course_id);
    const graded = await gradeQuiz(this.model, { course, questions: quiz.questions, answers: args.answers });
    await this.store.addAttempt({ id: randomUUID(), quiz_id: quiz.id, student_email: who.email, answers: args.answers ?? {}, score: graded.score, feedback: graded.results });
    await applyMastery.call(this, course.id, who.email, graded.results);
    return { score: graded.score, results: graded.results.map(r => ({ ...r, answer: quiz.questions.find(q => q.id === r.id)?.answer })) };
  },

  async 'assignment.create'(who, args) {
    if (who.kind === 'child') throw new StudyError(403, 'Assignments are set by a grown-up (or by Mavae in a lesson).');
    const { course } = await this.course(who, args.courseId);
    const wanted = Array.isArray(args.lessonIds) ? new Set(args.lessonIds) : null;
    const lessons = course.lessons.filter(l => !wanted || wanted.has(l.id)).slice(0, 6);
    const made = await makeAssignment(this.model, { course, lessons, request: text(args.request, 1000, 'Request', { optional: true }) });
    const dueAt = args.dueAt && !Number.isNaN(Date.parse(args.dueAt)) ? new Date(args.dueAt).toISOString() : null;
    const row = { id: randomUUID(), course_id: course.id, lesson_id: lessons.length === 1 ? lessons[0].id : null, ...made, due_at: dueAt };
    await this.store.addAssignment(row);
    return { assignment: row };
  },

  /** Hand in work: she grades it straight away and hands it back for review. */
  async 'assignment.submit'(who, args) {
    const assignment = await this.store.getAssignment(id(args.assignmentId, 'Assignment'));
    if (!assignment) throw new StudyError(404, 'I couldn\'t find that assignment.');
    const { course } = await this.course(who, assignment.course_id);
    const body = text(args.body, 200000, 'Your work');
    const submissionId = randomUUID();
    await this.store.addSubmission({ id: submissionId, assignment_id: assignment.id, student_email: who.email, body, file_name: text(args.fileName, 300, 'File', { optional: true }) || null });
    const graded = await gradeSubmission(this.model, { course, assignment, body, student: who.name });
    await this.store.returnSubmission(submissionId, graded.score, graded);
    return { submission: { id: submissionId, status: 'returned', score: graded.score, max: graded.max, feedback: graded } };
  },

  async grades(who, args) {
    const { course } = await this.course(who, args.courseId);
    const student = this.studentFor(who, course, args.email);
    const [attempts, submissions, mastery, cards] = await Promise.all([
      this.store.listAttempts(course.id, student.email), this.store.listSubmissions(course.id, student.email),
      this.store.getMastery(course.id, student.email), this.store.listReportCards(course.id, student.email)
    ]);
    return { student, attempts: attempts.map(({ answers, ...a }) => a), submissions, mastery, report_cards: cards,
      attendance: await this.attendanceFor(course, student.email) };
  },

  async 'report.card'(who, args) {
    const { course } = await this.course(who, args.courseId);
    const student = this.studentFor(who, course, args.email);
    const [attempts, submissions, mastery, progress] = await Promise.all([
      this.store.listAttempts(course.id, student.email), this.store.listSubmissions(course.id, student.email),
      this.store.getMastery(course.id, student.email), this.store.listProgress(course.id, student.email)
    ]);
    const body = await reportCard(this.model, {
      course, student: student.name, lessons: course.lessons, lessonsDone: progress.filter(p => p.status === 'done').length,
      attempts: attempts.filter(a => a.kind !== 'check'), mastery,
      submissions: submissions.map(s => ({ status: s.status, score: s.score, max: s.feedback?.max ?? 100 }))
    });
    const attendance = await this.attendanceFor(course, student.email);
    if (attendance) body.attendance = { classes: attendance.classes, on_time: attendance.on_time, late: attendance.late, minutes_late: attendance.minutes_late };
    const card = { id: randomUUID(), course_id: course.id, student_email: student.email, body };
    await this.store.addReportCard(card);
    return { report_card: { id: card.id, ...body } };
  },

  // -------------------------------------------------------------- stories
  /** "Tell me a story about..." (or a classic by name), a few minutes to an hour. */
  async 'story.start'(who, args) {
    const prompt = text(args.prompt, 4000, 'What the story should be about');
    const minutes = Math.min(60, Math.max(1, Math.round(Number(args.minutes) || 10)));
    const audience = who.kind === 'child' ? 'kids' : args.audience === 'adults' ? 'adults' : 'kids';
    const bible = await planStory(this.model, { prompt, minutes, audience, listener: text(args.listener, 80, 'Listener', { optional: true }) || null });
    const story = {
      id: randomUUID(), household_id: who.householdId, owner_email: who.email, title: bible.title, kind: bible.kind,
      prompt, audience, minutes, bible, material_id: null, parts_total: bible.beats.length
    };
    await this.store.addStory(story);
    const first = await ACTIONS['story.next'].call(this, who, { storyId: story.id, part: 0 }, story);
    // Asked for ahead of time ("get it ready for bedtime"): write and voice it all now.
    if (args.later === true && this.voice) this.prepareAhead(who, story, 0, { all: true });
    return { ...first, later: args.later === true };
  },

  /** Reads a book from the library aloud, chapter by chapter. */
  async 'book.read'(who, args) {
    const material = await this.store.getMaterial(who.householdId, id(args.bookId, 'Book'));
    if (!material) throw new StudyError(404, 'I couldn\'t find that book.');
    if (who.kind === 'child' && material.audience !== 'kids' && material.owner_email !== who.email) throw new StudyError(403, 'That book isn\'t one for kids.');
    const stories = await this.store.listStories(who.householdId);
    const existing = stories.find(s => s.kind === 'book' && s.title === material.title && s.owner_email === who.email);
    let story = existing ? await this.store.getStory(who.householdId, existing.id) : null;
    if (!story || story.material_id !== material.id) {
      const index = [];
      material.chapters.forEach((chapter, c) => passages(chapter.text, BOOK_PASSAGE_WORDS).forEach((_, p) => index.push([c, p])));
      const words = material.chapters.reduce((n, c) => n + c.text.split(/\s+/).length, 0);
      story = {
        id: randomUUID(), household_id: who.householdId, owner_email: who.email, title: material.title.slice(0, 200), kind: 'book',
        prompt: '', audience: material.audience === 'kids' ? 'kids' : 'adults', minutes: Math.min(90, Math.max(1, Math.round(words / 150))),
        bible: { cast: [], passages: index.slice(0, 400), author: material.author }, material_id: material.id, parts_total: Math.min(400, Math.max(1, index.length))
      };
      await this.store.addStory(story);
    }
    let part = Number.isInteger(args.part) ? args.part : await this.store.getPosition(who.householdId, who.email, story.id);
    if (Number.isInteger(args.chapter)) {
      const at = story.bible.passages.findIndex(([c]) => c === args.chapter);
      if (at >= 0) part = at;
    }
    return ACTIONS['story.next'].call(this, who, { storyId: story.id, part }, story);
  },

  /** The next part (or a given part) of a story; remembers where they are. */
  async 'story.next'(who, args, known = null) {
    const story = known ?? await this.storyOf(who, args.storyId);
    let part = Number.isInteger(args.part) ? args.part : (await this.store.getPosition(who.householdId, who.email, story.id)) + 1;
    if (part >= story.parts_total) {
      return { story: this.storyDto(story), done: true, say: story.kind === 'book' ? 'That\'s the end of the book.' : 'The end.' };
    }
    part = Math.max(0, part);
    const made = await this.ensurePart(who, story, part);
    await this.store.setPosition(who.householdId, who.email, story.id, part);
    if (this.voice) this.prepareAhead(who, story, part);
    else this.prefetch(who, story, part + 1);
    return { story: this.storyDto(story), part: { position: part, segments: made.segments }, has_more: part + 1 < story.parts_total };
  },

  /**
   * Is her voice ready? From line `from` of part `part`: how many seconds are voiced in a row,
   * how many are needed to play to the end without stopping, and roughly how long until then.
   */
  async 'story.audio'(who, args) {
    const story = await this.storyOf(who, args.storyId);
    const part = Math.max(0, Math.min(story.parts_total - 1, Number.isInteger(args.part) ? args.part : 0));
    if (!this.voice?.ready) return { can_start: true, ready_seconds: 0, needed_seconds: 0, wait_seconds: 0 };
    const segments = [];
    for (let p = part; p < Math.min(story.parts_total, part + this.partsAhead(story) + 1); p++) {
      const written = await this.store.getPart(story.id, p);
      if (!written) break;
      segments.push(...(p === part ? written.segments.slice(Math.max(0, Number(args.from) || 0)) : written.segments));
    }
    const states = segments.length ? await this.voice.ready(segments) : [];
    if (!states) return { can_start: true, ready_seconds: 0, needed_seconds: 0, wait_seconds: 0 };
    let ready = 0;
    for (const s of states) { if (!s?.ready) break; ready += Number(s.seconds) || 0; }
    const firstReady = Boolean(states[0]?.ready);
    const left = story.minutes * 60 * Math.max(0, story.parts_total - part - (Number(args.from) || 0) / Math.max(1, segments.length)) / story.parts_total;
    const needed = Math.round(Math.min(left, left * Math.max(0, 1 - this.voiceRate) + 20));
    const canStart = firstReady && (ready >= needed || states.length > 0 && states.every(s => s?.ready) && part + 1 >= story.parts_total);
    return { can_start: canStart, ready_seconds: Math.round(ready), needed_seconds: needed,
      wait_seconds: canStart ? 0 : Math.round(Math.max(needed - ready, 5) / this.voiceRate) };
  },

  /** A question in the middle of a story; the place is kept. */
  async 'story.ask'(who, args) {
    const story = await this.storyOf(who, args.storyId);
    const upTo = await this.store.getPosition(who.householdId, who.email, story.id);
    const parts = (await this.store.listParts(story.id)).filter(p => p.position <= upTo);
    const answer = await answerStoryQuestion(this.model, {
      bible: { title: story.title, audience: story.audience }, toldSoFar: parts.map(p => segmentsText(p.segments)).join('\n'),
      question: text(args.question, 1000, 'A question'), listener: who.name
    });
    return { answer, story: this.storyDto(story), position: upTo };
  },

  /** A whole story as saved, for replaying or re-reading. */
  async 'story.get'(who, args) {
    const story = await this.storyOf(who, args.storyId);
    const parts = await this.store.listParts(story.id);
    return { story: this.storyDto(story), parts: parts.map(p => ({ position: p.position, segments: p.segments })),
      position: await this.store.getPosition(who.householdId, who.email, story.id) };
  },

  async 'story.list'(who, args = {}) {
    const stories = (await this.store.listStories(who.householdId))
      .filter(s => who.kind !== 'child' || s.audience === 'kids' || s.owner_email === who.email);
    if (args.voice !== true || !this.voice?.ready) return { stories };
    // How ready her voice is for the most recent stories: 'Ready to play' or a percentage.
    const recent = stories.filter(s => s.kind !== 'book').slice(0, 12);
    const states = await Promise.all(recent.map(async s => {
      const parts = await this.store.listParts(s.id);
      const lines = parts.flatMap(p => p.segments);
      const ready = lines.length ? await this.voice.ready(lines) : [];
      if (!ready) return null;
      const voiced = ready.filter(r => r?.ready).length;
      const percent = Math.floor(100 * (lines.length ? voiced / lines.length : 0) * (parts.length / Math.max(1, s.parts_total)));
      return [s.id, { percent, ready: percent >= 100 }];
    }));
    const voice = Object.fromEntries(states.filter(Boolean));
    return { stories: stories.map(s => (voice[s.id] ? { ...s, voice: voice[s.id] } : s)) };
  },

  /** Lines read aloud outside a story (a lesson): voice them ahead, then check they're ready. */
  async 'audio.prepare'(who, args) {
    const lines = speakableLines(args.segments);
    if (this.voice?.prepare && lines.length) await this.voice.prepare(lines);
    return { queued: lines.length };
  },

  async 'audio.ready'(who, args) {
    const lines = speakableLines(args.segments);
    const states = lines.length && this.voice?.ready ? await this.voice.ready(lines) : null;
    if (!states) return { can_start: true, ready_seconds: 0, needed_seconds: 0, wait_seconds: 0 };
    let ready = 0;
    for (const s of states) { if (!s?.ready) break; ready += Number(s.seconds) || 0; }
    const total = lines.reduce((n, l) => n + l.text.split(/\s+/).length / 2.5, 0);
    const needed = Math.round(Math.min(total, total * Math.max(0, 1 - this.voiceRate) + 10));
    const canStart = Boolean(states[0]?.ready) && (ready >= needed || states.every(s => s?.ready));
    return { can_start: canStart, ready_seconds: Math.round(ready), needed_seconds: needed,
      wait_seconds: canStart ? 0 : Math.round(Math.max(needed - ready, 5) / this.voiceRate) };
  }
};

const LINE_MOOD_SET = new Set(LINE_MOODS);
const MAX_SUBMISSION_BYTES = 25 * 1024 * 1024;
const TEXT_FILE = /\.(txt|md|markdown|csv|tsv|json|ya?ml|xml|html?|css|js|mjs|cjs|ts|tsx|jsx|py|java|c|h|cpp|hpp|cs|go|rs|rb|php|sql|sh|ps1|r|swift|kt|tex|rtf)$/i;

/** The text of a handed-in file. Pictures can't be read yet: she asks for a PDF, Word or text file. */
export async function submissionText(name, bytes) {
  const buf = Buffer.isBuffer(bytes) ? bytes : Buffer.from(bytes ?? []);
  if (!buf.length) throw new StudyError(400, 'That file is empty.');
  if (buf.length > MAX_SUBMISSION_BYTES) throw new StudyError(413, 'That file is too large to hand in (25 MB at most).');
  const lower = String(name).toLowerCase();
  let out = '';
  if (buf.subarray(0, 5).toString('latin1') === '%PDF-' || lower.endsWith('.pdf')) {
    const book = await ingestBook({ name: name || 'work.pdf', bytes: buf }).catch(() => null);
    out = (book?.chapters ?? []).map(c => c.text).join('\n\n');
    if (!out.trim()) throw new StudyError(400, 'I couldn\'t read any text in that PDF (is it a scan?). Hand in a Word or text file, or type it in.');
  } else if (lower.endsWith('.docx') || lower.endsWith('.odt')) {
    let xml = null;
    try {
      const entry = readZip(buf).get(lower.endsWith('.odt') ? 'content.xml' : 'word/document.xml');
      xml = entry ? entry().toString('utf8') : null;
    } catch { xml = null; }
    if (!xml) throw new StudyError(400, 'That document couldn\'t be opened. Save it again as .docx or PDF.');
    // Words can be split across runs, so tags are removed without adding spaces; paragraphs become lines.
    out = decodeEntities(String(xml).replace(/<\/(w:p|text:p|text:h)>/g, '\n').replace(/<(w:tab|text:tab)\b[^>]*\/>/g, '\t')
      .replace(/<(w:br|text:line-break)\b[^>]*\/>/g, '\n').replace(/<[^>]+>/g, ''));
  } else if (lower.endsWith('.doc')) {
    throw new StudyError(400, 'Old .doc files can\'t be read. Save it as .docx or PDF and hand it in again.');
  } else if (/\.(png|jpe?g|gif|webp|heic|bmp|tiff?)$/.test(lower)) {
    throw new StudyError(400, 'I can\'t read pictures of work yet. Hand in a PDF, Word or text file, or type it in.');
  } else if (TEXT_FILE.test(lower) || !buf.subarray(0, 4096).includes(0)) {
    out = buf.toString('utf8');
  } else {
    throw new StudyError(400, 'I can\'t read that kind of file. Hand in a PDF, Word (.docx) or text file.');
  }
  out = out.replace(/\r\n/g, '\n').replace(/\n{3,}/g, '\n\n').trim();
  if (!out) throw new StudyError(400, 'That file has no text in it.');
  return `[Handed in as the file ${String(name || 'work').slice(0, 200)}]\n\n${out.slice(0, 199000)}`;
}

function speakableLines(raw) {
  return (Array.isArray(raw) ? raw : []).slice(0, 150)
    .filter(s => s && typeof s.text === 'string' && s.text.trim())
    .map(s => ({ text: s.text.trim().slice(0, 600), voice: /^[a-z]{2}_[a-z]{2,20}$/.test(s.voice) ? s.voice : undefined,
      mood: LINE_MOOD_SET.has(s.mood) ? s.mood : 'warm' }));
}

async function applyMastery(courseId, email, results) {
  const current = new Map((await this.store.getMastery(courseId, email)).map(m => [m.objective, m.score]));
  const byObjective = new Map();
  for (const r of results) {
    const list = byObjective.get(r.objective) ?? [];
    list.push(r.credit);
    byObjective.set(r.objective, list);
  }
  for (const [objective, credits] of byObjective) {
    let score = current.get(objective);
    for (const c of credits) score = updateMastery(score, c);
    current.set(objective, score);
    await this.store.setMastery(courseId, email, objective.slice(0, 300), score);
  }
  return current;
}

// Readings, discussions, exams, the audit and the certificate (mavae-school.mjs).
Object.assign(ACTIONS, schoolActions({ StudyError }), importActions({ StudyError }));
export const STUDY_ACTIONS = Object.keys(ACTIONS);
export { partsFor };
