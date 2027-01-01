#!/bin/bash
# 03-build-ksu-debug.sh - same as 03-build-ksu.sh but CONFIG_KSU_DEBUG=y, which
# keeps the /sys/module/kernelsu/ kobject (non-debug self-hides it) and defaults
# allow_shell=true. Useful while bringing the driver up on a new target.
KDIR="${KDIR:-$HOME/ksu_build/linux-4.19.195}"
KSUK="${KSUK:-$HOME/ksu_build/KernelSU-Next/kernel}"
SYMS="${SYMS:-$HOME/ksu_build/ghost_symvers/Module.symvers}"
cd "$KSUK"
rm -f kernelsu.ko *.mod.c 2>/dev/null
make -C "$KDIR" M="$KSUK" \
  CONFIG_KSU=m CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y CONFIG_KSU_DEBUG=y \
  KBUILD_EXTRA_SYMBOLS="$SYMS" \
  KCFLAGS="-include $KSUK/compat419.h -fno-stack-protector -DCONFIG_KSU_DEBUG=1" \
  modules 2>&1 | grep -E "error:|Error [12]|WARNING.*undefined|LD \[M\]" | head
ls -la "$KSUK/kernelsu.ko" 2>/dev/null
