#!/usr/bin/env bash
# The full on-device suite (one APK build), in a copy of the app next to the
# installed one: the tests clear the settings of the app they run in.
#   tool/run_device_suite.sh [device_id]
exec "$(dirname "$0")/device_test.sh" "${1:-20d3e710}"
