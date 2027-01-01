# Porting KernelSU-Next to BlueStacks Pie64 (Linux 4.19.195, x86_64)

How KernelSU-Next — written for modern (6.x) ARM64 GKI kernels — was made to build
and run as a **loadable module** on BlueStacks' ancient 4.19.195 **x86_64** guest
kernel, with **no kernel source patch and no vendor source**. This is the novel part
of the project; the rooting itself reuses a public, patched CVE (see README).

## The target

BlueStacks 5 "Pie64" runs Android 9 (SDK 28) on a custom **4.19.195 x86_64** kernel
inside a VirtualBox VM. Relevant properties, confirmed on the live guest:

- Loads **unsigned, out-of-tree modules**: `CONFIG_MODULE_SIG` not enforced,
  `CONFIG_MODULE_FORCE_LOAD=y`, the shipped `bst*.ko` are unsigned.
- **SELinux is hard-disabled** (`getenforce` = Disabled; `setenforce` fails). No
  domain transitions — every process ends up `u:r:kernel:s0`.
- **KASLR off** (kernel text at its link-time address), **SMAP/SMEP off**.
- `CONFIG_KPROBES` **off**. `CONFIG_HAVE_KRETPROBES` unusable.
- No Treble, monolithic signed `/system` (not touched here).

These make a normally-hard late-load *tractable*: unsigned modules load, and with
KASLR off, non-exported kernel symbols sit at known absolute addresses.

## Why a module at all (and how it hooks without kprobes)

KernelSU-Next supports an **x86_64 syscall-dispatcher patch**
(`CONFIG_KSU_X86_PATCH_SYSCALL_DISPATCHER=y`) intended for x86_64 kernels older than
6.7 that can't use its newer hook. At load it runtime-patches `do_syscall_64` so the
su-path syscalls (`setresuid`, `execve`/`execveat`, `newfstatat`, `faccessat`) route
through KSU. This is exactly what a late-loaded LKM needs — **no kernel rebuild, no
kprobes.** The kprobe-based paths (manager supercall tracking, some tracepoint work)
are converted to the dispatcher or stubbed, since `CONFIG_KPROBES` is off on target.

## The three layers

Root via KSU is **not** just the module. You need all three:

1. **`kernelsu.ko`** — the ported LKM (this repo builds it).
2. **`ksud`** — KSU-Next's Rust userspace daemon (provides su sessions; from the
   KernelSU-Next release matching the manager, x86_64 build).
3. **Manager APK** — `com.rifsxd.ksunext`; populates the allowlist. The kernel only
   trusts a manager whose signature matches `KSU_MANAGER_PACKAGE`/the built-in hash.

Flow: manager → supercall → kernel installs ksu fd → manager authorizes apps →
allowlist → app execs su → sucompat redirect → `ksud` → root shell.

## Making it compile on 4.19

KSU-Next assumes 6.x APIs. The port (`compat419.h`, force-included via `KCFLAGS`)
shims what 4.19 lacks:

- `__nocfi`, `fallthrough`, `untagged_addr`, `TWA_RESUME`.
- `copy_from/to_kernel_nofault` → `probe_kernel_read/write`.
- `strncpy_from_user_nofault` → `strncpy_from_unsafe_user`.
- `security_inode_init_security_anon` → no-op.
- pulls in headers 4.19 splits differently (`asm/pgtable.h`, `sched/task.h`,
  `task_work.h`, `mount.h`, `uapi/fs.h`, `pid.h`, `sched/signal.h`).
- Shim headers in the kernel tree: `linux/pgtable.h`→`asm/pgtable.h`,
  `uapi/linux/mount.h`→`uapi/fs.h`, `linux/minmax.h`→`linux/kernel.h`.

Features not needed on this target are **stubbed** (compiled, not used), because the
target has SELinux disabled and some subsystems absent:

- `selinux/*` (getenforce→false), `feature/selinux_hide.c`
- `infra/{file_wrapper,su_mount_ns,seccomp_cache}.c`, `manager/pkg_observer.c`
- seccomp `filter_count` guarded (5.9+ field).

`flask.h`/`av_permissions.h` are still *needed to compile* some includes, so the
kernel is configured with `SECURITY_SELINUX=y` purely so `make prepare` generates
them (`01-prep-kernel.sh`).

## Making it link (the 28 undefined symbols)

After MODPOST, 28 symbols were undefined. Split three ways:

- **8 genuinely absent** → stubbed in `ksym_stubs.c` (in Kbuild's obj list) and
  built with `-fno-stack-protector`: `__stack_chk_fail`,
  `register_kprobe`/`unregister_kprobe`/`register_kretprobe`/`unregister_kretprobe`
  (KPROBES off → `-ENOSYS`), `path_umount` (5.9+), `seccomp_filter_release`,
  `ksu_security_secctx_to_secid`.
- **20 present-but-not-exported** → bound at **module link time** with
  `ldflags-y += --defsym=<name>=0x<addr>` in `kernel/Kbuild`. KASLR off makes the
  absolute addresses valid. Examples: `find_task_by_vpid`, `get_task_cred`,
  `init_mm`, `selinux_state`, `kallsyms_lookup_name`, `__tracepoint_sys_enter/exit`,
  `avc_has_perm`, `task_work_add`, `tasklist_lock`, `uts_sem`, …
  **Gotcha:** do *not* add these to `Module.symvers` — that makes the kernel try to
  resolve them as module *dependencies* at insmod and fail. `--defsym` binds them
  into the module image at LD time instead.

### Module.symvers

The module needs `__versions` CRCs and a `vermagic` that the target accepts. Harvest
a `Module.symvers` from the **target's own shipped modules** (the CRCs are embedded
in the `bst*.ko`) so MODVERSIONS matches; `module_layout` CRC on this build is
`0x94f7c6c1`. Pass it as `KBUILD_EXTRA_SYMBOLS` (`SYMS=`). `MODULE_FORCE_LOAD=y`
plus matching vermagic is the belt-and-suspenders.

## struct module layout

`CONFIG_JUMP_LABEL` and `CONFIG_FUNCTION_TRACER` change `struct module`'s layout. If
the build kernel's config disagrees with the target's, the loaded module's layout is
wrong and insmod rejects it or it crashes. Build with **both OFF** (matches target).
Also use the **frame-pointer unwinder**, not ORC — ORC pulls in objtool /
`STACK_VALIDATION`, which fails to link under modern host GCC.

## Re-deriving symbol addresses (for a different build)

The `--defsym` addresses in `kernel/Kbuild` are for **one specific** 4.19.195 build.
If your guest kernel differs (different BlueStacks version / config), re-derive them:

1. Get the target `vmlinux`/`bzImage` (extract from the guest) and a symbol source
   (`/proc/kallsyms` if readable as root, or disassemble).
2. With KASLR off, the link-time address == the runtime address.
3. Update each `--defsym=<name>=0x<addr>` in `kernel/Kbuild`.
4. Re-harvest `Module.symvers` from *that* build's modules.

## Loading

```
insmod kernelsu.ko allow_shell=1 ghost_go=1
```

`allow_shell=1` auto-allows the shell uid (still needs `ksud` for the session).
(`ghost_go=1` is the GhostLock build's init trigger — the module-param callback that
runs `kernelsu_init`, since the dispatcher build doesn't use the normal module_init
path.) Check `/sys/module/kernelsu/initstate` = `live`. **printk from the module is
invisible** on this BlueStacks setup (even a trivial test module's printk never
reaches dmesg/`/dev/kmsg`), so ground truth is *behavior* + the guest serial console.

## Zygisk on a SELinux-disabled guest

Dr-TSNG's Zygisk Next rejects peers with an unexpected SELinux context, and here
*every* process is `u:r:kernel:s0` (SELinux disabled), so it refuses to inject.
**NeoZygisk** (ptrace-based, traces init and injects zygote at fork) tolerates this
and works: zygote + app injection succeed. system_server injection is still open
(its fork signature doesn't match on this API-28 build) — so app-level Zygisk modules
work, but LSPosed's framework (which lives in system_server) is not fully active.
`zygisk_boot.sh` brings up the NeoZygisk tracer + LSPosed daemon + zygote restart.
