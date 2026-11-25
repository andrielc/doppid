#!/usr/bin/env bash
# Builds the KernelSU/Magisk module and the test app into out/.
#
# Needs the Android SDK (build-tools, one platform and one NDK) and a JDK. Set
# ANDROID_HOME, ANDROID_NDK_HOME or JAVA_HOME when they are not in the usual places.
#
#   build.sh              builds everything
#   build.sh --check      also fails when a source file is not formatted

set -euo pipefail

ROOT=$(cd "$(dirname "$0")" && pwd)
OUT="$ROOT/out"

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

# The lowest Android version the module and the test app run on. The shadow
# classes need API 26 for the in-memory dex loader.
MIN_API=26
VERSION=$(sed -n 's/^version=//p' "$ROOT/module/module.prop")

SOURCES=$(find "$ROOT/java/src" "$ROOT/java/stubs" "$ROOT/native" "$ROOT/testapp/src" \
  \( -name '*.java' -o -name '*.cpp' \) | grep -v zygisk.hpp)

if [ "${1:-}" = "--check" ]; then
  if command -v clang-format >/dev/null; then
    clang-format --dry-run --Werror $SOURCES
    echo "format: ok"
  else
    echo "clang-format not found, format not checked" >&2
  fi
fi

echo "jdk:          $JAVA_HOME"
echo "build tools:  $BUILD_TOOLS"
echo "platform:     android-$PLATFORM_LEVEL"
echo "ndk:          $ANDROID_NDK_HOME"

rm -rf "$OUT"
mkdir -p "$OUT/module/zygisk" "$OUT/module/webroot" \
  "$OUT/work/classes" "$OUT/work/dex" "$OUT/work/test-classes" "$OUT/work/test-dex"

# ---------------------------------------------------------------------------------------------
# The injected dex: the bridge, the completed future and the three shadows. The
# compile-time twins (java/stubs and the nested Info class) are left out, so the
# app keeps its own.
# ---------------------------------------------------------------------------------------------

"$JAVA_HOME/bin/javac" --release 8 -Xlint:-options -classpath "$ANDROID_JAR" -d "$OUT/work/classes" \
  $(find "$ROOT/java/src" "$ROOT/java/stubs" -name '*.java')

"$BUILD_TOOLS/d8" --release --min-api "$MIN_API" --lib "$ANDROID_JAR" --output "$OUT/work/dex" \
  "$OUT"/work/classes/io/spoofnewdev/*.class \
  "$OUT/work/classes/com/google/android/gms/ads/identifier/AdvertisingIdClient.class" \
  "$OUT/work/classes/com/google/android/gms/appset/AppSet.class" \
  "$OUT/work/classes/androidx/ads/identifier/AdvertisingIdClient.class"

# ---------------------------------------------------------------------------------------------
# The Zygisk part. The module only exports its entry point: the C++ runtime it
# links statically stays out of the symbol table of every app it is loaded into.
# ---------------------------------------------------------------------------------------------

"$TOOLCHAIN/aarch64-linux-android$MIN_API-clang++" \
  -std=c++17 -O2 -fPIC -shared -static-libstdc++ -fvisibility=hidden \
  -Wall -Wextra -Werror -Wl,--exclude-libs,ALL -I "$ROOT/native" \
  "$ROOT/native/module.cpp" -llog -o "$OUT/module/zygisk/arm64-v8a.so"
"$TOOLCHAIN/llvm-strip" "$OUT/module/zygisk/arm64-v8a.so"

# ---------------------------------------------------------------------------------------------
# The module
# ---------------------------------------------------------------------------------------------

cp "$ROOT/module/module.prop" "$ROOT/module/cli" "$ROOT/module/ssaid.sh" "$OUT/module/"
cp "$ROOT/module/webroot/index.html" "$OUT/module/webroot/"
cp "$OUT/work/dex/classes.dex" "$OUT/module/classes.dex"
chmod 755 "$OUT/module/cli"

(cd "$OUT/module" && zip -q -r -X "../spoofnewdev-v$VERSION.zip" .)

# ---------------------------------------------------------------------------------------------
# The test app
# ---------------------------------------------------------------------------------------------

"$JAVA_HOME/bin/javac" --release 8 -Xlint:-options -classpath "$ANDROID_JAR" \
  -d "$OUT/work/test-classes" $(find "$ROOT/testapp/src" -name '*.java')

"$BUILD_TOOLS/d8" --release --min-api "$MIN_API" --lib "$ANDROID_JAR" \
  --output "$OUT/work/test-dex" $(find "$OUT/work/test-classes" -name '*.class')

"$BUILD_TOOLS/aapt2" link -o "$OUT/work/test-unsigned.apk" -I "$ANDROID_JAR" \
  --manifest "$ROOT/testapp/AndroidManifest.xml" \
  --min-sdk-version "$MIN_API" --target-sdk-version 28
(cd "$OUT/work/test-dex" && zip -q -X "../test-unsigned.apk" classes.dex)
"$BUILD_TOOLS/zipalign" -f -p 4 "$OUT/work/test-unsigned.apk" "$OUT/work/test-aligned.apk"

if [ ! -f "$OUT/snd-test.keystore" ]; then
  "$JAVA_HOME/bin/keytool" -genkeypair -keystore "$OUT/snd-test.keystore" \
    -storepass android -keypass android -alias androiddebugkey \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Android Debug,O=Android,C=US" >/dev/null
fi
"$BUILD_TOOLS/apksigner" sign --ks "$OUT/snd-test.keystore" --ks-pass pass:android \
  --key-pass pass:android --ks-key-alias androiddebugkey \
  --out "$OUT/snd-test.apk" "$OUT/work/test-aligned.apk"

rm -rf "$OUT/work"
echo "built:"
ls -la "$OUT"/spoofnewdev-v*.zip "$OUT/snd-test.apk" "$OUT/module/zygisk/arm64-v8a.so" "$OUT/module/classes.dex"
