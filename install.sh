#!/usr/bin/env bash
# Installs what build.sh produced on the connected device: the module, through
# KernelSU's own installer, and the test app. The module loads after a reboot.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
MODULE_ZIP=$(ls "$ROOT"/out/spoofnewdev-v*.zip | tail -n 1)
TEST_APK="$ROOT/out/snd-test.apk"

adb shell 'su -c "ksud -V"' >/dev/null || {
  echo "KernelSU not found on the device" >&2
  exit 1
}

adb push "$MODULE_ZIP" /data/local/tmp/ >/dev/null
adb shell "su -c 'ksud module install /data/local/tmp/$(basename "$MODULE_ZIP")'"
adb install -r "$TEST_APK"

echo "installed. Reboot the device to load the module."
