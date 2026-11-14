-- Read-only schema checks for AI reconciliation review.
-- Do not execute without explicit approval.

-- Existing host AI route authentication dependencies:
SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema = 'millitop_tv'
  AND table_name IN ('device_credentials', 'devices', 'households')
ORDER BY table_name;

SELECT table_name, column_name
FROM information_schema.columns
WHERE table_schema = 'millitop_tv'
  AND (
    (table_name = 'device_credentials' AND column_name IN ('device_id', 'token_hash', 'revoked_at', 'expires_at')) OR
    (table_name = 'devices' AND column_name IN ('id', 'household_id', 'revoked_at')) OR
    (table_name = 'households' AND column_name IN ('id', 'active'))
  )
ORDER BY table_name, column_name;

-- Candidate AI route additional profile-authorization dependency:
SELECT table_schema, table_name
FROM information_schema.tables
WHERE table_schema = 'millitop_tv'
  AND table_name IN ('profile_sync_entities')
ORDER BY table_name;

SELECT table_name, column_name
FROM information_schema.columns
WHERE table_schema = 'millitop_tv'
  AND table_name = 'profile_sync_entities'
  AND column_name IN ('household_id', 'profile_id', 'kind', 'entity_key', 'deleted', 'payload')
ORDER BY column_name;
