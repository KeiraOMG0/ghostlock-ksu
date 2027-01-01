#!/usr/bin/env bash
# Host-side: push Magisk binaries + env scripts to the clone and bring MagiskSU up.
# Usage: bash deploy-magisk.sh [serial]   (default 127.0.0.1:5595)
# Expects the extracted x86_64 magisk libs in $LIBS (edit if they moved).
set -e
SERIAL="${1:-127.0.0.1:5595}"
HERE="$(cd "$(dirname "$0")" && pwd)"
LIBS="${LIBS:-$HERE/magisk-bin}"   # put libmagisk.so etc. here, or override LIBS=
A="adb -s $SERIAL"
$A connect "$SERIAL" >/dev/null 2>&1 || true
echo "[*] staging magisk binaries from $LIBS"
$A shell 'mkdir -p /data/local/tmp/mstage'
for f in libmagisk.so libmagiskinit.so libmagiskboot.so libmagiskpolicy.so libbusybox.so; do
  $A push "$LIBS/$f" /data/local/tmp/mstage/$f
done
$A push "$HERE/magisk-env.sh" /data/local/tmp/mstage/magisk-env.sh
$A push "$HERE/msu" /data/local/tmp/msu
echo "[*] installing as root (requires rootd already deployed)"
$A shell '/data/local/tmp/rootd -s -c "
mkdir -p /data/adb/magisk
cp /data/local/tmp/mstage/libmagisk.so       /data/adb/magisk/magisk
cp /data/local/tmp/mstage/libmagiskinit.so   /data/adb/magisk/magiskinit
cp /data/local/tmp/mstage/libmagiskboot.so   /data/adb/magisk/magiskboot
cp /data/local/tmp/mstage/libmagiskpolicy.so /data/adb/magisk/magiskpolicy
cp /data/local/tmp/mstage/libbusybox.so      /data/adb/magisk/busybox
chmod 755 /data/adb/magisk/* /data/local/tmp/msu
sh /data/local/tmp/mstage/magisk-env.sh
"'
echo "[*] done. MagiskSU: adb -s $SERIAL shell /data/local/tmp/rootd -s -c /data/local/tmp/msu"
