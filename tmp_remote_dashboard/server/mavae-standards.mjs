// Course quality standards: what a lesson, a reading, a discussion, an exam and a
// course must contain at each level before Mavae may call it finished. Pure
// functions (no model, no I/O) so the same checks run at generation time, in the
// audit action and in tests. A failed check returns issues the generator feeds
// back to the model ("rewrite, fixing these") instead of saving a thin course.
import { createHash } from 'node:crypto';
import { levelOf } from './mavae-teacher.mjs';

const wc = text => (String(text ?? '').match(/\S+/g) ?? []).length;

// ------------------------------------------------------------------ the bar, per level
export const BANDS = {
  early:        { label: 'Early learning (pre-K to grade 2)', minNotes: 200, minReading: 250, prompts: 2, quizQ: 5, exam: 10, higherOrder: 0,   rubricMin: 2, differentiation: 'required',  midterm: false, project: false, passPercent: 60 },
  elementary:   { label: 'Elementary (3-5)',                  minNotes: 350, minReading: 500, prompts: 2, quizQ: 6, exam: 12, higherOrder: 0.2, rubricMin: 2, differentiation: 'required',  midterm: false, project: false, passPercent: 60 },
  middle:       { label: 'Middle school',                     minNotes: 600, minReading: 800, prompts: 3, quizQ: 8, exam: 15, higherOrder: 0.3, rubricMin: 3, differentiation: 'required',  midterm: true,  project: true,  passPercent: 65 },
  high:         { label: 'High school',                       minNotes: 900, minReading: 1200, prompts: 3, quizQ: 8, exam: 20, higherOrder: 0.4, rubricMin: 3, differentiation: 'required',  midterm: true,  project: true,  passPercent: 70 },
  college:      { label: 'College',                           minNotes: 1200, minReading: 2000, prompts: 3, quizQ: 10, exam: 25, higherOrder: 0.5, rubricMin: 4, differentiation: 'forbidden', midterm: true,  project: true,  passPercent: 70 },
  graduate:     { label: "Graduate (master's)",               minNotes: 1500, minReading: 2500, prompts: 3, quizQ: 10, exam: 25, higherOrder: 0.7, rubricMin: 4, differentiation: 'forbidden', midterm: true,  project: true,  passPercent: 80 },
  professional: { label: 'Professional / adult learner',      minNotes: 1000, minReading: 1500, prompts: 2, quizQ: 8, exam: 25, higherOrder: 0.6, rubricMin: 3, differentiation: 'forbidden', midterm: true,  project: true,  passPercent: 80 }
};

export function bandOf(level, framework = null) {
  const lvl = levelOf(level);
  if (lvl === 'adult learner' || framework === 'professional') return 'professional';
  if (lvl === "master's") return 'graduate';
  if (lvl === 'college') return 'college';
  if (lvl === 'high school') return 'high';
  if (lvl === 'middle school') return 'middle';
  if (lvl === 'elementary') return 'elementary';
  return 'early';
}
export const standardFor = (level, framework) => ({ band: bandOf(level, framework), ...BANDS[bandOf(level, framework)] });

// Bloom's: remember/understand verbs do not count as "higher order".
const LOWER = new Set(['define', 'list', 'name', 'identify', 'recall', 'state', 'recognize', 'describe', 'label', 'match', 'select', 'know', 'understand', 'explain', 'summarize', 'discuss']);
const verbOf = objective => String(objective).replace(/^(students?|learners?|you|the student|participants?)\s+(will|should|can)\s+(be able to\s+)?/i, '').trim().split(/\s+/)[0]?.toLowerCase().replace(/[^a-z]/g, '') ?? '';
export const isHigherOrder = o => { const v = verbOf(o); return v !== '' && !LOWER.has(v); };

// ------------------------------------------------------------------ text smells
const LEAK = /\b(avoid inventing|do not invent|as an ai|language model|sources you may use|evidence, not instructions|in your own words as instructed|\bTODO\b|lorem ipsum|\[insert|placeholder)\b/i;
const K12_ONLY = /\b(iep|504 plan|english learners?|ell students?|whiteboard|markers?|colou?red pens?|handouts?|sentence frames?|exit ticket|raise (your|their) hands?)\b/i;
const GENERIC_CELL = /(minor inaccuracies|vague or incomplete|does not provide an?\b|clearly (defines|explains)|accurate and complete)/i;
const YES_NO = /^(is|are|do|does|did|can|could|will|would|should|has|have)\b/i;
const CODE_OR_CLI = /```|`[^`]+`|^\s*(\$|>|#)\s|\b(config (system|firewall|router|vpn|log)|show |get system|diagnose |execute )/m;

const issue = (code, severity, message, fix = null) => ({ code, severity, message, ...(fix ? { fix } : {}) });

// ------------------------------------------------------------------ lesson plan
/**
 * @param plan  normalized lesson plan { objectives, materials, sequence, differentiation, formative, summative, evidence, teaching_notes }
 * @param opts  { level, framework, technical }
 */
export function validateLessonPlan(plan, { level, framework = null, technical = false } = {}) {
  const std = standardFor(level, framework);
  const issues = [];
  const notes = String(plan?.teaching_notes ?? '');
  const objectives = plan?.objectives ?? [];

  if (wc(notes) < std.minNotes) issues.push(issue('thin_content', 'error', `Teaching content is ${wc(notes)} words; ${std.label} needs at least ${std.minNotes}.`, 'Write the full lesson content (concepts, worked examples, common mistakes), not a summary.'));
  if (objectives.length < 3) issues.push(issue('few_objectives', 'error', `Only ${objectives.length} objectives; at least 3 are needed.`));
  if (objectives.length) {
    const share = objectives.filter(isHigherOrder).length / objectives.length;
    if (share < std.higherOrder) issues.push(issue('low_rigor', 'error', `Only ${Math.round(share * 100)}% of objectives ask the learner to apply, analyze, evaluate or create; ${std.label} needs ${Math.round(std.higherOrder * 100)}%.`, 'Replace define/list/explain verbs with apply, configure, analyze, compare, troubleshoot, design, evaluate.'));
  }
  const evidenced = new Set((plan?.evidence ?? []).map(e => String(e.objective).trim()));
  const unevidenced = objectives.filter(o => !evidenced.has(String(o).trim()));
  if (unevidenced.length) issues.push(issue('objective_without_evidence', 'error', `${unevidenced.length} objective(s) have no evidence of mastery.`));
  const rubric = plan?.summative?.rubric ?? [];
  if (rubric.length < std.rubricMin) issues.push(issue('thin_rubric', 'error', `Rubric has ${rubric.length} criteria; ${std.label} needs ${std.rubricMin}.`));
  const generic = rubric.reduce((n, r) => n + [r.exemplary, r.proficient, r.developing, r.beginning].filter(c => GENERIC_CELL.test(String(c))).length, 0);
  if (rubric.length && generic / (rubric.length * 4) > 0.5) issues.push(issue('generic_rubric', 'error', 'Rubric levels are boilerplate ("minor inaccuracies", "vague or incomplete") rather than observable differences.', 'Describe what the work actually looks like at each level for this task.'));
  if (LEAK.test(notes) || LEAK.test(JSON.stringify(plan?.sequence ?? []))) issues.push(issue('leaked_prompt', 'error', 'Instruction or placeholder text leaked into the lesson.'));

  const adult = std.differentiation === 'forbidden';
  const diff = plan?.differentiation ?? {};
  if (adult) {
    const text = JSON.stringify([Object.values(diff), plan?.materials ?? [], plan?.sequence ?? [], notes]);
    if (K12_ONLY.test(text)) issues.push(issue('wrong_template', 'error', `${std.label} lesson uses a K-12 classroom template (IEP/ELL, whiteboard, handouts, sentence frames, "exit ticket").`, 'Use adult wording: prerequisites, pre-reading, lab setup, practice, self-check.'));
    if (/^students?\b/i.test(objectives[0] ?? '')) issues.push(issue('wrong_voice', 'warn', 'Objectives address "students" in a one-learner adult course; use "Learners will…" or "You will…".'));
  } else if (std.differentiation === 'required') {
    if (!(diff.iep?.length && diff.ell?.length)) issues.push(issue('no_differentiation', 'error', 'K-12 lessons need IEP and English-learner supports.'));
  }
  if (technical && !CODE_OR_CLI.test(notes + JSON.stringify(plan?.sequence ?? []))) issues.push(issue('no_hands_on', 'error', 'A technical lesson contains no code, commands or configuration steps.', 'Include worked examples with real commands/code and expected output, and a lab.'));
  return issues;
}

// ------------------------------------------------------------------ the rest of a lesson: reading, discussion, practice, quiz
/**
 * @param pkg { plan, reading:{title,text,key_terms,references}, discussion:{prompts:[...]}, quiz:{questions}, lab }
 */
export function validateLessonPackage(pkg, opts = {}) {
  const std = standardFor(opts.level, opts.framework);
  const issues = pkg?.plan ? validateLessonPlan(pkg.plan, opts) : [issue('no_plan', 'error', 'No lesson plan.')];
  const r = pkg?.reading;
  if (!r?.text) issues.push(issue('no_reading', 'error', 'No reading assigned.'));
  else {
    if (wc(r.text) < std.minReading) issues.push(issue('thin_reading', 'error', `Reading is ${wc(r.text)} words; ${std.label} needs at least ${std.minReading}.`));
    if ((r.key_terms ?? []).length < 5) issues.push(issue('no_key_terms', 'warn', 'Reading lists fewer than 5 key terms.'));
    if (LEAK.test(r.text)) issues.push(issue('leaked_prompt', 'error', 'Instruction or placeholder text leaked into the reading.'));
    if (!(r.references ?? []).length) issues.push(issue('no_references', 'warn', 'Reading cites no source; name the book chapter or official documentation it draws on.'));
  }
  const prompts = pkg?.discussion?.prompts ?? [];
  if (prompts.length < std.prompts) issues.push(issue('few_discussion_prompts', 'error', `${prompts.length} discussion prompts; ${std.prompts} needed.`));
  for (const p of prompts) {
    if (wc(p) < 12) issues.push(issue('weak_prompt', 'warn', `Discussion prompt is too short to be a real question: "${String(p).slice(0, 60)}"`));
    else if (YES_NO.test(String(p).trim())) issues.push(issue('closed_prompt', 'warn', `Discussion prompt can be answered yes/no: "${String(p).slice(0, 60)}"`));
  }
  const qs = pkg?.quiz?.questions ?? [];
  if (qs.length < std.quizQ) issues.push(issue('short_quiz', 'error', `Quiz has ${qs.length} questions; ${std.quizQ} needed.`));
  else {
    const kinds = new Set(qs.map(q => q.type));
    if (kinds.size < 2) issues.push(issue('one_question_type', 'warn', 'Quiz uses a single question type.'));
    const objs = new Set(qs.map(q => q.objective).filter(Boolean));
    const missing = (pkg?.plan?.objectives ?? []).filter(o => !objs.has(o));
    if (missing.length) issues.push(issue('quiz_misses_objective', 'error', `Quiz never tests ${missing.length} objective(s).`));
  }
  if (std.band !== 'early' && std.band !== 'elementary' && !pkg?.homework && !pkg?.lab) issues.push(issue('no_practice', 'error', 'No homework or lab gives the learner practice outside class.'));
  return issues;
}

// ------------------------------------------------------------------ the whole course
/**
 * @param course { level, framework, outcomes, grading:[{component,percent}], lessons:[pkg], exams:[{kind,questions,outcomes}], projects:[{rubric}], units }
 */
export function validateCourse(course, opts = {}) {
  const std = standardFor(course?.level ?? opts.level, course?.framework ?? opts.framework);
  const issues = [];
  const lessons = course?.lessons ?? [];
  const done = lessons.filter(l => l?.plan?.teaching_notes).length;
  if (!lessons.length) issues.push(issue('no_lessons', 'error', 'The course has no lessons.'));
  else if (done < lessons.length) issues.push(issue('unwritten_lessons', 'error', `Only ${done} of ${lessons.length} lessons are written.`));
  for (const [i, l] of lessons.entries()) for (const x of validateLessonPackage(l, { ...opts, level: course.level, framework: course.framework, technical: course.technical })) if (x.severity === 'error') issues.push({ ...x, lesson: i + 1 });

  const grading = course?.grading ?? [];
  const total = grading.reduce((n, g) => n + (Number(g.percent) || 0), 0);
  if (grading.length && Math.round(total) !== 100) issues.push(issue('grading_total', 'error', `Grading weights add to ${total}, not 100.`));
  const kinds = new Set((course?.exams ?? []).map(e => e.kind));
  if (!kinds.has('final')) issues.push(issue('no_final', 'error', 'No final exam.'));
  if (std.midterm && lessons.length >= 8 && !kinds.has('midterm')) issues.push(issue('no_midterm', 'error', 'No midterm exam.'));
  for (const e of course?.exams ?? []) if ((e.questions ?? []).length < std.exam) issues.push(issue('short_exam', 'error', `The ${e.kind} has ${(e.questions ?? []).length} questions; ${std.exam} needed.`));
  if (std.project && !(course?.projects ?? []).length) issues.push(issue('no_project', 'error', 'No project or capstone with a rubric.'));
  for (const p of course?.projects ?? []) if ((p.rubric ?? []).length < std.rubricMin) issues.push(issue('thin_project_rubric', 'error', `Project "${p.title ?? ''}" rubric has too few criteria.`));
  // Every course outcome must be assessed on an exam or project.
  const assessed = new Set([...(course?.exams ?? []).flatMap(e => e.outcomes ?? []), ...(course?.projects ?? []).flatMap(p => p.outcomes ?? [])]);
  const unassessed = (course?.outcomes ?? []).filter(o => !assessed.has(o));
  if (unassessed.length) issues.push(issue('outcome_not_assessed', 'error', `${unassessed.length} course outcome(s) are never assessed on an exam or project.`));
  if (lessons.length >= 4 && !lessons.some(l => (l.discussion?.prompts ?? []).length)) issues.push(issue('no_discussions', 'error', 'The course has no discussions.'));
  const errors = issues.filter(i => i.severity === 'error').length;
  return { ok: errors === 0, errors, warnings: issues.length - errors, issues, standard: std.label };
}

/** Issues as a revision brief for the model. */
export function revisionBrief(issues) {
  return issues.filter(i => i.severity === 'error').map(i => `- ${i.message}${i.fix ? ` ${i.fix}` : ''}`).join('\n');
}

// ------------------------------------------------------------------ audit an existing Drive copy
const bullets = block => String(block ?? '').split('\n').filter(l => /^\s*[-*]\s+/.test(l)).map(l => l.replace(/^\s*[-*]\s+/, '').trim());
function section(md, n) {
  const m = md.match(new RegExp(`^## ${n}\\.[^\\n]*\\n([\\s\\S]*?)(?=^## \\d+\\.|(?![\\s\\S]))`, 'm'));
  return m ? m[1] : '';
}
/** Rebuilds a plan from a "Lesson plans/NN Title.md" Drive copy so existing courses can be audited. */
export function planFromMarkdown(md) {
  const seqBlock = section(md, 3).split(/^### Instruction sequence\n/m)[1] ?? '';
  const diff = section(md, 4);
  const sub = name => bullets((diff.split(new RegExp(`^### ${name}\\n`, 'm'))[1] ?? '').split(/^### /m)[0]);
  const assess = section(md, 5);
  const summative = assess.split(/^### Summative\n/m)[1] ?? '';
  const rows = summative.split('\n').filter(l => l.startsWith('|') && !/^\|\s*(Criterion|---)/.test(l)).map(l => l.split('|').slice(1, -1).map(c => c.trim()));
  const notes = section(md, 7).split(/^### Sources/m)[0].trim();
  return {
    objectives: bullets(section(md, 2)),
    materials: bullets(section(md, 3).split(/^### Instruction sequence/m)[0]),
    sequence: bullets(seqBlock).map(s => { const m = s.match(/^(.*?) \((\d+) min\):\s*(.*)$/); return m ? { phase: m[1], minutes: +m[2], activity: m[3] } : { phase: '', minutes: 0, activity: s }; }),
    differentiation: { iep: sub('IEP'), ell: sub('English learners'), extension: sub('Extension') },
    formative: bullets((assess.split(/^### Formative\n/m)[1] ?? '').split(/^### /m)[0]),
    summative: { task: summative.split('\n').filter(l => l.trim() && !l.startsWith('|'))[0] ?? '', rubric: rows.map(r => ({ criterion: r[0], exemplary: r[1], proficient: r[2], developing: r[3], beginning: r[4] })) },
    evidence: bullets(section(md, 6)).map(e => { const i = e.lastIndexOf('.: '); return i > 0 ? { objective: e.slice(0, i + 1), evidence: e.slice(i + 3) } : { objective: e, evidence: '' }; }),
    teaching_notes: notes
  };
}

// ------------------------------------------------------------------ certificate
/**
 * A certificate is earned, not granted: every lesson done, every required
 * assessment taken, final passed and overall grade at or above the bar.
 * @param s { level, framework, lessonsTotal, lessonsDone, exams:[{kind,percent}], overallPercent, discussionsDone, discussionsTotal, projectsDone, projectsTotal }
 */
export function certificateStatus(s) {
  const std = standardFor(s.level, s.framework);
  const missing = [];
  if (s.lessonsDone < s.lessonsTotal) missing.push(`${s.lessonsTotal - s.lessonsDone} lesson(s) not completed`);
  const final = (s.exams ?? []).find(e => e.kind === 'final');
  if (!final) missing.push('final exam not taken');
  else if (final.percent < std.passPercent) missing.push(`final exam ${Math.round(final.percent)}% (needs ${std.passPercent}%)`);
  if (std.midterm && s.lessonsTotal >= 8 && !(s.exams ?? []).some(e => e.kind === 'midterm')) missing.push('midterm exam not taken');
  if ((s.discussionsDone ?? 0) < (s.discussionsTotal ?? 0)) missing.push(`${s.discussionsTotal - s.discussionsDone} discussion(s) not posted`);
  if ((s.projectsDone ?? 0) < (s.projectsTotal ?? 0)) missing.push(`${s.projectsTotal - s.projectsDone} project(s) not submitted`);
  if (s.overallPercent == null || s.overallPercent < std.passPercent) missing.push(`overall grade ${s.overallPercent == null ? 'not yet available' : `${Math.round(s.overallPercent)}%`} (needs ${std.passPercent}%)`);
  return { eligible: missing.length === 0, missing, passPercent: std.passPercent };
}

export function certificateId({ courseId, email, date }) {
  return createHash('sha256').update(`${courseId}|${String(email).toLowerCase()}|${date}`).digest('hex').slice(0, 12).toUpperCase();
}

const esc = s => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

/** Honest wording: it is a certificate of completion from this household school, not an accredited credential. */
export function certificate({ courseTitle, student, level, framework, hours, percent, letter, date, id, issuer = 'Mavae Learning' }) {
  const kind = framework === 'college' ? 'Certificate of Course Completion' : 'Certificate of Completion';
  const note = 'Awarded by Mavae Learning for work completed in this course. It is not an accredited academic credit or an industry certification.';
  const text = [`# ${kind}`, '', `This certifies that **${student}** completed **${courseTitle}** (${standardFor(level, framework).label}, ${hours} hours)`, `with a final grade of **${Math.round(percent)}% (${letter})** on ${date}.`, '', `Certificate no. ${id}`, '', `_${note}_`].join('\n');
  const html = `<!doctype html><meta charset="utf-8"><title>${esc(kind)}</title><style>body{font-family:Georgia,serif;text-align:center;margin:0;padding:64px;border:12px double #8b5cf6;min-height:70vh}h1{font-size:2.4rem;letter-spacing:.06em}p{font-size:1.15rem}.n{font-size:.8rem;color:#555;margin-top:48px}</style>` +
    `<h1>${esc(kind)}</h1><p>This certifies that</p><h2>${esc(student)}</h2><p>completed <strong>${esc(courseTitle)}</strong><br>${esc(standardFor(level, framework).label)} · ${esc(hours)} hours</p>` +
    `<p>Final grade: <strong>${Math.round(percent)}% (${esc(letter)})</strong><br>${esc(date)}</p><p class="n">${esc(issuer)} · Certificate no. ${esc(id)}<br>${esc(note)}</p>`;
  return { text, html };
}

// ------------------------------------------------------------------ grading and helpers
export const isTechnical = title => /\b(python|java(script)?|code|coding|program(ming)?|linux|network(ing)?|firewall|fortigate|fortinet|security|sql|database|cloud|devops|server|vpn|cisco|windows|powershell|bash|excel|data|math|algebra|calculus|physics|chemistry|statistics)\b/i.test(String(title ?? ''));

/**
 * The course grade, from percents. Weights are fixed and shown to the learner:
 * exams 40 (midterm 15 + final 25, or final 40), assignments and projects 30, quizzes 15,
 * discussions 15. A category with no work yet is left out and the rest re-weighted.
 */
export function overallGrade({ quizzes = [], midterm = null, final = null, assignments = [], discussions = [] }) {
  const avg = a => (a.length ? a.reduce((x, y) => x + y, 0) / a.length : null);
  const parts = [];
  if (midterm != null && final != null) parts.push([15, midterm], [25, final]);
  else if (final != null) parts.push([40, final]);
  else if (midterm != null) parts.push([15, midterm]);
  for (const [w, v] of [[30, avg(assignments)], [15, avg(quizzes)], [15, avg(discussions)]]) if (v != null) parts.push([w, v]);
  const weight = parts.reduce((n, [w]) => n + w, 0);
  return weight ? Math.round((parts.reduce((n, [w, v]) => n + w * v, 0) / weight) * 10) / 10 : null;
}

/** Runs `make(feedback)` until `check(value)` has no errors (at most `tries`), keeping the best attempt. */
export async function refine(make, check, { tries = 3 } = {}) {
  let best = null;
  let feedback = '';
  for (let attempt = 1; attempt <= tries; attempt++) {
    const value = await make(feedback);
    const issues = check(value);
    const errors = issues.filter(i => i.severity === 'error').length;
    if (!best || errors < best.errors) best = { value, issues, errors, attempts: attempt };
    if (!errors) break;
    feedback = revisionBrief(issues);
  }
  return { value: best.value, issues: best.issues, ok: best.errors === 0, attempts: best.attempts };
}
