#!/usr/bin/env bash
# Writes the AI Editing settings into the device prefs for manual
# voice-editing testing, then leaves a launchable app on the device. The
# API key comes from the environment — never from the repo.
#
# Defaults to the OFFICIAL DeepSeek API (fast, stable ~1s responses);
# overridable for the gateway or other endpoints.
#
# Usage:
#   AI_API_KEY=sk-... tool/setup_ai.sh [device_id]
#
# Optional overrides: AI_PROVIDER, AI_MODEL, AI_ENDPOINT,
# AI_APPLY_MODE (ask | smart | always; default smart).
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:-20d3e710}"
export PATH="$HOME/Documents/flutter/bin:$PATH"
# On failure, still reinstall the clean APK so the user is never left
# with the test-instrumented black-screen app (same as setup_device.sh).
trap 'rc=$?; if [ "$rc" -ne 0 ]; then tool/install_clean.sh "$DEVICE_ID"; fi; exit "$rc"' EXIT

if [ -z "${AI_API_KEY:-}" ]; then
  echo "AI_API_KEY is required: AI_API_KEY=sk-... tool/setup_ai.sh [device_id]" >&2
  exit 1
fi

flutter test integration_test/suite/setup_ai_settings_test.dart -d "$DEVICE_ID" --no-uninstall \
  --dart-define=AI_API_KEY="$AI_API_KEY" \
  --dart-define=AI_PROVIDER="${AI_PROVIDER:-deepseek}" \
  --dart-define=AI_ENDPOINT="${AI_ENDPOINT:-https://api.deepseek.com/v1/chat/completions}" \
  --dart-define=AI_MODEL="${AI_MODEL:-deepseek-flash}" \
  --dart-define=AI_APPLY_MODE="${AI_APPLY_MODE:-smart}"
"$PWD/tool/install_clean.sh" "$DEVICE_ID"
