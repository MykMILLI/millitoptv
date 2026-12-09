-- Optional: lets rooms and NFC tags survive a dashboard restart.
-- Apply as the database owner, then grant the dashboard runtime role access.
CREATE TABLE IF NOT EXISTS millitop_tv.sound_config (
 household_id uuid PRIMARY KEY REFERENCES millitop_tv.households(id),
 doc jsonb NOT NULL DEFAULT '{}'::jsonb,
 updated_at timestamptz NOT NULL DEFAULT now()
);
-- GRANT SELECT, INSERT, UPDATE ON millitop_tv.sound_config TO <dashboard runtime role>;
