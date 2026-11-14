CREATE TABLE IF NOT EXISTS millitop_tv.live_tv_provider_catalog_revisions (
  revision integer PRIMARY KEY,
  status text NOT NULL CHECK (status IN ('draft', 'published')),
  providers jsonb NOT NULL,
  assignments jsonb NOT NULL DEFAULT '{"mode":"all","householdIds":[]}'::jsonb,
  destination_review jsonb NOT NULL DEFAULT '[]'::jsonb,
  source_revision integer NULL,
  updated_by uuid NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  published_at timestamptz NULL
);

CREATE INDEX IF NOT EXISTS live_tv_provider_catalog_revisions_status_revision_idx
  ON millitop_tv.live_tv_provider_catalog_revisions (status, revision DESC);

CREATE TABLE IF NOT EXISTS millitop_tv.live_tv_provider_host_checks (
  host text PRIMARY KEY,
  status text NOT NULL CHECK (status IN ('online', 'degraded', 'offline')),
  http_status integer NULL,
  detail text NULL,
  checked_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS live_tv_provider_host_checks_checked_at_idx
  ON millitop_tv.live_tv_provider_host_checks (checked_at DESC);
