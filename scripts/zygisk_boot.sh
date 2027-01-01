#!/system/bin/sh
# zygisk_boot.sh - device-side NeoZygisk + LSPosed injection bring-up.
# Run as root (via rootd -s -c 'sh /data/local/tmp/zygisk_boot.sh') AFTER KSU is loaded.
# Starts the NeoZygisk ptrace tracer on init, the LSPosed daemon, then restarts
# zygote so the fresh zygote + system_server get injected.
ZRoot=/data/adb/modules/zygisksu
LRoot=/data/adb/modules/zygisk_lsposed

echo "[zygisk] killing stale daemons"
pkill -9 -f zygisk-ptrace 2>/dev/null
pkill -9 -f zygiskd 2>/dev/null
pkill -9 -f zygisk-core 2>/dev/null
pkill -9 -f lspd 2>/dev/null
sleep 2
echo 0 > /proc/sys/kernel/printk_ratelimit 2>/dev/null

if [ ! -d "$ZRoot" ]; then echo "[zygisk] ERROR: NeoZygisk ($ZRoot) not installed"; exit 1; fi

echo "[zygisk] NeoZygisk post-fs-data + service (tracer attaches to init)"
( cd "$ZRoot" && sh ./post-fs-data.sh >/dev/null 2>&1 && sh ./service.sh >/dev/null 2>&1 )
sleep 3
echo "[zygisk] init TracerPid: $(grep TracerPid /proc/1/status 2>/dev/null)"

if [ -d "$LRoot" ]; then
  echo "[zygisk] starting LSPosed daemon"
  ( cd "$LRoot" && ./daemon --force >/dev/null 2>&1 & )
  sleep 3
fi

echo "[zygisk] restarting zygote (injects fresh zygote + system_server)"
setprop ctl.restart zygote
sleep 10

Z=$(pidof zygote64)
SS=$(pidof system_server)
echo "[zygisk] zygote64=$Z system_server=$SS"
if [ -n "$Z" ] && grep -q neozygisk /proc/$Z/maps 2>/dev/null; then
  echo "[zygisk] OK: zygote injected (libzygisk mapped)"
else
  echo "[zygisk] WARN: zygote not injected yet"
fi
ps -A | grep -w lspd | grep -v grep | head -1
