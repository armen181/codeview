#!/usr/bin/env bash
# Builds a clean debug APK and reinstalls it on the device, preserving app
# data. MUST run after every `flutter test -d` run: the test-instrumented
# APK shows a black screen from the launcher (its entry point is the test
# harness). Without this, the phone holds an un-launchable app.
set -euo pipefail
cd "$(dirname "$0")/.."
DEVICE_ID="${1:-20d3e710}"
export PATH="$HOME/Documents/flutter/bin:$PATH"

# adb is not on PATH in this environment — resolve it.
ADB="${ADB:-}"
if [ -z "$ADB" ]; then
  for candidate in \
    "${ANDROID_HOME:-}/platform-tools/adb" \
    "$HOME/Android/Sdk/platform-tools/adb" \
    /opt/android-sdk/platform-tools/adb; do
    if [ -x "$candidate" ]; then ADB="$candidate"; break; fi
  done
fi
ADB="${ADB:-adb}"

flutter build apk --debug
"$ADB" -s "$DEVICE_ID" install -r build/app/outputs/flutter-apk/app-debug.apk
"$ADB" -s "$DEVICE_ID" shell am force-stop com.codeview.codeview
echo "Clean app installed on $DEVICE_ID"
