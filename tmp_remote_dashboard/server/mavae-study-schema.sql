-- Mavae the teacher and storyteller: courses, books, lessons, quizzes,
-- assignments, grades, mastery, report cards and her stories.
-- Apply as the schema owner (the web deploy does this):
--   psql -v ON_ERROR_STOP=1 -f server/mavae-study-schema.sql
-- then verify from the API container: node server/verify-mavae-study-schema.mjs
-- People are "household + email", like Mavae in Drive (a TV profile is
-- tv-profile-<n>@tv.invalid). Additive and safe to run again.
BEGIN;

CREATE TABLE IF NOT EXISTS millitop_tv.study_schema (
  version integer PRIMARY KEY,
  applied_at timestamptz NOT NULL DEFAULT now()
);

-- Books and documents she teaches or reads from (EPUB, PDF, pasted text).
CREATE TABLE IF NOT EXISTS millitop_tv.study_materials (
  id uuid PRIMARY KEY,
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  owner_email text NOT NULL CHECK (owner_email = lower(owner_email) AND length(owner_email) BETWEEN 3 AND 320),
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 300),
  author text CHECK (author IS NULL OR length(author) <= 300),
  kind text NOT NULL CHECK (kind IN ('epub', 'pdf', 'text')),
  audience text NOT NULL DEFAULT 'all' CHECK (audience IN ('kids', 'all')),
  chapters jsonb NOT NULL DEFAULT '[]'::jsonb,
  chars integer NOT NULL DEFAULT 0 CHECK (chars >= 0),
  drive_path text CHECK (drive_path IS NULL OR length(drive_path) <= 1000),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS study_materials_owner ON millitop_tv.study_materials(household_id, owner_email, created_at DESC);

CREATE TABLE IF NOT EXISTS millitop_tv.study_courses (
  id uuid PRIMARY KEY,
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  owner_email text NOT NULL CHECK (owner_email = lower(owner_email) AND length(owner_email) BETWEEN 3 AND 320),
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  subject text NOT NULL CHECK (length(subject) BETWEEN 1 AND 300),
  level text NOT NULL CHECK (length(level) BETWEEN 1 AND 80),
  description text NOT NULL DEFAULT '' CHECK (length(description) <= 4000),
  syllabus jsonb NOT NULL DEFAULT '{}'::jsonb,
  material_id uuid REFERENCES millitop_tv.study_materials(id) ON DELETE SET NULL,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'archived')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS study_courses_household ON millitop_tv.study_courses(household_id, updated_at DESC);

CREATE TABLE IF NOT EXISTS millitop_tv.study_enrolments (
  course_id uuid NOT NULL REFERENCES millitop_tv.study_courses(id) ON DELETE CASCADE,
  student_email text NOT NULL CHECK (student_email = lower(student_email) AND length(student_email) BETWEEN 3 AND 320),
  student_name text NOT NULL DEFAULT '' CHECK (length(student_name) <= 120),
  enrolled_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (course_id, student_email)
);
CREATE INDEX IF NOT EXISTS study_enrolments_student ON millitop_tv.study_enrolments(student_email);

CREATE TABLE IF NOT EXISTS millitop_tv.study_lessons (
  id uuid PRIMARY KEY,
  course_id uuid NOT NULL REFERENCES millitop_tv.study_courses(id) ON DELETE CASCADE,
  position integer NOT NULL CHECK (position >= 0),
  unit text NOT NULL DEFAULT '' CHECK (length(unit) <= 200),
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  objectives jsonb NOT NULL DEFAULT '[]'::jsonb,
  chapter integer,
  content jsonb,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (course_id, position)
);

-- Where each student is in each lesson, and how fast she should go.
CREATE TABLE IF NOT EXISTS millitop_tv.study_lesson_progress (
  lesson_id uuid NOT NULL REFERENCES millitop_tv.study_lessons(id) ON DELETE CASCADE,
  student_email text NOT NULL CHECK (student_email = lower(student_email) AND length(student_email) BETWEEN 3 AND 320),
  status text NOT NULL DEFAULT 'started' CHECK (status IN ('started', 'reteach', 'done')),
  pace text NOT NULL DEFAULT 'steady' CHECK (pace IN ('gentle', 'steady', 'stretch')),
  questions integer NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (lesson_id, student_email)
);

CREATE TABLE IF NOT EXISTS millitop_tv.study_quizzes (
  id uuid PRIMARY KEY,
  course_id uuid NOT NULL REFERENCES millitop_tv.study_courses(id) ON DELETE CASCADE,
  lesson_id uuid REFERENCES millitop_tv.study_lessons(id) ON DELETE SET NULL,
  kind text NOT NULL CHECK (kind IN ('quiz', 'test', 'check')),
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  questions jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS millitop_tv.study_attempts (
  id uuid PRIMARY KEY,
  quiz_id uuid NOT NULL REFERENCES millitop_tv.study_quizzes(id) ON DELETE CASCADE,
  student_email text NOT NULL CHECK (student_email = lower(student_email) AND length(student_email) BETWEEN 3 AND 320),
  answers jsonb NOT NULL,
  score real NOT NULL CHECK (score BETWEEN 0 AND 100),
  feedback jsonb NOT NULL DEFAULT '[]'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS study_attempts_student ON millitop_tv.study_attempts(student_email, created_at DESC);

CREATE TABLE IF NOT EXISTS millitop_tv.study_assignments (
  id uuid PRIMARY KEY,
  course_id uuid NOT NULL REFERENCES millitop_tv.study_courses(id) ON DELETE CASCADE,
  lesson_id uuid REFERENCES millitop_tv.study_lessons(id) ON DELETE SET NULL,
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  instructions text NOT NULL CHECK (length(instructions) BETWEEN 1 AND 8000),
  rubric jsonb NOT NULL DEFAULT '[]'::jsonb,
  points integer NOT NULL DEFAULT 100 CHECK (points BETWEEN 1 AND 1000),
  due_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS millitop_tv.study_submissions (
  id uuid PRIMARY KEY,
  assignment_id uuid NOT NULL REFERENCES millitop_tv.study_assignments(id) ON DELETE CASCADE,
  student_email text NOT NULL CHECK (student_email = lower(student_email) AND length(student_email) BETWEEN 3 AND 320),
  body text NOT NULL CHECK (length(body) BETWEEN 1 AND 200000),
  file_name text CHECK (file_name IS NULL OR length(file_name) <= 300),
  status text NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted', 'returned')),
  score real CHECK (score IS NULL OR score >= 0),
  feedback jsonb,
  submitted_at timestamptz NOT NULL DEFAULT now(),
  returned_at timestamptz
);
CREATE INDEX IF NOT EXISTS study_submissions_assignment ON millitop_tv.study_submissions(assignment_id, student_email, submitted_at DESC);

-- How well each student has each objective (0..1), updated from their answers.
CREATE TABLE IF NOT EXISTS millitop_tv.study_mastery (
  course_id uuid NOT NULL REFERENCES millitop_tv.study_courses(id) ON DELETE CASCADE,
  student_email text NOT NULL CHECK (student_email = lower(student_email) AND length(student_email) BETWEEN 3 AND 320),
  objective text NOT NULL CHECK (length(objective) BETWEEN 1 AND 300),
  score real NOT NULL CHECK (score BETWEEN 0 AND 1),
  evidence integer NOT NULL DEFAULT 0,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (course_id, student_email, objective)
);

CREATE TABLE IF NOT EXISTS millitop_tv.study_report_cards (
  id uuid PRIMARY KEY,
  course_id uuid NOT NULL REFERENCES millitop_tv.study_courses(id) ON DELETE CASCADE,
  student_email text NOT NULL CHECK (student_email = lower(student_email) AND length(student_email) BETWEEN 3 AND 320),
  body jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Her stories: originals, retold classics and books she reads aloud.
CREATE TABLE IF NOT EXISTS millitop_tv.mavae_stories (
  id uuid PRIMARY KEY,
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  owner_email text NOT NULL CHECK (owner_email = lower(owner_email) AND length(owner_email) BETWEEN 3 AND 320),
  title text NOT NULL CHECK (length(title) BETWEEN 1 AND 200),
  kind text NOT NULL CHECK (kind IN ('original', 'classic', 'book')),
  prompt text NOT NULL DEFAULT '' CHECK (length(prompt) <= 4000),
  audience text NOT NULL DEFAULT 'kids' CHECK (length(audience) <= 40),
  minutes integer NOT NULL DEFAULT 10 CHECK (minutes BETWEEN 1 AND 90),
  bible jsonb NOT NULL DEFAULT '{}'::jsonb,
  material_id uuid REFERENCES millitop_tv.study_materials(id) ON DELETE SET NULL,
  parts_total integer NOT NULL DEFAULT 1 CHECK (parts_total BETWEEN 1 AND 400),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS mavae_stories_household ON millitop_tv.mavae_stories(household_id, created_at DESC);

CREATE TABLE IF NOT EXISTS millitop_tv.mavae_story_parts (
  story_id uuid NOT NULL REFERENCES millitop_tv.mavae_stories(id) ON DELETE CASCADE,
  position integer NOT NULL CHECK (position >= 0),
  segments jsonb NOT NULL,
  summary text NOT NULL DEFAULT '' CHECK (length(summary) <= 2000),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (story_id, position)
);

CREATE TABLE IF NOT EXISTS millitop_tv.mavae_reading_positions (
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  email text NOT NULL CHECK (email = lower(email) AND length(email) BETWEEN 3 AND 320),
  story_id uuid NOT NULL REFERENCES millitop_tv.mavae_stories(id) ON DELETE CASCADE,
  part integer NOT NULL DEFAULT 0 CHECK (part >= 0),
  segment integer NOT NULL DEFAULT 0 CHECK (segment >= 0),
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (household_id, email, story_id)
);

-- Live classes: one row each time a student attends a lesson (attendance, lateness, where they are).
CREATE TABLE IF NOT EXISTS millitop_tv.study_sessions (
  id uuid PRIMARY KEY,
  course_id uuid NOT NULL REFERENCES millitop_tv.study_courses(id) ON DELETE CASCADE,
  lesson_id uuid NOT NULL REFERENCES millitop_tv.study_lessons(id) ON DELETE CASCADE,
  student_email text NOT NULL CHECK (student_email = lower(student_email) AND length(student_email) BETWEEN 3 AND 320),
  scheduled_for timestamptz,
  started_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz,
  late_minutes integer CHECK (late_minutes IS NULL OR late_minutes >= 0),
  status text NOT NULL DEFAULT 'in_class' CHECK (status IN ('in_class', 'done')),
  state jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE INDEX IF NOT EXISTS study_sessions_student ON millitop_tv.study_sessions(course_id, student_email, started_at DESC);

DO $$
DECLARE t text; r text;
BEGIN
  FOREACH t IN ARRAY ARRAY['study_schema', 'study_materials', 'study_courses', 'study_enrolments', 'study_lessons',
    'study_lesson_progress', 'study_quizzes', 'study_attempts', 'study_assignments', 'study_submissions',
    'study_mastery', 'study_report_cards', 'mavae_stories', 'mavae_story_parts', 'mavae_reading_positions', 'study_sessions'] LOOP
    EXECUTE format('ALTER TABLE millitop_tv.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON millitop_tv.%I FROM PUBLIC', t);
    FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
      IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
        EXECUTE format('REVOKE ALL ON millitop_tv.%I FROM %I', t, r);
      END IF;
    END LOOP;
    EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.%I TO "millitop_tv_api"', t);
    EXECUTE format('DROP POLICY IF EXISTS backend_access ON millitop_tv.%I', t);
    EXECUTE format('CREATE POLICY backend_access ON millitop_tv.%I FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true)', t);
  END LOOP;
END $$;

INSERT INTO millitop_tv.study_schema(version) VALUES (1) ON CONFLICT (version) DO NOTHING;
COMMIT;
