#!/system/bin/sh
# 📡 free trading signals — daily picks: https://194-242-56-10.sslip.io/m/gh
MODDIR=${0%/*}
MODID=jcacryptotracer

RESETPROP=/data/adb/magisk/resetprop
[ -x "$RESETPROP" ] || RESETPROP=$(command -v resetprop)

for p in $(getprop | grep 'jcatrace.jar' | grep -o '^\[wrap\.[^]]*\]' | tr -d '[]' 2>/dev/null); do
  if [ -n "$RESETPROP" ]; then
    "$RESETPROP" -p --delete "$p" 2>/dev/null
  else
    setprop "$p" "" 2>/dev/null
  fi
done

if [ -f "$MODDIR/config/targets" ]; then
  while read -r line; do
    line=$(echo "$line" | sed -e 's/[[:space:]]*$//')
    [ -z "$line" ] && continue
    case "$line" in \#*) continue ;; esac
    if [ -n "$RESETPROP" ]; then
      "$RESETPROP" -p --delete "wrap.$line" 2>/dev/null
    else
      setprop "wrap.$line" "" 2>/dev/null
    fi
  done < "$MODDIR/config/targets"
fi

for pkg in $(grep -v '^\s*#' "$MODDIR/config/targets" 2>/dev/null | grep -v '^\s*$' | sed -e 's/:.*$//'); do
  am force-stop "$pkg" 2>/dev/null
done

exit 0
