/* C main for the Android smoke test: calls the Ada unit Smoke, including as
   a pthread start routine, and checks that its thread-local Counter is
   really per thread. */
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>

extern int smoke_sum(const int b[8]);
extern int smoke_get_counter(void);
extern void *smoke_thread_body(void *arg);
extern unsigned long smoke_mix(unsigned long a, unsigned long n);

#define NTHREADS 4

int main(void) {
  int failures = 0;
  int b[8] = {1, 2, 3, 4, 5, 6, 7, 8};
  int sum = smoke_sum(b);
  printf("smoke_sum = %d\n", sum);
  failures += sum != 36;

  /* x18 must survive a call into Ada (bionic uses it for ShadowCallStack). */
#if defined(__aarch64__)
  uint64_t before, after;
  __asm__ volatile("mov %0, x18" : "=r"(before));
  (void)smoke_mix(1, 1000);
  __asm__ volatile("mov %0, x18" : "=r"(after));
  printf("x18 preserved across Ada call: %s\n",
         before == after ? "yes" : "NO");
  failures += before != after;
#endif

  pthread_t t[NTHREADS];
  int n[NTHREADS];
  for (int i = 0; i < NTHREADS; i++) {
    n[i] = 1000 * (i + 1);
    if (pthread_create(&t[i], NULL, smoke_thread_body, &n[i]) != 0) {
      printf("pthread_create failed\n");
      return 1;
    }
  }
  for (int i = 0; i < NTHREADS; i++) {
    void *r;
    pthread_join(t[i], &r);
    printf("thread %d: counted %ld (expected %d)\n", i, (long)(intptr_t)r,
           n[i]);
    failures += (intptr_t)r != n[i];
  }
  int c = smoke_get_counter();
  printf("main thread counter = %d (expected 100)\n", c);
  failures += c != 100;

  printf(failures == 0 ? "android smoke: PASS\n" : "android smoke: FAIL\n");
  return failures != 0;
}
