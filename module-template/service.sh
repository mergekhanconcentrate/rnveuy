#!/system/bin/sh
MODDIR=${0%/*}
MODID=jcacryptotracer

RESETPROP=/data/adb/magisk/resetprop
[ -x "$RESETPROP" ] || RESETPROP=$(command -v resetprop)

log() { echo "JCATrace: $1"; /system/bin/log -t JCATrace "$1" 2>/dev/null || true; }

del_wrap_prop() {
  if [ -n "$RESETPROP" ]; then
    "$RESETPROP" -p --delete "$1" 2>/dev/null || "$RESETPROP" --delete "$1" 2>/dev/null
  else
    setprop "$1" "" 2>/dev/null
  fi
}

set_wrap_prop() {
  NAME="$1"
  WRAP_VALUE='BOOTCLASSPATH=/system/framework/jcatrace.jar:$BOOTCLASSPATH'
  if [ -z "$RESETPROP" ]; then
    setprop "$NAME" "$WRAP_VALUE" 2>/dev/null
    return
  fi
  case "$NAME" in
    *:*) "$RESETPROP" -n "$NAME" "$WRAP_VALUE" 2>/dev/null \
           || "$RESETPROP" "$NAME" "$WRAP_VALUE" 2>/dev/null ;;
    *)   "$RESETPROP" "$NAME" "$WRAP_VALUE" 2>/dev/null ;;
  esac
}

MODE="wrap"
if [ -f "$MODDIR/config/mode" ]; then
  MODE=$(head -n 1 "$MODDIR/config/mode" | tr -d ' \r\n')
fi

if [ "$MODE" != "wrap" ]; then
  log "mode=global — overlay-only; jar visible: $([ -f /system/framework/jcatrace.jar ] && echo yes || echo NO)"
  exit 0
fi

if [ ! -f /system/framework/jcatrace.jar ]; then
  log "FAIL-SAFE: /system/framework/jcatrace.jar not mounted — deleting all wrap.* props"
  if [ -f "$MODDIR/config/targets" ]; then
    while read -r line; do
      line=$(echo "$line" | sed -e 's/[[:space:]]*$//')
      [ -z "$line" ] && continue
      case "$line" in \#*) continue ;; esac
      del_wrap_prop "wrap.$line"
    done < "$MODDIR/config/targets"
  fi
  for p in $(getprop | grep -o '^\[wrap\.[^]]*\]' | tr -d '[]' 2>/dev/null); do
    del_wrap_prop "$p"
  done
  exit 0
fi

cmd_of_pid() {
  dd if="/proc/$1/cmdline" bs=1 count=256 2>/dev/null \
    | tr '\0' '\n' | head -n 1
}

needs_restart=""
if [ -f "$MODDIR/config/targets" ]; then
  while read -r line; do
    line=$(echo "$line" | sed -e 's/[[:space:]]*$//')
    [ -z "$line" ] && continue
    case "$line" in \#*) continue ;; esac
    PKG="${line%%:*}"

    for proc in $(ps -A -o NAME 2>/dev/null | grep "^$PKG\$\|^$PKG:\|^$PKG\." | sort -u); do
      if [ -z "$(getprop "wrap.$proc")" ]; then
        set_wrap_prop "wrap.$proc"
        log "wrap prop added for late-discovered process: $proc"
      fi
    done

    for pid in $(ps -A -o PID,NAME 2>/dev/null | awk -v p="$PKG" '$2 == p {print $1}'); do
      CMD=$(cmd_of_pid "$pid")
      case "$CMD" in
        /system/bin/app_process*|app_process*) : ;;
        *)
          log "$PKG running UNWRAPPED (pid $pid cmdline='$CMD') — force-stop for rewrap"
          needs_restart="$needs_restart $PKG"
          ;;
      esac
    done
  done < "$MODDIR/config/targets"
fi

for pkg in $(echo "$needs_restart" | tr ' ' '\n' | sort -u); do
  [ -n "$pkg" ] && am force-stop "$pkg" 2>/dev/null
done

log "wrap-mode active; targets configured: $(grep -vc '^\s*#\|^\s*$' "$MODDIR/config/targets" 2>/dev/null)"

if [ -f "$MODDIR/JcaTracerTargets.apk" ]; then
  pm install -r "$MODDIR/JcaTracerTargets.apk" >/dev/null 2>&1 \
    && log "target picker installed"
fi
exit 0
