#!/usr/bin/env bash
# ============================================================================
#  GhostLock root control menu  (BlueStacks Pie64 / kernel 4.19.195 x86_64)
#  bash rewrite of root-menu.bat. Run via Git Bash (root-menu.bat launcher),
#  WSL, or any bash. KernelSU-Next edition (Magisk options removed).
#
#  Features vs the old .bat:
#   - waits for adb device to come online instead of failing
#   - KernelSU-Next bring-up (insmod kernelsu.ko + ksud set-manager)
#   - ksud su shell
#   - Zygisk (NeoZygisk) + LSPosed injection bring-up
# ============================================================================
set -u

# --- config ------------------------------------------------------------------
# adb: $ADB env, then PATH, then common locations. Override with ADB=...
ADB_CANDIDATES="${ADB:-}
$(command -v adb 2>/dev/null)
/c/Program Files/BlueStacks_nxt/HD-Adb.exe
$HOME/platform-tools/adb.exe
$HOME/Desktop/platform-tools/adb.exe"
ADB=""
while IFS= read -r cand; do
  if [ -n "$cand" ] && [ -x "$cand" ]; then ADB="$cand"; break; fi
done <<< "$ADB_CANDIDATES"
if [ -z "$ADB" ]; then echo "[!] adb not found. Set ADB=/path/to/adb and re-run."; read -r _; exit 1; fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXPLOIT="$SCRIPT_DIR/../out/exploit_np"
DEV_EXPLOIT="/data/local/tmp/exploit_np"
ROOTD="/data/local/tmp/rootd"
KO_LOCAL_DEFAULT="$SCRIPT_DIR/../out/kernelsu_go.ko"   # optional; menu can also use the one already on device
DEV_KO="/data/local/tmp/kernelsu_go.ko"
KSUD="/data/local/tmp/ksud"
MANAGER_PKG="com.rifsxd.ksunext"
FIRE="PAYLOAD=1 RECVBLOCK=5000 RECVHOLDS=1 $DEV_EXPLOIT rchain bss 15 130"
PORT=1337
SERIAL="127.0.0.1:5595"
SETTLE="${GHOSTLOCK_SETTLE:-30}"   # seconds to let the instance settle after boot

# --- helpers -----------------------------------------------------------------
adb()  { "$ADB" -s "$SERIAL" "$@"; }
pause() { echo; read -r -p "Press Enter to continue..." _; }

# Wait until the device is listed as 'device' (online), not offline/missing.
# Returns 0 when online, 1 on timeout.
wait_online() {
  local tries="${1:-40}" i state
  "$ADB" connect "$SERIAL" >/dev/null 2>&1
  for i in $(seq 1 "$tries"); do
    state="$("$ADB" -s "$SERIAL" get-state 2>/dev/null | tr -d '\r')"
    if [ "$state" = "device" ]; then return 0; fi
    printf "\r[..] waiting for %s (state=%s) %d/%d " "$SERIAL" "${state:-none}" "$i" "$tries"
    "$ADB" connect "$SERIAL" >/dev/null 2>&1
    sleep 2
  done
  echo; echo "[!] $SERIAL did not come online."; return 1
}

# Wait for full boot (sys.boot_completed=1), then optional settle.
wait_boot() {
  local tries="${1:-60}" i r
  wait_online 60 || return 1
  for i in $(seq 1 "$tries"); do
    r="$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
    if [ "$r" = "1" ]; then
      printf "\r[+] boot_completed=1%*s\n" 20 ""
      return 0
    fi
    printf "\r[..] waiting for boot_completed %d/%d " "$i" "$tries"
    sleep 3
  done
  echo; echo "[!] boot not completed."; return 1
}

have_rootd() { adb shell "[ -u $ROOTD ] && echo yes" 2>/dev/null | tr -d '\r' | grep -q yes; }

# --- device picker -----------------------------------------------------------
pickdev() {
  clear
  echo "=========================================================="
  echo "  GhostLock root control  (KernelSU-Next edition)"
  echo "=========================================================="
  echo "  Pie64    = 127.0.0.1:5555  (MAIN  - do NOT exploit)"
  echo "  Pie64_4  = 127.0.0.1:5595  (clone - root target)"
  echo
  echo "  adb devices:"
  "$ADB" devices | sed 's/^/    /'
  echo
  read -r -p "Device serial [$SERIAL]: " ans
  [ -n "$ans" ] && SERIAL="$ans"
  "$ADB" connect "$SERIAL" >/dev/null 2>&1
}

# --- actions -----------------------------------------------------------------
do_deploy() {
  [ -f "$EXPLOIT" ] || { echo "[!] $EXPLOIT not found - build it first."; pause; return; }
  wait_online || { pause; return; }
  echo "[*] Pushing exploit..."
  adb push "$EXPLOIT" "$DEV_EXPLOIT" >/dev/null
  adb shell chmod 755 "$DEV_EXPLOIT"
  echo "[*] Firing exploit (retry-safe: if it crashes, reboot [8] and retry)..."
  adb shell "$FIRE"
  echo
  echo "[*] Verifying rootd..."
  adb shell "if [ -u $ROOTD ]; then echo [+] rootd OK; $ROOTD -s -c id; else echo [!] rootd MISSING - retry Deploy; fi"
  pause
}

do_shell() {
  wait_online || { pause; return; }
  echo "[*] Root shell ('exit' to leave)..."
  adb shell "if [ -u $ROOTD ]; then exec $ROOTD -s; else echo 'rootd not deployed - run Deploy root (1)'; fi"
  pause
}

do_cmd() {
  read -r -p "Command to run as root: " RCMD
  [ -z "$RCMD" ] && return
  wait_online || { pause; return; }
  adb shell "$ROOTD" -s -c "$RCMD"
  pause
}

do_status() {
  wait_online || { pause; return; }
  echo "----------------------------------------------------------"
  echo -n "boot_completed: "; adb shell getprop sys.boot_completed | tr -d '\r'
  echo -n "shell uid: ";      adb shell id -u | tr -d '\r'
  echo -n "rootd: ";          adb shell "if [ -u $ROOTD ]; then echo present; else echo MISSING; fi" | tr -d '\r'
  echo -n "KSU version: ";    adb shell "$KSUD debug version 2>/dev/null" | tr -d '\r'
  echo -n "zygiskd: ";        adb shell "$ROOTD -s -c 'ps -A | grep -iE zygisk | grep -v grep | head -1'" 2>/dev/null | tr -d '\r'
  echo "----------------------------------------------------------"
  pause
}

do_push() {
  [ -f "$EXPLOIT" ] || { echo "[!] $EXPLOIT not found."; pause; return; }
  wait_online || { pause; return; }
  echo "[*] Pushing exploit..."
  adb push "$EXPLOIT" "$DEV_EXPLOIT"
  adb shell chmod 755 "$DEV_EXPLOIT"
  echo "[*] Done."
  pause
}

do_reboot() {
  echo "[!] Relaunches $SERIAL (clone only). "
  read -r -p "Type YES to reboot: " YN
  [ "$YN" = "YES" ] || return
  adb shell reboot 2>/dev/null
  echo "[*] Reboot requested; waiting for it to come back..."
  sleep 5
  wait_boot || { pause; return; }
  echo "[*] Back up. Settling ${SETTLE}s (stability)..."
  sleep "$SETTLE"
  echo "[+] Ready. Deploy root (1) then KSU bring-up (9)."
  pause
}

# 9) Full KernelSU-Next bring-up: insmod kernelsu.ko + set-manager + verify
do_ksu_bringup() {
  wait_online || { pause; return; }
  have_rootd || { echo "[!] rootd missing - run Deploy root (1) first."; pause; return; }
  # stage the .ko if a local copy exists and the device one is absent/older
  if [ -f "$KO_LOCAL_DEFAULT" ]; then
    echo "[*] Pushing kernelsu_go.ko..."
    adb push "$KO_LOCAL_DEFAULT" "$DEV_KO" >/dev/null
  fi
  echo "[*] Loading KernelSU-Next (insmod + set-manager)..."
  adb shell "$ROOTD -s -c 'rmmod kernelsu 2>/dev/null; insmod $DEV_KO allow_shell=1 ghost_go=1; sleep 1; $KSUD debug version; $KSUD debug set-manager $MANAGER_PKG'"
  echo
  echo "[*] Quick su test:"
  adb shell "echo id | $KSUD debug su" 2>/dev/null | tr -d '\r'
  pause
}

# A) ksud su shell
do_ksu_su() {
  wait_online || { pause; return; }
  echo "[*] KernelSU root shell ('exit' to leave)..."
  adb shell "$KSUD debug su"
  pause
}

# Z) Zygisk (NeoZygisk) + LSPosed injection bring-up
do_zygisk() {
  wait_online || { pause; return; }
  have_rootd || { echo "[!] rootd missing - run Deploy root (1) first."; pause; return; }
  echo "[*] Ensuring KSU is loaded..."
  adb shell "$KSUD debug version 2>/dev/null | grep -q 33808 || $ROOTD -s -c 'insmod $DEV_KO allow_shell=1 ghost_go=1; $KSUD debug set-manager $MANAGER_PKG'" 2>/dev/null
  echo "[*] Starting NeoZygisk tracer + LSPosed daemon, then restarting zygote..."
  echo "    (the UI will blink as zygote re-forks; adb may drop for a few seconds)"
  adb shell "$ROOTD -s -c 'sh /data/local/tmp/zygisk_boot.sh'" 2>/dev/null
  echo "[*] zygote restarted; waiting for device..."
  sleep 5
  wait_boot || { pause; return; }
  echo "[*] Injection status:"
  adb shell "$ROOTD -s -c 'Z=\$(pidof zygote64); echo zygote64=\$Z; grep -l neozygisk /proc/\$Z/maps >/dev/null 2>&1 && echo \"[+] zygote INJECTED\" || echo \"[!] not injected\"; ps -A | grep -w lspd | grep -v grep | head -1'" 2>/dev/null | tr -d '\r'
  pause
}

do_shizuku() {
  wait_online || { pause; return; }
  echo "[*] Starting Shizuku in ROOT mode (app must already be installed)..."
  adb shell "$ROOTD -s -c 'pkill -9 -f shizuku_server 2>/dev/null; sleep 1; ps -A | grep shizuku_server | grep -v grep'" 2>/dev/null | tr -d '\r'
  echo "    Open the Shizuku app and tap Restart (for rooted devices); it should show 'running, root'."
  pause
}

# --- menu --------------------------------------------------------------------
pickdev
while true; do
  clear
  echo "=========================================================="
  echo "  Device: $SERIAL"
  echo "=========================================================="
  echo "  1) Deploy root      (push exploit, fire it, install rootd)"
  echo "  2) Root shell       (interactive root via rootd -s)"
  echo "  3) Run root command (one command as root)"
  echo "  4) Status           (boot / uid / rootd / KSU / zygisk)"
  echo "  5) Push exploit only"
  echo "  6) Pick a different device"
  echo "  7) Reboot this instance  [WARNING]"
  echo "  --- KernelSU-Next ---"
  echo "  9) KSU bring-up     (insmod kernelsu.ko + set-manager)"
  echo "  A) ksud su shell    (root shell via KernelSU)"
  echo "  Z) Zygisk+LSPosed   (NeoZygisk inject + LSPosed daemon)"
  echo "  S) Shizuku          (start in ROOT mode)"
  echo "  0) Quit"
  echo "----------------------------------------------------------"
  read -r -p "Choose: " CH
  case "$(printf '%s' "$CH" | tr '[:lower:]' '[:upper:]')" in
    1) do_deploy ;;
    2) do_shell ;;
    3) do_cmd ;;
    4) do_status ;;
    5) do_push ;;
    6) pickdev ;;
    7) do_reboot ;;
    9) do_ksu_bringup ;;
    A) do_ksu_su ;;
    Z) do_zygisk ;;
    S) do_shizuku ;;
    0) exit 0 ;;
    *) ;;
  esac
done
