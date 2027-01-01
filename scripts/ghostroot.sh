#!/usr/bin/env bash
# ============================================================================
#  ghostroot.sh - one-click "bring up full root" for BlueStacks Pie64_4.
#  PC-side: connects adb, waits for the instance to be online + booted, lets it
#  settle, loads KernelSU-Next, sets the manager, and verifies su. Idempotent.
#
#  Usage:   ./ghostroot.sh            # full root (KSU)
#           ./ghostroot.sh --zygisk   # also bring up NeoZygisk + LSPosed
#           SERIAL=127.0.0.1:5595 ./ghostroot.sh
#
#  Assumes the device already has (they survive reboot):
#    /data/local/tmp/rootd           (setuid-root helper - "bring your own root")
#    /data/local/tmp/ksud            (KernelSU userspace daemon)
#    /data/local/tmp/kernelsu_go.ko  (the ported KSU LKM)
#  If rootd is missing, run the exploit/deploy step first (root-menu.sh -> 1).
# ============================================================================
set -u

SERIAL="${SERIAL:-127.0.0.1:5595}"
SETTLE="${GHOSTLOCK_SETTLE:-30}"
MANAGER_PKG="${MANAGER_PKG:-com.rifsxd.ksunext}"
DO_ZYGISK=0
[ "${1:-}" = "--zygisk" ] && DO_ZYGISK=1

ROOTD=/data/local/tmp/rootd
KSUD=/data/local/tmp/ksud
KO=/data/local/tmp/kernelsu_go.ko

# locate adb: $ADB env, then PATH, then common locations. Override with ADB=...
ADB_CANDIDATES="${ADB:-}
$(command -v adb 2>/dev/null)
/c/Program Files/BlueStacks_nxt/HD-Adb.exe
$HOME/platform-tools/adb.exe
$HOME/Desktop/platform-tools/adb.exe"
ADB=""
while IFS= read -r c; do
  [ -n "$c" ] && [ -x "$c" ] && { ADB="$c"; break; }
done <<< "$ADB_CANDIDATES"
[ -z "$ADB" ] && { echo "[!] adb not found. Set ADB=/path/to/adb and re-run."; exit 1; }
adb() { "$ADB" -s "$SERIAL" "$@"; }

echo "[ghostroot] target $SERIAL"

# 1) wait for device ONLINE (handles offline/reboot gracefully)
"$ADB" connect "$SERIAL" >/dev/null 2>&1
online=0
for i in $(seq 1 60); do
  st="$("$ADB" -s "$SERIAL" get-state 2>/dev/null | tr -d '\r')"
  [ "$st" = "device" ] && { online=1; break; }
  printf "\r[ghostroot] waiting for device (state=%s) %d/60 " "${st:-none}" "$i"
  "$ADB" connect "$SERIAL" >/dev/null 2>&1; sleep 2
done
echo
[ "$online" = 1 ] || { echo "[!] $SERIAL never came online. Is the instance running?"; exit 1; }

# 2) wait for boot_completed
for i in $(seq 1 60); do
  r="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
  [ "$r" = "1" ] && break
  printf "\r[ghostroot] waiting for boot_completed %d/60 " "$i"; sleep 3
done
echo
[ "$r" = "1" ] || { echo "[!] boot not completed"; exit 1; }

# 3) settle (root hits more stably with a short pause after boot)
echo "[ghostroot] settling ${SETTLE}s..."; sleep "$SETTLE"

# 4) sanity: rootd present?
if ! adb shell "[ -u $ROOTD ] && echo ok" 2>/dev/null | tr -d '\r' | grep -q ok; then
  echo "[!] $ROOTD missing/not setuid. Run the exploit+deploy step first (root-menu.sh -> 1)."
  exit 1
fi

# 5) already rooted? (idempotent)
if adb shell "$KSUD debug version 2>/dev/null" | tr -d '\r' | grep -q 33808; then
  echo "[ghostroot] KSU already live."
else
  echo "[ghostroot] loading KernelSU-Next..."
  adb shell "$ROOTD -s -c 'rmmod kernelsu 2>/dev/null; insmod $KO allow_shell=1 ghost_go=1; sleep 1; $KSUD debug version; $KSUD debug set-manager $MANAGER_PKG'" 2>&1 | tr -d '\r'
fi

# 6) verify su
echo -n "[ghostroot] su check: "
adb shell "echo 'id; echo GHOSTROOT_OK' | $KSUD debug su" 2>/dev/null | tr -d '\r' | tr '\n' ' '
echo

# 7) optional zygisk
if [ "$DO_ZYGISK" = 1 ]; then
  echo "[ghostroot] bringing up NeoZygisk + LSPosed (zygote will blink)..."
  adb shell "$ROOTD -s -c 'sh /data/local/tmp/zygisk_boot.sh'" 2>&1 | tr -d '\r'
fi

echo "[ghostroot] done. Manager app: $MANAGER_PKG (apps request superuser from it)."
