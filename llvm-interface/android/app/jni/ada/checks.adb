--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions; use Ada.Exceptions;
with Ada.Interrupts.Names;
with Ada.Text_IO;
with Interfaces;     use Interfaces;
with Interfaces.C;
with System.Storage_Elements;

package body Checks is

   --  At library level, so elaboration activates it

   task Server is
      entry Double (X : in out Integer);
   end Server;

   task type Allocated is
      entry Stop;
   end Allocated;
   type Allocated_Access is access Allocated;

   protected Handlers is
      procedure Handle;
      pragma Interrupt_Handler (Handle);
   end Handlers;

   type Block is array (1 .. 100_000) of Integer;
   type Block_Access is access all Block;
   type Integer_Access is access all Integer;

   pragma Warnings (Off, "*is not modified*");
   Nowhere       : Integer_Access := null with Volatile;
   Nowhere_Block : Block_Access := null with Volatile;
   pragma Warnings (On, "*is not modified*");
   Target        : Block with Volatile;

   function Get (From : Integer_Access) return Integer with No_Inline;
   procedure Copy (From : Block_Access) with No_Inline;
   function Depth (N : Integer) return Integer with No_Inline;
   --  Only a caller can handle an exception raised by a signal

   type Unsigned_64_Array is array (Positive range <>) of Unsigned_64;

   procedure Raise_Unhandled with Convention => C;

   function Blocked_Signals return Unsigned_64;
   --  Of the calling thread, a bit for each: 2 ** (signal - 1)

   ------------
   -- Server --
   ------------

   task body Server is

      function Start return Integer is
      begin
         raise Program_Error;
      exception
         when Program_Error => return 2;
      end Start;

      Factor : constant Integer := Start;
      --  An exception during the activation, for which the elaboration waits
   begin
      loop
         select
            accept Double (X : in out Integer) do
               X := X * Factor;
            end Double;
         or
            terminate;
         end select;
      end loop;
   end Server;

   ---------------
   -- Allocated --
   ---------------

   task body Allocated is
   begin
      accept Stop;
   end Allocated;

   --------------
   -- Handlers --
   --------------

   protected body Handlers is
      procedure Handle is null;
   end Handlers;

   ---------
   -- Get --
   ---------

   function Get (From : Integer_Access) return Integer is
      pragma Suppress (All_Checks);
   begin
      return From.all;
   end Get;

   ----------
   -- Copy --
   ----------

   procedure Copy (From : Block_Access) is
      pragma Suppress (All_Checks);
   begin
      Target := From.all;
   end Copy;

   -----------
   -- Depth --
   -----------

   function Depth (N : Integer) return Integer is
      Room : array (1 .. 100) of Integer with Volatile;
   begin
      Room (1 + N mod 100) := N;
      return Depth (N + 1) + Room (1 + N mod 100);
   end Depth;

   ---------------------
   -- Raise_Unhandled --
   ---------------------

   procedure Raise_Unhandled is
   begin
      raise Program_Error with "unhandled on purpose";
   end Raise_Unhandled;

   ---------------------
   -- Blocked_Signals --
   ---------------------

   function Blocked_Signals return Unsigned_64 is
      use Ada.Text_IO;
      File : File_Type;
   begin
      Open (File, In_File, "/proc/thread-self/status");
      loop
         declare
            Line : constant String := Get_Line (File);
         begin
            if Line'Length > 8 and then Line (1 .. 7) = "SigBlk:" then
               Close (File);
               return Unsigned_64'Value ("16#" & Line (9 .. Line'Last) & "#");
            end if;
         end;
      end loop;
   end Blocked_Signals;

   ---------
   -- Run --
   ---------

   function Run (Item : Kind) return String is
      X : Integer := 21;
   begin
      case Item is
         when Fault | Fault_In_C | Stack_Overflow =>
            --  More than once: the signal must not stay blocked

            for J in 1 .. 3 loop
               begin
                  case Item is
                     when Fault      => X := Get (Nowhere);
                     when Fault_In_C => Copy (Nowhere_Block);
                     when others     => X := Depth (1);
                  end case;
                  return "nothing raised" & X'Image;
               exception
                  when Storage_Error => null;
               end;
            end loop;

         when Exceptions =>
            for J in 1 .. 200 loop
               begin
                  raise Constraint_Error with "number" & J'Image;
               exception
                  when E : Constraint_Error =>
                     if Exception_Message (E) /= "number" & J'Image then
                        return "message is " & Exception_Message (E);
                     end if;
               end;
            end loop;

         when Silent_Task =>
            declare
               task Dies;
               task body Dies is
               begin
                  raise Program_Error with "a task died on purpose";
               end Dies;
            begin
               null;
            end;

         when Abort_Task =>
            declare
               task Sleeps is
                  entry Never;
               end Sleeps;
               task Waits;

               task body Sleeps is
               begin
                  delay 60.0;
                  accept Never;
               end Sleeps;

               task body Waits is
               begin
                  Sleeps.Never;
               end Waits;
            begin
               delay 0.05;
               abort Sleeps, Waits;
            end;

         when Library_Task =>
            Server.Double (X);
            return (if X = 42 then "ok" else X'Image);

         when Terminate_One | Terminate_Two =>
            declare
               task type Server_Type is
                  entry Call;
               end Server_Type;

               task body Server_Type is
               begin
                  loop
                     select
                        accept Call;
                     or
                        terminate;
                     end select;
                  end loop;
               end Server_Type;

               Servers : array (1 .. (if Item = Terminate_One then 1 else 2))
                 of Server_Type;
            begin
               for S of Servers loop
                  S.Call;
               end loop;
            end;

         when Allocated_Task =>
            declare
               Other : Allocated_Access with Volatile;
            begin
               declare
                  task Creator;
                  task body Creator is
                  begin
                     Other := new Allocated;
                  end Creator;
               begin
                  null;            --  Doesn't wait for Other
               end;
               if Other'Terminated then
                  return "ended with its creator";
               end if;
               Other.Stop;
            end;

         when Interrupts =>
            Ada.Interrupts.Attach_Handler
              (Handlers.Handle'Access, Ada.Interrupts.Names.SIGWINCH);
            Ada.Interrupts.Detach_Handler (Ada.Interrupts.Names.SIGWINCH);

         when Signals =>
            declare
               SIGQUIT  : constant Unsigned_64 := 2 ** (3 - 1);
               SIGUSR1  : constant Unsigned_64 := 2 ** (10 - 1);
               SIGSEGV  : constant Unsigned_64 := 2 ** (11 - 1);
               Here     : constant Unsigned_64 := Blocked_Signals;
               In_Task  : Unsigned_64 := 0;
            begin
               declare
                  task Look;
                  task body Look is
                  begin
                     In_Task := Blocked_Signals;
                  end Look;
               begin
                  null;
               end;

               --  ART waits for the first two in a thread of its own, and
               --  blocks them in all others

               for Set of Unsigned_64_Array'(Here, In_Task) loop
                  if (Set and (SIGQUIT or SIGUSR1 or SIGSEGV))
                    /= (SIGQUIT or SIGUSR1)
                  then
                     return "blocked:" & Here'Image & " and in a task"
                       & In_Task'Image;
                  end if;
               end loop;
            end;

         when Output =>
            Ada.Text_IO.Put_Line ("a line from Ada.Text_IO");
      end case;

      return "ok";
   end Run;

   ----------
   -- Fail --
   ----------

   procedure Fail (How : Failure) is
      use Interfaces.C;

      procedure Abort_Process
      with Import, Convention => C, External_Name => "abort";

      function Pthread_Create
        (Thread, Attributes, Start, Argument : System.Address) return int
      with Import, Convention => C, External_Name => "pthread_create";

      Thread : unsigned_long;
      Start  : System.Address;
   begin
      case How is
         when Unhandled =>
            Raise_Unhandled;
         when C_Abort =>
            Abort_Process;
         when In_Thread | Fault_Outside =>
            Start :=
              (if How = In_Thread then Raise_Unhandled'Address
               else System.Storage_Elements.To_Address (16#10#));
            if Pthread_Create
                 (Thread'Address, System.Null_Address, Start,
                  System.Null_Address) = 0
            then
               delay 5.0;
            end if;
      end case;
   end Fail;

end Checks;
