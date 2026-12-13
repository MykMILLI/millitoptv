-- Per-household service controls, set from the admin dashboard:
--   * locked / lock_reason: lock a household out of the app (for example
--     when a bill is overdue). A locked household can still open Account to pay.
--   * features: optional extras (music, youtube, podcasts) switched on for
--     this household. A missing key means off.
-- Apply as the database owner. Idempotent: safe to re-run.

CREATE TABLE IF NOT EXISTS millitop_tv.household_controls (
  household_id uuid PRIMARY KEY REFERENCES millitop_tv.households(id),
  locked boolean NOT NULL DEFAULT false,
  lock_reason text NOT NULL DEFAULT '' CHECK (length(lock_reason) <= 300),
  features jsonb NOT NULL DEFAULT '{}'::jsonb,
  locked_at timestamptz,
  updated_by text NOT NULL DEFAULT '',
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS millitop_tv.household_control_events (
  id bigserial PRIMARY KEY,
  household_id uuid NOT NULL,
  action text NOT NULL,
  details jsonb NOT NULL DEFAULT '{}'::jsonb,
  actor text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS household_control_events_idx ON millitop_tv.household_control_events(household_id, created_at DESC);

ALTER TABLE millitop_tv.household_controls ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.household_control_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON millitop_tv.household_controls, millitop_tv.household_control_events FROM PUBLIC;
DO $$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
   EXECUTE format('REVOKE ALL ON millitop_tv.household_controls, millitop_tv.household_control_events FROM %I', r);
  END IF;
 END LOOP;
END $$;

GRANT SELECT, INSERT, UPDATE ON millitop_tv.household_controls TO "millitop_tv_api";
GRANT SELECT, INSERT ON millitop_tv.household_control_events TO "millitop_tv_api";
GRANT USAGE ON SEQUENCE millitop_tv.household_control_events_id_seq TO "millitop_tv_api";

DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['household_controls','household_control_events'] LOOP
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'millitop_tv' AND tablename = t AND policyname = t || '_backend') THEN
   EXECUTE format('CREATE POLICY %I ON millitop_tv.%I FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true)', t || '_backend', t);
  END IF;
 END LOOP;
END $$;
