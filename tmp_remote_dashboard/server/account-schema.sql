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
