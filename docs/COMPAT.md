# Compatibility

## Target this port was built and verified against

| | |
|---|---|
| **BlueStacks version** | **5.22.150.1014** |
| Instance type | Pie64 (Android 9 / SDK 28) |
| Kernel | Linux **4.19.195** x86_64 |
| Build stamp | `#1 SMP PREEMPT Mon Nov 24 23:20:14 IST 2025` |
| `/proc/version` | `Linux version 4.19.195 (build@build_18) (gcc version 4.6 20120106 (prerelease) (GCC), GNU ld (GNU Binutils) 2.23.2) #1 SMP PREEMPT Mon Nov 24 23:20:14 IST 2025` |

### Reference hashes

```
/proc/version  sha256 = 895dc294d9064aa98759de1a9658773f57c424efe56306dbc8e5f14d88db587d
bzImage        sha256 = 8d7bfdc4b070ba828ea9df405b0e60d198dabe0b8225c949071a2e1d970cd4e3
```

## Will it work on other BlueStacks versions?

**Maybe.** The port has two kinds of dependency on the exact kernel:

1. **Build-specific (hard):** the 20 `--defsym` kernel-symbol addresses in
   `kernel/Kbuild` are absolute addresses valid only because KASLR is off *and*
   because they came from **this** kernel image. A different kernel build almost
   certainly places those symbols elsewhere, so the module would bind to wrong
   addresses and misbehave or crash. These **must be re-derived** for a different
   build (see `PORT.md` → "Re-deriving symbol addresses").

2. **Version-specific (softer):** the compat shims and stubs target 4.19.x with
   SELinux disabled and `CONFIG_KPROBES` off. A very different kernel version
   (5.x/6.x) would need different shims; a different 4.19.x *might* just work once
   the addresses are re-derived.

So:

- **Same BlueStacks 5.22.150.1014 build** → works as shipped.
- **Different BlueStacks version, still kernel 4.19.195, same build stamp** → very
  likely works as shipped.
- **Different 4.19.195 build (different timestamp/compiler)** → re-derive the
  `--defsym` addresses + re-harvest `Module.symvers`, then it should work.
- **Different kernel version entirely** → expect real porting work.

## Check before you build

Run the compatibility check against your instance:

```bash
./scripts/00-check-compat.sh                      # hashes /proc/version over adb
./scripts/00-check-compat.sh /path/to/bzImage     # also hashes an extracted kernel
```

It compares your build's `/proc/version` hash (instant, on-device) and, if you
supply one, an extracted `bzImage` hash (definitive) against the reference values
above, and tells you whether to build as-is or re-derive addresses first.

Trying it on a mismatched build is **crash-safe**: the worst case is a guest kernel
oops that reboots the VM (`panic_on_oops=1`), which self-restarts — nothing touches
the signed disks. So "likely OK" is safe to just try.
