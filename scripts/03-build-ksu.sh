#!/bin/bash
# 03-build-ksu.sh - build kernelsu.ko for BlueStacks Pie64 (4.19.195 x86_64).
# Run AFTER 01-prep-kernel.sh and 02-apply-port.sh. Produces kernelsu.ko.
#   KDIR = prepared linux-4.19.195 source tree (from 01)
#   KSUK = ported KernelSU-Next/kernel dir (from 02)
#   SYMS = a Module.symvers harvested from the TARGET's shipped modules, so the
#          __versions CRCs and vermagic match (see docs/PORT.md -> 'Module.symvers').
KDIR="${KDIR:-$HOME/ksu_build/linux-4.19.195}"
KSUK="${KSUK:-$HOME/ksu_build/KernelSU-Next/kernel}"
SYMS="${SYMS:-$HOME/ksu_build/ghost_symvers/Module.symvers}"
cd "$KSUK"
rm -f kernelsu.ko *.mod.c 2>/dev/null
make -C "$KDIR" M="$KSUK" \
  CONFIG_KSU=m CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y \
  KBUILD_EXTRA_SYMBOLS="$SYMS" \
  KCFLAGS="-include $KSUK/compat419.h -fno-stack-protector" \
  modules 2>&1 | grep -E "error:|Error [12]|WARNING.*undefined|MODPOST|LD \[M\]" | head -30
echo "=== final undefined (non-standard) check ==="
nm "$KSUK/kernelsu.ko" 2>/dev/null | grep " U " | awk '{print $2}' | grep -E "tracepoint_sys|__x64_sys_close|alloc_uid|avc_has_perm|find_task_by_vpid|selinux_state|kallsyms_lookup|init_mm|get_task_cred|free_uid|change_pid|task_work_add|tasklist_lock|uts_sem|ext4_unreg|native_set_fixmap|strncpy_from_unsafe" | head
echo "=== if empty above, the 20 are BOUND. vermagic: ==="
modinfo "$KSUK/kernelsu.ko" 2>/dev/null | grep vermagic
ls -la "$KSUK/kernelsu.ko" 2>/dev/null
