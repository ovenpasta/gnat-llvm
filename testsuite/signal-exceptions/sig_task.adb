--  Exceptions raised by a signal, in a program with tasks: the signal handler
--  is that of System.Interrupt_Management

with Ada.Command_Line;
with Ada.Exceptions;            use Ada.Exceptions;
with Ada.Task_Identification;   use Ada.Task_Identification;
with Ada.Task_Termination;      use Ada.Task_Termination;
with Checks;

procedure Sig_Task is

   protected Termination is
      procedure Handler
        (Cause : Cause_Of_Termination; T : Task_Id; X : Exception_Occurrence);
      entry Wait (OK : out Boolean);
   private
      Done   : Boolean := False;
      Result : Boolean := False;
   end Termination;

   protected body Termination is
      procedure Handler
        (Cause : Cause_Of_Termination; T : Task_Id; X : Exception_Occurrence)
      is
         pragma Unreferenced (T);
      begin
         Done   := True;
         Result := Cause = Unhandled_Exception
           and then Exception_Identity (X) = Storage_Error'Identity;
      end Handler;

      entry Wait (OK : out Boolean) when Done is
      begin
         OK := Result;
      end Wait;
   end Termination;

   OK : Boolean;

begin
   Checks.Run ("environment task", Overflow => True);

   declare
      task T;

      task body T is
      begin
         Checks.Run ("task", Overflow => False);
      end T;
   begin
      null;
   end;

   --  A task that doesn't handle the exception is completed by it

   declare
      task T is
         entry Start;
      end T;

      task body T is
      begin
         accept Start;
         Checks.Null_Dereference;
      end T;
   begin
      Set_Specific_Handler
        (T'Identity, Termination.Handler'Unrestricted_Access);
      T.Start;
      Termination.Wait (OK);
      Checks.Report ("task completed by the exception", OK);
   end;

   if not Checks.All_Passed then
      Ada.Command_Line.Set_Exit_Status (1);
   end if;
end Sig_Task;
