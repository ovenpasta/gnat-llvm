/* SPDX-License-Identifier: Apache-2.0 */

/* The C part of Android_App and Android_Log: what needs the C headers */

#define _GNU_SOURCE		/* For pipe2, before NDK r29 */

#include <android/log.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <ucontext.h>
#include <unistd.h>

static pthread_mutex_t initialize_lock = PTHREAD_MUTEX_INITIALIZER;
static int initialized;

int
gnat_android_begin_initialize (void)
{
  pthread_mutex_lock (&initialize_lock);
  if (!initialized)
    return 1;
  pthread_mutex_unlock (&initialize_lock);
  return 0;
}

void
gnat_android_end_initialize (void)
{
  initialized = 1;
  pthread_mutex_unlock (&initialize_lock);
}

/* Signals.  A handler here may run in any thread of the process, also in one
   that Ada knows nothing about, so it can't be in Ada.  */

static const int signals[] = {SIGSEGV, SIGBUS, SIGFPE, SIGILL};
#define N_SIGNALS (sizeof signals / sizeof *signals)

static struct sigaction before[NSIG], ada[NSIG];

/* The first and last addresses of this library's code, from the linker */
extern const char __ehdr_start[] __attribute__ ((visibility ("hidden")));
extern const char etext[] __attribute__ ((visibility ("hidden")));

static int
in_library (uintptr_t address)
{
  return address >= (uintptr_t) __ehdr_start && address < (uintptr_t) etext;
}

/* Whether the code that got a signal is in this library or, on arm64, in a
   function without a call of its own yet, as memcpy, that this library called.
   On 32-bit ARM, memcpy pushes registers and its unwind table doesn't say so:
   an exception raised there would take a wrong stack pointer to its handler.
   On x86_64, the return address may be anywhere on the stack.  */
static int
is_ada (const ucontext_t *context)
{
#if defined (__aarch64__)
  return in_library (context->uc_mcontext.pc)
	 || in_library (context->uc_mcontext.regs[30]);
#elif defined (__arm__)
  return in_library (context->uc_mcontext.arm_pc);
#elif defined (__x86_64__)
  return in_library (context->uc_mcontext.gregs[REG_RIP]);
#else
#error "not supported"
#endif
}

static void
handle (int sig, siginfo_t *info, void *context)
{
  const struct sigaction *to;
  sigset_t mask;

  if (is_ada (context))
    {
      ada[sig].sa_sigaction (sig, info, context);
      return;
    }

  to = &before[sig];
  if (!(to->sa_flags & SA_SIGINFO) && to->sa_handler == SIG_IGN
      && info->si_code <= 0)
    return;		/* Sent by a process, and not a fault */
  if (!(to->sa_flags & SA_SIGINFO)
      && (to->sa_handler == SIG_DFL || to->sa_handler == SIG_IGN))
    {
      /* The kernel doesn't ignore a fault.  Returning repeats it.  */
      signal (sig, SIG_DFL);
      if (info->si_code <= 0)
	raise (sig);
      return;
    }

  /* The signals that the kernel would block for that handler.  The return
     from this one unblocks them.  */
  mask = to->sa_mask;
  if (!(to->sa_flags & SA_NODEFER))
    sigaddset (&mask, sig);
  pthread_sigmask (SIG_BLOCK, &mask, NULL);
  if (to->sa_flags & SA_SIGINFO)
    to->sa_sigaction (sig, info, context);
  else
    to->sa_handler (sig);
}

void
gnat_android_save_signals (void)
{
  for (unsigned i = 0; i < N_SIGNALS; i++)
    sigaction (signals[i], NULL, &before[signals[i]]);

  /* The runtime's abort signal (SIGADAABORT) */
  struct sigaction act;
  if (sigaction (SIGUSR2, NULL, &act) == 0
      && ((act.sa_flags & SA_SIGINFO)
	  || (act.sa_handler != SIG_DFL && act.sa_handler != SIG_IGN)))
    __android_log_write (ANDROID_LOG_WARN, "Ada",
			 "the Ada runtime replaces a handler for SIGUSR2");
}

void
gnat_android_share_signals (void)
{
  for (unsigned i = 0; i < N_SIGNALS; i++)
    {
      const int sig = signals[i];
      struct sigaction act;

      sigaction (sig, NULL, &ada[sig]);
      /* Nothing to share if pragma Interrupt_State kept Ada out of it */
      if (memcmp (&ada[sig].sa_sigaction, &before[sig].sa_sigaction,
		  sizeof act.sa_sigaction) == 0)
	continue;
      act = ada[sig];
      act.sa_sigaction = handle;
      act.sa_flags |= SA_SIGINFO | SA_ONSTACK;
      sigaction (sig, &act, NULL);
    }
}

/* Threads */

extern void gnat_android_thread_exit (void);

static pthread_key_t key;
static int have_key;

static void
thread_exit (void *value)
{
  (void) value;
  gnat_android_thread_exit ();
}

static void
make_key (void)
{
  have_key = pthread_key_create (&key, thread_exit) == 0;
}

void
gnat_android_at_thread_exit (void)
{
  static pthread_once_t once = PTHREAD_ONCE_INIT;

  pthread_once (&once, make_key);
  /* Without a key, the thread's data stays, as without this call */
  if (have_key)
    pthread_setspecific (key, &key);
}

/* Standard output */

int
gnat_android_log_pipe (int fd)
{
  int ends[2];

  if (pipe2 (ends, O_CLOEXEC) != 0)
    return -1;
  if (dup2 (ends[1], fd) < 0)
    {
      close (ends[0]);
      close (ends[1]);
      return -1;
    }
  close (ends[1]);
  /* C buffers more than a line when it doesn't write to a terminal */
  setvbuf (fd == 1 ? stdout : stderr, NULL, _IOLBF, 0);
  return ends[0];
}

/* The number of bytes read, -1 if a signal interrupted it, or 0 if there will
   be no more */
int
gnat_android_read (int fd, void *buffer, int length)
{
  const ssize_t count = read (fd, buffer, length);

  return count >= 0 ? (int) count : errno == EINTR ? -1 : 0;
}
