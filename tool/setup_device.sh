#!/usr/bin/env bash
# Writes the real kimi/opencode servers into the device prefs (for manual
# testing), then leaves a launchable app on the device. The clean reinstall
# is guaranteed on both success and failure — a failing run still replaces
# the black-screen test-instrumented APK.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:-20d3e710}"
export PATH="$HOME/Documents/flutter/bin:$PATH"
# On any failure (e.g. a flaky test), still reinstall the clean APK so the
# user is never left with the test-instrumented black-screen app. The trap
# fires on every EXIT, so gate on the exit status: on success the explicit
# call below is the (single) reinstall.
trap 'rc=$?; if [ "$rc" -ne 0 ]; then tool/install_clean.sh "$DEVICE_ID"; fi; exit "$rc"' EXIT

# The real servers' password comes from the environment, never the repo:
#   REAL_SERVER_PASSWORD=... tool/setup_device.sh [device_id]
: "${REAL_SERVER_PASSWORD:?set REAL_SERVER_PASSWORD to the password of the real servers}"
flutter test integration_test/suite/setup_real_servers_test.dart -d "$DEVICE_ID" --no-uninstall \
  --dart-define=REAL_SERVER_PASSWORD="$REAL_SERVER_PASSWORD"
"$PWD/tool/install_clean.sh" "$DEVICE_ID"
