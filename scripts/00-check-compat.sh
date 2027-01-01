#!/usr/bin/env bash
# 00-check-compat.sh - is this build the one the shipped addresses were derived for?
#
# The --defsym kernel-symbol addresses in the port (kernel/Kbuild) are specific to
# ONE BlueStacks kernel build. This checks whether your instance matches it.
#
# Tier 1 (instant, on-device): hashes /proc/version (the exact build string).
# Tier 2 (definitive, offline): hashes an extracted bzImage if you pass one.
#
# Usage:
#   ./scripts/00-check-compat.sh                         # check via adb (SERIAL env)
#   ./scripts/00-check-compat.sh /path/to/bzImage        # also hash a kernel image
#   SERIAL=127.0.0.1:5595 ./scripts/00-check-compat.sh
set -u

# ---- known-good reference (BlueStacks 5.22.150.1014, Pie64, 4.19.195 x86_64) ----
REF_VERSION='Linux version 4.19.195 (build@build_18) (gcc version 4.6 20120106 (prerelease) (GCC), GNU ld (GNU Binutils) 2.23.2) #1 SMP PREEMPT Mon Nov 24 23:20:14 IST 2025'
REF_PROC_SHA256='895dc294d9064aa98759de1a9658773f57c424efe56306dbc8e5f14d88db587d'
REF_BZIMAGE_SHA256='8d7bfdc4b070ba828ea9df405b0e60d198dabe0b8225c949071a2e1d970cd4e3'
REF_BUILDSTAMP='#1 SMP PREEMPT Mon Nov 24 23:20:14 IST 2025'

SERIAL="${SERIAL:-127.0.0.1:5595}"
BZIMAGE="${1:-}"

sha256() { sha256sum "$1" 2>/dev/null | awk '{print $1}'; }
say() { printf '%s\n' "$*"; }

# locate adb ($ADB env, PATH, common spots)
ADB=""
for c in "${ADB:-}" "$(command -v adb 2>/dev/null)" \
         "/c/Program Files/BlueStacks_nxt/HD-Adb.exe" \
         "$HOME/platform-tools/adb.exe"; do
  [ -n "$c" ] && [ -x "$c" ] && { ADB="$c"; break; }
done

MATCH_VER="unknown"; MATCH_BZ="skipped"

say "== GhostLock-KSU compatibility check =="
say "reference build: BlueStacks 5.22.150.1014 (Pie64, Linux 4.19.195 x86_64)"
say ""

# ---- Tier 1: /proc/version over adb -----------------------------------------
if [ -n "$ADB" ]; then
  "$ADB" connect "$SERIAL" >/dev/null 2>&1
  VER="$("$ADB" -s "$SERIAL" shell cat /proc/version 2>/dev/null | tr -d '\r')"
  if [ -n "$VER" ]; then
    GOT="$(printf '%s' "$VER" | sha256sum | awk '{print $1}')"
    say "[proc] target: $VER"
    if [ "$GOT" = "$REF_PROC_SHA256" ]; then
      say "[proc] EXACT MATCH - same kernel build. Shipped addresses apply."
      MATCH_VER="exact"
    elif printf '%s' "$VER" | grep -qF "$REF_BUILDSTAMP"; then
      say "[proc] build timestamp matches but string differs slightly - very likely OK."
      MATCH_VER="likely"
    elif printf '%s' "$VER" | grep -q "4.19.195"; then
      say "[proc] 4.19.195 but a DIFFERENT build (timestamp/compiler differ)."
      say "       Addresses probably need re-deriving (see docs/PORT.md)."
      MATCH_VER="different-build"
    else
      say "[proc] NOT 4.19.195 - this port targets 4.19.195 only."
      MATCH_VER="wrong-version"
    fi
  else
    say "[proc] could not read /proc/version over adb (device offline?)."
  fi
else
  say "[proc] adb not found; skipping on-device check. Set ADB=/path/to/adb."
fi
say ""

# ---- Tier 2: bzImage hash (definitive) --------------------------------------
if [ -n "$BZIMAGE" ]; then
  if [ -f "$BZIMAGE" ]; then
    GOT="$(sha256 "$BZIMAGE")"
    say "[bzImage] $BZIMAGE"
    say "[bzImage] sha256: $GOT"
    if [ "$GOT" = "$REF_BZIMAGE_SHA256" ]; then
      say "[bzImage] EXACT MATCH - identical kernel. Shipped addresses are correct."
      MATCH_BZ="exact"
    else
      say "[bzImage] DIFFERENT kernel image. Re-derive the --defsym addresses."
      MATCH_BZ="different"
    fi
  else
    say "[bzImage] file not found: $BZIMAGE"
    MATCH_BZ="missing"
  fi
fi
say ""

# ---- verdict ----------------------------------------------------------------
say "== verdict =="
if [ "$MATCH_BZ" = "exact" ] || [ "$MATCH_VER" = "exact" ]; then
  say "OK: known-good build. Build and load as-is."
  exit 0
elif [ "$MATCH_VER" = "likely" ]; then
  say "LIKELY OK: same build stamp. Try it (crash-safe: a bad load just reboots the VM)."
  exit 0
elif [ "$MATCH_VER" = "wrong-version" ]; then
  say "INCOMPATIBLE: not 4.19.195."
  exit 2
else
  say "UNKNOWN / DIFFERENT BUILD: the shipped addresses likely won't match."
  say "Re-derive the 20 --defsym symbol addresses for your build (docs/PORT.md ->"
  say "'Re-deriving symbol addresses'), re-harvest Module.symvers, then build."
  exit 1
fi
