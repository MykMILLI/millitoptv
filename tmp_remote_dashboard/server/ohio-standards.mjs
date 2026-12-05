// Ohio Learning Standards: a verified catalog Mavae aligns K-12 lessons to.
//
// Codes and wording come only from the official Ohio Department of Education
// and Workforce documents, extracted into data/ohio-standards/<subject>.json:
//   { subject, title, year, url, standards: [{ code, grade, course?, strand?, text }] }
// Mavae is shown the standards for the grade and subject and may only cite
// codes from that list; anything else she writes is dropped (never invented).
import { readdirSync, readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const SUBJECTS = {
  math: 'Mathematics',
  ela: 'English Language Arts',
  science: 'Science',
  social: 'Social Studies',
  financial: 'Financial Literacy',
  arts: 'Fine Arts',
  health: 'Health',
  pe: 'Physical Education',
  cs: 'Computer Science',
  languages: 'World Languages'
};

// Ohio's 20-credit diploma (Ohio Revised Code 3313.603).
export const OHIO_DIPLOMA = [
  { area: 'English language arts', credits: 4 },
  { area: 'Mathematics', credits: 4, note: 'including Algebra 2 or an equivalent' },
  { area: 'Science', credits: 3 },
  { area: 'Social studies', credits: 3 },
  { area: 'Health', credits: 0.5 },
  { area: 'Physical education', credits: 0.5 },
  { area: 'Electives', credits: 5, note: 'with financial literacy and fine arts where they apply' }
];
export const DIPLOMA_AREA = {
  math: 'Mathematics', ela: 'English language arts', science: 'Science', social: 'Social studies',
  health: 'Health', pe: 'Physical education', financial: 'Electives', arts: 'Electives', cs: 'Electives', languages: 'Electives'
};

const SUBJECT_WORDS = [
  ['financial', /\b(financial literacy|personal finance|money management|budget(ing)?|saving and investing|credit scores?)\b/i],
  ['cs', /\b(computer science|coding|programming|python|javascript|java\b|scratch|algorithms?|cyber ?security|data science)\b/i],
  ['math', /\b(math(ematics)?|arithmetic|algebra|geometry|trigonometry|pre-?calculus|calculus|statistics|fractions?|decimals?|multiplication|division|addition|subtraction|numbers?|counting)\b/i],
  ['ela', /\b(english|reading|writing|phonics|spelling|grammar|literature|poetry|composition|language arts|vocabulary|essays?)\b/i],
  ['science', /\b(science|biology|chemistry|physics|earth|space|astronomy|ecology|life science|physical science|anatomy|environmental)\b/i],
  ['social', /\b(social studies|history|government|civics|geography|economics|american history|world history|citizenship)\b/i],
  ['arts', /\b(art|arts|music|drawing|painting|theat(er|re)|drama|dance|visual arts|media arts)\b/i],
  ['health', /\b(health|nutrition|wellness|hygiene|first aid)\b/i],
  ['pe', /\b(physical education|\bpe\b|gym|fitness|sports skills)\b/i],
  ['languages', /\b(spanish|french|german|chinese|mandarin|japanese|latin|arabic|italian|american sign language|world languages?)\b/i]
];

/** Which Ohio subject a course is about (null when it fits none). */
export function subjectOf(text) {
  const t = String(text ?? '');
  for (const [key, rx] of SUBJECT_WORDS) if (rx.test(t)) return key;
  return null;
}

// Ohio's high school courses as the standards documents name them (most specific first).
const HS_COURSES = [
  [/algebra ?(2|ii)\b/i, 'Algebra 2'], [/algebra( ?(1|i))?\b/i, 'Algebra 1'], [/\bmath(ematics)? ?(3|iii)\b/i, 'Math 3'],
  [/\bmath(ematics)? ?(2|ii)\b/i, 'Math 2'], [/\bmath(ematics)? ?(1|i)\b/i, 'Math 1'], [/geometry/i, 'Geometry'],
  [/statistics|probability/i, 'Statistics and Probability'], [/data science/i, 'Data Science Foundations'],
  [/quantitative reasoning/i, 'Advanced Quantitative Reasoning'], [/discrete math/i, 'Discrete Math/Computer Science'],
  [/biology/i, 'Biology'], [/chemistry/i, 'Chemistry'], [/physics/i, 'Physics'], [/physical science/i, 'Physical Science'],
  [/environmental/i, 'Environmental Science'], [/geology/i, 'Physical Geology'], [/anatomy|physiology/i, 'Human Anatomy and Physiology'],
  [/american government|civics/i, 'American Government'], [/american history|u\.?s\.? history/i, 'American History'],
  [/world history/i, 'Modern World History'], [/world geography/i, 'World Geography'], [/contemporary world/i, 'Contemporary World Issues'],
  [/economics|personal finance|financial literacy/i, 'Economics and Financial Literacy']
];

/**
 * The Ohio grade a course is for: 'K', '1'..'12', or 'HS' (high school course);
 * null when it isn't K-12. `course` names a high school course when one is named.
 */
export function gradeOf(level, subject = '') {
  const text = `${level ?? ''} ${subject ?? ''}`.toLowerCase();
  if (/pre-?k|preschool/.test(text)) return { grade: 'PK', course: null };
  if (/\bkinder|\bgrade k\b|\bk\b grade/.test(text)) return { grade: 'K', course: null };
  const n = /\b(?:grade\s*(\d{1,2})|(\d{1,2})(?:st|nd|rd|th)\s*grade)\b/.exec(text);
  const course = HS_COURSES.find(([rx]) => rx.test(text))?.[1] ?? null;
  if (n) {
    const g = Number(n[1] ?? n[2]);
    if (g >= 1 && g <= 12) return { grade: String(g), course: g >= 9 ? course : null };
  }
  if (/high school|\bteen/.test(text) || course) return { grade: 'HS', course };
  if (/middle school/.test(text)) return { grade: '6', course: null };
  if (/elementary/.test(text)) return { grade: '3', course: null };
  return null;
}

const HERE = dirname(fileURLToPath(import.meta.url));

export class OhioStandards {
  /** documents: [{ subject, title, year, url, standards }] (normally read from data/ohio-standards). */
  constructor(documents = OhioStandards.read()) {
    this.documents = new Map(documents.map(d => [d.subject, d]));
    this.byCode = new Map();
    for (const d of documents) for (const s of d.standards) this.byCode.set(s.code, { ...s, subject: d.subject });
  }

  static read(dir = join(HERE, 'data', 'ohio-standards')) {
    let names = [];
    try { names = readdirSync(dir).filter(n => n.endsWith('.json')); } catch { return []; }
    return names.map(n => JSON.parse(readFileSync(join(dir, n), 'utf8')))
      .filter(d => d?.subject && Array.isArray(d.standards));
  }

  has(subject) { return this.documents.has(subject); }
  get(code) { return this.byCode.get(String(code ?? '').trim()) ?? null; }

  /** Where a subject's standards come from, for citing. */
  source(subject) {
    const d = this.documents.get(subject);
    return d ? { title: d.title, year: d.year, url: d.url } : null;
  }

  /**
   * The standards for a grade (and high school course, if named). High school
   * standards without a course are all of the grade band 'HS' (and 9-12).
   */
  standardsFor(subject, { grade, course = null } = {}) {
    const d = this.documents.get(subject);
    if (!d || !grade) return [];
    const hs = grade === 'HS' || Number(grade) >= 9;
    const inGrade = s => {
      const grades = Array.isArray(s.grades) ? s.grades : [s.grade];
      if (grades.includes(grade)) return true;
      return hs && grades.some(g => g === 'HS' || Number(g) >= 9);
    };
    let list = d.standards.filter(inGrade);
    if (hs && course) {
      const forCourse = list.filter(s => (s.courses ?? []).includes(course));
      if (forCourse.length) list = forCourse;
    }
    return list;
  }

  /** Keeps only real codes from `codes` that are in `allowed` (or anywhere in the catalog). */
  valid(codes, allowed = null) {
    const ok = allowed ? new Set(allowed.map(s => s.code)) : null;
    const out = [];
    for (const c of Array.isArray(codes) ? codes : []) {
      const code = String(c ?? '').trim();
      if (!code || out.includes(code)) continue;
      if (ok ? ok.has(code) : this.byCode.has(code)) out.push(code);
    }
    return out;
  }
}
