// Stubs for symbols absent from the target 4.19 kernel (KPROBES off; 5.x-only funcs).
// KSU uses the dispatcher-patch hook, NOT kprobes, so kprobe stubs are never called on
// the active path. path_umount/seccomp_filter_release/secctx are on unused feature paths.
#include <linux/kernel.h>
#include <linux/types.h>
#include <linux/sched.h>

/* stack protector: provide minimal __stack_chk_fail (we also try to disable the protector) */
void __stack_chk_fail(void) { panic("KSU: stack smashing detected"); }

/* kprobes (CONFIG_KPROBES off on target) */
struct kprobe; struct kretprobe;
int register_kprobe(struct kprobe *p) { (void)p; return -ENOSYS; }
void unregister_kprobe(struct kprobe *p) { (void)p; }
int register_kretprobe(struct kretprobe *rp) { (void)rp; return -ENOSYS; }
void unregister_kretprobe(struct kretprobe *rp) { (void)rp; }

/* 5.9+ mount api */
struct path;
int path_umount(struct path *path, int flags) { (void)path; (void)flags; return -ENOSYS; }

/* 5.x seccomp */
struct seccomp_filter;
void seccomp_filter_release(struct task_struct *tsk) { (void)tsk; }

/* KSU selinux helper only used when SELinux enforcing (disabled here) */
int ksu_security_secctx_to_secid(const char *secdata, u32 seclen, u32 *secid)
{ (void)secdata; (void)seclen; if (secid) *secid = 0; return 0; }
