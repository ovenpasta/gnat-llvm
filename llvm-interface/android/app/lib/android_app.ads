--  SPDX-License-Identifier: Apache-2.0

--  Starting the Ada runtime in the process of an Android app, next to the
--  Java runtime (ART) and Android's crash reports (debuggerd).
--
--  Ada code is in a stand-alone library, whose elaboration procedure
--  <library>init must be called before anything else in it, but not by
--  dlopen: that holds the dynamic linker's lock, and a task that raises an
--  exception needs it too. So set Library_Auto_Init to "False", and call
--  Initialize from JNI_OnLoad or android_main.

package Android_App is

   type Elaboration_Procedure is access procedure
   with Convention => C;

   procedure Initialize (Elaborate : not null Elaboration_Procedure);
   --  Call Elaborate, and then share the signals with the rest of the process.
   --  Only the first call does something; others wait until it is done. The
   --  thread that makes it becomes the environment task; it may end later.
   --
   --  Without this, the runtime takes SIGSEGV, SIGBUS, SIGFPE and SIGILL for
   --  itself, and so they give no crash reports, not even in code that isn't
   --  Ada. Afterwards, they are for Ada if they come from code of this library
   --  or, on arm64-v8a only, from a C function that it called directly, such
   --  as memcpy. Others go where they went before. (ART is asked first in any
   --  case, by its libsigchain, and so NullPointerException and
   --  StackOverflowError are not affected.) During Elaborate, they are all for
   --  Ada.
   --
   --  The runtime also needs SIGUSR2, for the abort statement. If somebody had
   --  a handler for it, there is a warning in the log.
   --
   --  This is Ada code that runs before the elaboration of its own library, so
   --  it does only what needs none. That goes for its caller as well.

   procedure Release_Thread_At_Exit;
   --  Ada makes a task control block and a secondary stack for each thread
   --  that calls it and that it didn't create itself, and never frees them.
   --  This has them freed when the calling thread ends. Call it in the
   --  subprograms that short-lived threads call; it costs little to do so
   --  each time. It does nothing for tasks.

end Android_App;
