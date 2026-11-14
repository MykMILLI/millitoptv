import { Pool } from 'pg';
import { readFileSync } from 'node:fs';

function required(name) {
  const value = process.env[name];
  if (!value) {
    throw new Error(`Missing configuration: ${name}`);
  }
  return value;
}

const pool = new Pool({
  host: required('DB_HOST'),
  port: Number(required('DB_PORT')),
  database: required('DB_NAME'),
  user: required('DB_USER'),
  password: readFileSync('/run/secrets/db_password', 'utf8').trim(),
  ssl: false,
});

async function main() {
  const expectedTables = [
    'live_tv_provider_catalog_revisions',
    'live_tv_provider_host_checks',
  ];
  const result = await pool.query(
    `SELECT tablename
     FROM pg_tables
     WHERE schemaname = 'millitop_tv'
       AND tablename = ANY($1::text[])`,
    [expectedTables],
  );
  const found = new Set(result.rows.map(row => row.tablename));
  const missing = expectedTables.filter(table => !found.has(table));
  if (missing.length) {
    throw new Error(`Provider catalog schema is incomplete. Missing: ${missing.join(', ')}`);
  }
  console.log('Provider catalog schema is ready.');
}

main()
  .catch(error => {
    console.error(error.message);
    process.exitCode = 1;
  })
  .finally(async () => {
    await pool.end().catch(() => {});
  });
