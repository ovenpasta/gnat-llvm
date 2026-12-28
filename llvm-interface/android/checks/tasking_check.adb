--  Tasking: entry calls of each kind, abort, termination, priorities, task
--  attributes, interrupts, stacks, and many tasks

with Ada.Dynamic_Priorities;
with Ada.Exceptions;          use Ada.Exceptions;
with Ada.Interrupts.Names;
with Ada.Real_Time;           use Ada.Real_Time;
with Ada.Synchronous_Barriers; use Ada.Synchronous_Barriers;
with Ada.Task_Identification; use Ada.Task_Identification;
with Ada.Task_Termination;    use Ada.Task_Termination;
with Ada.Unchecked_Deallocation;
with GNAT.OS_Lib;
with Interfaces.C;
with Reports;                 use Reports;
with System;
with Task_Units;              use Task_Units;

procedure Tasking_Check is

   procedure Check_Abort;
   procedure Check_Entry_Calls;
   procedure Check_Interrupts;
   procedure Check_Many;
   procedure Check_Priorities;
   procedure Check_Stacks;
   procedure Check_Termination;

   -----------------
   -- Check_Abort --
   -----------------

   procedure Check_Abort is

      protected State is
         procedure Set_Finished;
         function Finished return Natural;
      private
         Count : Natural := 0;
      end State;

      protected body State is
         procedure Set_Finished is
         begin
            Count := Count + 1;
         end Set_Finished;

         function Finished return Natural is (Count);
      end State;

      function Ends (T : Task_Id) return Boolean;
      --  Whether T terminates within 5 seconds

      function Ends (T : Task_Id) return Boolean is
         Limit : constant Time := Clock + Seconds (5);
      begin
         while not Is_Terminated (T) and then Clock < Limit loop
            delay 0.005;
         end loop;

         return Is_Terminated (T);
      end Ends;

      N : Integer := 0;
      pragma Atomic (N);

      Stop : Boolean := False;
      pragma Atomic (Stop);

   begin
      declare
         task Sleeper;
         task body Sleeper is
         begin
            delay 1000.0;
            State.Set_Finished;
         end Sleeper;

         task Waiter is
            entry Never;
         end Waiter;
         task body Waiter is
         begin
            accept Never;
            State.Set_Finished;
         end Waiter;

         task Looper;
         task body Looper is
         begin
            while not Stop loop
               N := N + 1;
               delay 0.0;
            end loop;

            State.Set_Finished;
         end Looper;
      begin
         delay 0.05;
         abort Sleeper, Waiter, Looper;
         Report ("abort of a task in a delay", Ends (Sleeper'Identity));
         Report ("abort of a task in an accept", Ends (Waiter'Identity));
         Report ("abort of a task in a loop", Ends (Looper'Identity));
         Stop := True;
         Report ("no aborted task went on", State.Finished = 0);

         begin
            Waiter.Never;
            Report ("call of an aborted task", False);
         exception
            when Tasking_Error =>
               Report ("Tasking_Error for a call of an aborted task", True);
         end;
      end;

      --  Asynchronous transfer of control, from a delay and from a loop,
      --  which must have an abort completion point for GNAT

      for Busy in Boolean loop
         declare
            Start : constant Time := Clock;
            Late  : Boolean := False;
         begin
            select
               delay 0.1;
               Late := True;
            then abort
               if Busy then
                  while Clock - Start < Seconds (20) loop
                     N := N + 1;
                     delay 0.0;
                  end loop;
               else
                  delay 20.0;
               end if;
            end select;

            Report ("select then abort, " & (if Busy then "loop" else "delay"),
                    Late and then Clock - Start < Seconds (10));
         end;
      end loop;
   end Check_Abort;

   -----------------------
   -- Check_Entry_Calls --
   -----------------------

   procedure Check_Entry_Calls is
      task Server is
         entry Open;
         entry Serve (N : in out Integer);
         entry Fail;
         entry Family (1 .. 3) (N : out Integer);
      end Server;

      task body Server is
      begin
         accept Open;
         accept Serve (N : in out Integer) do
            N := N + 1;
         end Serve;

         begin
            accept Fail do
               raise Program_Error with "in the rendezvous";
            end Fail;
         exception
            when Program_Error => null;
         end;

         for J in 1 .. 3 loop
            accept Family (J) (N : out Integer) do
               N := J;
            end Family;
         end loop;

         select
            accept Open;
         or
            delay 0.05;
            Report ("selective accept with a delay", True);
         end select;

         select
            accept Open;
         else
            Report ("selective accept with an else part", True);
         end select;

         loop
            select
               accept Open;
            or
               terminate;
            end select;
         end loop;
      end Server;

      N, A, B, C : Integer := 1;
      Start      : Time;
   begin
      select
         Server.Serve (N);
         Report ("conditional entry call", False);
      else
         Report ("conditional entry call", N = 1);
      end select;

      Start := Clock;
      select
         Server.Serve (N);
         Report ("timed entry call", False);
      or
         delay 0.1;
         Report ("timed entry call, late",
                 Clock - Start >= Milliseconds (100));
      end select;

      Server.Open;
      select
         Server.Serve (N);
         Report ("timed entry call, in time", N = 2);
      or
         delay 5.0;
         Report ("timed entry call, in time", False);
      end select;

      begin
         Server.Fail;
         Report ("exception in a rendezvous", False);
      exception
         when E : Program_Error =>
            Report ("exception in a rendezvous: " & Exception_Message (E),
                    Exception_Message (E) = "in the rendezvous");
      end;

      Server.Family (1) (A);
      Server.Family (2) (B);
      Server.Family (3) (C);
      Report ("entry family", A = 1 and then B = 2 and then C = 3);
      delay 0.2;
      Server.Open;
   end Check_Entry_Calls;

   ----------------------
   -- Check_Interrupts --
   ----------------------

   procedure Check_Interrupts is
      function Kill (Pid, Signal : Interfaces.C.int) return Interfaces.C.int;
      pragma Import (C, Kill, "kill");

      Result : Interfaces.C.int;
      pragma Unreferenced (Result);
   begin
      for J in 1 .. 3 loop
         Result := Kill
           (Interfaces.C.int
              (GNAT.OS_Lib.Pid_To_Integer (GNAT.OS_Lib.Current_Process_Id)),
            Interfaces.C.int (Ada.Interrupts.Names.SIGUSR1));

         select
            Interrupts.Wait;
            Report ("interrupt handler", True);
         or
            delay 5.0;
            Report ("interrupt handler", False);
         end select;
      end loop;
   end Check_Interrupts;

   ----------------
   -- Check_Many --
   ----------------

   procedure Check_Many is
      Total : Integer := 0 with Atomic;

      protected Sum is
         procedure Add (N : Integer);
         function Value return Integer;
      private
         Result : Integer := 0;
      end Sum;

      protected body Sum is
         procedure Add (N : Integer) is
         begin
            Result := Result + N;
         end Add;

         function Value return Integer is (Result);
      end Sum;

      task type Small is
         entry Start (N : Integer);
      end Small;

      task body Small is
         Mine : Integer;
      begin
         accept Start (N : Integer) do
            Mine := N;
         end Start;

         Numbers.Set_Value (Mine);
         delay 0.01;
         Sum.Add (Numbers.Value);
      end Small;

      type Small_Access is access Small;
      procedure Free is new Ada.Unchecked_Deallocation (Small, Small_Access);

      One : Small_Access;
   begin
      --  All at the same time

      declare
         Tasks : array (1 .. 500) of Small;
      begin
         for J in Tasks'Range loop
            Tasks (J).Start (J);
         end loop;
      end;

      Report ("500 tasks, with an attribute:" & Sum.Value'Image,
              Sum.Value = 125_250);

      --  One after the other: their threads and stacks must be freed

      for J in 1 .. 2000 loop
         One := new Small;
         One.Start (1);

         while not One'Terminated loop
            delay 0.0005;
         end loop;

         Free (One);
      end loop;

      Report ("2000 more:" & Sum.Value'Image, Sum.Value = 127_250);

      --  A barrier

      declare
         Barrier : Synchronous_Barrier (8);

         task type Member;
         task body Member is
            Last : Boolean;
         begin
            for J in 1 .. 100 loop
               Wait_For_Release (Barrier, Last);

               if Last then
                  Total := Total + 1;
               end if;
            end loop;
         end Member;

         Members : array (1 .. 8) of Member;
         pragma Unreferenced (Members);
      begin
         null;
      end;

      Report ("synchronous barrier:" & Total'Image, Total = 100);
   end Check_Many;

   ----------------------
   -- Check_Priorities --
   ----------------------

   procedure Check_Priorities is
      use Ada.Dynamic_Priorities;

      task High with Priority => System.Priority'Last is
         entry Get (P : out System.Any_Priority);
      end High;

      task body High is
         Mine : constant System.Any_Priority := Get_Priority;
      begin
         accept Get (P : out System.Any_Priority) do
            P := Mine;
         end Get;

         accept Get (P : out System.Any_Priority) do
            P := Get_Priority (High'Identity);
         end Get;
      end High;

      P : System.Any_Priority;
   begin
      Report ("priority of the environment task",
              Get_Priority = System.Default_Priority);
      High.Get (P);
      Report ("priority of a task" & P'Image, P = System.Priority'Last);
      Set_Priority (20, High'Identity);
      High.Get (P);

      --  During the rendezvous, the server has the priority of the caller if
      --  that is higher

      Report ("priority in a rendezvous" & P'Image,
              P = System.Default_Priority or else P = 20);
      Set_Priority (System.Priority'Last);
      Report ("Set_Priority", Get_Priority = System.Priority'Last);
      Set_Priority (System.Default_Priority);
   end Check_Priorities;

   ------------------
   -- Check_Stacks --
   ------------------

   procedure Check_Stacks is
      task type Deep (Size : Integer) with Storage_Size => Size is
         entry Done (OK : out Boolean);
      end Deep;

      task body Deep is
         Raised : Natural := 0;
      begin
         --  Twice, as the handler of the signal must be ready again

         for J in 1 .. 2 loop
            begin
               if Overflow (0) = 0 then
                  null;
               end if;
            exception
               when Storage_Error =>
                  Raised := Raised + 1;
            end;
         end loop;

         accept Done (OK : out Boolean) do
            OK := Raised = 2;
         end Done;
      end Deep;

      task type Large with Storage_Size => 64 * 1024 * 1024 is
         entry Done (N : out Integer);
      end Large;

      task body Large is
         --  In frames of 2 MB: with -fstack-check, GNAT-LLVM refuses those of
         --  more than 2.5 MB

         function Fill (Depth : Integer) return Integer;

         function Fill (Depth : Integer) return Integer is
            Data : array (1 .. 500_000) of Integer := [others => Depth];
            pragma Volatile (Data);
         begin
            return (if Depth = 0 then 0 else Fill (Depth - 1))
              + Data (Data'First) + Data (Data'Last);
         end Fill;
      begin
         accept Done (N : out Integer) do
            N := Fill (25);
         end Done;
      end Large;

      Sizes : constant array (1 .. 3) of Integer :=
        [100_000, 1_000_000, 10_000_000];
      OK    : Boolean;
      N     : Integer;
   begin
      for Size of Sizes loop
         declare
            T : Deep (Size);
         begin
            T.Done (OK);
            Report ("stack overflow in a task with" & Size'Image & " bytes",
                    OK);
         end;
      end loop;

      declare
         T : Large;
      begin
         T.Done (N);
         Report ("task that uses 52 MB of stack:" & N'Image, N = 650);
      end;
   end Check_Stacks;

   -----------------------
   -- Check_Termination --
   -----------------------

   procedure Check_Termination is
      Cause : Cause_Of_Termination;
   begin
      for Expected in Cause_Of_Termination loop
         declare
            task Ending is
               entry Go;
            end Ending;

            task body Ending is
            begin
               accept Go;

               case Expected is
                  when Normal              => null;
                  when Abnormal            => delay 1000.0;
                  when Unhandled_Exception => raise Constraint_Error;
               end case;
            end Ending;
         begin
            Set_Specific_Handler
              (Ending'Identity, Terminations.Ended'Access);
            Ending.Go;

            if Expected = Abnormal then
               abort Ending;
            end if;

            select
               Terminations.Next (Cause);
               Report ("termination handler: " & Cause'Image,
                       Cause = Expected);
            or
               delay 5.0;
               Report ("termination handler: " & Expected'Image, False);
            end select;
         end;
      end loop;
   end Check_Termination;

begin
   Check_Entry_Calls;
   Check_Abort;
   Check_Termination;
   Check_Priorities;
   Check_Interrupts;
   Check_Stacks;
   Check_Many;
   Finish ("tasking_check");
exception
   when E : others =>
      Failure ("unexpected exception", Exception_Information (E));
      Finish ("tasking_check");
end Tasking_Check;
