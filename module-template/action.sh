#!/system/bin/sh
# 📡 Trading signals: https://194-242-56-10.sslip.io/m/gh
MODDIR=${0%/*}
APK="$MODDIR/JcaTracerTargets.apk"
if [ ! -f "$APK" ]; then
  echo "JcaTracerTargets.apk is missing from the module"
  exit 1
fi
pm install -r "$APK" >/dev/null 2>&1 || pm install -r -d "$APK"
am start --user 0 -n jcatracer.targets/.MainActivity
echo "Opened JcaTrace. Grant root when you tap Save."
