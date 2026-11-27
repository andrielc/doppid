#!/usr/bin/env bash
# Installs what build.sh produced on the connected device: the module, through the
# installer of KernelSU or Magisk, and the test app. The module loads after a reboot.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
VERSION=$(sed -n 's/^version=//p' "$ROOT/module/module.prop")
MODULE_ZIP="$ROOT/out/doppid-v$VERSION.zip"
TEST_APK="$ROOT/out/doppid-test.apk"

for file in "$MODULE_ZIP" "$TEST_APK"; do
  [ -f "$file" ] || {
    echo "$file not found; run ./build.sh first" >&2
    exit 1
  }
done

REMOTE="/data/local/tmp/$(basename "$MODULE_ZIP")"
adb push "$MODULE_ZIP" /data/local/tmp/ >/dev/null

if adb shell "su -c 'ksud -V'" >/dev/null 2>&1; then
  adb shell "su -c 'ksud module install $REMOTE'"
elif adb shell "su -c 'magisk -v'" >/dev/null 2>&1; then
  adb shell "su -c 'magisk --install-module $REMOTE'"
else
  echo "neither KernelSU nor Magisk found on the device" >&2
  exit 1
fi

adb install -r "$TEST_APK"
echo "installed. Reboot the device to load the module."
