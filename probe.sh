#!/usr/bin/env bash
# Runs the test app's probe on the connected device and prints what it logged.
#
#   probe.sh              the probe's lines
#   probe.sh --module     also the module's own lines from logcat

set -euo pipefail

# The probe is a transparent activity that closes by itself once it is done.
adb shell am start -n io.spoofnewdev.test/.ProbeActivity >/dev/null
sleep 3

TAGS="SpoofNewDevProbe"
if [ "${1:-}" = "--module" ]; then
  TAGS="SpoofNewDevProbe SpoofNewDev"
fi
adb logcat -d -t 400 -s $TAGS | sed 's/^.*SpoofNewDev[A-Za-z]*: //'
