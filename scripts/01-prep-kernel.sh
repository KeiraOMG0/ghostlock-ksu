#!/bin/bash
# 01-prep-kernel.sh - prepare a mainline linux-4.19.195 tree to build the
# KernelSU-Next LKM against, matching the BlueStacks Pie64 guest kernel
# (4.19.195 x86_64, VirtualBox guest). Run once.
#
# Edit KDIR to your extracted linux-4.19.195 source tree.
set -e
KDIR="${KDIR:-$HOME/ksu_build/linux-4.19.195}"
cd "$KDIR"

echo "[prep] base config"
make x86_64_defconfig >/dev/null

# --- critical config choices (see docs/PORT.md for WHY) ------------------------
# SMP+PREEMPT to match the guest; modules loadable + force-load + MODVERSIONS;
# module signing OFF (target does not enforce it).
./scripts/config --enable SMP --enable PREEMPT --disable PREEMPT_VOLUNTARY
./scripts/config --enable MODULES --enable MODULE_UNLOAD --enable MODVERSIONS \
                 --enable MODULE_FORCE_LOAD --disable MODULE_SIG
# JUMP_LABEL / FUNCTION_TRACER OFF: they change struct module layout; leaving them
# on makes the built .ko's layout disagree with the target and insmod rejects it.
./scripts/config --disable JUMP_LABEL --disable FUNCTION_TRACER --disable DYNAMIC_FTRACE
# Frame-pointer unwinder instead of ORC: ORC pulls in objtool/STACK_VALIDATION,
# which fails to link under modern host GCC. Frame pointers build cleanly.
./scripts/config --disable UNWINDER_ORC --enable UNWINDER_FRAME_POINTER \
                 --disable STACK_VALIDATION --disable RETPOLINE --disable LIVEPATCH
# SELinux enabled ONLY so the build generates flask.h/av_permissions.h that some
# KSU sources include. (The live target has SELinux *disabled*; the port stubs out
# KSU's SELinux integration - it is compiled, not used.)
./scripts/config --enable SECURITY --enable SECURITY_SELINUX
# KALLSYMS_ALL: lets the module resolve non-exported symbols at runtime as a
# fallback to the build-time --defsym addresses.
./scripts/config --enable KALLSYMS --enable KALLSYMS_ALL

make olddefconfig >/dev/null
echo "[prep] config set:"
grep -E "JUMP_LABEL is not set|FUNCTION_TRACER is not set|UNWINDER_FRAME_POINTER=y|STACK_VALIDATION|SECURITY_SELINUX=y|MODVERSIONS=y|KALLSYMS_ALL=y" .config || true

echo "[prep] make prepare (generates flask.h, bounds.h, asm-offsets, module vers)"
make -j"$(nproc)" prepare

echo "[prep] flask.h / av_permissions.h:"
find . -name flask.h -o -name av_permissions.h 2>/dev/null
echo "[prep] done. Kernel tree ready at: $KDIR"
