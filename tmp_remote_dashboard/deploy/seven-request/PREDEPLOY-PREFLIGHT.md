# Seven-request candidate pre-deployment preflight (non-mutating)

This preflight is read-only. It must **not**:
- restart services,
- apply patches,
- update environment values,
- call billable AI endpoints,
- update devices.

## Run

```bash
bash tmp_remote_dashboard/deploy/seven-request/preflight.sh /home/mykal/millitop-tv-dashboard
```

PowerShell equivalent:

```powershell
powershell -ExecutionPolicy Bypass -File tmp_remote_dashboard\deploy\seven-request\preflight.ps1 -TargetDir C:\path\to\millitop-tv-dashboard
```

## What it verifies

1. Target dashboard source directory exists and has expected files.
2. Patch compatibility anchors exist in shared files (for scoped hunk application).
3. Compose/deployment structure is present.
4. Structural environment-variable **names** are present (values are never printed).
5. Existing-host AI configuration-name presence is reported (`MILLITOP_AI_*`).
6. Candidate AI configuration scope is reported as not-applicable for host-compatible `MILLITOP_AI_*` integration.
7. Backup/rollback prerequisites (tools and write access) are available.
8. Rollout-order compatibility constraints are stated before deployment steps.
9. Summary categories are printed:
   - structural compatibility,
   - existing-host AI config names,
   - candidate-specific AI config names (expected `not-applicable` for host-compatible AI repair),
   - unverified schema dependencies,
   - overall readiness.

## Expected result

- The script may return `3` when structural checks pass but readiness is still blocked.
- Any `WARN`, `FAIL`, or non-zero exit must be resolved before applying a candidate patch.
- A zero exit is **not** used as automatic deployment approval; review summary categories.

## If preflight fails

- Do **not** attempt patch application.
- Capture the full preflight output.
- Compare target file layout against [CANDIDATE-MANIFEST.md](./CANDIDATE-MANIFEST.md).
- Review read-only schema checks in [SCHEMA-CHECK-QUERIES.sql](./SCHEMA-CHECK-QUERIES.sql).
- Resolve incompatibilities first, then rerun preflight.
