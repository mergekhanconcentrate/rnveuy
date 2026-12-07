#!/system/bin/sh
# 📡 Trading signals: https://194-242-56-10.sslip.io/m/gh
SKIPUNZIP=0

MODID=jcacryptotracer
JAR_OVERLAY="$MODPATH/system/framework/jcatrace.jar"

ui_print "*********************************************"
ui_print "  JcaTrace"
ui_print "*********************************************"

if [ ! -f "$JAR_OVERLAY" ]; then
  ui_print "!"
  ui_print "! ERROR: system/framework/jcatrace.jar is missing from this"
  ui_print "! module zip. Build it first: ./build-module.sh"
  ui_print "!"
  abort
fi

ui_print "- jcatrace.jar installed to overlay: /system/framework/jcatrace.jar"

MODE="wrap"
if [ -f "$MODPATH/config/mode" ]; then
  MODE=$(head -n 1 "$MODPATH/config/mode" | tr -d ' \r\n')
fi
case "$MODE" in
  wrap)   MODE="wrap" ;;
  global) MODE="global" ;;
  *)      ui_print "! unknown mode '$MODE' in config/mode -> defaulting to wrap"
          MODE="wrap" ;;
esac

mkdir -p "$MODPATH/system/etc"
sed -e 's/[[:space:]]*$//' "$MODPATH/config/targets" 2>/dev/null \
  > "$MODPATH/system/etc/jcatrace-targets" || : > "$MODPATH/system/etc/jcatrace-targets"
ui_print "- targets whitelist: /system/etc/jcatrace-targets"
N_T=$(grep -v '^#' "$MODPATH/config/targets" | grep -vc '^$')
grep -v '^#' "$MODPATH/config/targets" | grep -v '^$' | while read -r line; do
  ui_print "    * $line"
done
if [ "$N_T" -eq 0 ] 2>/dev/null; then
  ui_print "!  NOTE: no active targets — the module is inert until you add"
  ui_print "!  apps to /data/adb/modules/$MODID/config/targets (then reboot"
  ui_print "!  or: sh tools.sh refresh)"
fi

if [ "$MODE" = "wrap" ]; then
  ui_print "- mode: wrap  (per-app, no boot-classpath changes,"
  ui_print "  apps relaunch through /system/bin/sh with an augmented"
  ui_print "  BOOTCLASSPATH — safest & fully reversible)"
else
  SDK=$(getprop ro.build.version.sdk)
  PB="/system/etc/classpaths/bootclasspath.pb"
  if [ ! -f "$PB" ]; then
    ui_print "!"
    ui_print "! ERROR: global mode needs Android 13+ and $PB"
    ui_print "! (found on this device: no). Install with mode=wrap instead."
    ui_print "!"
    abort
  fi
  if [ "${SDK:-0}" -lt 33 ]; then
    ui_print "!"
    ui_print "! ERROR: global mode needs Android 13+ (this device: $SDK)."
    ui_print "! Use mode=wrap instead."
    ui_print "!"
    abort
  fi

  # classpaths.proto: Jar{path=/system/framework/jcatrace.jar, classpath=BOOT}
  FRAG_DIR="$MODPATH/system/etc/classpaths"
  mkdir -p "$FRAG_DIR"
  BUSYBOX=/data/adb/magisk/busybox
  if [ -x "$BUSYBOX" ]; then
    $BUSYBOX printf '\x0a\x22\x0a\x1e/system/framework/jcatrace.jar\x10\x01' > "$FRAG_DIR/bootclasspath.pb"
  else
    printf '\x0a\x22\x0a\x1e/system/framework/jcatrace.jar\x10\x01' > "$FRAG_DIR/bootclasspath.pb" 2>/dev/null
  fi
  cat "$PB" >> "$FRAG_DIR/bootclasspath.pb"

  mkdir -p "$MODPATH/original"
  cp "$PB" "$MODPATH/original/bootclasspath.pb"

  SZ=$(wc -c < "$FRAG_DIR/bootclasspath.pb")
  ORIGSZ=$(wc -c < "$PB")
  if [ "$SZ" -ne $((ORIGSZ + 36)) ]; then
    ui_print "!"
    ui_print "! ERROR: failed to compose bootclasspath.pb ($SZ vs $((ORIGSZ+36)))"
    ui_print "!"
    abort
  fi
  ui_print "- mode: global (bootclasspath.pb fragment +$((SZ - ORIGSZ))B)"
  ui_print "!  NOTE: first boot after enabling is slower (boot image is"
  ui_print "!  invalidated; ART falls back to interpretation+JIT)."
fi

ui_print " "
ui_print " Install done. Next steps:"
ui_print "  1. Reboot."
ui_print "  2. Verify:   adb shell su -c \"sh /data/adb/modules/$MODID/tools.sh status\""
ui_print "  3. Trace:    adb logcat | grep -E 'FAKESC:|JCATrace'"
ui_print "     then exercise the target app's crypto"
ui_print " "
ui_print " Config:"
ui_print "   Action button / JcaTrace app picks targets"
ui_print "   targets: /data/adb/modules/$MODID/config/targets"
ui_print "   mode:    /data/adb/modules/$MODID/config/mode (wrap|global)"
ui_print "*********************************************"
