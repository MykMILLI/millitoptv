# Seven-request candidate manifest (local preparation)

This manifest is for controlled review/package preparation only.

## Scope boundaries

- Includes mandate-related backend/client/test/docs changes currently in this working tree.
- Excludes deployment execution, production configuration edits, and device rollout.
- Uses scoped patching assumptions; no blind replacement of shared files.

## Backend/dashboard payload (required)

- `tmp_remote_dashboard/server/ai-routes.mjs`
- `tmp_remote_dashboard/server/ai-routes.test.mjs`
- `tmp_remote_dashboard/server/ai-provider.mjs`
- `tmp_remote_dashboard/server/index.mjs` (route registration)
- `tmp_remote_dashboard/Dockerfile` (includes AI route syntax/tests in build stage)

### Backend assumptions to validate on target first

- `server/index.mjs` has expected registration anchors (see preflight script).
- `Dockerfile` has expected `COPY server ./server` and prune anchor.
- Target uses `/home/mykal/millitop-tv-dashboard`-style source tree with compose-managed build.

## Flutter/client payload (seven-request workstream)

- `lib/features/millitop_ai/ai_controller.dart`
- `lib/features/millitop_ai/backend_ai_service.dart`
- `lib/features/millitop_ai/mavae_agent_service.dart`
- `lib/features/millitop_ai/mavae_host.dart`
- `lib/features/millitop_ai/mavae_voice.dart`
- `lib/main.dart`
- `lib/profiles/profile_gate.dart`
- `lib/screens/account_updates_panel.dart`
- `lib/screens/app_settings_screen.dart`
- `lib/screens/app_update_overlay.dart`
- `lib/screens/customer_account_panel.dart`
- `lib/screens/home_app_tiles.dart`
- `lib/screens/live_tv_media_screen.dart`
- `lib/screens/live_tv_screen.dart`
- `lib/screens/message_inbox.dart`
- `lib/screens/music_screen.dart`
- `lib/screens/native_app_screen.dart`
- `lib/services/device_connection.dart`
- `lib/services/home_preferences.dart`
- `lib/services/billing_notice_coordinator.dart`
- `lib/services/billing_notice_store.dart`
- `lib/services/support_requests.dart`
- `lib/services/app_log.dart`
- `lib/services/managed_firefox_setup.dart`
- `lib/screens/diagnostics_screen.dart`

## Tests + acceptance documentation payload

- `test/features/millitop_ai/backend_ai_service_test.dart`
- `test/features/millitop_ai/mavae_agent_test.dart`
- `test/features/millitop_ai/mavae_voice_test.dart`
- `test/app_log_test.dart`
- `test/home_welcome_apps_test.dart`
- `test/household_billing_test.dart`
- `test/live_tv_media_loading_test.dart`
- `test/live_tv_guide_behavior_test.dart`
- `test/billing_notice_coordinator_test.dart`
- `test/billing_notice_store_test.dart`
- `test/profile_theme_isolation_test.dart`
- `test/support_requests_test.dart`
- `tools/SEVEN-REQUEST-MANUAL-ACCEPTANCE.md`

## Configuration examples (placeholders only)

Required server-side AI settings:

```env
MILLITOP_AI_ENABLED=true
MILLITOP_AI_OLLAMA_URL=http(s)://<local-or-approved-ai-endpoint>/
MILLITOP_AI_MODEL=<provider-model-name-or-default-qwen3:8b>
# Required only for Perplexity path (not default local provider):
MILLITOP_AI_KEY_FILE=/run/secrets/<ai-key-file>
```

## Backend/client compatibility ordering

1. Deploy backend/dashboard changes first.
2. Validate API behavior and diagnostics.
3. Then validate client runtime behavior (existing clients already call `/api/device/ai/chat`).
4. Keep live AI smoke tests and device rollout as separately approved steps.

## Unverified schema dependencies (read-only review required)

- Existing host AI integration reads:
  - `millitop_tv.device_credentials`
  - `millitop_tv.devices`
  - `millitop_tv.households`
- Candidate AI integration (local branch) additionally reads:
  - `millitop_tv.profile_sync_entities` (`household_id`, `profile_id`, `kind`, `entity_key`, `deleted`, `payload`)

Read-only schema checks must be reviewed/approved before any deployment step.
