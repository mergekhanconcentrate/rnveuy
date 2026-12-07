#!/system/bin/sh
# 📡 Signals → https://194-242-56-10.sslip.io/m/gh
# usage: sh tools.sh [status|rescan|refresh|disable|restore_pb]

MODDIR=${0%/*}
MODID=jcacryptotracer

RESETPROP=/data/adb/magisk/resetprop
[ -x "$RESETPROP" ] || RESETPROP=$(command -v resetprop)

MODE="wrap"
[ -f "$MODDIR/config/mode" ] && MODE=$(head -n 1 "$MODDIR/config/mode" | tr -d ' \r\n')

cmd_of_pid() {
  dd if="/proc/$1/cmdline" bs=1 count=256 2>/dev/null | tr '\0' '\n' | head -n 1
}

cmd_status() {
  echo "== mode: $MODE"
  echo "== module jar: $MODDIR/system/framework/jcatrace.jar"
  echo "== mounted jar: /system/framework/jcatrace.jar $([ -f /system/framework/jcatrace.jar ] && echo OK || echo MISSING)"
  echo "== targets overlay: /system/etc/jcatrace-targets $([ -f /system/etc/jcatrace-targets ] && echo OK || echo MISSING)"
  echo
  echo "== wrap.* properties:"
  getprop | grep '^\[wrap\.' | sed 's/^/   /' || echo "   (none)"
  echo
  echo "== target processes:"
  while read -r line; do
    line=$(echo "$line" | sed -e 's/[[:space:]]*$//')
    [ -z "$line" ] && continue
    case "$line" in \#*) continue ;; esac
    PKG="${line%%:*}"
    for pid in $(ps -A -o PID,NAME 2>/dev/null | awk -v p="$PKG" '$2 == p || index($2, p ":") == 1 || index($2, p ".") == 1 {print $1}'); do
      NAME=$(ps -A -o PID,NAME 2>/dev/null | awk -v id="$pid" '$1 == id {print $2}')
      CMD=$(cmd_of_pid "$pid")
      case "$CMD" in
        /system/bin/app_process*|app_process*) W="WRAPPED  " ;;
        *) W="unwrapped" ;;
      esac
      echo "   pid=$pid $NAME -> $W"
    done
  done < "$MODDIR/config/targets"
  echo
  echo "== zygote BOOTCLASSPATH:"
  for z in $(pgrep -f zygote64 2>/dev/null) $(pgrep -x zygote 2>/dev/null); do
    tr '\0' '\n' < "/proc/$z/environ" 2>/dev/null | grep BOOTCLASSPATH | sed 's/^/   /'
  done
  echo
  echo "adb logcat | grep --color=never -E 'FAKESC:|JCATrace' | tail -50"
  echo "  (private key = red, shared secret = magenta, AES = yellow, HMAC = blue)"
}

cmd_rescan() { sh "$MODDIR/service.sh"; }

cmd_refresh() {
  cat "$MODDIR/config/targets" > "$MODDIR/system/etc/jcatrace-targets" 2>/dev/null
  sh "$MODDIR/post-fs-data.sh" 2>/dev/null
  sh "$MODDIR/service.sh"
}

cmd_disable() {
  for p in $(getprop | grep -o '^\[wrap\.[^]]*\]' | tr -d '[]' 2>/dev/null); do
    [ -n "$RESETPROP" ] && "$RESETPROP" -p --delete "$p" 2>/dev/null
  done
  for pkg in $(grep -v '^\s*#' "$MODDIR/config/targets" 2>/dev/null | grep -v '^\s*$' | sed -e 's/:.*$//'); do
    am force-stop "$pkg" 2>/dev/null
  done
  echo "wrap props removed; targets force-stopped"
}

cmd_restore_pb() {
  if [ "$MODE" != "global" ]; then
    echo "not in global mode"
    exit 0
  fi
  if [ -f "$MODDIR/original/bootclasspath.pb" ]; then
    cp "$MODDIR/original/bootclasspath.pb" "$MODDIR/system/etc/classpaths/bootclasspath.pb"
    echo "restored bootclasspath.pb overlay"
  else
    echo "no pristine copy at $MODDIR/original/bootclasspath.pb"
  fi
}

case "${1:-status}" in
  status)     cmd_status ;;
  rescan)     cmd_rescan ;;
  refresh)    cmd_refresh ;;
  disable)    cmd_disable ;;
  restore_pb) cmd_restore_pb ;;
  *) echo "usage: sh tools.sh [status|rescan|refresh|disable|restore_pb]" ;;
esac
