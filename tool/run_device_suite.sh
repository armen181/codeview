#!/usr/bin/env bash
# Runs the full on-device integration suite (one APK build), then leaves a
# launchable app on the device. The clean reinstall is guaranteed on both
# success and failure — a failing run still replaces the black-screen
# test-instrumented APK.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:-20d3e710}"
export PATH="$HOME/Documents/flutter/bin:$PATH"
# On any failure (e.g. a flaky test), still reinstall the clean APK so the
# user is never left with the test-instrumented black-screen app. The trap
# fires on every EXIT, so gate on the exit status: on success the explicit
# call below is the (single) reinstall.
trap 'rc=$?; if [ "$rc" -ne 0 ]; then tool/install_clean.sh "$DEVICE_ID"; fi; exit "$rc"' EXIT

flutter test integration_test/suite/all_tests.dart -d "$DEVICE_ID" --no-uninstall
"$PWD/tool/install_clean.sh" "$DEVICE_ID"
