--  For tasking_check: what must be at library level

with Ada.Exceptions;
with Ada.Interrupts;
with Ada.Interrupts.Names;
with Ada.Task_Attributes;
with Ada.Task_Identification;
with Ada.Task_Termination;

package Task_Units is

   package Numbers is new Ada.Task_Attributes (Integer, -1);

   protected Interrupts is
      procedure Handle;
      pragma Attach_Handler (Handle, Ada.Interrupts.Names.SIGUSR1);
      entry Wait;
   private
      Pending : Boolean := False;
   end Interrupts;

   protected Terminations is
      procedure Ended
        (Cause : Ada.Task_Termination.Cause_Of_Termination;
         T     : Ada.Task_Identification.Task_Id;
         X     : Ada.Exceptions.Exception_Occurrence);
      entry Next (Cause : out Ada.Task_Termination.Cause_Of_Termination);
   private
      Known : Boolean := False;
      Last  : Ada.Task_Termination.Cause_Of_Termination;
   end Terminations;

   function Overflow (N : Integer) return Integer;
   --  Overflows the stack of its caller

end Task_Units;
