-- Mavae's link to each person's Drive. Apply once as the schema owner:
--   psql -v ON_ERROR_STOP=1 -f server/mavae-drive-schema.sql
-- then verify from the API container with: node server/verify-mavae-drive-schema.mjs
-- One row per person (household + email). The Drive credential is stored sealed
-- (AES-256-GCM, key derived from the server secret), never in plain text.
BEGIN;
CREATE TABLE IF NOT EXISTS millitop_tv.mavae_drive_links (
  household_id uuid NOT NULL REFERENCES millitop_tv.households(id),
  email text NOT NULL CHECK (email = lower(email) AND length(email) BETWEEN 3 AND 320),
  token_sealed text NOT NULL CHECK (length(token_sealed) BETWEEN 1 AND 2000),
  drive_user text CHECK (drive_user IS NULL OR length(drive_user) <= 80),
  linked_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  PRIMARY KEY (household_id, email)
);

ALTER TABLE millitop_tv.mavae_drive_links ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON millitop_tv.mavae_drive_links FROM PUBLIC;
DO $$ DECLARE r text; BEGIN FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP IF EXISTS(SELECT 1 FROM pg_roles WHERE rolname=r) THEN EXECUTE format('REVOKE ALL ON millitop_tv.mavae_drive_links FROM %I', r); END IF; END LOOP; END $$;
GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.mavae_drive_links TO "millitop_tv_api";
DROP POLICY IF EXISTS backend_access ON millitop_tv.mavae_drive_links;
CREATE POLICY backend_access ON millitop_tv.mavae_drive_links FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true);
COMMIT;
