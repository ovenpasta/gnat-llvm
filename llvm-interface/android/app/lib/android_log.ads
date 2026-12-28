--  SPDX-License-Identifier: Apache-2.0

--  Ada output to logcat, Android's system log. An app has no terminal: what
--  it writes to its standard output and error is lost.

package Android_Log is

   type Priority is (Verbose, Debug, Info, Warning, Error, Fatal);
   for Priority use
     (Verbose => 2, Debug => 3, Info => 4, Warning => 5, Error => 6,
      Fatal   => 7);

   procedure Put
     (Message : String;
      Level   : Priority := Info;
      Tag     : String   := "Ada");
   --  Write Message to the log, in several entries if it is too long for one.
   --  Doesn't use the heap.

   procedure Log_Unhandled_Exceptions (Tag : String := "Ada");
   --  From now on, log the exceptions that nobody handles:
   --
   --  - One that leaves the Ada code called from Java or C, or from the
   --    environment task, ends the process, as always in Ada, but with abort,
   --    so that Android makes a crash report, whose abort message is that of
   --    the exception and whose backtrace starts where it was raised. The
   --    library is not finalized. On armeabi-v7a, one that gets to Java hangs
   --    the thread instead, before anything can be logged: the unwinder never
   --    gets past ART's frame there. So handle all of them in native methods.
   --  - One that ends a task is logged, and the others go on. This uses the
   --    fall-back termination handler (Ada.Task_Termination) of the calling
   --    task, so call it from the one that elaborated the library, and don't
   --    set another there. For the tasks that depend on a thread not made by
   --    Ada, it also uses the handler of Ada.Task_Initialization.

   procedure Redirect_Standard_Output (Tag : String := "Ada");
   --  From now on, write the lines that the process sends to its standard
   --  output (Ada.Text_IO, GNAT.IO, printf) and standard error to the log,
   --  with the priorities Info and Warning. This is for the whole process,
   --  and a task for each reads them, so the last lines before a crash may be
   --  lost. A second call does nothing.

end Android_Log;
