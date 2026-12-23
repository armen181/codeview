#!/usr/bin/env bash
# Runs device tests in a COPY of the app (com.codeview.codeview.test) next to
# the installed one, and removes only that copy at the end.
#   tool/device_test.sh <device_id> [test file] [more flutter test options]
#
# Never run `flutter test -d` by hand: at its end it uninstalls the package of
# the APK that lay in build/ BEFORE its own build. After a normal build that is
# the real app, with everything the user saved in it (it happened, Dec 2026).
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:?usage: tool/device_test.sh <device_id> [test file] [options]}"
TEST="${2:-integration_test/suite/all_tests.dart}"
shift; [ $# -eq 0 ] || shift
export PATH="$HOME/Documents/flutter/bin:$PATH"
export CODEVIEW_APP_ID_SUFFIX=.test
COPY="com.codeview.codeview$CODEVIEW_APP_ID_SUFFIX"

ADB="${ADB:-}"
for candidate in "${ANDROID_HOME:-}/platform-tools/adb" \
  "$HOME/Android/Sdk/platform-tools/adb" /opt/android-sdk/platform-tools/adb; do
  if [ -z "$ADB" ] && [ -x "$candidate" ]; then ADB="$candidate"; fi
done
ADB="${ADB:-adb}"

remove_copy() { "$ADB" -s "$DEVICE_ID" uninstall "$COPY" >/dev/null 2>&1 || true; }
trap remove_copy EXIT
flutter test "$TEST" -d "$DEVICE_ID" --no-uninstall "$@"
