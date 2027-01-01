/* kutil.h — minimal syscall / futex helpers for the GhostLock x86_64 port.
 * Our own code. Nothing here is copied from external/.
 */
#ifndef KUTIL_H
#define KUTIL_H

#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <stdatomic.h>
#include <errno.h>
#include <unistd.h>
#include <sched.h>
#include <pthread.h>
#include <time.h>
#include <sys/syscall.h>
#include <linux/futex.h>

#include "target_bs_pie64.h"

#define pr_info(...)    do { fprintf(stderr, "[*] " __VA_ARGS__); } while (0)
#define pr_ok(...)      do { fprintf(stderr, "[+] " __VA_ARGS__); } while (0)
#define pr_err(...)     do { fprintf(stderr, "[-] " __VA_ARGS__); } while (0)

static inline long sys_futex(volatile uint32_t *uaddr, int op, uint32_t val,
                             const struct timespec *to, volatile uint32_t *uaddr2,
                             uint32_t val3) {
  return syscall(SYS_futex, uaddr, op, val, to, uaddr2, val3);
}

/* pin the calling thread to one CPU — the PI-requeue race is single-core-sensitive */
static inline int pin_to_cpu(int cpu) {
  cpu_set_t set;
  CPU_ZERO(&set);
  CPU_SET(cpu, &set);
  return sched_setaffinity(0, sizeof(set), &set);
}

static inline int gettid_(void) { return (int)syscall(SYS_gettid); }

/* raise RLIMIT_NOFILE so the reclaim stage can hold many fds later */
static inline void raise_nofile(void) {
#ifdef RLIMIT_NOFILE
  struct rlimit rl = { 1 << 20, 1 << 20 };
  syscall(SYS_setrlimit, RLIMIT_NOFILE, &rl);
#endif
}

#endif /* KUTIL_H */
