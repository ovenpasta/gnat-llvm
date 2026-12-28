/* Call an Ada procedure in a thread that Ada didn't create */

#include <pthread.h>

static void *
start (void *procedure)
{
  ((void (*) (void)) procedure) ();
  return NULL;
}

int
run_in_thread (void (*procedure) (void))
{
  pthread_t thread;

  return pthread_create (&thread, NULL, start, (void *) procedure) != 0
	 || pthread_join (thread, NULL) != 0;
}
