#!/usr/bin/env bash
set -euo pipefail

# Non-mutating preflight for the seven-request candidate.
# This script only reads files and prints readiness checks.
#
# Usage:
#   bash preflight.sh /home/mykal/millitop-tv-dashboard

TARGET_DIR="${1:-}"
if [[ -z "$TARGET_DIR" ]]; then
  echo "Usage: bash preflight.sh <dashboard-source-dir>"
  exit 2
fi

say() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
ok() { printf '\033[1;32m OK\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mWARN\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31mFAIL\033[0m %s\n' "$*" >&2; exit 1; }

structural_status="pass"
existing_ai_config_status="unknown"
candidate_ai_config_status="not-applicable"
schema_status="unverified"
overall_readiness="blocked"

require_file() {
  local file="$1"
  [[ -f "$file" ]] || fail "Missing required file: $file"
}

require_contains() {
  local file="$1"
  local needle="$2"
  local label="$3"
  grep -Fq "$needle" "$file" || fail "Missing expected anchor ($label) in $file"
}

require_any_glob() {
  local label="$1"
  shift
  local found=0
  for pattern in "$@"; do
    compgen -G "$pattern" > /dev/null && found=1 && break
  done
  [[ $found -eq 1 ]] || fail "Missing expected $label"
}

say "Checking target directory"
[[ -d "$TARGET_DIR" ]] || fail "Target directory not found: $TARGET_DIR"
cd "$TARGET_DIR"
ok "Target directory exists"

say "Checking required source files"
require_file "server/index.mjs"
require_file "server/device-routes.mjs"
require_file "server/live-tv-routes.mjs"
require_file "server/profile-sync-routes.mjs"
require_file "web/main.jsx"
require_file "package.json"
require_file "Dockerfile"
ok "Required files are present"

say "Checking patch compatibility anchors"
require_contains "server/index.mjs" "registerMessageRoutes(app, pool);" "index message routes"
require_contains "server/index.mjs" "registerUpdateRoutes(app, pool);" "index update routes"
require_contains "server/index.mjs" "registerListeningSessionRoutes(" "index listening routes"
require_contains "Dockerfile" "COPY server ./server" "docker server copy"
require_contains "Dockerfile" "RUN npm prune --omit=dev" "docker prune anchor"
ok "Patch anchors detected"

say "Checking compose/deployment structure"
require_any_glob "compose files" "docker-compose.yml" "docker-compose.yaml" "compose.yml" "compose.yaml" "*compose*.yml" "*compose*.yaml"
ok "Compose file(s) detected"

say "Checking required environment-variable names (values hidden)"
if [[ ! -f ".env" ]]; then
  warn ".env not found in target root; verify env file source from your deployment setup."
  structural_status="blocked"
  existing_ai_config_status="missing"
  candidate_ai_config_status="not-applicable"
else
  structural_vars=(
    "SUPABASE_URL"
    "DB_HOST"
    "DB_PORT"
    "DB_NAME"
    "DB_USER"
    "ALLOWED_ORIGINS"
  )
  existing_ai_vars=(
    "MILLITOP_AI_ENABLED"
    "MILLITOP_AI_OLLAMA_URL"
    "MILLITOP_AI_MODEL"
    "MILLITOP_AI_KEY_FILE"
  )
  structural_missing=0
  for key in "${structural_vars[@]}"; do
    if grep -Eq "^${key}=" ".env"; then
      echo "  - ${key}: present"
    else
      echo "  - ${key}: missing"
      structural_missing=1
    fi
  done
  if [[ $structural_missing -eq 0 ]]; then
    ok "Structural environment-variable names are present"
  else
    structural_status="blocked"
    warn "One or more required structural variable names are missing"
  fi

  existing_present=0
  for key in "${existing_ai_vars[@]}"; do
    if grep -Eq "^${key}=" ".env"; then
      echo "  - ${key}: present"
      existing_present=1
    else
      echo "  - ${key}: missing"
    fi
  done
  if [[ $existing_present -eq 1 ]]; then
    existing_ai_config_status="present"
    ok "Existing-host AI configuration names detected"
  else
    existing_ai_config_status="missing"
    warn "Existing-host AI configuration names were not detected in .env"
  fi

fi

say "Checking backup prerequisites (non-mutating)"
command -v tar >/dev/null || fail "tar is required for backup/rollback"
command -v sha256sum >/dev/null || fail "sha256sum is required for artifact verification"
[[ -w "$TARGET_DIR" ]] || warn "Target directory is not writable by current user; deployment scripts may fail"
ok "Backup prerequisites look available"

say "Compatibility and rollout-order reminders"
cat <<'EOF'
 - Backend AI route must be deployed before expecting live Mavae conversation/planning success.
 - Existing client already calls /api/device/ai/chat; no new client route path is required for AI endpoint compatibility.
 - Do not replace full shared files blindly; apply scoped hunks and re-run validation.
 - Keep authenticated live AI smoke tests separate and explicitly approved.
EOF

if [[ "$structural_status" == "pass" ]]; then
  overall_readiness="investigate"
else
  overall_readiness="blocked"
fi
if [[ "$existing_ai_config_status" == "missing" ]]; then
  overall_readiness="blocked"
fi

say "Preflight summary"
echo "  - structural_compatibility: ${structural_status}"
echo "  - existing_host_ai_config_names: ${existing_ai_config_status}"
echo "  - candidate_specific_ai_config_names: ${candidate_ai_config_status}"
echo "  - schema_dependencies: ${schema_status}"
echo "  - overall_readiness: ${overall_readiness}"

if [[ "$overall_readiness" != "investigate" ]]; then
  warn "Preflight completed, but readiness is blocked."
  exit 3
fi

ok "Preflight checks completed (non-mutating; readiness requires further AI/schema verification)"
