--  Checks of the exceptions raised by a signal, shared by sig_notask.adb and
--  sig_task.adb: the runtime installs a different signal handler if the
--  program has tasks.

package Checks is

   procedure Run (Where : String; Overflow : Boolean);
   --  Run every check and report each on its own line, prefixed by Where. The
   --  stack overflow is only checked if Overflow, since recovering from one
   --  needs an alternate signal stack, which not every task has.

   procedure Report (What : String; OK : Boolean);
   --  Report one check

   procedure Null_Dereference;
   --  Raise Storage_Error through a signal, in a subprogram without calls

   function All_Passed return Boolean;

end Checks;
