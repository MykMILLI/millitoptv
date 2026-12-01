#!/usr/bin/env bash
# Read-only: why can't MILLITOP find the Home Hub household? Run on millitop-host:
#   (Get-Content -Raw tools\diagnose-homehub-household.sh) -replace "`r","" | ssh millitop-host bash -s
set -u
C=""
for c in $(docker ps --format '{{.Names}}'); do
  if docker exec "$c" test -f /app/server/index.mjs 2>/dev/null; then C="$c"; break; fi
done
[ -n "$C" ] || { echo "No dashboard container found"; exit 1; }
echo "== Dashboard container: $C"
echo "== New code deployed? (each should be 1 or more)"
for f in ears.mjs:householdProblem mavae-lessons.mjs:householdProblem index.mjs:householdProblem home-assistant.mjs:deviceList; do
  file="${f%%:*}"; word="${f##*:}"
  printf '   %-22s %s\n' "$file" "$(docker exec "$C" grep -c "$word" "/app/server/$file" 2>/dev/null || echo 0)"
done
echo "== Households, Home Hub on/off, members"
docker exec -i -w /app "$C" node --input-type=module <<'JS'
import pg from 'pg';
import { readFileSync } from 'node:fs';
const read = n => { try { return readFileSync(`/run/secrets/${n}`, 'utf8').trim(); } catch { return process.env[n.toUpperCase()]; } };
const pool = new pg.Pool({ host: process.env.DB_HOST, port: Number(process.env.DB_PORT), database: process.env.DB_NAME, user: process.env.DB_USER, password: read('db_password') });
try {
  let h;
  try {
    h = await pool.query(`SELECT h.id, h.name, coalesce(f.homehub_enabled, false) AS homehub
      FROM millitop_tv.households h LEFT JOIN millitop_tv.household_features f ON f.household_id = h.id ORDER BY h.name`);
  } catch (e) {
    console.log('   (no Home Hub on/off table: households are matched by email)');
    h = await pool.query(`SELECT id, name, null AS homehub FROM millitop_tv.households ORDER BY name`);
  }
  for (const row of h.rows) {
    console.log(`   ${row.name}  (Home Hub: ${row.homehub === null ? 'n/a' : row.homehub ? 'ON' : 'off'})  id ${String(row.id).slice(0, 8)}`);
    const m = await pool.query(`SELECT email, role FROM millitop_tv.household_members WHERE household_id = $1 AND removed_at IS NULL ORDER BY role, email`, [row.id]);
    for (const x of m.rows) console.log(`       ${x.role.padEnd(8)} ${x.email}`);
  }
} catch (e) { console.log('   database error: ' + e.message); }
await pool.end();
JS
