#!/usr/bin/env bash
# Runs the test app's probe on the connected device and prints what it logged.
#
#   probe.sh              the probe's lines
#   probe.sh --module     also the module's own lines from logcat
#
# The log buffer is cleared first, so a line from an earlier run cannot be taken
# for this one. Anything else in the buffer goes with it.

set -euo pipefail

TAGS="DoppIdProbe"
if [ "${1:-}" = "--module" ]; then
  TAGS="$TAGS DoppId"
fi

adb logcat -c
adb shell am start -n io.doppid.test/.ProbeActivity >/dev/null

# The probe is a transparent activity that closes by itself once it is done.
finished=no
for _ in $(seq 1 20); do
  if adb logcat -d -s DoppIdProbe | grep -q 'done=yes'; then
    finished=yes
    break
  fi
  sleep 0.5
done
[ "$finished" = yes ] || echo "probe did not finish in 10s; showing what arrived" >&2

# shellcheck disable=SC2086
adb logcat -d -t 400 -s $TAGS | sed 's/^.*DoppId[A-Za-z]*: //'
