# Root daemon interface (`rootd`) — bring your own root

This project ports **KernelSU-Next** to BlueStacks' 4.19 x86_64 kernel and loads it
at runtime. Loading a kernel module needs `CAP_SYS_MODULE`, i.e. **you must already
have root** on your own instance. This repo does **not** ship an exploit; obtaining
the initial root is out of scope (see the README for the public GhostLock route).

Everything here assumes a small **setuid-root helper** exists on the instance. The
bring-up scripts (`ghostroot.sh`, `root-menu.sh`) call it as `rootd`. You supply it.
Any mechanism that satisfies the contract below works — a setuid binary dropped by
a temp-root exploit, a helper you pushed while the instance was writable, etc.

## Contract

The scripts expect an executable at **`/data/local/tmp/rootd`** that:

1. **Runs a command as uid 0.**
   - `rootd -s -c '<shell command>'` runs `<shell command>` as root (uid 0) and
     returns its output/exit code. Implemented however you like (a setuid binary
     that `setresuid(0,0,0)` then `execl("/system/bin/sh","sh","-c",cmd)` is typical).
   - `rootd -s` (no `-c`) opens an interactive root shell.

2. **Is reachable without re-running the initial exploit.** The scripts run it many
   times per boot. A one-shot exploit that must re-fire each call is painful; the
   usual pattern is: the exploit, once, installs a **setuid-root** copy of a helper
   (`chown root:root rootd; chmod 06755 rootd`) so later calls are instant.

3. **(Recommended) survives reboot.** If `rootd` is setuid-root on a writable,
   non-`noexec` filesystem (e.g. `/data/local/tmp` on most setups), the setuid bit
   persists across reboots and you get **permanent on-demand root** without
   re-exploiting — `ghostroot.sh` then only needs to reload the LKM each boot.
   If your root source does not survive reboot, re-establish `rootd` after each boot
   before running the bring-up.

That's the whole contract. The KSU bring-up only ever calls `rootd -s -c '...'` to:
`insmod kernelsu.ko`, run `ksud`, restart zygote, and read state.

## What the scripts do with it (for reference)

```
rootd -s -c 'rmmod kernelsu 2>/dev/null; insmod /data/local/tmp/kernelsu_go.ko allow_shell=1 ghost_go=1'
rootd -s -c '/data/local/tmp/ksud debug set-manager <manager.pkg>'
rootd -s -c 'sh /data/local/tmp/zygisk_boot.sh'     # optional, Zygisk/LSPosed
```

## Security note

`rootd` is uid-0-on-demand for anything that can exec it. On a single-user dev
emulator you own, that's the point. Don't ship a `rootd` inside an image other
people run without understanding that it is, by design, a local root backdoor.
