param(
  [Parameter(Mandatory = $true)]
  [string]$TargetDir
)

$ErrorActionPreference = 'Stop'

function Say([string]$Message) { Write-Host "==> $Message" -ForegroundColor Cyan }
function Ok([string]$Message) { Write-Host " OK $Message" -ForegroundColor Green }
function Warn([string]$Message) { Write-Host "WARN $Message" -ForegroundColor Yellow }
function Fail([string]$Message) { throw $Message }

function Require-File([string]$Path) {
  if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
    Fail "Missing required file: $Path"
  }
}

function Require-Contains([string]$Path, [string]$Needle, [string]$Label) {
  $content = Get-Content -LiteralPath $Path -Raw
  if (-not $content.Contains($Needle)) {
    Fail "Missing expected anchor ($Label) in $Path"
  }

  $structuralStatus = 'pass'
  $existingAiConfigStatus = 'unknown'
  $candidateAiConfigStatus = 'not-applicable'
  $schemaStatus = 'unverified'
  $overallReadiness = 'blocked'
}

Say 'Checking target directory'
if (-not (Test-Path -LiteralPath $TargetDir -PathType Container)) {
  Fail "Target directory not found: $TargetDir"
}
$resolvedTarget = (Resolve-Path -LiteralPath $TargetDir).Path
Ok 'Target directory exists'

Push-Location $resolvedTarget
try {
  Say 'Checking required source files'
  @(
    'server/index.mjs',
    'server/device-routes.mjs',
    'server/live-tv-routes.mjs',
    'server/profile-sync-routes.mjs',
    'web/main.jsx',
    'package.json',
    'Dockerfile'
  ) | ForEach-Object { Require-File $_ }
  Ok 'Required files are present'

  Say 'Checking patch compatibility anchors'
  Require-Contains 'server/index.mjs' 'registerMessageRoutes(app, pool);' 'index message routes'
  Require-Contains 'server/index.mjs' 'registerUpdateRoutes(app, pool);' 'index update routes'
  Require-Contains 'server/index.mjs' 'registerListeningSessionRoutes(' 'index listening routes'
  Require-Contains 'Dockerfile' 'COPY server ./server' 'docker server copy'
  Require-Contains 'Dockerfile' 'RUN npm prune --omit=dev' 'docker prune anchor'
  Ok 'Patch anchors detected'

  Say 'Checking compose/deployment structure'
  $composeCandidates = @(
    'docker-compose.yml',
    'docker-compose.yaml',
    'compose.yml',
    'compose.yaml'
  ) + (Get-ChildItem -Name '*compose*.yml' -ErrorAction SilentlyContinue) + (Get-ChildItem -Name '*compose*.yaml' -ErrorAction SilentlyContinue)
  if (-not $composeCandidates -or $composeCandidates.Count -eq 0) {
    Fail 'Missing expected compose file(s)'
  }
  Ok 'Compose file(s) detected'

  Say 'Checking required environment-variable names (values hidden)'
  if (-not (Test-Path -LiteralPath '.env' -PathType Leaf)) {
    Warn '.env not found in target root; verify env file source from deployment setup.'
    $structuralStatus = 'blocked'
    $existingAiConfigStatus = 'missing'
    $candidateAiConfigStatus = 'not-applicable'
  } else {
    $envRaw = Get-Content -LiteralPath '.env' -Raw
    $structuralVars = @(
      'SUPABASE_URL',
      'DB_HOST',
      'DB_PORT',
      'DB_NAME',
      'DB_USER',
      'ALLOWED_ORIGINS'
    )
    $existingAiVars = @(
      'MILLITOP_AI_ENABLED',
      'MILLITOP_AI_OLLAMA_URL',
      'MILLITOP_AI_MODEL',
      'MILLITOP_AI_KEY_FILE'
    )
    $structuralMissing = $false
    foreach ($key in $structuralVars) {
      if ($envRaw -match "(?m)^$([regex]::Escape($key))=") {
        Write-Host "  - $key`: present"
      } else {
        Write-Host "  - $key`: missing"
        $structuralMissing = $true
      }
    }
    if ($structuralMissing) {
      $structuralStatus = 'blocked'
      Warn 'One or more required structural variable names are missing'
    } else {
      Ok 'Structural environment-variable names are present'
    }

    $existingPresent = $false
    foreach ($key in $existingAiVars) {
      if ($envRaw -match "(?m)^$([regex]::Escape($key))=") {
        Write-Host "  - $key`: present"
        $existingPresent = $true
      } else {
        Write-Host "  - $key`: missing"
      }
    }
    if ($existingPresent) {
      $existingAiConfigStatus = 'present'
      Ok 'Existing-host AI configuration names detected'
    } else {
      $existingAiConfigStatus = 'missing'
      Warn 'Existing-host AI configuration names were not detected in .env'
    }

  }

  Say 'Checking backup/rollback prerequisites (non-mutating)'
  if (-not (Get-Command tar -ErrorAction SilentlyContinue)) {
    Fail 'tar is required for backup/rollback checks'
  }
  if (-not (Get-Command sha256sum -ErrorAction SilentlyContinue)) {
    Warn 'sha256sum not found in PATH; ensure checksum tooling exists on deployment host.'
  }
  if (-not (Test-Path -LiteralPath $resolvedTarget)) {
    Warn 'Could not validate target write access'
  }
  Ok 'Backup prerequisites look available'

  Say 'Compatibility and rollout-order reminders'
  Write-Host ' - Backend AI route must be deployed before expecting live Mavae conversation/planning success.'
  Write-Host ' - Existing client already calls /api/device/ai/chat; no new client route path is required for AI endpoint compatibility.'
  Write-Host ' - Do not replace full shared files blindly; apply scoped hunks and re-run validation.'
  Write-Host ' - Keep authenticated live AI smoke tests separate and explicitly approved.'
  if ($structuralStatus -eq 'pass') {
    $overallReadiness = 'investigate'
  } else {
    $overallReadiness = 'blocked'
  }
  if ($existingAiConfigStatus -eq 'missing') {
    $overallReadiness = 'blocked'
  }

  Say 'Preflight summary'
  Write-Host "  - structural_compatibility: $structuralStatus"
  Write-Host "  - existing_host_ai_config_names: $existingAiConfigStatus"
  Write-Host "  - candidate_specific_ai_config_names: $candidateAiConfigStatus"
  Write-Host "  - schema_dependencies: $schemaStatus"
  Write-Host "  - overall_readiness: $overallReadiness"

  if ($overallReadiness -ne 'investigate') {
    Warn 'Preflight completed, but readiness is blocked.'
    exit 3
  }

  Ok 'Preflight checks completed (non-mutating; readiness requires further AI/schema verification)'
}
finally {
  Pop-Location
}
