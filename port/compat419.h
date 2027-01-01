/* 4.19 back-port compat shim for KernelSU-Next, force-included via -include.
 * Target: Linux 4.19.195 x86_64, SELinux DISABLED, LKM mode. */
#ifndef KSU_COMPAT419_H
#define KSU_COMPAT419_H

#include <linux/version.h>

/* --- CFI / attribute shims (4.19 has no CFI) --- */
#ifndef __nocfi
#define __nocfi
#endif
#ifndef __nocfi_section
#define __nocfi_section
#endif

/* --- fallthrough (added 5.4) --- */
#ifndef fallthrough
#define fallthrough do {} while (0) /* fall through */
#endif

/* --- untagged_addr (arm64 MTE; x86 no-op; added later) --- */
#ifndef untagged_addr
#define untagged_addr(addr) (addr)
#endif

/* --- nofault user/kernel copy helpers (renamed in 5.8) ---
 * 4.19 provides probe_kernel_read/write and strncpy_from_unsafe_user. */
#include <linux/uaccess.h>
#include <asm/uaccess.h>

static inline long ksu_copy_from_user_nofault(void *dst, const void __user *src, size_t size)
{
    return probe_kernel_read(dst, (__force const void *)src, size);
}
static inline long ksu_copy_to_user_nofault(void __user *dst, const void *src, size_t size)
{
    return probe_kernel_write((__force void *)dst, src, size);
}
static inline long ksu_copy_to_kernel_nofault(void *dst, const void *src, size_t size)
{
    return probe_kernel_write(dst, src, size);
}
static inline long ksu_copy_from_kernel_nofault(void *dst, const void *src, size_t size)
{
    return probe_kernel_read(dst, src, size);
}
#ifndef copy_from_user_nofault
#define copy_from_user_nofault ksu_copy_from_user_nofault
#endif
#ifndef copy_to_user_nofault
#define copy_to_user_nofault ksu_copy_to_user_nofault
#endif
#ifndef copy_to_kernel_nofault
#define copy_to_kernel_nofault ksu_copy_to_kernel_nofault
#endif
#ifndef copy_from_kernel_nofault
#define copy_from_kernel_nofault ksu_copy_from_kernel_nofault
#endif

/* strncpy_from_user_nofault -> strncpy_from_unsafe_user (4.19) */
#ifndef strncpy_from_user_nofault
#define strncpy_from_user_nofault(dst, unsafe_addr, count) \
    strncpy_from_unsafe_user((dst), (unsafe_addr), (count))
#endif

#endif /* KSU_COMPAT419_H */

/* ===== Additional 4.19 shims (round 2) ===== */
/* pgtable.h moved to linux/ in 5.8; 4.19 is asm/pgtable.h */
#include <asm/pgtable.h>

/* task refcount + task_work live here in 4.19 */
#include <linux/sched/task.h>
#include <linux/task_work.h>

/* TWA_RESUME exists in 4.19 linux/task_work.h as an enum; ensure present */
#ifndef TWA_RESUME
#define TWA_RESUME 1
#endif

/* mount flags: 5.x split some to uapi/linux/mount.h; 4.19 has them in linux/fs.h / uapi/linux/fs.h */
#include <linux/mount.h>
#include <uapi/linux/fs.h>

/* security_inode_init_security_anon added in 5.12; no-op stub for 4.19 */
#ifndef KSU_HAVE_INODE_INIT_SECURITY_ANON
static inline int security_inode_init_security_anon(struct inode *inode,
        const struct qstr *name, const struct inode *context_inode)
{ return 0; }
#endif

/* task_pgrp / task_session declared in linux/pid.h (4.19) */
#include <linux/pid.h>
#include <linux/sched/signal.h>


/* ===== GHOST: fixed kernel symbol addresses (KASLR off). --defsym zeroes these
 * on the BlueStacks 4.19 module loader, so bind as ghost_-prefixed casts and
 * use those at call sites. ===== */
#ifndef GHOST_SYM_ADDRS
#define GHOST_SYM_ADDRS 1
#include <linux/types.h>
#include <linux/rwsem.h>
#include <linux/rwlock.h>
#define ghost_find_task_by_vpid \
    ((struct task_struct *(*)(pid_t))0xffffffff8110c430UL)
#define ghost_change_pid \
    ((void (*)(struct task_struct *, enum pid_type, struct pid *))0xffffffff8110c360UL)
#define ghost_get_task_cred \
    ((const struct cred *(*)(struct task_struct *))0xffffffff81111f20UL)
#define ghost_free_uid \
    ((void (*)(struct user_struct *))0xffffffff810f9de0UL)
#define ghost_alloc_uid \
    ((struct user_struct *(*)(kuid_t))0xffffffff810f9e70UL)
#define ghost_task_work_add \
    ((int (*)(struct task_struct *, struct callback_head *, int))0xffffffff8110c510UL)
#define ghost_kallsyms_lookup_name \
    ((unsigned long (*)(const char *))0xffffffff8117b390UL)
#define ghost_kallsyms_lookup \
    ((const char *(*)(unsigned long, unsigned long *, unsigned long *, char **, char *))0xffffffff8117b530UL)
#define ghost_kallsyms_lookup_size_offset \
    ((int (*)(unsigned long, unsigned long *, unsigned long *))0xffffffff8117b4a0UL)
#define ghost_tasklist_lock (*(rwlock_t *)0xffffffff82205080UL)
#define ghost_uts_sem       (*(struct rw_semaphore *)0xffffffff8223d340UL)
#endif




/* ===== GHOST: target reads `current` from %gs:0x14e00 (per-cpu current_task),
 * but our build uses a different per-cpu offset (%gs:0x0). Read it explicitly. */
#ifndef GHOST_CURRENT
#define GHOST_CURRENT 1
#define GHOST_CURRENT_TASK_GS 0x14e00UL
static __always_inline struct task_struct *ghost_current(void)
{
    struct task_struct *t;
    asm volatile("movq %%gs:%P1, %0" : "=r"(t) : "i"(GHOST_CURRENT_TASK_GS));
    return t;
}
/* Override the kernel's `current` everywhere: our per-cpu layout differs from
 * the target (current_task @ %gs:0x14e00). All KSU code that touches `current`
 * now reads the correct task pointer. */
#include <asm/current.h>
#undef current
#define current (ghost_current())
#endif

/* ===== GHOST: target task_struct layout differs (+0xB0 from `pid` onward):
 * our build cred@0x668, target cred@0x718; pid 0x4c8->0x578; seccomp +0xB0;
 * comm +0xB0. Access current's fields at the TARGET offsets. ===== */
#ifndef GHOST_TASK_OFFS
#define GHOST_TASK_OFFS 1
#include <linux/cred.h>
#include <linux/uidgid.h>
#define GHOST_TASK_FIELD(cur,off,type) (*(type *)((char *)(cur) + (off)))
#define GHOST_CRED_OFF     0x718UL
#define GHOST_REALCRED_OFF 0x710UL
#define GHOST_PID_OFF      0x578UL
#define GHOST_TGID_OFF     0x57cUL
#define GHOST_COMM_OFF     0x720UL
#define GHOST_SECCOMP_OFF  0x7d8UL
static inline const struct cred *ghost_current_cred(void)
{ return GHOST_TASK_FIELD(ghost_current(), GHOST_CRED_OFF, const struct cred *); }
static inline kuid_t ghost_current_uid(void)  { return ghost_current_cred()->uid; }
static inline kuid_t ghost_current_euid(void) { return ghost_current_cred()->euid; }
static inline pid_t ghost_current_pid(void)
{ return GHOST_TASK_FIELD(ghost_current(), GHOST_PID_OFF, pid_t); }
static inline char *ghost_current_comm(void)
{ return &GHOST_TASK_FIELD(ghost_current(), GHOST_COMM_OFF, char); }
#endif

#ifndef GHOST_SECCOMP_ACC
#define GHOST_SECCOMP_ACC 1
#include <linux/seccomp.h>
static inline struct seccomp *ghost_current_seccomp(void)
{ return (struct seccomp *)((char *)ghost_current() + GHOST_SECCOMP_OFF); }
#define GHOST_GROUP_LEADER_OFF 0x5b8UL
static inline struct task_struct *ghost_current_group_leader(void)
{ return *(struct task_struct **)((char *)ghost_current() + GHOST_GROUP_LEADER_OFF); }
#endif

/* GHOST: call the true original syscall (saved before table patch) */
struct pt_regs;
long ghost_orig_call_ext(int nr, const struct pt_regs *regs);


/* ===== GHOST: the inline kmalloc()/kzalloc() index kmalloc_caches[] with
 * compile-time offsets from OUR build's slab constants, which mismatch the
 * target and yield a NULL kmem_cache (crash in kmem_cache_alloc_trace). Route
 * allocations through the exported __kmalloc(), which computes the cache on the
 * kernel side. ===== */
#ifndef GHOST_KMALLOC
#define GHOST_KMALLOC 1
#include <linux/slab.h>
#include <linux/string.h>
extern void *__kmalloc(size_t size, gfp_t flags);
static inline void *ghost_kmalloc(size_t size, gfp_t flags)
{
    void *p = __kmalloc(size, flags & ~__GFP_ZERO);
    if (p && (flags & __GFP_ZERO))
        memset(p, 0, size);
    return p;
}
#undef kmalloc
#undef kzalloc
#undef kcalloc
#define kmalloc(sz, fl)      ghost_kmalloc((sz), (fl))
#define kzalloc(sz, fl)      ghost_kmalloc((sz), (fl) | __GFP_ZERO)
#define kcalloc(n, sz, fl)   ghost_kmalloc((n) * (sz), (fl) | __GFP_ZERO)
#endif

#ifndef GHOST_SIGHAND_ACC
#define GHOST_SIGHAND_ACC 1
#define GHOST_SIGHAND_OFF 0x758UL  /* disasm-confirmed do_sigaction */
#define GHOST_SIGNAL_OFF  0x750UL  /* sighand-8 */
static inline struct sighand_struct *ghost_current_sighand(void)
{ return *(struct sighand_struct **)((char *)ghost_current() + GHOST_SIGHAND_OFF); }
static inline struct signal_struct *ghost_current_signal(void)
{ return *(struct signal_struct **)((char *)ghost_current() + GHOST_SIGNAL_OFF); }
#endif
