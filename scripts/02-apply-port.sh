#!/bin/bash
# 02-apply-port.sh - get the ported KernelSU-Next source tree.
#
# Two ways (pick one):
#  A) EASIEST - clone the full modified fork directly (recommended):
#       git clone -b ghostlock-4.19-x86_64 \
#         https://github.com/KeiraOMG0/ghostlock-ksu-next "$KSU_DIR"
#     then skip this script and go straight to 03-build-ksu.sh.
#  B) What this script does - clone upstream at the pinned base commit and apply
#     the port patch + new files from ../port/ (useful to review the exact diff).
set -e
HERE="$(cd "$(dirname "$0")/.." && pwd)"
KSU_DIR="${KSU_DIR:-$HOME/ksu_build/KernelSU-Next}"
FORK_URL="https://github.com/KeiraOMG0/ghostlock-ksu-next"
BASE_COMMIT="$(head -1 "$HERE/port/BASE_COMMIT.txt")"

if [ ! -d "$KSU_DIR/.git" ]; then
  echo "[port] cloning upstream KernelSU-Next into $KSU_DIR"
  echo "[port]   (or clone the full fork directly: git clone -b ghostlock-4.19-x86_64 $FORK_URL)"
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
echo "[port] (full modified source also published at: $FORK_URL)"
echo "[port] NOTE: the --defsym addresses in kernel/Kbuild are for ONE specific"
echo "       4.19.195 build (KASLR off). If your guest kernel differs, re-derive"
echo "       them (see docs/PORT.md -> 'Re-deriving symbol addresses')."
