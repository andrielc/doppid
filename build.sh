#!/usr/bin/env bash
# Builds the KernelSU/Magisk module and the test app into out/.
#
# Needs the Android SDK (build-tools, one platform and one NDK) and a JDK. Set
# ANDROID_HOME, ANDROID_NDK_HOME or JAVA_HOME when they are not in the usual places.
#
#   build.sh              builds everything
#   build.sh --check      also fails when a source file is not formatted
#
# The formatter is the one from the NDK, so the check does not depend on whichever
# clang-format happens to be on PATH. Set CLANG_FORMAT to override it.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
OUT="$ROOT/out"
CHECK=no
[ "${1:-}" = "--check" ] && CHECK=yes

: "${ANDROID_HOME:=${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/javac" ]; then
  JAVA_HOME=$(/usr/libexec/java_home 2>/dev/null || echo "${JAVA_HOME:-}")
fi
[ -x "$JAVA_HOME/bin/javac" ] || {
  echo "javac not found; set JAVA_HOME to a JDK" >&2
  exit 1
}
[ -d "$ANDROID_HOME" ] || {
  echo "ANDROID_HOME not found: $ANDROID_HOME" >&2
  exit 1
}
command -v zip >/dev/null || {
  echo "zip not found" >&2
  exit 1
}

# highest <parent>/<x.y.z> directory
latest_version_dir() {
  (cd "$1" && ls | grep -E '^[0-9]+\.[0-9]+\.[0-9]+$' | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)
}

if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  ANDROID_NDK_HOME="$ANDROID_HOME/ndk/$(latest_version_dir "$ANDROID_HOME/ndk")"
fi
BUILD_TOOLS="$ANDROID_HOME/build-tools/$(latest_version_dir "$ANDROID_HOME/build-tools")"
PLATFORM_LEVEL=$(cd "$ANDROID_HOME/platforms" && ls | sed -n 's/^android-\([0-9]\+\)$/\1/p' | sort -n | tail -n 1)
ANDROID_JAR="$ANDROID_HOME/platforms/android-$PLATFORM_LEVEL/android.jar"
[ -f "$ANDROID_JAR" ] || {
  echo "android.jar not found under $ANDROID_HOME/platforms" >&2
  exit 1
}

case "$(uname -s)" in
  Darwin) HOST=darwin-x86_64 ;;
  Linux) HOST=linux-x86_64 ;;
  *)
    echo "unsupported host: $(uname -s)" >&2
    exit 1
    ;;
esac
TOOLCHAIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/$HOST/bin"

# The lowest Android version the module and the test app run on.
MIN_API=26
VERSION=$(sed -n 's/^version=//p' "$ROOT/module/module.prop")
[ -n "$VERSION" ] || {
  echo "version= is missing from module/module.prop" >&2
  exit 1
}

CLANG_FORMAT=${CLANG_FORMAT:-}
if [ -z "$CLANG_FORMAT" ]; then
  if [ -x "$TOOLCHAIN/clang-format" ]; then
    CLANG_FORMAT="$TOOLCHAIN/clang-format"
  else
    CLANG_FORMAT=$(command -v clang-format || true)
  fi
fi

if [ "$CHECK" = yes ]; then
  [ -n "$CLANG_FORMAT" ] || {
    echo "clang-format not found; install it, or set CLANG_FORMAT" >&2
    exit 1
  }
  find "$ROOT/native" "$ROOT/testapp/src" \( -name '*.java' -o -name '*.cpp' \) ! -name zygisk.hpp -print0 |
    xargs -0 "$CLANG_FORMAT" --dry-run --Werror
  echo "format: ok"
fi

echo "jdk:          $JAVA_HOME"
echo "build tools:  $BUILD_TOOLS"
echo "platform:     android-$PLATFORM_LEVEL"
echo "ndk:          $ANDROID_NDK_HOME"
echo "format:       $CLANG_FORMAT"

rm -rf "$OUT"
mkdir -p "$OUT/module/zygisk" "$OUT/module/webroot" "$OUT/work/test-classes" "$OUT/work/test-dex"

# ---------------------------------------------------------------------------------------------
# The module
# ---------------------------------------------------------------------------------------------

# The module only exports its entry points: the C++ runtime it links statically
# stays out of the symbol table of every app it is loaded into.
"$TOOLCHAIN/aarch64-linux-android$MIN_API-clang++" \
  -std=c++17 -O2 -fPIC -shared -static-libstdc++ -fvisibility=hidden \
  -fstack-protector-strong -D_FORTIFY_SOURCE=2 \
  -ffunction-sections -fdata-sections \
  -Wall -Wextra -Werror \
  -Wl,--no-undefined -Wl,--gc-sections -Wl,-z,relro -Wl,-z,now -Wl,--exclude-libs,ALL \
  -I "$ROOT/native" \
  "$ROOT/native/module.cpp" -llog -o "$OUT/module/zygisk/arm64-v8a.so"
"$TOOLCHAIN/llvm-strip" "$OUT/module/zygisk/arm64-v8a.so"

cp "$ROOT/module/module.prop" "$ROOT/module/cli" "$ROOT/module/values.sh" \
  "$ROOT/module/files.sh" "$ROOT/module/ssaid.sh" "$ROOT/module/action.sh" \
  "$ROOT/module/uninstall.sh" "$OUT/module/"
cp "$ROOT/module/webroot/index.html" "$OUT/module/webroot/"
chmod 755 "$OUT/module/cli" "$OUT/module/action.sh" "$OUT/module/uninstall.sh"

# The manager reads this to find the update metadata of a release build. A local
# build has no release to point at, so the line only appears when it is given.
if [ -n "${DOPP_UPDATE_JSON:-}" ]; then
  printf 'updateJson=%s\n' "$DOPP_UPDATE_JSON" >> "$OUT/module/module.prop"
fi

# Fixed timestamps make the zip the same from one build of the same tree to the
# next. The zip format records time to two-second resolution, in local time.
TZ=UTC find "$OUT/module" -exec touch -t 202001010000.00 {} +
(cd "$OUT/module" && TZ=UTC zip -q -r -X "../doppid-v$VERSION.zip" .)

# ---------------------------------------------------------------------------------------------
# The test app
# ---------------------------------------------------------------------------------------------

"$JAVA_HOME/bin/javac" --release 8 -Xlint:-options -Xlint:-deprecation -classpath "$ANDROID_JAR" \
  -d "$OUT/work/test-classes" $(find "$ROOT/testapp/src" -name '*.java')

"$BUILD_TOOLS/d8" --release --min-api "$MIN_API" --lib "$ANDROID_JAR" \
  --output "$OUT/work/test-dex" $(find "$OUT/work/test-classes" -name '*.class')

"$BUILD_TOOLS/aapt2" link -o "$OUT/work/test-unsigned.apk" -I "$ANDROID_JAR" \
  --manifest "$ROOT/testapp/AndroidManifest.xml" \
  --min-sdk-version "$MIN_API" --target-sdk-version 28
(cd "$OUT/work/test-dex" && zip -q -X "../test-unsigned.apk" classes.dex)
"$BUILD_TOOLS/zipalign" -f -p 4 "$OUT/work/test-unsigned.apk" "$OUT/work/test-aligned.apk"

# The key signs every build of the test app, so that one build can be installed
# over the previous one. It is kept out of out/, which every build empties.
KEYSTORE="$ROOT/.build/doppid-test.keystore"
if [ ! -f "$KEYSTORE" ]; then
  mkdir -p "$(dirname "$KEYSTORE")"
  "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$KEYSTORE" \
    -storepass android -keypass android -alias androiddebugkey \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US" >/dev/null
fi
"$BUILD_TOOLS/apksigner" sign --ks "$KEYSTORE" --ks-pass pass:android \
  --key-pass pass:android --ks-key-alias androiddebugkey \
  --out "$OUT/doppid-test.apk" "$OUT/work/test-aligned.apk"

rm -rf "$OUT/work"
echo "built:"
ls -la "$OUT"/doppid-v*.zip "$OUT/doppid-test.apk" "$OUT/module/zygisk/arm64-v8a.so"
