with Ada.Exceptions;
with Ada.Unchecked_Deallocation;
with GNAT.Threads;
with Interfaces.C; use Interfaces.C;

package body Tests is

   type C_Procedure is access procedure with Convention => C;

   function Run_In_Thread (Proc : C_Procedure) return int
   with Import, Convention => C, External_Name => "run_in_thread";

   procedure Thread with Convention => C;

   procedure Check (What : String; Good : Boolean);

   type String_Access is access String;
   procedure Free is new Ada.Unchecked_Deallocation (String, String_Access);

   Test    : String_Access;
   Message : String_Access;
   --  What went wrong in the thread

   task type Allocated is
      entry Stop;
   end Allocated;
   type Allocated_Access is access Allocated;
   Other : Allocated_Access;
   --  At library level, so it doesn't depend on the thread

   task body Allocated is
   begin
      accept Stop;
   end Allocated;

   procedure Check (What : String; Good : Boolean) is
   begin
      if not Good then
         raise Failure with What;
      end if;
   end Check;

   procedure Wait;
   procedure Nested;
   procedure Terminate_Alternative (Count : Positive);
   procedure Allocate_In_Task;
   procedure Abort_Dependent;
   procedure Activation_Failure;

   procedure Wait is
      Done : Boolean := False with Volatile;
   begin
      declare
         task T;
         task body T is
         begin
            delay 0.2;
            Done := True;
         end T;
      begin
         null;
      end;
      Check ("the block didn't wait for its task", Done);
   end Wait;

   procedure Nested is
      Done : Natural := 0 with Volatile;
   begin
      declare
         task Outer;
         task body Outer is
         begin
            declare
               task Inner;
               task body Inner is
               begin
                  delay 0.2;
                  Done := Done + 1;
               end Inner;
            begin
               null;
            end;
            Done := Done + 1;
         end Outer;
      begin
         null;
      end;
      Check ("a block didn't wait for its task", Done = 2);
   end Nested;

   procedure Terminate_Alternative (Count : Positive) is
      task type Server is
         entry Call;
      end Server;

      task body Server is
      begin
         loop
            select
               accept Call;
            or
               terminate;
            end select;
         end loop;
      end Server;

      Servers : array (1 .. Count) of Server;
   begin
      for S of Servers loop
         S.Call;
      end loop;
      delay 0.1;                   --  Until they wait for their end
   end Terminate_Alternative;

   procedure Allocate_In_Task is
      task Creator;
      task body Creator is
      begin
         Other := new Allocated;
      end Creator;
   begin
      null;
   end Allocate_In_Task;

   procedure Abort_Dependent is
      task Sleeps;
      task body Sleeps is
      begin
         delay 60.0;
      end Sleeps;
   begin
      delay 0.1;
      abort Sleeps;
   end Abort_Dependent;

   procedure Activation_Failure is
   begin
      declare
         task Fails;
         task body Fails is
            X : constant Integer := Integer'Value ("none");
            pragma Unreferenced (X);
         begin
            null;
         end Fails;
      begin
         null;
      end;
      Check ("no Tasking_Error", False);
   exception
      when Tasking_Error => null;
   end Activation_Failure;

   procedure Thread is
   begin
      begin
         if    Test.all = "wait"      then Wait;
         elsif Test.all = "nested"    then Nested;
         elsif Test.all = "terminate" then Terminate_Alternative (1);
         elsif Test.all = "terminate2" then Terminate_Alternative (2);
         elsif Test.all = "allocate"  then Allocate_In_Task;
         elsif Test.all = "abort"     then Abort_Dependent;
         elsif Test.all = "activation" then Activation_Failure;
         else  Check ("no such test", False);
         end if;
      exception
         when E : others =>
            Message := new String'(Ada.Exceptions.Exception_Information (E));
      end;
      GNAT.Threads.Unregister_Thread;
   end Thread;

   procedure Run (Name : String) is
   begin
      Test := new String'(Name);
      Check ("no thread", Run_In_Thread (Thread'Access) = 0);
      if Message /= null then
         raise Failure with Message.all;
      end if;

      --  This task must have survived the thread, whose data is gone

      if Other /= null then
         Check ("ended with the thread", not Other'Terminated);
         Other.Stop;
      end if;
      Free (Test);
   end Run;

end Tests;
