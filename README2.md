# ghostlock-ksu

**KernelSU-Next, ported to run as a runtime-loadable module on BlueStacks 5 "Pie64"
(Linux 4.19.195, x86_64, Android 9).** Build system, the port patch, late-load and
bring-up scripts, and a Zygisk (NeoZygisk) + LSPosed bring-up — for rooting **your
own** BlueStacks instance.

> **Built and verified against BlueStacks `5.22.150.1014`** (Pie64, kernel 4.19.195
> x86_64). It may work on other versions, but the kernel-symbol addresses are
> build-specific — **run `scripts/00-check-compat.sh` first** to see if your build
> matches or needs the addresses re-derived. See [`docs/COMPAT.md`](docs/COMPAT.md).

This is the part no existing tool does: a working **KernelSU** on BlueStacks' old
x86_64 guest kernel, with no kernel rebuild, no vendor source, and no modification of
BlueStacks' signed disks. Obtaining the *initial* root is a separate, already-solved
step you bring yourself (below).

> Single-user dev tooling for an emulator **you own and run locally**. This is a
> local privilege escalation that requires you to be at the machine — not a remote
> exploit. Don't use it on instances that aren't yours.

## What's here / what's not

**In this repo (all original / GPL-clean):**
- `port/` — the KernelSU-Next 4.19-x86_64 port as a patch against a pinned base
  commit, plus the new files (`compat419.h`, `ksym_stubs.c`, `pkg_observer.h`).
  The **full modified KernelSU-Next source tree** (GPLv2) is published as a fork:
  **https://github.com/KeiraOMG0/ghostlock-ksu-next** (branch `ghostlock-4.19-x86_64`).
- `scripts/01..03` — prepare a 4.19.195 kernel tree, apply the port, build `kernelsu.ko`.
- `scripts/ghostroot.sh` + `.bat` — one-click late-load: waits for the instance,
  loads the module, sets the manager, verifies `uid=0`.
- `scripts/root-menu.sh` + `.bat` — interactive control menu (deploy, root shell,
  status, KSU bring-up, Zygisk, Shizuku).
- `scripts/zygisk_boot.sh` — NeoZygisk + LSPosed bring-up (device-side).
- `docs/PORT.md` — the full technical writeup (the interesting part).
- `docs/ROOT-DAEMON-SPEC.md` — the `rootd` interface the scripts assume.

**NOT in this repo (by design):**
- **No exploit.** This repo ships no privilege-escalation code or binary. Getting
  the initial root is a prerequisite you satisfy yourself — see below.

## Getting the initial root (prerequisite)

Loading a kernel module needs `CAP_SYS_MODULE`, so you need root **first**. On the
vulnerable BlueStacks builds, the community **GhostLock** tool (the public
implementation of **CVE-2026-43499**, a FUTEX_PI use-after-free) gives a temporary
local root you can use to install a setuid helper. That CVE is public and was fixed
upstream around **April 2026**; use it only on your own instance.

- Find the public GhostLock / CVE-2026-43499 implementation (e.g. the "Root My
  Galaxy" project and related writeups) and run it on your instance to get uid 0.
- Use that root to drop a small **setuid-root helper** at `/data/local/tmp/rootd`
  per **[`docs/ROOT-DAEMON-SPEC.md`](docs/ROOT-DAEMON-SPEC.md)**. If it lands on a
  writable exec filesystem, the setuid bit survives reboot → permanent on-demand
  root, and you only reload the module each boot.

If your instance's BlueStacks build has already shipped the fix, it isn't vulnerable
to GhostLock and you'll need another root source that satisfies the same `rootd`
contract. **Check your build's patch status before assuming it's vulnerable.**

## Build (WSL / Linux host)

```bash
# 0. check your BlueStacks build matches (or learn it needs re-derived addresses):
./scripts/00-check-compat.sh
# 1. get a mainline 4.19.195 source tree, point KDIR at it, then:
KDIR=~/ksu_build/linux-4.19.195 ./scripts/01-prep-kernel.sh
# 2. get the ported KernelSU-Next source. Either clone the full fork directly:
git clone -b ghostlock-4.19-x86_64 \
  https://github.com/KeiraOMG0/ghostlock-ksu-next ~/ksu_build/KernelSU-Next
#    ...or apply the patch onto pinned upstream to review the diff:
KSU_DIR=~/ksu_build/KernelSU-Next ./scripts/02-apply-port.sh
# 3. build kernelsu.ko (SYMS = Module.symvers harvested from the target's modules):
KDIR=~/ksu_build/linux-4.19.195 \
KSUK=~/ksu_build/KernelSU-Next/kernel \
SYMS=~/ksu_build/ghost_symvers/Module.symvers \
  ./scripts/03-build-ksu.sh
```

Result: `kernelsu.ko` (~264 KB, vermagic matching 4.19.195). See **[`docs/PORT.md`]
(docs/PORT.md)** for why each config flag, the 28-undefined-symbol resolution, the
`--defsym` trick, and re-deriving addresses for a different build.

You also need **`ksud`** (KernelSU-Next's userspace daemon, x86_64, from their
release matching the manager) and the **KernelSU-Next manager APK**
(`com.rifsxd.ksunext`). All three layers are required — see `docs/PORT.md`.

## Run (Windows host, from your PC via adb)

Stage on the instance (once per boot, or persistently): `rootd`, `ksud`,
`kernelsu.ko` (as `/data/local/tmp/kernelsu_go.ko`), `zygisk_boot.sh`. Then:

```
scripts\ghostroot.bat            # one-click: wait -> load KSU -> set manager -> verify uid 0
scripts\ghostroot.bat --zygisk   # also bring up NeoZygisk + LSPosed
scripts\root-menu.bat            # interactive menu
```

`ghostroot.sh` is idempotent and waits out an offline/rebooting instance. The scripts
run `.sh` via Git Bash (fallback WSL) on Windows.

Once KSU is live, **apps request root from the KernelSU-Next manager** like on any
rooted device (Shizuku in root mode, etc.) — no Shizuku/wireless-debugging dance
needed; that was only ever a no-root workaround.

## Scope / limits

- Targets **BlueStacks 5.22.150.1014, Pie64, 4.19.195 x86_64** specifically. May
  work on other versions; the `--defsym` addresses are build-specific (re-derive
  for other builds — `docs/PORT.md`). Check first: `scripts/00-check-compat.sh`,
  `docs/COMPAT.md`.
- Root is runtime/temporary: the module reloads each boot; `rootd` (if setuid on a
  persistent fs) survives. No persistence into signed disks.
- **Zygisk:** zygote + app injection work via NeoZygisk; system_server/LSPosed
  framework is not fully active on this API-28 build (`docs/PORT.md`).

## Credits & licenses

- **KernelSU-Next** (GPLv2) — the upstream this ports. The port keeps its license;
  the patch applies on top of a pinned upstream commit (`port/BASE_COMMIT.txt`).
  Full modified source (GPLv2): https://github.com/KeiraOMG0/ghostlock-ksu-next
  (branch `ghostlock-4.19-x86_64`), a fork of KernelSU-Next with history preserved.
- **NeoZygisk** (JingMatrix, GPLv3) — the Zygisk implementation used.
- **CVE-2026-43499 / GhostLock** — public vulnerability, patched upstream ~April
  2026; referenced, not included.
- The 4.19/x86_64 port, build system, and bring-up scripts are provided under the
  same terms as their respective upstreams where derivative, MIT for the original
  scripts/docs. See `LICENSE`.
