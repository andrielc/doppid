#!/usr/bin/env bash
# Runs the test app's probe on the connected device and prints what it logged.
#
#   probe.sh              the probe's lines
#   probe.sh --module     also the module's own lines from logcat

set -euo pipefail

# The receiver has no activity: without the flag, Android holds the broadcast
# back from an app that is in the stopped state, which a fresh install is.
adb shell am broadcast --include-stopped-packages -n io.spoofnewdev.test/.Probe >/dev/null
sleep 1

TAGS="SpoofNewDevProbe"
if [ "${1:-}" = "--module" ]; then
  TAGS="SpoofNewDevProbe SpoofNewDev"
fi
adb logcat -d -t 400 -s $TAGS
