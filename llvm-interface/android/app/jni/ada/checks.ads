--  SPDX-License-Identifier: Apache-2.0

--  What the self-test of the app checks on the Ada side

package Checks is

   type Kind is
     (Fault,             --  Null dereference: SIGSEGV in Ada code
      Fault_In_C,        --  The same, in the memcpy that Ada calls; only arm64
      Stack_Overflow,    --  Endless recursion
      Exceptions,        --  Many, with strings on the secondary stack
      Silent_Task,       --  Ended by an unhandled exception, only logged
      Abort_Task,        --  Abort statement
      Library_Task,      --  A task made by the elaboration of the library
      Terminate_One,     --  A task that waits for its end
      Terminate_Two,     --  Two of them
      Allocated_Task,    --  A library-level task that a local task creates
      Interrupts,        --  Attach and detach a handler (Ada.Interrupts)
      Signals,           --  Which signals this thread and a task block
      Output);           --  Ada.Text_IO goes to the log

   function Run (Item : Kind) return String;
   --  "ok", or what went wrong

   type Failure is
     (Unhandled,         --  An exception that nobody handles
      In_Thread,         --  The same, in a thread that C created
      C_Abort,           --  A call of abort
      Fault_Outside);    --  A fault in a thread and code that aren't Ada's

   procedure Fail (How : Failure);

end Checks;
