#!/bin/bash
# 02-apply-port.sh - clone KernelSU-Next at the known-good base commit and apply
# the GhostLock 4.19/x86_64 port (patch + new files from ../port/).
set -e
HERE="$(cd "$(dirname "$0")/.." && pwd)"
KSU_DIR="${KSU_DIR:-$HOME/ksu_build/KernelSU-Next}"
BASE_COMMIT="$(head -1 "$HERE/port/BASE_COMMIT.txt")"

if [ ! -d "$KSU_DIR/.git" ]; then
  echo "[port] cloning KernelSU-Next into $KSU_DIR"
  git clone https://github.com/KernelSU-Next/KernelSU-Next "$KSU_DIR"
fi
cd "$KSU_DIR"
echo "[port] checking out base commit $BASE_COMMIT"
git fetch --all >/dev/null 2>&1 || true
git checkout "$BASE_COMMIT"

echo "[port] applying port patch"
git apply --check "$HERE/port/0001-ghostlock-4.19-x86_64-port.patch"
git apply "$HERE/port/0001-ghostlock-4.19-x86_64-port.patch"

echo "[port] copying new files"
cp "$HERE/port/compat419.h"    kernel/compat419.h
cp "$HERE/port/ksym_stubs.c"   kernel/ksym_stubs.c
cp "$HERE/port/pkg_observer.h" kernel/manager/pkg_observer.h

echo "[port] done. Ported tree at: $KSU_DIR/kernel"
echo "[port] NOTE: the --defsym addresses in kernel/Kbuild are for ONE specific"
echo "       4.19.195 build (KASLR off). If your guest kernel differs, re-derive"
echo "       them (see docs/PORT.md -> 'Re-deriving symbol addresses')."
