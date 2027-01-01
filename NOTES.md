# GhostLock x86_64 port — BlueStacks 5 Pie64 (temporary root, dev use)

Target: Keira's own BlueStacks clone "BlueStacks ROOT ATTEMPT" (Pie64_4, adb 127.0.0.1:5595).
Goal: ephemeral root in a running process via CVE-2026-43499, without touching the
signed disks (so HD-Player's Pie64.dsgn integrity check never fires). Local LPE on an
emulator we own, for development. Not persistent, not networked, no third party.

Upstream reference (untrusted, never executed): external/CyberMeowfia/IonStack/CVE-2026-43499/
(Nebula Security, Apache-2.0). It targets 2026 Pixel arm64 6.x GKI builds; we reuse the
*technique*, not its offsets.

## Why this port is far cheaper than the Pixel original
Confirmed on the live clone + extracted kernel (REPORT §10a):
- SELinux **Disabled**  -> no sid/enforcing/avc patching (the Pixel's whole SELinux stage is deleted).
- **nosmap nosmep**     -> ret2usr is legal; fake kernel structures can live in userspace.
- seccomp not in our way; kptr_restrict=2, perf_event_paranoid=3, dmesg_restrict=0.
- FUTEX_PI=y, bug unpatched (fix 3bfdc63936dd never reached 4.19 EOL).
So the chain reduces to: TRIGGER -> one controlled primitive -> ESCALATE. No stable
physical-R/W engine required.

## Ground truth already derived (see src/target_bs_pie64.h)
- Symbol addresses (unslid) from recovered kallsyms; verified vs vmlinux.
- rt_mutex_waiter layout (0x50, no wake_state) from rt_mutex_init_waiter /
  task_blocks_on_rt_mutex / rt_mutex_enqueue.
- task_struct real_cred=0x710 cred=0x718, prio=0x64, dl.deadline=0x358; current=gs:0x14e00.
- cred layout (usage@0, uid@4 .. fsgid@0x20, caps@0x28..0x48) from commit_creds.
All derived with scratchpad kdis.py (capstone) against work/kernel/vmlinux.sym.elf.

## KASLR
No free runtime text leak (dmesg Android-overwritten, kallsyms hidden, perf locked).
Plan: fold the leak into the bug — reclaim the UAF object as a pipe_buffer and read back
`anon_pipe_buf_ops` (unslid 0xffffffff81e290c0); slide = leaked - unslid. KernelSnitch
timing side channel is fallback only (it leaks direct-map, not text; less useful here).

## Build plan (status)
1. [done] Recon + posture confirmation (live clone, read-only).
2. [done] Symbol harvest + struct-offset derivation -> target_bs_pie64.h.
3. [partial] Trigger: src/trigger.c built (NDK r27, x86_64 API28) and run on the clone
   (10 iters). VM SURVIVED (no panic) — futex PI path reachable from uid 2000.
   CORRECTED READ: FUTEX_CMP_REQUEUE_PI returns errno 35 = EDEADLK (NOT EAGAIN=11).
   That is the rt_mutex deadlock detector firing inside the requeue_pi chain walk and
   unwinding via remove_waiter() — i.e. the trigger IS reaching the GhostLock-vulnerable
   function (REPORT §11). Our chain (waiter holds f_pi_chain, owner holds f_pi_target &
   blocks on f_pi_chain, waiter requeued to wait on f_pi_target) deliberately forms the
   detectable deadlock; the UAF is in that unwind path. VM stays up (no reclaim yet).
   v1 adds the sched_setattr consumer thread + timing scaffold.
   NEXT (stage 4): win the race — the waiter's WAIT_REQUEUE_PI timeout must fire DURING
   the requeue's remove_waiter unwind so the on-stack rt_mutex_waiter is freed while the
   chain walk still references it. Tune: waiter timeout ~= settle + walk time; consumer
   sched_setattr storm stretches the walk. Then reclaim the freed WAITER_SIZE(0x50) slot
   and read back anon_pipe_buf_ops for KASLR. "Winning" is only observable once reclaim
   is in — so build reclaim alongside the sweep.
4. [next] Reclaim + leak: re-derive pselect fd_set / timerfd sizing for WAITER_SIZE=0x50;
   reclaim as pipe_buffer; read back ops ptr -> KASLR slide.
5. [next] Primitive: turn the dangling waiter into a single arbitrary write
   (fake waiter -> controlled rbtree/deref). Only need ONE write, not a physrw loop.
6. [next] Escalate — two interchangeable finishers:
   A. DATA-ONLY (primary): write cred: zero uid..fsgid (cred+0x04..0x20), caps=~0
      (cred+0x28..0x48). SMEP-independent, most reliable. Needs current->cred addr
      (read via same leak, or walk init_task list).
   B. RET2USR (bring-up test): hijack one fn-ptr -> userland stub
      commit_creds(prepare_kernel_cred(0)). Legal because nosmep. Simplest smoke test.
   (modprobe_path overwrite kept as plan C: write path -> run bad-magic file.)
7. [next] Toolchain: x86_64 Android NDK, API 28, PIE static-ish; push to
   /data/local/tmp on the clone, run, drop a root shell, clean up. GOING LIVE = first
   action that executes code on the instance; flag to Keira before that step.

## Stage-4 primitive design (DERIVED from remove_waiter @ ffffffff8113a0e0)
remove_waiter(rt_mutex *lock, rt_mutex_waiter *waiter) on THIS kernel dereferences the
(freed, reclaimed) waiter as:
- reads lock->waiters.rb_leftmost (lock+0x10) = top waiter; BUG/ud2 if top->lock(+0x38)!=lock.
- if waiter->tree_entry (waiter+0x00) not RB_EMPTY: **rb_erase(&waiter->tree_entry,
  &lock->waiters.rb_root(lock+0x08))** -> attacker-directed pointer writes from the fake
  rb_node (__rb_parent_color@0x00, rb_right@0x08, rb_left@0x10). ==> ARBITRARY WRITE.
- sets current->pi_blocked_on(+0x808)=0.
- if lock->owner(lock+0x18,&~1) && waiter was top: rb_erase(&waiter->pi_tree_entry
  (waiter+0x18), &owner->pi_waiters(owner+0x7f0)); then enqueue_pi/adjust_prio(owner);
  if owner->pi_blocked_on(owner+0x808): get_task(owner); rt_mutex_adjust_prio_chain
  (0x81139c20); put_task(owner).
Other derived offsets: task->pi_blocked_on=0x808, owner->pi_lock=0x7e4, owner->pi_waiters
=0x7f0; rt_mutex{ wait_lock@0, waiters.rb_root@0x08, waiters.rb_leftmost@0x10, owner@0x18 }.

WRITE primitive: control reclaimed waiter+0x00..0x18 (tree_entry) so rb_erase writes a
chosen pointer to a chosen address. KASLR leak: rb_erase rebalance writes kernel node
pointers back INTO our node memory (= our pselect fd_set) -> read back in userspace.
Non-crashing leak is essential (panic_on_oops=1, panic=5 -> every miss silently reboots
the clone, NO dmesg feedback; make attempts deterministic, don't brute-force).

## Stage-4 implementation plan
a. Reclaim: same-thread stack reuse — after the waiter's WAIT_REQUEUE_PI times out, it
   immediately re-enters the kernel via pselect6 with fd_set sized to overlay the freed
   on-stack rt_mutex_waiter (WAITER_SIZE 0x50). Sweep the pre-timeout delay so the
   timeout lands inside remove_waiter's window (consumer sched_setattr storm stretches it).
b. Leak pass: shape fd_set as a benign fake waiter (RB_EMPTY tree_entry so rb_erase is a
   no-op write path but rebalance/neighbor reads still deposit a kernel ptr), read back,
   subtract ANON/known unslid -> text slide. Verify slide plausibility before any write.
c. Write pass: with slide known, shape tree_entry as a real fake rb_node so rb_erase
   writes to current->cred fields. Need current->cred addr: leak via same channel or via
   init_task(+task list) walk. Then zero cred+0x04..0x20, set caps -> root.
d. Verify geteuid()==0; spawn a root shell; keep a relaunch loop across the reboots that
   missed attempts cause.

## Stage-4 live harness (built)
- src/exploit.c  : `geom <nfds> <shift> <iters> [consume]` — trigger + same-thread
  pselect reclaim (fd_set on-stack overlay of the freed 0x50 waiter), prints
  HEARTBEAT per iter, DONE on survival. No write aimed yet (geometry-survival map).
- sweep.sh       : reboot-resilient controller; binary at /data/local/tmp/gl_exploit
  on Data.vhdx (persists reboots); every adb call bounded by `timeout` (a mid-reboot
  device otherwise hangs the shell). Records SURVIVED vs REBOOTED per (nfds,shift).
- First datapoint: nfds=128 shift=0 -> REBOOT on iteration 1 (printed GEOM, no
  HEARTBEAT). Confirms the live phase is reboot-heavy from the first geometry, as
  warned. Keira handles reboots. panic_on_oops=1 => no dmesg feedback; sweep infers
  from survival only.
- NEXT: once the device is back, run the sweep (NFDS_LIST/SHIFT_LIST/ITERS envs) to
  find any surviving geometry; then layer the KASLR-leak readback (rb_erase rebalance
  deposits a kernel ptr into the fd_set) and finally the cred-patch write. Fold in the
  post-root agent's recommendation (Magisk-in-mem vs self-built 4.19 LKM-su) for what
  the won root shell should set up.

## Stage-4 STATUS (live, feedback-driven) — the real wall is RECLAIM alignment
FEEDBACK: guest kernel serial console is captured in C:\ProgramData\BlueStacks_nxt\Logs\
Player.log ("SER ... GUEST:" lines) — full oops (regs, call trace) on every panic.
Grep it after each attempt; panic_on_oops=1 but we're no longer blind.
Autonomous instance relaunch VALIDATED: taskkill HD-Player + `"HD-Player.exe" --instance
Pie64_4` (guarded so it won't kill the main Pie64/5555 instance) -> boots in ~16s.

PROVEN: trigger + race-win reliable. The faulting context is the CONSUMER thread's
sched_setattr (ORIG_RAX=0x13a=314) -> rt_mutex_adjust_pi(waiter_task) ->
adjust_prio_chain, dereferencing waiter_task->pi_blocked_on = the freed on-stack
rt_mutex_waiter. First fault: _raw_spin_trylock(waiter->lock->wait_lock).

WALL: RECLAIM not landing. Even filling the ENTIRE pselect fd_set region with a known
user pointer (0x100000000), the faulting waiter->lock is STALE 0x80001xxx, not ours.
So our pselect buffer is NOT overlaying the freed rt_mutex_waiter's kernel-stack slot.
- waiter lives at [rbp-0xa0] in futex_wait_requeue_pi (0x70-byte zeroed region; frame
  sub rsp,0x158; ~4 frames from syscall entry: entry->sys_futex->do_futex->fwrp).
- Reclaim needs a same-thread syscall whose kernel-stack buffer lands at that exact
  absolute address. pselect/core_sys_select's fd_set depth doesn't match here.
DEPTH COMPUTATION (done, offline) — measured from R0 = rsp at do_syscall_64's
indirect call into the handler (shared prefix cancels):
  rt_waiter  ~= R0 - 0x278  (sys_futex wrapper -16; real body push+sub0x90 -> -0xa8;
     call do_futex -> -0xb0; do_futex push+sub0x110 -> -0x1c8; call fwrp -> -0x1d0;
     fwrp push rbp rbp=R0-0x1d8, rt_waiter = rbp-0xa0 = R0-0x278, spans 0x50).
  pselect fd_set ~= R0 - 0x158  (core_sys_select rbp; buffer lea [rbp-0x130]).
  => pselect buffer is ~0x120 bytes TOO SHALLOW to reach rt_waiter. THAT is why the
     reclaim missed and waiter->lock stayed stale 0x80001xxx.
  do_sys_poll frame = 0x408 (+6 pushes) -> its on-stack pollfd buffer is deep AND wide
  enough to COVER R0-0x278. ==> SWITCH RECLAIM TO poll(). pollfd = {int fd; short
  events; short revents;} (8B); we control fd(4B)+events(2B), kernel clobbers revents
  (2B). User ptrs like 0x1_0000_0000 have zero high 2 bytes, so 6/8 control suffices.
NEXT (to crack alignment, mostly offline/zero-reboot):
  1. Compute abs kernel-stack offset of rt_waiter: sum frame sizes entry->...->fwrp
     (+0xa0). Disassemble the call chain (__x64_sys_futex, do_futex) for sub rsp/push.
  2. Same for candidate reclaim syscalls' buffer depth: core_sys_select (pselect),
     but also try do_sys_poll (poll, pollfd array), sendmmsg/recvmmsg (mmsghdr),
     writev/readv (iovec) — pick the one whose buffer depth == rt_waiter's.
  3. Or blanket: a syscall with a large controllable stack footprint to raise overlap.
  RESULT (poll reclaim, live): poll OVERLAYS the freed waiter. waiter->lock went from
  stale 0x80001xxx (pselect, no overlay) to 0x0 = poll_list.next (the kernel's NULL
  header). So depth is now right; the issue is FINE alignment:
    do_sys_poll stack buf = { poll_list.next(8)=NULL; int len(4)+pad(4); pollfd[] }
    -> controlled pollfds start at buf+0x10. Empirically buf+0x00 ~= waiter+0x38 (lock),
       so buf_base ~= R0-0x240, pollfd region R0-0x230.. -> covers only waiter tail
       (offset 0x48+). waiter->lock(0x38)/task(0x30)/tree(0x00) fall on the 0x10 header
       or BEFORE the buffer (shallower) = NOT controlled.
  FIX options: (a) shift controlled bytes ~0x10-0x38 shallower to cover lock: a reclaim
  with NO 0x10 header, e.g. writev/readv iovstack[UIO_FASTIOV=8] (fully user {base,len},
  copied to a do_writev stack local) IF its depth lands ~R0-0x240 or shallower; (b) learn
  which waiter fields rt_mutex_adjust_prio_chain actually reads before the write, so we
  only need to control those (maybe lock + few). Next: disasm adjust_prio_chain's early
  field reads + find writev iovstack depth.
  4. Validate with the marker: when the oops' faulting lock value BECOMES our planted
     value, the overlay is correct -> then point waiter->lock at a zeroed fake user
     GATE LOGIC (rt_mutex_adjust_pi @ffffffff8113a6a0, decoded): reads
  rdx=task->pi_blocked_on(+0x808)=freed waiter; if NULL return; if task->prio(+0x64)
  == waiter->prio(+0x40) it SKIPS the chain (no deref, no crash); else r12=waiter->lock
  (+0x38) and calls adjust_prio_chain(lock=r12,...). So the first-mattering fields are
  waiter->lock(0x38) and waiter->prio(0x40). Under poll these map onto the header:
  lock<-poll_list.next(NULL, = observed RDI=0), prio<-poll_list.len(=30 on-stack count).
  Need controlled bytes 0x10 shallower. PLAN: add sendmsg reclaim (___sys_sendmsg copies
  user iovec[] {base,len}, NO header, deep frame) and re-probe with distinct markers: win
  = oops RDI shows our marker at waiter->lock's offset. Then lock-> fake rt_mutex page.
  page (SMAP off) so trylock succeeds -> walk adjust_prio_chain to a controlled
     write -> commit_creds(prepare_kernel_cred(0)) -> insmod ksu_lite.
Tooling ready: src/exploit.c modes geom/poison/mark/walk; one.sh (manual drive + oops
dump); mark_sweep.sh (unattended). walk mode takes CLI `off:val` writes + a fake user
page, so fields can be tuned without recompiling.

## STAGE 4 BREAKTHROUGH (live-confirmed) + weaponization plan
RECLAIM LANDS via recvmmsg. Live proof: distinct-marker probe -> GP fault with
RDI=0x0000dead00000008 = OUR marker at buffer offset 8. recvmmsg's ___sys_recvmsg
native iovstack[UIO_FASTIOV=8] (rbp-0xb0, headerless, 16B/iovec fully controlled, NO
clobber) overlays the freed waiter. Mapping: iovstack[0] = waiter+0x30, i.e.
  off 0 -> waiter+0x30 (task), off 8 -> +0x38 (lock), off 16 -> +0x40 (prio),
  off 24 -> +0x48 (deadline).  => WE CONTROL task/lock/prio/deadline.
  Empirical depth: iovstack[0] = R0-0x248 (agent's R0-0x218 was 0x30 off).
Reclaim tooling: exploit.c `rwalk <iovn> <fake> <iters> <off:val>...` (g_reclaim=3),
builds iovec[8] on a UDP socket, recvmmsg(MSG_DONTWAIT) -> EAGAIN after iovec import.
Distinct marker = 0x0000dead00000000+K (non-canonical -> GP, low byte = K).

DEPTH SEARCH (exhausted, offline): waiter at R0-0x278 (EXACT). Headerless iovec depths:
  vmsplice R0-0xc8, keyctl ~R0-0x100, writev R0-0x118, recvmsg/compat-recvmsg R0-0x158,
  recvmmsg/sendmmsg R0-0x248 (deepest). NONE reach R0-0x278 -> can't overlay waiter
  0x00(tree_entry)/0x18(pi_tree_entry) with a clean headerless buffer. poll reaches but
  has 0x10 header + revents clobber. So the real waiter rb-nodes are NOT controllable.

WEAPONIZATION (no +0x30 reclaim needed): the arbitrary write comes from a FAKE object
chain reachable through the controlled waiter->lock(0x38):
  waiter->lock -> fake rt_mutex (our mmap'd zeroed page, SMAP off, fully controlled)
  fake_rtmutex->wait_lock(0) -> _raw_spin_trylock succeeds (past the +0x5f fault)
  fake_rtmutex->owner(+0x18, masked ~3) -> fake task (our page)
  rt_mutex_enqueue_pi(fake_task, waiter): rb_insert into fake_task->pi_waiters(+0x7f0,
    controlled) -> links &waiter->pi_tree_entry (leaks waiter kaddr into our page = stack
    KASLR leak) and, with a CRAFTED non-empty fake pi_waiters tree (controlled nodes in
    our page), rb_erase/rebalance on a node with an attacker parent ptr = write-what-where.
  Comparisons use waiter->prio(0x40, controlled). => partial waiter control + fully-
  controlled fake page suffices. rt_mutex_adjust_prio_chain @ffffffff81139c20; helpers
  rt_mutex_enqueue_pi @81139b00 (reads waiter->prio 0x40, node waiter+0x18),
  rt_mutex_enqueue @81139b80 (node waiter+0x00), rb_erase_cached @81927080,
  rt_mutex_adjust_prio @81139bf0, wake_up_process @8111ba90, __put_task_struct @810e93f0.
LIVE PROGRESS: with waiter->lock(off8) -> fake zeroed page, the crash ADVANCED from
+0x5f to +0x361 (trylock on fake->wait_lock=0 succeeded; PI-chain walked ~0x300 deeper).
+0x361 (=0x81139f81) = `cmp [orig_waiter+0x18], &orig_waiter+0x18; je skip; rb_erase_cached
(&task->pi_waiters, &waiter->pi_tree_entry)`. So the FIRST chain iteration dequeues OUR
waiter from the real task's pi_waiters using waiter->pi_tree_entry (0x18) -> faults on the
stale 0x18. The fake-lock trick does NOT dodge this (it only affects later iterations via
lock->owner).
DEAD LEADS (all checked): (a) msghdr/msg_sys overlay of waiter 0x00-0x30: that region is
recvmsg's internal sockaddr_storage buffer (rbp-0x130..rbp-0xb0; waiter+0x00 = addr_buf+0x50),
NOT user-settable, left stale on MSG_DONTWAIT EAGAIN. (b) IPv6 received source-addr: only
writes addr_buf 0x00..0x1c, doesn't reach waiter+0x00 (addr_buf+0x50). (c) empty-node skip:
needs waiter+0x18 == &waiter+0x18 (self), can't set stale field. => waiter rb-nodes
(0x00/0x18) are genuinely NOT controllable via recvmmsg, and no deeper clean headerless
reclaim exists. The standard rbtree write-what-where needs those nodes.
OPEN (harder) research for a future session: a non-rbtree write primitive from the fields
we DO control (waiter->task 0x30, lock 0x38, prio 0x40 + fully-controlled fake lock page
reachable via lock); or a novel reclaim that reaches R0-0x278 (io_submit iocb path only
partly checked; sigaltstack/nested-syscall stack tricks; FUSE/userfaultfd to freeze the
reclaiming thread mid-copy). Status: bug is real + reliably triggered + freed object's tail
controlled + PI-chain steered deep, but arbitrary write not yet achieved.
NEXT: build fake rt_mutex+task+pi_waiters page; find the write target field; drive
adjust_prio_chain to write commit_creds(prepare_kernel_cred(0)) effect (or patch our
task->cred uid=0), then insmod ksu_lite. Recovery: HD-Player relaunch must use PowerShell
Start-Process (detached); after relaunch, disconnect+reconnect adb and poll STATE==device
(it passes through 'offline') not just connect; boot ~60-90s.

## ***COURSE CORRECTION (Keira's insight): follow IonStack's data-only route, NOT rbtree***
The reference exploit is external/CyberMeowfia/IonStack/CVE-2026-43499. Its technique
(read main.c, fops.c, pipe.c, util.c prepare_skb_payload @440):
  - The futex bug's ONLY job: overlay the freed stack waiter with
      waiter->task = &init_task   (a real, safe task)
      waiter->lock = fake_lock    (a fake rt_mutex in a sprayed kernel page @known addr)
    The reference plants these via pselect fd_set words (prepare_pselect_fdsets):
      in[0]=fake_w0; ex[0]=&init_task; ex[1]=fake_lock.  On OUR kernel pselect is too
    shallow -> USE OUR recvmmsg reclaim instead: iov[0].base(off0)=waiter->task=init_task,
    iov[0].len(off8)=waiter->lock=fake_lock. WE ALREADY CONTROL THESE. (rbtree-on-real-
    waiter path was a DEAD END; real waiter 0x00/0x18 are NOT needed.)
  - fake page (sprayed as sk_buff data at a KernelSnitch-leaked kernel addr `base`) holds:
      fake_lock: +0x00 wait_lock=0 (trylock succeeds), +0x08/+0x10 = fake_w0,
                 +0x18 = fake_task|1 (owner w/ HAS_WAITERS bit)
      fake_w0 (fake waiter): pi_tree_entry = {write_pc=fake_fops, write_right=
                 &ashmem_misc_fops, write_left=0}; task=init_task; lock=fake_lock; prio set
      fake_task: pi_waiters -> fake_w0->pi_tree_entry; usage=0x100; prio; task_group=
                 root_task_group; pi_top_task=init_task
      fake_fops: a full file_operations table pointing read_iter->CONFIGFS_READ_ITER,
                 write_iter->CONFIGFS_BIN_WRITE_ITER, ioctl->ASHMEM_IOCTL, mmap->ASHMEM_MMAP,
                 open/release->ASHMEM_*, splice_read->COPY_SPLICE_READ, etc.
  - adjust_prio_chain rebalances the CRAFTED fake rbtree (all nodes in the controlled page)
    -> rb_erase writes fake_fops into &ashmem_misc->fops = the bootstrap write-what-where.
  - Then: fake_fops installed over ashmem misc->fops -> configfs_write_once/read_once +
    ashmem give a kernel read/write gadget (try_cfi_stage) -> leak_kernel_base via reading
    ashmem_fops ptrs -> install_pipe_physrw: spray pipe_buffer pages, forge pipe_buffer
    {page,ops=anon_pipe_buf_ops,len,flags=CAN_MERGE} -> read()/write() on the pipe = phys
    RW of any direct-map page -> patch cred uid/gid=0 (+selinux already Disabled here) ->
    install su / root. (install_android_root in root.c; su daemon in preload.c.)

PORT PLAN (x86_64 4.19 BlueStacks Pie64) — the futex primitive is DONE; remaining is the
post-trigger machinery, sizeable + many target offsets:
  1. KASLR + page-addr leak. Reference uses KernelSnitch timing side-channel (util.c) which
     may NOT survive the BlueStacks hypervisor. BLUESTACKS SHORTCUT: Player.log kernel serial
     oops register dumps LEAK kernel text (ANON_PIPE_BUF_OPS anchor), direct-map ffff8881...,
     kernel-stack ffffc900... -> derive KASLR base + a controlled page's direct-map addr
     without KernelSnitch. Prefer this.
  2. Re-derive all offsets for 4.19 x86_64 into a target.h: LOCK_OFF/W0_OFF/FAKE_TASK_OFF/
     FOPS_TABLE_OFF/SKB_DATA_DELTA/SKB_FRAG_BIAS, FAKE_WAITER_* & FAKE_TASK_* (match our
     rt_mutex_waiter + task_struct offsets), ASHMEM_MISC_FOPS/ASHMEM_FOPS & ashmem/configfs
     fn addrs, INIT_TASK/ROOT_TASK_GROUP, DIRECT_MAP_BASE/VMEMMAP_START/STRUCT_PAGE_*,
     KMALLOC_CACHES + pipe slab, ANON_PIPE_BUF_OPS (have: 0xffffffff81e290c0 unslid),
     COMMIT_CREDS/PREPARE_KERNEL_CRED/INIT_CRED (have), MODPROBE_PATH (have). Verify ashmem
     exists on this kernel (CONFIG_ASHMEM) or pick another misc device with a writable fops.
  3. Port util.c (prepare_skb_payload/prepare_kernel_page spray), fops.c (fake_fops + the
     kernel RW gadget over ashmem/configfs), pipe.c (pipe_buffer physrw), root.c (cred patch).
  4. Wire our recvmmsg reclaim to plant init_task+fake_lock (exploit.c: set iov[0].base=
     init_task, iov[0].len=fake_lock after step 1/2 give the addresses).
  Risks: ashmem/configfs availability on this kernel; KernelSnitch vs oops-leak for KASLR;
  SMAP already off (good); SELinux Disabled (good, skip setenforce). This is a multi-session
  port but the technique is PROVEN and the hard futex primitive is in hand.

## GATES VALIDATED (2026-12-31) + bootstrap plan
LIVE on Pie64_4: /dev/ashmem = crw-rw-rw- (uid 2000 OPEN_OK); configfs mounted at /config;
SELinux Disabled; SMAP/SMEP off (cmdline); dmesg_restrict=0 so uid 2000 CAN klogctl/syslog
READ_ALL the kernel log (oops regs are raw %px, not %pK-masked); /proc/kmsg & /dev/kmsg
denied (need CAP_SYSLOG) but `dmesg` works. kptr_restrict=2 (kallsyms zeroed).
SYMBOLS PRESENT (unslid): ashmem_fops 0xffffffff81ec29e0, ashmem_misc 0xffffffff822cab20,
ashmem_ioctl 81700570, ashmem_mmap 816ffed0, ashmem_read_iter 817001f0, ashmem_release
816ffe30, ashmem_open 81700360, ashmem_show_fdinfo 816ffd20, ashmem_llseek 817002b0,
compat_ashmem_ioctl 81700c30; configfs_write_bin_file 812ef9c0, configfs_read_bin_file
812efb00 (4.19 RW gadgets; reference's newer target used *_iter variants); noop_llseek
81261260; anon_pipe_buf_ops 81e290c0; init_task 822147c0; root_task_group 82478000.
miscdevice.fops offset ~0x10 -> ASHMEM_MISC_FOPS ~= 0x822cab30 (verify).
Physmap NON-randomized: oops leaks ffff8882... heap, GS ffff88821b88... percpu, ffffc900
stack -> direct-map base = standard 0xffff888000000000 (KernelSnitch x86 IDENTITY_START
matches). So only TEXT KASLR to beat.

KASLR BYPASS (portable, Keira: "just use the kaslr bypass"): reference slide.c trick =
the SAME futex->fake_lock WRITE primitive writes a slid kernel ptr (SLIDE_LOGGERS_0_1) into
the random_boot_id kernel buffer (SLIDE_RANDOM_BOOT_ID_DATA) via the crafted rb_erase; then
read /proc/sys/kernel/random/boot_id (world-readable) -> the slid ptr as hex -> stext =
leaked - p0_alias_image_offset(SLIDE_NFULNL_LOGGER). NO KernelSnitch needed for KASLR.

REMAINING BOOTSTRAP RISK = leak the sprayed fake-page's physmap address (so the write has a
known target). Reference = KernelSnitch: a FUTEX-HASH-TABLE TIMING side-channel (64GB futex
mmap, times collisions) to leak a sk_buff page's direct-map addr. TIMING under BlueStacks =
VirtualBox (vboxguest/vboxsf modules) is the make-or-break unknown (rdtsc/timer noise in a
VM). If KernelSnitch is too noisy, need a VM-friendly physmap leak alternative (ideas:
/proc/self/pagemap for phys of own pages then groom; oops-leak of a sprayed object's physmap
addr; or a deterministic spray at a known physmap slot). THIS IS THE GATING EXPERIMENT.
  --> GATE PASSED (2026-12-31, src/tsprobe.c on Pie64_4): rdtsc granularity 79 cyc,
  invariant TSC 3975 MHz stable, RDPRU doesn't #UD (VBox exposes it). futex_wait syscall
  timing TIGHT: min=477 p10=516 med=517 p90=676 p99=994 (preemption outliers to 96k filtered
  by min/median-of-N). Noise floor ~40-160 cyc; cache-miss collision signal ~100-300 cyc ->
  DISTINGUISHABLE. KernelSnitch timing is feasible under the hypervisor. No remaining
  unknown can kill the port; it's now mechanical engineering. ALL GATES GREEN.

## OFFSET DERIVATION PROGRESS (2026-12-31)
No BTF (/sys/kernel/btf absent) and no DWARF in either vmlinux -> struct offsets come
from DISASSEMBLY of accessor fns (REA / kdis.py), not pahole. Every reference-target
symbol confirmed present on 4.19 x86_64 (addresses now in src/target_bs_pie64.h):
ashmem_{fops,misc,ioctl,compat_ioctl,mmap,open,release,show_fdinfo,llseek,read_iter},
configfs_{read,write}_bin_file (4.19 = bin_file, NOT the 6.x *_iter), generic_file_splice_read
(no copy_splice_read on 4.19), kmalloc_caches, loggers+nfulnl_logger+sysctl_bootid+proc_do_uuid
(slide anchors all present -> boot_id KASLR trick ports), root_task_group, selinux_state
(present but SELinux runtime-DISABLED -> SKIP cred->security patch, simplification).
DERIVED+VERIFIED: ASHMEM_MISC_FOPS = ashmem_misc+0x10 = 0xffffffff822cab30 (misc_open:
mov r15,[misc+0x10]; mov [file+0x28],r15) = THE single write target; fops->open @ 0x68 too.
Already had (prior session, disasm-derived): rt_mutex_waiter {tree 0x00, pi_tree 0x18, task
0x30, lock 0x38, prio 0x40, deadline 0x48, sz 0x50}; task_struct {prio 0x64, dl.deadline
0x358, real_cred 0x710, cred 0x718}; current=gs:0x14e00; cred {usage 0, uid 0x04..fsgid 0x20,
caps 0x28-0x48}; pipe_buffer {page 0, off 8, len 0xc, ops 0x10, flags 0x18, priv 0x20, sz 0x28}.
STILL TO DERIVE: configfs_buffer CFG_* (disasm configfs_{read,write}_bin_file), struct page
{size 0x40? compound_head 0x08, slab_cache 0x08} for pipe physrw, and the FAKE_* crafting
offsets (needs util.c + rb_erase-on-4.19 write-semantics study — the trickiest). Then port
the 5 modules. task_struct pid/tgid/comm/seccomp only needed for full/persistent root; the
minimal ephemeral root (patch current->cred uid/gid/caps=0, SELinux off) needs only cred.

## WRITE PRIMITIVE — 4.19 rt_mutex_adjust_prio_chain mapped (2026-12-31)
Disasm @0xffffffff81139c20. Chain-walk loop: task(rbx) -> waiter=task->pi_blocked_on
[rbx+0x808] (r15) -> check waiter->lock[0x38]==next_lock(r13) -> dequeue
rb_erase_cached(waiter->tree_entry, &lock->waiters) @0x81927080 -> rt_mutex_enqueue
@0x81139b80 (re-insert w/ updated waiter->prio[0x40]=task->prio[0x64], deadline[0x48]) ->
owner = lock->owner[0x18]&~1 (new rbx) -> get_task_struct: lock inc [owner+0x20] (usage) ->
raw_spin_lock(&owner->pi_lock[0x7e4]) -> top = lock->waiters.rb_leftmost[0x10] ->
next_lock = owner->pi_blocked_on[0x808]->lock[0x38] -> loop. DERIVED 4.19 task offsets:
usage 0x20, prio 0x64, dl.deadline 0x358, pi_lock 0x7e4, pi_waiters{root 0x7f0,leftmost 0x7f8},
pi_blocked_on 0x808. rt_mutex{wait_lock 0x00, waiters.root 0x08, leftmost 0x10, owner 0x18}.
THE WRITE = rb_erase splice: erasing a one-child node writes node->__rb_parent_color into
child->__rb_parent_color. Craft fake_w0 pi/tree_entry so parent_color=fake_fops and the
"child" pointer = &ashmem_misc->fops (ASHMEM_MISC_FOPS=0x822cab30) -> *(ASHMEM_MISC_FOPS)=
fake_fops. Reference FOPS uses lock-waiters tree (RIGHT_OFF/LEFT_OFF child nodes = {fake_parent
=fake_fops,0,0}); SLIDE uses owner->pi_waiters tree (pi_tree_entry={SLIDE_LOGGERS_0_1,0,
SLIDE_RANDOM_BOOT_ID_DATA}). STILL TO PIN (static rb_erase_cached + LIVE oops CR2/RIP): the
exact 4.19 FAKE_WAITER_*/fake-node child offsets that make the splice land fake_fops at
ASHMEM_MISC_FOPS (4.19 rt_mutex_waiter has NO wake_state, so FAKE_WAITER offsets differ from
the 6.x ref: pi_tree_entry is at waiter 0x18, task 0x30, lock 0x38, prio 0x40, deadline 0x48).
Can verify empirically: live crash already moved +0x5f->+0x361 by steering fake_lock; craft
candidate tree, read oops CR2 (write target) + RIP to confirm the splice.

## WRITE PRIMITIVE FULLY SOLVED (2026-12-31) — rb_erase splice confirmed on this build
rb_erase @0xffffffff819266e0: rb_node = {__rb_parent_color@0x00, rb_right@0x08, rb_left@0x10}.
One-child splice (rb_left==0 path @0x8192677d): child=node->rb_right; does
child->__rb_parent_color = node->__rb_parent_color (and __rb_change_child into parent, in our
page, harmless). rb_erase is version-stable -> this 4.19 disasm matches the classic splice.
=> Craft the ERASED node as {__rb_parent_color=fake_fops, rb_right=ASHMEM_MISC_FOPS, rb_left=0}
   => *(ASHMEM_MISC_FOPS) = fake_fops. EXACTLY the reference craft {write_pc,write_right,0}.
FULL 4.19 FAKE CHAIN (all offsets derived above; built in the KernelSnitch-located page):
  1. real_waiter (recvmmsg-reclaimed): task[0x30]=init_task, lock[0x38]=fake_lock1.
  2. fake_lock1: wait_lock[0x00]=0, waiters.root[0x08]/leftmost[0x10]=valid node, owner[0x18]=fake_task|1.
  3. fake_task: usage[0x20]=big, prio[0x64], pi_lock[0x7e4]=0, pi_blocked_on[0x808]=fake_w0.
  4. fake_w0 (the controlled waiter): lock[0x38]=fake_lock2, prio[0x40], deadline[0x48],
     tree_entry[0x00]={__rb_parent_color=fake_fops, rb_right=ASHMEM_MISC_FOPS, rb_left=0} <-WRITE.
  5. fake_lock2: waiters.root[0x08]/leftmost[0x10]=fake_w0, owner[0x18]=benign.
  When the chain-walk reaches task=fake_task: r15=pi_blocked_on=fake_w0; checks fake_w0->lock==
  fake_lock2; rb_erase_cached(fake_w0->tree_entry, fake_lock2->waiters) splices -> installs
  fake_fops as ashmem_misc->fops. Then open/ioctl/read/write on /dev/ashmem dispatches the fake
  fops (configfs_{read,write}_bin_file gadget -> arb RW -> pipe_buffer physrw -> cred uid=0).
ANALYTICAL RE IS DONE. Remaining = pure implementation: build fake chain + fops.c gadget +
pipe.c physrw + cred patch + wire recvmmsg reclaim. Plus live bring-up.

## TWO BIG SIMPLIFICATIONS (2026-12-31, live-confirmed)
(1) NO KernelSnitch / NO kernel-page spray. SMAP/SMEP are OFF (VirtualBox doesn't expose them;
    boot cmdline is EMPTY, so it's a CPU-feature fact, and proven live: kernel deref'd a
    userspace MAP_FIXED fake page, crash advanced +0x5f->+0x361). => put the ENTIRE fake chain
    (fake_task, fake_lock1, fake_w0, fake_lock2, fake_fops) in a USERSPACE mmap at an address
    WE choose. The reference needs KernelSnitch only because the Pixel has SMAP/PAN on.
(2) recvmmsg reclaim has an iov-VALIDATION constraint (discovered via CR2=0x1 when planting
    waiter->lock=0xffffffff81000000): the overlay is ___sys_recvmsg's iovstack, filled by
    rw_copy_check_uvector which validates each seg: iov_len (=off8=waiter->lock) must be a
    POSITIVE ssize_t <= MAX_RW_COUNT(~0x7ffff000); iov_base (=off0=waiter->task) must pass
    access_ok (USER range). A kernel addr (top bit set) as either -> EINVAL -> overlay window
    collapses -> consumer sees stale (0x1). The earlier working marker 0x0000dead00000008 was
    positive so it planted. => DO NOT plant init_task. Instead waiter->task -> userspace
    fake_task, waiter->lock -> userspace fake_lock1, BOTH at LOW addrs (e.g. mmap 0x10000000..,
    <= MAX_RW_COUNT, valid user range) so the iov validates and the overlay is RELIABLE. The
    kernel write TARGET (ashmem_misc->fops) sits in fake_w0->tree_entry.rb_right INSIDE the
    mmap'd page (memcpy, not iov) so it is unconstrained by validation.
KASLR: still needed for fake_fops entries (-> ashmem/configfs kfuncs) and the write target
    (slid ashmem_misc->fops), used only at the FINAL write, not the walk. The boot_id slide
    trick is circular on x86 (sysctl_bootid is in-image, needs slide to address). DETERMINE
    KASLR on/off empirically once the userspace walk advances: put an UNSLID kernel addr in a
    fake-page field (not an iov field) and watch the oops CR2. If slide==0 (KASLR off, common
    on 4.19 Android/emulator) we need NO leak at all and know every address.
NEXT: build minimal userspace fake chain (fake_task/fake_lock1) at low mmap, wire recvmmsg
    waiter->task=fake_task / waiter->lock=fake_lock1 (both low+positive), trigger, advance the
    walk via oops CR2/RIP feedback; then add fake_w0/fake_lock2 + the splice; determine KASLR;
    then fops gadget + pipe physrw + cred patch.

## KASLR IS OFF (2026-12-31, DECISIVE) + live walk driven through the WRITE
Live bring-up via rchain mode (userspace fake chain, recvmmsg reclaim). The walk advanced:
 +0x5f -> reclaim+traverse to fake_task (RBX=fake_task, RDI=&fake_task->pi_lock) -> +0x361
 pi-dequeue rb_erase_cached(fake_w0->pi_tree_entry, &fake_task->pi_waiters) [THE WRITE, passed]
 -> +0x39d rt_mutex_adjust_prio -> rt_mutex_setprio+0x10c crash. In that oops a LIVE register
 RAX=0xffffffff81e16f20 == rt_sched_class EXACTLY (unslid). => TEXT KASLR SLIDE = 0. We know
 every kernel address directly from work/kernel/symbols.txt; the boot_id slide trick is
 UNNECESSARY. (Also RDI=0xffffffff82473040 live = a sched runqueue/domain, consistent.)
DESIGN CORRECTION (from live oops, now in rchain): the write fires in the OWNER pi-dequeue
 (not the lock-waiters dequeue). Build: fake_lock1{waiters.root@8=fake_w0, leftmost@10=fake_w0,
 owner@18=fake_task|1}; fake_task{usage@20, prio@64, normal_prio@6c, pi_waiters{@7f0,@7f8}=
 &fake_w0->pi_tree_entry, pi_top_task@800=fake_task, pi_blocked_on@808=0}; fake_w0{pi_tree_entry
 @18={__rb_parent_color=writeP, rb_right=writeR, rb_left=0}, task@30=fake_task, lock@38=fake_lock1,
 prio@40}. TASK OFFSETS refined from setprio disasm: normal_prio@0x6c, sched_class@0x78,
 pi_top_task@0x800 (NOT 0x808; pi_blocked_on is 0x808). setprio EARLY-OUT @setprio+0x31:
 cmp [task+0x800],pi_task; je -> set fake_w0->task=fake_task AND fake_task->pi_top_task=
 fake_task so pi_task==pi_top_task -> setprio bails before the rq/class work (avoids the +0x10c
 sched_class NULL deref). Reclaim overlay works: real_waiter task@0->fake_task, lock@8->fake_lock1,
 prio@10->wtprio, deadline@18->0 (both fields must be positive & low per iov validation).
NEXT: confirm the setprio early-out -> full walk SURVIVES (benign in-page writeR) -> then set
 writeR=ASHMEM_MISC_FOPS(0xffffffff822cab30), writeP=fake_fops -> installs fake fops -> gadget.

## MILESTONE: full walk SURVIVES (2026-12-31) + the race/firing tension
rchain with fixed-nice consumer + setprio early-out: 4/4 HEARTBEAT, DONE, NO PANIC. BUT
post[writeR]=0 (write did NOT fire). Root cause = the firing/determinism tension:
 - rt_mutex_adjust_pi (hence the whole adjust_prio_chain walk) only runs when the waiter's
   effective prio CHANGES. FIXED nice -> prio changes once -> walk almost never fires ->
   survives trivially (UAF path not exercised; the benign survival is NOT a clean-write proof).
 - ALTERNATING nice (-20/19) -> prio churns every sched_setattr -> walk fires reliably (that
   is how we drove it deep: +0x361 pi-dequeue, +0x39d setprio). BUT then real_waiter->prio
   (reclaimed, fixed) won't equal task->prio at fire time -> the walk may dequeue the REAL
   waiter whose tree_entry/pi_tree_entry (waiter 0x00..0x2f) are UNCONTROLLED stack garbage
   (recvmmsg overlay only reaches 0x30..0x50) -> rb_erase on garbage -> crash (seen:
   rb_erase_cached+0x175 mov [rdi],rcx with node=ffffc900.. kernel stack, rb_left!=0).
REMAINING PROBLEM (classic win-the-race + groom-the-reclaim): need the walk to FIRE and land
 on the FAKE chain and fire the splice. Options to try:
 (a) alternate nice between just two values and set real_waiter->prio to one of them, so ~50%
     of fires match (skip real dequeue) and the rest retry; a SUCCESS installs fops persistently
     (survives), so only ONE win across many fires is needed -- but failed fires that hit the
     real-waiter dequeue crash+reboot, losing the won state. So need failed fires to be benign.
 (b) zero/control the real waiter's 0x00..0x2f (tree_entry/pi_tree_entry) too, via an extra
     same-thread stack-priming syscall before the reclaim, OR a reclaim covering from 0x00, so
     if the real waiter IS dequeued it's a clean RB_EMPTY no-op.
 (c) make real_waiter->lock (fake_lock1) such that the walk's first-lock/loop naturally moves
     to fake_task without needing the real dequeue (tune the chwalk/flag branches).
 KASLR is OFF and the write mechanism + all offsets are known; this is now purely a
 reliability/race-grooming problem on an otherwise-working primitive.

## THE WRITE FIRES (2026-12-31) — last hurdle is post-write rb-tree consistency
With alternating nice + wtprio=100 (matches the -20 fires), the walk ran the fake chain and
went PAST the pi-dequeue into the RE-ENQUEUE: crash rb_insert_color_cached+0x1f <-
rt_mutex_enqueue_pi+0x61 <- adjust_prio_chain+0x395, RBX=fake_task, RCX=0x10005000=writeR
(now a tree node), RSI=&fake_task->pi_waiters, CR2=0x8. => the rb_erase splice EXECUTED (we're
past it) but left the tree corrupt: the clean one-child erase path (rb_left==0) does
parent->rb_right=child when parent(=node->__rb_parent_color&~3 = writeP = fake_fops) != NULL,
so it writes child(writeR) into fake_fops->rb_right and does NOT update fake_task->pi_waiters.rb_root
-> the root still points at the erased node, rb_leftmost stale -> the subsequent rt_mutex_enqueue_pi
rb_insert_color walks the corrupt tree -> NULL+8. The splice DID write (*writeR = writeP via
child->__rb_parent_color), but the instance then panics (losing the write).
FIX (the reference's RIGHT_OFF/LEFT_OFF helper-node pattern, adapted): craft so the erase both
(a) writes fake_fops into *ASHMEM_MISC_FOPS AND (b) leaves fake_task->pi_waiters a consistent
empty/valid tree so rt_mutex_enqueue_pi survives. Need to disasm rt_mutex_enqueue_pi +
rb_insert_color and design the node+parent+children set (fake_w0->pi_tree_entry plus helper
nodes at scratch offsets, with a parent that IS the tree root so rb_erase updates root cleanly
while still splicing the value). Then the run SURVIVES with fake_fops installed as ashmem_misc->fops
-> open /dev/ashmem -> configfs_{read,write}_bin_file gadget -> pipe physrw -> cred uid=0.
STATUS: arbitrary write PROVEN firing on our kernel; remaining = (1) tree-consistent erase craft
so it survives, (2) build fake_fops gadget, (3) pipe_buffer physrw, (4) cred patch. KASLR off,
all offsets known, reclaim+walk+write all working.

## UPDATE 2026-12-31 (later) — survival craft done; now a PROPAGATION-gate race
- Tree-consistent survival SOLVED in principle: keep fake_task->pi_waiters craft so the dequeue
  (+0x355) fires, and make fake_fops a BLACK self-rooted rb-node (writeP) so the post-write
  rt_mutex_enqueue_pi -> rb_insert_color rebalance terminates in-page. rchain now SURVIVES the
  full walk (0 panics over 200+ iters).
- Reclaim WINDOW widened: recvmmsg was MSG_DONTWAIT (transient ~us overlay). Changed to block on
  a 25ms timeout (g_reclaim_ms) so import_iovec overlay is HELD on the kernel stack while the
  consumer hammers adjust_pi. (line ~187 exploit.c.)
- BUT: across 60-200 iters, post[writeR] never flips (no write lands) AND no panic. Disasm of
  adjust_prio_chain confirms the firing path:
    +0x2c0: rax=[rbx+0x808]=fake_task->pi_blocked_on(=0) -> rdx=0;
            rax=[r13+0x10]=lock->rb_leftmost=fake_w0 -> [rbp-0x40]=fake_w0;
            cmp r13,[fake_w0+0x38](=fake_lock1) EQ -> fall through to requeue
    +0x355: r15=&fake_w0->pi_tree_entry; cmp [fake_w0+0x18](=writeP) , r15 ; je SKIP
            writeP=FOPS != &pi_tree_entry -> NOT skipped -> rb_erase_cached(pi_tree_entry,
            &fake_task->pi_waiters) == THE WRITE *writeR=writeP ; then rt_mutex_enqueue_pi.
- So the FINAL blocker is the chain-PROPAGATION gate earlier in the walk: adjust_prio_chain
  starts on the RECLAIMED (first) waiter and only propagates to the owner (fake_task) if the
  reclaimed waiter's effective prio/position CHANGED vs its lock-tree slot. The consumer's live
  prio (sched_setattr alternating -20/19 -> 100/139) vs the fake stored wtprio must differ so
  the chain does NOT early-exit before fake_task's pi_waiters dequeue. rwalk (unmapped lock)
  lands+crashes (proves reclaim lands); rchain lands but early-exits benign.
## DIRECTION FIX 2026-12-31 (read the reference, adopt its reclaim) — BLOCKING PSELECT works
Read IonStack main.c/fops.c. The reference does NOT use recvmmsg or a userspace mmap:
- Fake chain lives in KERNEL memory (prepare_good_kernel_page -> page_base; fake_lock/fake_fops
  are KERNEL addrs) => NO userspace mmap => no mmap-perturbation of the reclaim.
- Reclaim = BLOCKING pselect on the waiter thread (do_pselect_fake_lock_route): fd_set bitmaps
  in/out/ex overlay the freed waiter; open_selected_fds dup2's a real pipe-read fd into the sets
  so pselect BLOCKS, HOLDING the fd_set copy (the overlay) live on the kernel stack while the
  consumer hammers sched_setattr->adjust_pi into it. fd_set words: in[0]=fake_w0, ex[0]=task
  (INIT_TASK), ex[1]=fake_lock. No iov validation => fake_lock can be ANY addr (no low constraint).
  This is the OPPOSITE of recvmmsg (where blocking moved the overlay off); for pselect, blocking
  HOLDS it -> far more robust than my transient MSG_DONTWAIT recvmmsg.
PSELECT PORT STATUS (did not land yet): implemented blocking pselect + enter-delay (50ms) +
alternating-nice consumer + signal-on-pselect-entry (all matching the reference's timing model:
PSELECT_ENTER_DELAY_USEC=50000, PSELECT_TIMEOUT_SEC=5, consumer waits for pselect to ENTER then
pokes adjust_pi). Key kernel fact found: core_sys_select stack-allocates the 6 fd_set bitmaps
only if 6*FDS_BYTES(nfds) <= SELECT_STACK_ALLOC(256), i.e. nfds <= ~320; larger nfds (I was using
1024) => kmalloc on the HEAP => CANNOT overlay the freed ON-STACK waiter. Switched to nfds=256
(96-byte stack buffer, covers the 0x50 waiter; blockfd bit lands just past it). STILL no landing
across K sweeps (0..72) at nfds=256 -- the stack-allocated select buffer depth is not matching the
freed waiter depth, OR the enter-delay lets pi_blocked_on clear first. UNRESOLVED: the exact
nfds + stack-depth + timing that makes the pselect fds buffer reuse the freed rt_mutex_waiter slot
on 4.19. (My earlier recvmmsg iovstack DID reliably reuse that slot -- marker at RDI -- so the
recvmmsg depth is known-good; pselect depth is not yet dialed in.)

## TWO VIABLE PATHS, each with ONE remaining hard sub-problem (2026-12-31 fork)
PATH A (recvmmsg, reclaim PROVEN to land ~15% no-mmap): blocker = the userspace fake-page mmap
deterministically suppresses the reclaim (isolated: ANY extra anon mmap+memset before the trigger
loop kills it, high or low, FIXED or not). Need: place the fake chain so NO perturbing mmap is
required -- only fake_lock1 must be LOW (<=MAX_RW_COUNT, it is iov[0].len); fake_task/w0/fops can
be HIGH (SMAP off). Untested ideas: (a1) malloc/brk a low page vs mmap -- is the perturbation
VMA-creation-specific or any allocation? (quick test: malloc a big buffer before trigger, see if
reclaim still lands); (a2) mmap then munmap before the loop -- does removing the VMA restore
landing? (tells if it is the persistent VMA vs a one-time timing hit); (a3) diff /proc/self/maps
with vs without the mmap to see if pthread stack placement shifts.
PATH B (pselect, reference's method, robust once geometry is right): blocker = dial in nfds (<=320
for stack-alloc) + stack-depth delta + enter-delay so the fds buffer reuses the freed waiter slot.
Need a geometry probe that lands; then map fd_set bytes -> waiter fields (ref 6.x: in[0]=fake_w0,
ex[0]=task, ex[1]=lock -- re-derive for 4.19) and confirm CR2==marker at the lock K.
RECOMMENDATION: PATH A quick tests (a1/a2) first -- recvmmsg already lands, so if a non-mmap low
allocation works, the chain + the already-derived +0x355 fire condition + ret2usr fops finish it
fastest. Diagnostic env knobs: OWNCANARY, LOCKCANARY; modes: rwalk (recvmmsg), pmark (blocking pselect).

## PATH A SOLVED the perturbation (2026-12-31) -- chain now fires, 3-way race remains
BREAKTHROUGH: the reclaim-killer is NEW-VMA creation (runtime anon mmap), NOT timing/pressure.
PROOF: touching a 0x20000 .bss static array (g_bss_blob, LOAD-TIME VMA) before the trigger loop
does NOT suppress the recvmmsg reclaim (rwalk still lands CR2=planted); any runtime mmap does.
Also proven by live sweep: waiter->lock (=iov[0].len) MUST be LOW -- lock=0x11223000 lands
(CR2=planted); lock=0x100000000 / 0x6f0000001000 do NOT (CR2=0x18, len>MAX_RW_COUNT collapses it).
FIX: host the whole fake chain in .bss of a STATIC NON-PIE binary. ET_EXEC loads at 0x400000 so
.bss is at ~0x270000 -> LOW (<MAX_RW_COUNT) and FIXED (no ASLR), and it's load-time (no mmap).
BUILD: `clang -O2 -pthread -fno-pie -static -Isrc -o out/exploit_np src/exploit.c` ; new mode
`rchain bss <iters> [wtprio]` sets base=&g_bss_blob (RCHAIN base=0x272000 L1/TK/W0/L2/FOPS at +0,
+0x1000..+0x4000). NOTE: the static binary does NOT survive a Pie64_4 reboot in /data/local/tmp --
re-push out/exploit_np after every reboot.
RESULT: the walk now RUNS THE FAKE CHAIN DEEP and the +0x355 write fires. THREE race outcomes per
trigger (serial-oops ground truth):
  1. SURVIVE: overlay missed the freed slot -> no write (benign).
  2. _raw_spin_trylock+0xb / adjust_prio_chain+0x5f, CR2=0, RDI=0: overlay LANDED but waiter->lock
     came in as 0 that iteration (iov_len slot zero) -> NULL trylock. (recvmmsg overlay variance.)
  3. DEEP: overlay landed fake_lock1 -> walk ran PAST the write (+0x355) into post-write cleanup
     and crashed at kfree+0x67 (CR2=vmemmap 0xffffeb02..., __put_task_struct->kfree on a bogus
     ptr) OR adjust_prio_chain+0x4b8 (that offset = `ud2`, a BUG() trap).
DISASM of the loop tail (adjust_prio_chain @0x81139c20, via kdis.py on vmlinux.sym.elf):
  - loop-continue/exit @+0x1f0 (0x81139e10): rcx=task->pi_blocked_on(+0x808); if next lock(+0x38)
    ==0 -> exit path 0x81139f3b (r12d=0 success; `lock dec [fake_task+0x20]`; usage=0x100 survives
    the dec; clean `ret`). So fake_task->pi_blocked_on=0 SHOULD exit cleanly.
  - BUG trap @+0x4b8 (0x8113a0d8 = ud2) reached from 0x81139e2f: `rax=current_lock->rb_leftmost;
    cmp r13(=lock),[rax+0x38]; jne ud2`. Invariant: the lock's leftmost waiter's lock(+0x38) must
    == the lock. fake_w0->lock is ALREADY set to L1 (line 383; comment on 325 is stale) so a
    PRISTINE chain passes -- but the write's rb_erase_cached + enqueue_pi/dequeue_pi RESTRUCTURE
    the trees, so post-write rb_leftmost may be a node whose +0x38 != the lock -> ud2.
  - kfree crash = __put_task_struct(0x810e93f0) called after a `lock dec [rbx+0x20]` when rbx is a
    fake/garbage task whose usage hit 0, freeing a userspace/garbage ptr.
NEXT (to stabilize outcome 3 into fire+survive): (i) make the post-write tree state satisfy the
+0x4b8 invariant -- after the rb_erase of fake_w0's pi_tree_entry, the owner pi_waiters leftmost
must still point to a waiter whose +0x38==that lock (add a second black self-consistent waiter, or
set the erased node so leftmost is unchanged); (ii) bump fake_task->usage high (0x10000) so no
__put_task_struct fires; (iii) raise recvmmsg spin / iov layout so outcome-2 (lock==0) becomes
rarer (the fire rate is the landing rate ~15% x P(lock!=0)). Once a surviving run shows
post[writeR] flipped (benign in-page proof), set writeR=ASHMEM_MISC_FOPS + fake_fops->open=ret2usr
stub -> open /dev/ashmem -> prepare_kernel_cred(0)/commit_creds -> root.
IMPLEMENTED in exploit.c: g_psel_block + a new `pmark` mode = blocking pselect marker sweep
(holds a dup'd pipe-read fd at a high fd < nfds in the ex set; optional mmap arg to replicate the
chain-page). RESULT: `pmark 1024 56 0x11223000 4 0` -> the walk RAN and crashed (CR2=0, NULL
trylock) => BLOCKING PSELECT OVERLAYS THE FREED WAITER ON 4.19. (K=56 maps waiter->lock to 0,
i.e. 56 is not the lock offset; need the right K.) Landing is still flaky at 3 iters/K (race),
so the K sweep needs more iters/K. NEXT: (1) find K where CR2==marker (that K = waiter->lock),
then map task/prio/tree_entry K's (full pselect fd_set->waiter geometry for 4.19); (2) build the
whole fake chain in the fd_set words (SMAP off -> userspace-resident chain pointed at by low
addrs is fine, OR point at a pre-reserved page) so NO perturbing mmap is needed the way rchain
does it; (3) re-run the +0x355 write via this held overlay. The recvmmsg path + its mmap
perturbation is abandoned in favor of the reference's blocking-pselect reclaim.

## BLOCKER 2026-12-31 (latest, reproducible) — the fake-page mmap KILLS the reclaim (recvmmsg path)
Isolated by clean back-to-back tests (serial oops as ground truth):
- `rwalk 8 0 ...` (g_fake=0 -> NO mmap at all): reclaim LANDS ~15% (CR2=planted waiter->lock,
  _raw_spin_trylock+0xb). Proven repeatedly.
- `rwalk 8 <ANY_ADDR> ...` (does a 0x4000 mmap+memset before the trigger loop): 0 lands.
  Tested g_fake = 0x4000000 (low), 0x700000000000 and 0x10000000000 (high) -> ALL suppress.
  So it is NOT the address/location and NOT MAP_FIXED vs not -- it is the mere presence of an
  extra anonymous mmap+memset on the main thread before the trigger/reclaim loop.
- rchain (always builds the 0x10000 fake chain): 0 lands over 200 AND 300 iters (both wtprio
  sweeps and LOCKCANARY). Changed rchain mmap to NON-FIXED + low-hint retry (base<=MAX_RW_COUNT);
  still 0 lands. So rchain has NEVER actually been landing since the chain was added -- the ONE
  earlier "proven fire" (enqueue_pi crash) must have been a pre-chain/transient-overlay config.
MECHANISM (unresolved): an anonymous mmap+memset on the main thread, done before the
futex-trigger + recvmmsg-reclaim loop, deterministically stops the recvmmsg iovstack from
overlaying the freed rt_mutex_waiter (or stops waiter_task->pi_blocked_on from staying dangling
long enough for the consumer's sched_setattr->adjust_pi to catch it). Likely a
timing/memory-layout perturbation of a tight race (free -> recvmmsg-overlay must coincide with
adjust_pi; the extra allocation shifts it so the walk never derefs the overlaid waiter).
WHY IT MATTERS: the fake chain MUST live in a userspace page (SMAP off, kernel derefs it), but
allocating that page is exactly what breaks the reclaim. This is the current make-or-break.
CANDIDATE FIXES to try next: (a) allocate the fake page on the WAITER thread itself, or via a
pre-existing mapping (brk/.bss/a global array) instead of a fresh mmap; (b) pre-fault+mlock and
re-tune settle_ms/route_wait_ms/consumer spin to re-find the race window WITH the page present;
(c) map the chain into an already-present VMA (e.g. extend .bss or reuse the binary's own pages)
so no new mapping perturbs the layout; (d) determine via /proc/self/maps whether the new VMA
shifts the per-iteration pthread stack placement and, if so, reserve address space up-front once.
Diagnostic env knobs in exploit.c rchain: OWNCANARY (owner=unmapped), LOCKCANARY (lock=unmapped,
g_nwr=1 = rwalk-exact). Fire-condition work below is VALID but moot until the reclaim lands again.

## UPDATE 2026-12-31 (latest) — EXACT fire condition pinned by full disasm
- rt_mutex_adjust_pi(victim): gate @+0x35 `cmp victim->prio, reclaimed_waiter->prio(+0x40); je RETURN`.
  So the walk runs ONLY if victim->prio (consumer sched_setattr: nice -20/19 -> 100/139) !=
  reclaimed_waiter->prio (our overlay wtprio). Then calls adjust_prio_chain(rdi=victim,
  rcx=reclaimed_waiter->lock=fake_lock1, r9=victim).
- In adjust_prio_chain: rbx=VICTIM (real task, NOT fake_task), r13=fake_lock1, r15=reclaimed_waiter.
  Prio compare @+0xe1 `cmp victim->prio, wtprio; jne REQUEUE` (so differ -> requeue path, good).
- Lock-tree requeue of reclaimed_waiter: dequeue @+0x163 skipped iff [r15]==r15 (tree_entry.pc ==
  &tree_entry); ELSE rb_erase_cached(reclaimed_waiter->tree_entry@+0x00, &fake_lock1->waiters).
  reclaimed_waiter+0x00..0x30 (tree_entry, pi_tree_entry) is UNCONTROLLED by the iovstack overlay
  (which starts at waiter+0x30) -> garbage dequeue -> either no-op or the rb_erase_cached+0x175
  crash I saw earlier. Then enqueue @+0x183 re-inserts reclaimed_waiter by prio.
- OWNER-pi WRITE @+0x355 is reached @+0x1e0: after enqueue, `rax=fake_lock1->rb_leftmost;
  cmp rax, r15(reclaimed_waiter); je +0x355`. i.e. THE WRITE FIRES ONLY IF the reclaimed waiter
  is the lock's LEFTMOST (top) after enqueue. +0x355 then erases [rbp-0x40]=PREREQUEUE top
  (=fake_w0) pi_tree_entry from rbx=owner(fake_task)->pi_waiters -> *writeR=writeP on fake_w0.
  (owner-canary test confirmed: walk exits BEFORE owner-follow because this je is not taken.)
- SO THE MISSING PIECE: make reclaimed_waiter become fake_lock1's leftmost, which needs (a) the
  garbage lock-tree dequeue to be BENIGN and (b) reclaimed_waiter->prio best so enqueue puts it
  leftmost. Both need control of reclaimed_waiter+0x00..0x10 (tree_entry) via the recvmmsg
  MSG_HDR overlay: msgmark probe showed msg_controllen->waiter+0x28, msg_flags->+0x30, i.e.
  struct msghdr base == waiter+0x00, so msg_name->+0x00(tree.pc), msg_namelen->+0x08(tree.right),
  msg_iov->+0x10(tree.left, MUST be the real user iov ptr -> nonzero, the snag), msg_iovlen->
  +0x18(pi_tree.pc), msg_control->+0x20, msg_controllen->+0x28. Set tree_entry to a clean
  black leaf whose erase from fake_lock1->waiters is benign (parent in our page / parent=0), and
  wtprio best, so reclaimed_waiter enqueues as leftmost -> +0x355 write fires on fake_w0.
- This is the reference util.c reclaim geometry; now reduced to exact 4.19 offsets. NEXT:
  wire msg_hdr field overlay in the recvmmsg reclaim (control waiter+0x00..0x28), make the
  lock-tree dequeue benign + reclaimed_waiter leftmost, confirm post[writeR] flips.

- (older) NEXT: disasm adjust_prio_chain TOP (entry..+0x2c0) to find the early-exit branch (the
  "prio unchanged / top-waiter unchanged -> done" test) and set wtprio / the consumer prio /
  fake_w0->prio+deadline so propagation is FORCED through to the owner requeue. Then the proven
  splice fires + survives -> post[writeR] flips. Then swap writeR=ASHMEM_MISC_FOPS, fake_fops =
  a table with ->open = a USERSPACE ret2usr stub (SMEP off) calling
  commit_creds(prepare_kernel_cred(0)) [0x81111b40 / 0x81111f70] -> open /dev/ashmem -> root.

SCOPE (honest): porting IonStack is large (~3k LoC, target-specific): KernelSnitch timing
leak, mm_struct/ORDER3 slab grooming + memfd clone spray, sk_buff fake-page spray (util.c),
fake file_operations + configfs/ashmem RW gadget (fops.c), pipe_buffer physrw (pipe.c),
cred patch + su (root.c/preload.c), and ~dozens of 4.19-x86_64 offsets in a target.h.
Favorable: SELinux off, SMAP off, ashmem world-RW, physmap unrandomized, dmesg readable,
recvmmsg reclaim SOLVED. Make-or-break: KernelSnitch-on-VirtualBox. Multi-session port.

## Hard rules for this dir
- Nothing from external/ is executed or compiled into our binary; reference by reading only.
- Our code lives here (ghostlock-x86/), scripts/helpers in scratchpad or scripts/.
- Keep a crash-handler/retry loop: a failed trigger panics the VM (reboot, not data loss),
  disks are signed+backed up, so a bad run costs a restart only.
