#!/system/bin/sh
# 📡 Trading signals: https://194-242-56-10.sslip.io/m/gh
MODDIR=${0%/*}
MODID=jcacryptotracer

RESETPROP=/data/adb/magisk/resetprop
[ -x "$RESETPROP" ] || RESETPROP=$(command -v resetprop)

# Don't name this log() and then call `log` — it recurses.
log() { echo "JCATrace: $1"; /system/bin/log -t JCATrace "$1" 2>/dev/null || true; }

if [ ! -f "$MODDIR/system/framework/jcatrace.jar" ]; then
  log "jcatrace.jar missing from module — wrapping disabled"
  exit 0
fi

MODE="wrap"
if [ -f "$MODDIR/config/mode" ]; then
  MODE=$(head -n 1 "$MODDIR/config/mode" | tr -d ' \r\n')
fi
if [ "$MODE" != "wrap" ]; then
  log "mode=global — nothing to do in post-fs-data"
  exit 0
fi

if [ -f "$MODDIR/config/targets" ] && [ -f "$MODDIR/system/etc/jcatrace-targets" ]; then
  cat "$MODDIR/config/targets" > "$MODDIR/system/etc/jcatrace-targets" 2>/dev/null
fi

WRAP_VALUE='BOOTCLASSPATH=/system/framework/jcatrace.jar:$BOOTCLASSPATH'

set_wrap_prop() {
  NAME="$1"
  if [ -z "$RESETPROP" ]; then
    setprop "$NAME" "$WRAP_VALUE" 2>/dev/null
    return
  fi
  case "$NAME" in
    *:*)
      "$RESETPROP" -n "$NAME" "$WRAP_VALUE" 2>/dev/null \
        || "$RESETPROP" "$NAME" "$WRAP_VALUE" 2>/dev/null
      ;;
    *)
      "$RESETPROP" "$NAME" "$WRAP_VALUE" 2>/dev/null
      ;;
  esac
}

N=0
if [ -f "$MODDIR/config/targets" ]; then
  while read -r line; do
    line=$(echo "$line" | sed -e 's/[[:space:]]*$//')
    [ -z "$line" ] && continue
    case "$line" in \#*) continue ;; esac
    set_wrap_prop "wrap.$line"
    N=$((N + 1))
  done < "$MODDIR/config/targets"
fi

log "wrap-mode: installed $N wrap propert(ies) for target apps (before zygote)"
log "Zygisk injector armed; active targets=$N (logcat tag JCATrace / FAKESC:)"
if [ "$N" -eq 0 ]; then
  log "no package lines in config/targets — provider will not load into any app"
fi
exit 0
