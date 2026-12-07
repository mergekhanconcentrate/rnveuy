#!/usr/bin/env bash
# ./build-module.sh [--provider-only|--stub|--framework <jar>]
# writes out/jcacryptotracer-v$VERSION.zip and out/jcatrace.jar
set -euo pipefail

cd "$(dirname "$0")"
ROOT="$(pwd)"
VERSION="0.0.2"

SDK="${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}"
D8=""
for bt in "$SDK"/build-tools/*/d8; do
  [ -x "$bt" ] && D8="$bt"
done
[ -z "$D8" ] && for bt in /opt/android-sdk/build-tools/*/d8 "$LOCALAPPDATA/Android/Sdk/build-tools"/*/d8.bat; do
  [ -e "$bt" ] && D8="$bt"
done
ANDROID_JAR=""
for aj in "$SDK"/platforms/android-*/android.jar; do
  [ -f "$aj" ] && ANDROID_JAR="$aj"
done

fail() { echo "ERROR: $*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || fail "missing tool '$1' $2"; }
need java; need javac; need python3; need zip; need patch; need curl; need tar
if [ "${1:-}" != "--provider-only" ]; then
  need apktool " (https://apktool.org)"
fi
[ -n "$D8" ] || fail "d8 not found under $SDK/build-tools/*/d8"
[ -f "$ANDROID_JAR" ] || fail "android.jar not found under $SDK/platforms/*"
echo "-- tools: apktool=$(command -v apktool)  d8=$D8  lib=$ANDROID_JAR"

FW_MODE="device"
FW_JAR=""
while [ $# -gt 0 ]; do
  case "$1" in
    --framework) shift; FW_MODE="framework"; FW_JAR="${1:?--framework needs a path}" ;;
    --stub)      FW_MODE="stub" ;;
    --provider-only) FW_MODE="provider" ;;
    *) fail "unknown arg '$1'" ;;
  esac
  shift
done

WORK="$ROOT/out/work"
rm -rf "$WORK"; mkdir -p "$WORK/classes" "$WORK/stub-classes" "$WORK/provider_classes" "$WORK/dexout" "$WORK/fwsmali" "$WORK/shadow"
TP="$ROOT/third_party"
mkdir -p "$TP"
# Own the crypto provider from source: pinned upstream SpongyCastle 1.58 +
# one tracked logging patch (patches/spongycastle-1.58-fakesc-logging.patch),
# compiled here. No prebuilt jar, no post-build .class swap.
SC_TAG="sc-v1.58.0.0"
SC_TARBALL="$TP/spongycastle-$SC_TAG.tar.gz"
SC_SRC="$WORK/spongycastle-$SC_TAG"
SC_PATCH="$ROOT/patches/spongycastle-1.58-fakesc-logging.patch"
[ -f "$SC_PATCH" ] || fail "logging patch not found: $SC_PATCH"
if [ ! -f "$SC_TARBALL" ]; then
  echo "-- fetching SpongyCastle $SC_TAG source (pinned)"
  curl -sSL -o "$SC_TARBALL" "https://github.com/rtyley/spongycastle/archive/refs/tags/$SC_TAG.tar.gz" \
    || fail "failed to download SpongyCastle $SC_TAG source tarball"
fi
ls -la "$SC_TARBALL"

if [ "$FW_MODE" = "provider" ]; then
  echo "-- provider-only: Zygisk loads the dex; not shadowing framework classes"
elif [ "$FW_MODE" = "device" ]; then
  ADB="$SDK/platform-tools/adb"
  [ -x "$ADB" ] || ADB="$(command -v adb || true)"
  [ -n "$ADB" ] || fail "adb not found — use --framework <framework.jar> or --stub"
  echo "-- pulling framework.jar from attached device"
  FW_JAR="$WORK/framework.jar"
  "$ADB" pull /system/framework/framework.jar "$FW_JAR" || fail "adb pull failed"
fi

if [ "$FW_MODE" = "provider" ]; then
  :
elif [ "$FW_MODE" = "stub" ]; then
  echo "-- STUB MODE: using pipeline-test smali (NOT device framework classes!)"
  cp "$ROOT/tools/stubs/com/android/internal/os/WrapperInit.smali" "$WORK/fwsmali/WrapperInit.smali"
  cp "$ROOT/tools/stubs/android/app/ActivityThread.smali" "$WORK/fwsmali/ActivityThread.smali"
else
  echo "-- baksmaling framework.jar (slow on large framework jars)"
  apktool d --force -o "$WORK/fw_dec" "$FW_JAR" >/dev/null 2>&1 || apktool d --force -o "$WORK/fw_dec" "$FW_JAR"
  W=$(find "$WORK/fw_dec" -name "WrapperInit.smali" | head -1)
  A=$(find "$WORK/fw_dec" -name "ActivityThread.smali" | head -1)
  [ -n "$W" ] || fail "WrapperInit.smali not found in framework.jar"
  [ -n "$A" ] || fail "ActivityThread.smali not found in framework.jar"
  cp "$W" "$WORK/fwsmali/WrapperInit.smali"
  cp "$A" "$WORK/fwsmali/ActivityThread.smali"
fi

if [ "$FW_MODE" != "provider" ]; then
echo "-- injecting traceHook() into WrapperInit.main() + ActivityThread.main()"
python3 "$ROOT/tools/inject_hook.py" "$WORK/fwsmali/WrapperInit.smali" "$WORK/fwsmali/ActivityThread.smali"
fi

if [ "$FW_MODE" != "provider" ]; then
SHADOW_PROJ="$WORK/shadow_proj"
mkdir -p "$SHADOW_PROJ/smali/com/android/internal/os" "$SHADOW_PROJ/smali/android/app"
cat > "$SHADOW_PROJ/apktool.yml" <<'EOF'
!!brut.androlib.apk.ApkInfo
apkFileName: jcatrace_shadow.apk
isFrameworkApk: false
usesFramework:
  ids:
  - 1
sdkInfo:
  minSdkVersion: '26'
  targetSdkVersion: '34'
packageInfo:
versionInfo:
compressionType: false
sharedLibrary: false
sparseResources: false
doNotCompress:
- resources.arsc
unknownFiles: {}
EOF
cp "$WORK/fwsmali/WrapperInit.smali" "$SHADOW_PROJ/smali/com/android/internal/os/"
cp "$WORK/fwsmali/ActivityThread.smali" "$SHADOW_PROJ/smali/android/app/"
echo "-- assembling shadow dex (apktool b)"
apktool b "$SHADOW_PROJ" -o "$WORK/shadow.apk" >/dev/null
unzip -o -q "$WORK/shadow.apk" classes.dex -d "$WORK/shadow"
[ -f "$WORK/shadow/classes.dex" ] || fail "shadow classes.dex missing"
fi

echo "-- extracting + patching SpongyCastle $SC_TAG source"
rm -rf "$SC_SRC"
tar xzf "$SC_TARBALL" -C "$WORK" || fail "failed to extract $SC_TARBALL"
[ -d "$SC_SRC/core/src/main/java" ] || fail "unexpected tarball layout: $SC_SRC/core/src/main/java missing"
# Use patch(1), not `git apply`: this tree lives under out/ which is gitignored
# inside the module repo, and `git apply` silently no-ops on gitignored paths.
( cd "$SC_SRC" && patch -p1 < "$SC_PATCH" ) \
  || fail "failed to apply $SC_PATCH to SpongyCastle source"

# Everything lands in one output dir so the existing zip+d8 steps are unchanged.
# slf4j first (the instrumented crypto classes link against it), then core,
# then prov (needs core), then Bootstrap (needs the provider).
# -parameters: JDK 21 emits MethodParameters with null names otherwise, and d8 crashes.
echo "-- compiling slf4j Android logger"
javac -parameters --release 8 -nowarn -cp "$ANDROID_JAR" -d "$WORK/provider_classes" \
  "$ROOT/src/stubs/org/slf4j/Logger.java" \
  "$ROOT/src/stubs/org/slf4j/LoggerFactory.java" \
  "$ROOT/src/stubs/org/slf4j/AndroidLogger.java"

echo "-- compiling SpongyCastle core (instrumented)"
find "$SC_SRC/core/src/main/java" -name '*.java' > "$WORK/sc-core-srcs.txt"
javac -parameters --release 8 -nowarn -cp "$WORK/provider_classes:$ANDROID_JAR" \
  -d "$WORK/provider_classes" @"$WORK/sc-core-srcs.txt"

echo "-- compiling SpongyCastle prov (instrumented)"
find "$SC_SRC/prov/src/main/java" -name '*.java' > "$WORK/sc-prov-srcs.txt"
javac -parameters --release 8 -nowarn -cp "$WORK/provider_classes:$ANDROID_JAR" \
  -d "$WORK/provider_classes" @"$WORK/sc-prov-srcs.txt"

echo "-- compiling jcatracer.Bootstrap"
javac -parameters --release 8 -nowarn -cp "$WORK/provider_classes:$ANDROID_JAR" \
  -d "$WORK/provider_classes" \
  "$ROOT/src/jcatracer/Bootstrap.java"

echo "-- d8: dexing provider + bootstrap"
rm -rf "$WORK/dexout"; mkdir -p "$WORK/dexout"
# d8 here wants a jar, not a class directory.
( cd "$WORK/provider_classes" && zip -q -r -X "$WORK/provider_classes.jar" . )
"$D8" --release --min-api 26 --lib "$ANDROID_JAR" \
  --output "$WORK/dexout" "$WORK/provider_classes.jar"
DEXLIST=$(ls "$WORK/dexout"/classes*.dex)
echo "   produced: $DEXLIST"

JAR="$ROOT/out/jcatrace.jar"
mkdir -p "$ROOT/out"; rm -f "$JAR"
rm -rf "$WORK/jarstage"; mkdir -p "$WORK/jarstage"
i=1
for f in $(ls "$WORK/dexout"/classes*.dex | sort -V); do
  if [ "$i" -eq 1 ]; then
    cp "$f" "$WORK/jarstage/classes.dex"
  else
    cp "$f" "$WORK/jarstage/classes$i.dex"
  fi
  i=$((i+1))
done
# Don't ship a stub ActivityThread on the boot classpath.
if [ "$FW_MODE" != "provider" ]; then
  cp "$WORK/shadow/classes.dex" "$WORK/jarstage/classes$i.dex"
fi
( cd "$WORK/jarstage" && zip -q -X -r "$JAR" classes*.dex )
echo "-- jcatrace.jar:"; unzip -l "$JAR"

# grep -q + pipefail treats a hit as failure (SIGPIPE).
dex_has() {
  python3 -c 'import pathlib,sys; data=pathlib.Path(sys.argv[1]).read_bytes(); sys.exit(0 if sys.argv[2].encode() in data else 1)' "$1" "$2"
}
FOUND_BOOTSTRAP=0
FOUND_HOOK=0
FOUND_LOGGER=0
for d in $(unzip -l "$JAR" | awk '/classes.*\.dex/{print $4}'); do
  unzip -p "$JAR" "$d" > "$WORK/dexcheck.bin"
  if dex_has "$WORK/dexcheck.bin" "Ljcatracer/Bootstrap;"; then
    echo "   OK: jcatracer.Bootstrap found in $d"
    FOUND_BOOTSTRAP=1
  fi
  if dex_has "$WORK/dexcheck.bin" "traceHook"; then
    echo "   OK: framework traceHook() shadow found in $d"
    FOUND_HOOK=1
  fi
  if dex_has "$WORK/dexcheck.bin" "Lorg/slf4j/LoggerFactory;"; then
    FOUND_LOGGER=1
  fi
done
[ "$FOUND_BOOTSTRAP" = "1" ] || fail "jcatracer.Bootstrap not found in jcatrace.jar dexes"
[ "$FOUND_LOGGER" = "1" ] || fail "slf4j binding missing from jcatrace.jar dexes"
if [ "$FW_MODE" != "provider" ]; then
  [ "$FOUND_HOOK" = "1" ] || fail "framework traceHook() shadow not found in jcatrace.jar dexes"
fi

STAGE="$WORK/stage"
rm -rf "$STAGE"; mkdir -p "$STAGE/system/framework"
cp -R "$ROOT/module-template/." "$STAGE/"
rm -rf "$STAGE/original"
cp "$JAR" "$STAGE/system/framework/jcatrace.jar"
n=1
for f in $(ls "$WORK/dexout"/classes*.dex | sort -V); do
  if [ "$n" -eq 1 ]; then
    cp "$f" "$STAGE/system/framework/jcatrace-classes.dex"
  else
    cp "$f" "$STAGE/system/framework/jcatrace-classes$n.dex"
  fi
  n=$((n+1))
done

NDK_BIN=""
for host in darwin-arm64 darwin-x86_64 linux-x86_64; do
  for b in "$SDK"/ndk/*/toolchains/llvm/prebuilt/$host/bin; do
    if [ -x "$b/clang++" ]; then NDK_BIN="$b"; break; fi
  done
  [ -n "$NDK_BIN" ] && break
done
[ -n "$NDK_BIN" ] || fail "NDK clang++ not found under $SDK/ndk"
echo "-- building zygisk libs with $NDK_BIN"
mkdir -p "$STAGE/zygisk"
compile_zygisk() {
  ABI_TRIPLE="$1"
  OUT="$2"
  "$NDK_BIN/${ABI_TRIPLE}-clang++" -shared -fPIC -O2 -std=c++17 \
    -static-libstdc++ -llog \
    -I "$ROOT/zygisk" \
    -o "$OUT" \
    "$ROOT/zygisk/jcatrace.cpp"
}
compile_zygisk aarch64-linux-android29 "$STAGE/zygisk/arm64-v8a.so"
compile_zygisk armv7a-linux-androideabi29 "$STAGE/zygisk/armeabi-v7a.so"
if [ -x "$NDK_BIN/llvm-strip" ]; then
  "$NDK_BIN/llvm-strip" --strip-all "$STAGE/zygisk/"*.so
fi
ls -la "$STAGE/zygisk"

echo "-- building target picker apk"
AAPT=""
for a in "$SDK"/build-tools/*/aapt; do
  [ -x "$a" ] && AAPT="$a"
done
ZIPALIGN=""
for z in "$SDK"/build-tools/*/zipalign; do
  [ -x "$z" ] && ZIPALIGN="$z"
done
APKSIGNER=""
for s in "$SDK"/build-tools/*/apksigner; do
  [ -f "$s" ] && APKSIGNER="$s"
done
[ -n "$AAPT" ] || fail "aapt not found under $SDK/build-tools"
[ -n "$ZIPALIGN" ] || fail "zipalign not found under $SDK/build-tools"
[ -n "$APKSIGNER" ] || fail "apksigner not found under $SDK/build-tools"
KS="$ROOT/app/debug.keystore"
if [ ! -f "$KS" ]; then
  keytool -genkeypair -keystore "$KS" -storepass android -keypass android \
    -alias jcatrace -keyalg RSA -keysize 2048 -validity 10000 \
    -dname "CN=JcaTrace" >/dev/null
fi
APP_CLASSES="$WORK/app-classes"
rm -rf "$APP_CLASSES"; mkdir -p "$APP_CLASSES"
# -parameters: JDK 21 emits MethodParameters with null names otherwise, and d8 crashes.
javac -parameters --release 8 -cp "$ANDROID_JAR" -d "$APP_CLASSES" \
  "$ROOT/app/src/jcatracer/targets/"*.java
rm -rf "$WORK/app-dex"; mkdir -p "$WORK/app-dex"
( cd "$APP_CLASSES" && zip -q -r -X "$WORK/app-classes.jar" . )
"$D8" --release --min-api 26 --lib "$ANDROID_JAR" \
  --output "$WORK/app-dex" "$WORK/app-classes.jar"
"$AAPT" package -f -M "$ROOT/app/AndroidManifest.xml" -S "$ROOT/app/res" \
  -I "$ANDROID_JAR" -F "$WORK/targets-unsigned.apk"
cp "$WORK/app-dex/classes.dex" "$WORK/classes.dex"
# aapt warns and returns non-zero if handed an absolute dex path.
( cd "$WORK" && "$AAPT" add -f targets-unsigned.apk classes.dex )
rm -rf "$WORK/apkstage"; mkdir -p "$WORK/apkstage"
unzip -o -q "$WORK/targets-unsigned.apk" -d "$WORK/apkstage"
[ -f "$WORK/apkstage/classes.dex" ] || fail "classes.dex missing from targets apk"
( cd "$WORK/apkstage" && zip -q -r -X "$WORK/targets-unaligned.apk" . )
"$ZIPALIGN" -f 4 "$WORK/targets-unaligned.apk" "$STAGE/JcaTracerTargets.apk"
"$APKSIGNER" sign --ks "$KS" --ks-pass pass:android --key-pass pass:android \
  "$STAGE/JcaTracerTargets.apk"
chmod 755 "$STAGE/action.sh" 2>/dev/null || true
ls -la "$STAGE/JcaTracerTargets.apk"

(cd "$STAGE/system/framework" && shasum -a 256 jcatrace.jar > "$STAGE/jcatrace.jar.sha256") 2>/dev/null \
  || (cd "$STAGE/system/framework" && sha256sum jcatrace.jar > "$STAGE/jcatrace.jar.sha256")

ZIP="$ROOT/out/jcacryptotracer-v$VERSION.zip"
rm -f "$ZIP"
( cd "$STAGE" && zip -q -r -X "$ZIP" module.prop customize.sh post-fs-data.sh service.sh action.sh uninstall.sh tools.sh jcatrace.jar.sha256 config system zygisk JcaTracerTargets.apk )

echo
echo "============================================================="
echo " Built: $ZIP"
ls -la "$ZIP"
echo " Next:"
echo "   1. Install $ZIP via the Magisk app (Settings > Install from storage)"
echo "   2. Reboot"
echo "   3. adb shell su -c \"sh /data/adb/modules/jcacryptotracer/tools.sh status\""
echo "   4. adb logcat | grep -E 'FAKESC:|JCATrace'"
echo "============================================================="
