-- MILLITOP TV household sign-in (email + password through Supabase Auth).
-- Additive only: new tables; existing households/devices/pairing tables are
-- not altered. Safe to re-run.
CREATE TABLE IF NOT EXISTS millitop_tv.account_schema (
  version integer PRIMARY KEY,
  installed_at timestamptz NOT NULL DEFAULT now()
);

-- People who may sign in to a household. One owner per household.
CREATE TABLE IF NOT EXISTS millitop_tv.household_members (
  id uuid PRIMARY KEY,
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  email text NOT NULL CHECK (email = lower(email) AND length(email) BETWEEN 3 AND 320),
  display_name text CHECK (display_name IS NULL OR length(display_name) BETWEEN 1 AND 80),
  role text NOT NULL CHECK (role IN ('owner', 'member')),
  user_id uuid,
  invited_by_user uuid,
  invited_by_admin uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  accepted_at timestamptz,
  removed_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS household_members_active_email
  ON millitop_tv.household_members (household_id, email) WHERE removed_at IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS household_members_one_owner
  ON millitop_tv.household_members (household_id) WHERE role = 'owner' AND removed_at IS NULL;
CREATE INDEX IF NOT EXISTS household_members_user
  ON millitop_tv.household_members (user_id) WHERE removed_at IS NULL;

-- One-time links: invites (set a password and join) and password resets.
CREATE TABLE IF NOT EXISTS millitop_tv.household_invites (
  id uuid PRIMARY KEY,
  member_id uuid NOT NULL REFERENCES millitop_tv.household_members(id),
  kind text NOT NULL DEFAULT 'invite' CHECK (kind IN ('invite', 'reset')),
  token_hash text NOT NULL UNIQUE,
  invited_by_name text,
  expires_at timestamptz NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  accepted_at timestamptz,
  revoked_at timestamptz,
  email_sent boolean NOT NULL DEFAULT false,
  email_error text
);
CREATE INDEX IF NOT EXISTS household_invites_member ON millitop_tv.household_invites (member_id);

-- Which member signed in on a device (devices set up with a pairing code
-- have no row here).
CREATE TABLE IF NOT EXISTS millitop_tv.device_sign_ins (
  device_id uuid PRIMARY KEY REFERENCES millitop_tv.devices(id),
  member_id uuid NOT NULL REFERENCES millitop_tv.household_members(id),
  signed_in_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS device_sign_ins_member ON millitop_tv.device_sign_ins (member_id);

-- Dashboard-managed settings (SMTP); the password is stored encrypted.
CREATE TABLE IF NOT EXISTS millitop_tv.account_settings (
  key text PRIMARY KEY CHECK (key IN ('smtp')),
  value jsonb NOT NULL DEFAULT '{}'::jsonb,
  secret_ct text,
  updated_at timestamptz NOT NULL DEFAULT now(),
  updated_by uuid
);

ALTER TABLE millitop_tv.account_schema ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.household_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.household_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.device_sign_ins ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.account_settings ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON millitop_tv.account_schema, millitop_tv.household_members, millitop_tv.household_invites,
  millitop_tv.device_sign_ins, millitop_tv.account_settings FROM PUBLIC;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('REVOKE ALL ON millitop_tv.account_schema, millitop_tv.household_members, millitop_tv.household_invites, millitop_tv.device_sign_ins, millitop_tv.account_settings FROM %I', r);
    END IF;
  END LOOP;
END $$;

-- The dashboard connects as millitop_tv_api.
GRANT SELECT ON millitop_tv.account_schema TO "millitop_tv_api";
GRANT SELECT, INSERT, UPDATE ON millitop_tv.household_members, millitop_tv.household_invites,
  millitop_tv.account_settings TO "millitop_tv_api";
GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.device_sign_ins TO "millitop_tv_api";

-- Row-level security is on: let the dashboard's role use every row (same as
-- the DVR tables).
DROP POLICY IF EXISTS backend_access ON millitop_tv.account_schema;
CREATE POLICY backend_access ON millitop_tv.account_schema FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS backend_access ON millitop_tv.household_members;
CREATE POLICY backend_access ON millitop_tv.household_members FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS backend_access ON millitop_tv.household_invites;
CREATE POLICY backend_access ON millitop_tv.household_invites FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS backend_access ON millitop_tv.device_sign_ins;
CREATE POLICY backend_access ON millitop_tv.device_sign_ins FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS backend_access ON millitop_tv.account_settings;
CREATE POLICY backend_access ON millitop_tv.account_settings FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);

INSERT INTO millitop_tv.account_schema (version) VALUES (1) ON CONFLICT DO NOTHING;

-- Mavae's lessons: what each household teaches her (MILLITOP TV and Home Hub).
-- Trainers' lessons are active at once; everyone else's wait as 'pending'.
CREATE TABLE IF NOT EXISTS millitop_tv.mavae_lessons (
  id bigserial PRIMARY KEY,
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'active', 'rejected')),
  source text NOT NULL DEFAULT 'taught' CHECK (source IN ('taught', 'noticed', 'admin')),
  app text NOT NULL DEFAULT 'both' CHECK (app IN ('tv', 'hub', 'both')),
  lesson text NOT NULL CHECK (length(lesson) BETWEEN 1 AND 500),
  trigger_text text CHECK (trigger_text IS NULL OR length(trigger_text) <= 200),
  phrase text CHECK (phrase IS NULL OR length(phrase) BETWEEN 1 AND 80),
  means text CHECK (means IS NULL OR length(means) BETWEEN 1 AND 200),
  example text CHECK (example IS NULL OR length(example) <= 1500),
  taught_by_email text,
  taught_by_name text,
  uses integer NOT NULL DEFAULT 0,
  last_used_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  reviewed_by text,
  reviewed_at timestamptz,
  notified_at timestamptz
);
CREATE INDEX IF NOT EXISTS mavae_lessons_household ON millitop_tv.mavae_lessons (household_id, status);

-- People (besides the account owner) whose corrections teach Mavae directly.
CREATE TABLE IF NOT EXISTS millitop_tv.mavae_trainers (
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  email text NOT NULL CHECK (email = lower(email) AND length(email) BETWEEN 3 AND 320),
  added_by text,
  added_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (household_id, email)
);

ALTER TABLE millitop_tv.mavae_lessons ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.mavae_trainers ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON millitop_tv.mavae_lessons, millitop_tv.mavae_trainers FROM PUBLIC;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('REVOKE ALL ON millitop_tv.mavae_lessons, millitop_tv.mavae_trainers FROM %I', r);
    END IF;
  END LOOP;
END $$;
GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.mavae_lessons, millitop_tv.mavae_trainers TO "millitop_tv_api";
GRANT USAGE, SELECT ON SEQUENCE millitop_tv.mavae_lessons_id_seq TO "millitop_tv_api";
DROP POLICY IF EXISTS backend_access ON millitop_tv.mavae_lessons;
CREATE POLICY backend_access ON millitop_tv.mavae_lessons FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
DROP POLICY IF EXISTS backend_access ON millitop_tv.mavae_trainers;
CREATE POLICY backend_access ON millitop_tv.mavae_trainers FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
INSERT INTO millitop_tv.account_schema (version) VALUES (2) ON CONFLICT DO NOTHING;

-- Per-household features. Home Hub is off unless an admin turns it on.
CREATE TABLE IF NOT EXISTS millitop_tv.household_features (
  household_id uuid PRIMARY KEY REFERENCES millitop_tv.households(id),
  homehub_enabled boolean NOT NULL DEFAULT false,
  updated_by text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE millitop_tv.household_features ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON millitop_tv.household_features FROM PUBLIC;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('REVOKE ALL ON millitop_tv.household_features FROM %I', r);
    END IF;
  END LOOP;
END $$;
GRANT SELECT, INSERT, UPDATE ON millitop_tv.household_features TO "millitop_tv_api";
DROP POLICY IF EXISTS backend_access ON millitop_tv.household_features;
CREATE POLICY backend_access ON millitop_tv.household_features FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
-- The Mills-Roberts household already uses Home Hub.
INSERT INTO millitop_tv.household_features (household_id, homehub_enabled, updated_by)
SELECT id, true, 'account-schema.sql' FROM millitop_tv.households
WHERE name ILIKE '%mills%' ON CONFLICT (household_id) DO NOTHING;
INSERT INTO millitop_tv.account_schema (version) VALUES (3) ON CONFLICT DO NOTHING;

-- Mavae's journal: what each household watches (MILLITOP TV) and does
-- (Home Hub), so she can notice routines. Kept about a year.
CREATE TABLE IF NOT EXISTS millitop_tv.mavae_journal (
  id bigserial PRIMARY KEY,
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  app text NOT NULL CHECK (app IN ('tv', 'hub')),
  kind text NOT NULL CHECK (length(kind) BETWEEN 1 AND 80),
  who text CHECK (who IS NULL OR length(who) <= 80),
  profile_id integer,
  device_id uuid,
  device_name text,
  item_id text CHECK (item_id IS NULL OR length(item_id) <= 300),
  title text CHECK (title IS NULL OR length(title) <= 200),
  source_name text CHECK (source_name IS NULL OR length(source_name) <= 120),
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  started_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  ended_at timestamptz
);
CREATE INDEX IF NOT EXISTS mavae_journal_household ON millitop_tv.mavae_journal (household_id, started_at DESC);
CREATE INDEX IF NOT EXISTS mavae_journal_open ON millitop_tv.mavae_journal (device_id) WHERE ended_at IS NULL;
ALTER TABLE millitop_tv.mavae_journal ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON millitop_tv.mavae_journal FROM PUBLIC;
DO $$ DECLARE r text; BEGIN
  FOREACH r IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
      EXECUTE format('REVOKE ALL ON millitop_tv.mavae_journal FROM %I', r);
    END IF;
  END LOOP;
END $$;
GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.mavae_journal TO "millitop_tv_api";
GRANT USAGE, SELECT ON SEQUENCE millitop_tv.mavae_journal_id_seq TO "millitop_tv_api";
DROP POLICY IF EXISTS backend_access ON millitop_tv.mavae_journal;
CREATE POLICY backend_access ON millitop_tv.mavae_journal FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
INSERT INTO millitop_tv.account_schema (version) VALUES (4) ON CONFLICT DO NOTHING;

-- Per-household app defaults (app-access.mjs). Each person's own access lives in their MILLITOP
-- account (auth.users app_metadata.apps); this only says what new people in a household get.
CREATE TABLE IF NOT EXISTS millitop_tv.household_app_policy (
  household_id uuid PRIMARY KEY REFERENCES millitop_tv.households(id) ON DELETE CASCADE,
  auto boolean NOT NULL DEFAULT false,
  adult jsonb NOT NULL DEFAULT '{}'::jsonb,
  child jsonb NOT NULL DEFAULT '{}'::jsonb,
  devices_mavae boolean NOT NULL DEFAULT false,
  updated_by text,
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE millitop_tv.household_app_policy ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON millitop_tv.household_app_policy FROM anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.household_app_policy TO millitop_tv_api;
DROP POLICY IF EXISTS backend_access ON millitop_tv.household_app_policy;
CREATE POLICY backend_access ON millitop_tv.household_app_policy FOR ALL TO millitop_tv_api USING (true) WITH CHECK (true);
INSERT INTO millitop_tv.household_app_policy (household_id, auto, adult, child, devices_mavae, updated_by)
VALUES ('664d46b2-dd0a-41d5-b420-f1875b7d5ad3', true,
  '{"homehub":"basic","millitoptv":true,"drive":"user","mavae":true}', '{"homehub":"basic","millitoptv":true,"mavae":true}', true, 'setup')
ON CONFLICT (household_id) DO NOTHING;