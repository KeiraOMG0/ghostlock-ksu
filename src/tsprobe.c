/* tsprobe.c — gating experiment for KernelSnitch feasibility under BlueStacks
 * (VirtualBox guest). Measures: (1) rdtsc granularity, (2) rdtsc vs CLOCK_MONOTONIC
 * frequency, (3) timing distribution of a fast futex syscall (FUTEX_WAIT immediate
 * EAGAIN) — KernelSnitch needs to distinguish hash-bucket collision latency, so the
 * syscall-timing noise floor must be well below the signal. Also tests whether the
 * AMD RDPRU instruction is usable in the guest (it is KernelSnitch's preferred AMD
 * timer) or faults (#UD -> SIGILL).
 */
#define _GNU_SOURCE
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <signal.h>
#include <setjmp.h>
#include <unistd.h>
#include <errno.h>
#include <sys/syscall.h>
#include <linux/futex.h>

static inline uint64_t rdtsc(void){
  uint32_t a,d; __asm__ volatile("mfence":::"memory");
  __asm__ volatile("rdtsc":"=a"(a),"=d"(d));
  __asm__ volatile("lfence":::"memory");
  return ((uint64_t)d<<32)|a;
}

static sigjmp_buf jb; static volatile int sigill;
static void on_sigill(int s){(void)s; sigill=1; siglongjmp(jb,1);}

static int cmp_u64(const void*a,const void*b){
  uint64_t x=*(const uint64_t*)a,y=*(const uint64_t*)b;
  return x<y?-1:(x>y?1:0);
}

int main(void){
  setvbuf(stdout,NULL,_IONBF,0);

  /* (1) rdtsc granularity: min nonzero delta of back-to-back reads */
  uint64_t gmin=~0ULL; int zeros=0;
  for(int i=0;i<200000;i++){ uint64_t a=rdtsc(),b=rdtsc(); uint64_t d=b-a; if(d==0)zeros++; else if(d<gmin)gmin=d; }
  printf("TSPROBE rdtsc back2back: min_nonzero_delta=%llu zero_deltas=%d/200000\n",(unsigned long long)gmin,zeros);

  /* (2) rdtsc frequency vs CLOCK_MONOTONIC over ~50ms */
  struct timespec t0,t1; clock_gettime(CLOCK_MONOTONIC,&t0); uint64_t c0=rdtsc();
  struct timespec sl={0,50*1000*1000}; nanosleep(&sl,NULL);
  uint64_t c1=rdtsc(); clock_gettime(CLOCK_MONOTONIC,&t1);
  double ns=(t1.tv_sec-t0.tv_sec)*1e9+(t1.tv_nsec-t0.tv_nsec);
  double mhz=(c1-c0)/ (ns/1000.0);
  printf("TSPROBE rdtsc freq ~ %.1f MHz (cycles=%llu over %.0f ns)\n",mhz,(unsigned long long)(c1-c0),ns);

  /* (3) futex FUTEX_WAIT immediate-EAGAIN syscall timing distribution */
  int val=0; uint64_t *samp=malloc(sizeof(uint64_t)*20000); int n=0;
  for(int i=0;i<20000;i++){
    uint64_t a=rdtsc();
    /* *uaddr(=0) != 1 -> returns EAGAIN immediately without sleeping */
    syscall(SYS_futex,&val,FUTEX_WAIT,1,NULL,NULL,0);
    uint64_t b=rdtsc();
    samp[n++]=b-a;
  }
  qsort(samp,n,sizeof(uint64_t),cmp_u64);
  uint64_t mn=samp[0],med=samp[n/2],p10=samp[n/10],p90=samp[(n*9)/10],p99=samp[(n*99)/100],mx=samp[n-1];
  double mean=0; for(int i=0;i<n;i++)mean+=samp[i]; mean/=n;
  double var=0; for(int i=0;i<n;i++){double dd=samp[i]-mean; var+=dd*dd;} var/=n;
  printf("TSPROBE futex_wait cycles: min=%llu p10=%llu med=%llu p90=%llu p99=%llu max=%llu mean=%.1f sd=%.1f\n",
    (unsigned long long)mn,(unsigned long long)p10,(unsigned long long)med,(unsigned long long)p90,
    (unsigned long long)p99,(unsigned long long)mx,mean,var>0?__builtin_sqrt(var):0);
  /* KernelSnitch signal ~ the extra cost of a longer hash-bucket chain walk; it needs
   * the noise floor (sd, and med-min spread) << that signal. Report the clean-fraction. */
  int within=0; for(int i=0;i<n;i++) if(samp[i]<=med+(med-mn)) within++;
  printf("TSPROBE clean-fraction (<=med+spread)=%.3f  med-min=%llu\n",(double)within/n,(unsigned long long)(med-mn));

  /* (4) is RDPRU usable in-guest? (KernelSnitch's AMD path) */
  struct sigaction sa; memset(&sa,0,sizeof(sa)); sa.sa_handler=on_sigill; sigaction(SIGILL,&sa,NULL);
  sigill=0;
  if(sigsetjmp(jb,1)==0){
    unsigned long lo,hi; __asm__ volatile(".byte 0x0f,0x01,0xfd":"=a"(lo),"=d"(hi):"c"(1));
    printf("TSPROBE RDPRU: OK (aperf lo=%lu)\n",lo);
  } else {
    printf("TSPROBE RDPRU: #UD (SIGILL) -> not usable in guest; rdtsc is the only timer\n");
  }
  printf("TSPROBE done\n");
  free(samp);
  return 0;
}
