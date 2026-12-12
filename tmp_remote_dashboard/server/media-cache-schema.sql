-- Server-side media caches, kept in the database so nothing lives on the
-- container's disk and a redeploy loses nothing:
--   * the subtitle library (every subtitle ever downloaded or imported)
--   * saved copies of IPTV provider lists (movies, series, channels, guide)
-- Apply as the database owner (not the runtime role). Idempotent: safe to
-- re-run. The runtime role only receives DML grants.

CREATE TABLE IF NOT EXISTS millitop_tv.subtitle_library_records (
  id text PRIMARY KEY,
  meta jsonb NOT NULL,
  data bytea NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS millitop_tv.subtitle_library_keys (
  key text PRIMARY KEY,
  record_id text NOT NULL REFERENCES millitop_tv.subtitle_library_records(id) ON DELETE CASCADE
);
CREATE INDEX IF NOT EXISTS subtitle_library_keys_record ON millitop_tv.subtitle_library_keys(record_id);

CREATE TABLE IF NOT EXISTS millitop_tv.subtitle_library_usage (
  day text PRIMARY KEY,
  downloads integer NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS millitop_tv.catalog_cache_entries (
  key text PRIMARY KEY,
  meta jsonb NOT NULL,
  data bytea NOT NULL,
  stored_at timestamptz NOT NULL DEFAULT now()
);

-- App-wide subtitle settings (provider keys, Jellyfin address), set once by the
-- owner. Keys are the same names as the server environment variables.
CREATE TABLE IF NOT EXISTS millitop_tv.subtitle_settings (
  key text PRIMARY KEY,
  value text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE millitop_tv.subtitle_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.subtitle_library_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.subtitle_library_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.subtitle_library_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE millitop_tv.catalog_cache_entries ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON millitop_tv.subtitle_library_records, millitop_tv.subtitle_library_keys,
 millitop_tv.subtitle_library_usage, millitop_tv.catalog_cache_entries, millitop_tv.subtitle_settings FROM PUBLIC;
DO $$ DECLARE r text; BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
   EXECUTE format('REVOKE ALL ON millitop_tv.subtitle_library_records, millitop_tv.subtitle_library_keys, millitop_tv.subtitle_library_usage, millitop_tv.catalog_cache_entries, millitop_tv.subtitle_settings FROM %I', r);
  END IF;
 END LOOP;
END $$;

GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.subtitle_library_records TO "millitop_tv_api";
GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.subtitle_library_keys TO "millitop_tv_api";
GRANT SELECT, INSERT, UPDATE ON millitop_tv.subtitle_library_usage TO "millitop_tv_api";
GRANT SELECT, INSERT, UPDATE, DELETE ON millitop_tv.catalog_cache_entries TO "millitop_tv_api";
GRANT SELECT ON millitop_tv.subtitle_settings TO "millitop_tv_api";

DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['subtitle_library_records','subtitle_library_keys','subtitle_library_usage','catalog_cache_entries','subtitle_settings'] LOOP
  IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'millitop_tv' AND tablename = t AND policyname = t || '_backend') THEN
   EXECUTE format('CREATE POLICY %I ON millitop_tv.%I FOR ALL TO "millitop_tv_api" USING (true) WITH CHECK (true)', t || '_backend', t);
  END IF;
 END LOOP;
END $$;
