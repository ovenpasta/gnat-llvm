--  SPDX-License-Identifier: Apache-2.0

with Ada.Exceptions;          use Ada.Exceptions;
with Ada.Task_Identification; use Ada.Task_Identification;
with Ada.Task_Initialization;
with Ada.Task_Termination;    use Ada.Task_Termination;
with GNAT.Exception_Actions;
with Interfaces.C;            use Interfaces.C;
with System;

pragma Warnings (Off, "*is an internal GNAT unit*");
with System.Tasking;
pragma Warnings (On, "*is an internal GNAT unit*");

package body Android_Log is

   pragma Linker_Options ("-llog");

   function Android_Log_Write
     (Prio : int; Tag, Text : System.Address) return int
   with Import, Convention => C, External_Name => "__android_log_write";

   procedure Android_Set_Abort_Message (Text : System.Address)
   with Import, Convention => C, External_Name => "android_set_abort_message";

   procedure C_Abort
   with Import, Convention => C, External_Name => "abort", No_Return;

   function Open_Log_Pipe (Fd : int) return int
   with Import, Convention => C, External_Name => "gnat_android_log_pipe";
   --  Make file descriptor Fd the writing end of a new pipe, and return its
   --  reading end, or -1

   function Read_Pipe (Fd : int; Buf : System.Address; Len : int) return int
   with Import, Convention => C, External_Name => "gnat_android_read";
   --  The number of characters read, -1 if interrupted, 0 at the end

   Max_Entry : constant := 4000;
   --  logd cuts an entry at 4068 bytes, tag included

   subtype Tag_Length is Natural range 0 .. 64;
   type Tag_Text (Length : Tag_Length := 0) is record
      Text : String (1 .. Length);
   end record;

   Exception_Tag : Tag_Text;
   Output_Tag    : Tag_Text;

   function To_Tag (Tag : String) return Tag_Text;

   function Partial (Text : String) return Natural;
   --  The number of characters at the end of Text that are the start of a
   --  UTF-8 character without its end

   procedure Unhandled (Occurrence : Exception_Occurrence);
   --  Called when an exception has no handler, before any unwinding

   protected Termination is
      procedure Report
        (Cause : Cause_Of_Termination;
         T     : Task_Id;
         X     : Exception_Occurrence);
   end Termination;

   procedure Task_Starts;
   --  Called by each new task

   task type Reader (Fd : int; Level : Priority);
   type Reader_Access is access Reader;
   Readers : array (1 .. 2) of Reader_Access;

   ---------
   -- Put --
   ---------

   procedure Put
     (Message : String;
      Level   : Priority := Info;
      Tag     : String   := "Ada")
   is
      C_Tag : constant String := To_Tag (Tag).Text & ASCII.NUL;

      procedure Write (Part : String);
      --  Part has at most Max_Entry characters

      procedure Write (Part : String) is
         Text   : String (1 .. Max_Entry + 1);
         Length : Natural := 0;
         Ignore : int;
      begin
         for C of Part loop
            Length := Length + 1;
            Text (Length) := (if C = ASCII.NUL then ' ' else C);
         end loop;
         Text (Length + 1) := ASCII.NUL;
         Ignore := Android_Log_Write
           (Priority'Enum_Rep (Level), C_Tag'Address, Text'Address);
      end Write;

      First, Last : Integer;
   begin
      if Message'Length = 0 then
         Write ("");
         return;
      end if;

      First := Message'First;
      while Message'Last - First >= Max_Entry loop
         Last := First + (Max_Entry - 1);

         --  Cut after a line if there is one, or else not inside a UTF-8
         --  character

         for J in reverse First .. Last loop
            if Message (J) = ASCII.LF then
               Last := J;
               exit;
            end if;
         end loop;
         if Message (Last) /= ASCII.LF then
            Last := Last - Partial (Message (First .. Last));
         end if;

         Write (Message (First .. Last));
         First := Last + 1;
      end loop;
      Write (Message (First .. Message'Last));
   end Put;

   ------------
   -- To_Tag --
   ------------

   function To_Tag (Tag : String) return Tag_Text is
   begin
      return Result : Tag_Text
        (Natural'Min (Tag'Length, Tag_Length'Last))
      do
         for J in Result.Text'Range loop
            Result.Text (J) := Tag (Tag'First + (J - 1));
         end loop;
      end return;
   end To_Tag;

   -------------
   -- Partial --
   -------------

   function Partial (Text : String) return Natural is
      Size : Positive;
   begin
      for Count in 1 .. Natural'Min (3, Text'Length - 1) loop
         case Character'Pos (Text (Text'Last - (Count - 1))) is
            when 16#80# .. 16#BF# => Size := 1;   --  Look at the one before
            when 16#C0# .. 16#DF# => Size := 2;
            when 16#E0# .. 16#EF# => Size := 3;
            when 16#F0# .. 16#F7# => Size := 4;
            when others           => return 0;
         end case;
         if Size > 1 then
            return (if Size > Count then Count else 0);
         end if;
      end loop;
      return 0;
   end Partial;

   ---------------
   -- Unhandled --
   ---------------

   procedure Unhandled (Occurrence : Exception_Occurrence) is
      Text : constant String :=
        "unhandled Ada exception: " & Exception_Information (Occurrence)
        & ASCII.NUL;
   begin
      Put (Text (Text'First .. Text'Last - 1), Fatal, Exception_Tag.Text);
      Android_Set_Abort_Message (Text'Address);
      C_Abort;
   end Unhandled;

   -----------------
   -- Termination --
   -----------------

   protected body Termination is
      procedure Report
        (Cause : Cause_Of_Termination;
         T     : Task_Id;
         X     : Exception_Occurrence) is
      begin
         if Cause = Unhandled_Exception then
            Put ("task " & Image (T) & " terminated by unhandled exception: "
                 & Exception_Information (X), Error, Exception_Tag.Text);
         end if;
      end Report;
   end Termination;

   -----------------
   -- Task_Starts --
   -----------------

   procedure Task_Starts is
      use type System.Tasking.Task_Id;
      use type System.Tasking.Termination_Handler;

      Parent : System.Tasking.Task_Id := System.Tasking.Self.Common.Parent;
   begin
      --  A task made by a thread that isn't Ada's doesn't have the
      --  environment task among its parents, and so no fall-back handler

      while Parent /= null loop
         if Parent.Common.Fall_Back_Handler /= null then
            return;
         end if;
         Parent := Parent.Common.Parent;
      end loop;

      if Specific_Handler (Current_Task) = null then
         Set_Specific_Handler (Current_Task, Termination.Report'Access);
      end if;
   end Task_Starts;

   ------------------------------
   -- Log_Unhandled_Exceptions --
   ------------------------------

   procedure Log_Unhandled_Exceptions (Tag : String := "Ada") is
   begin
      Exception_Tag := To_Tag (Tag);
      GNAT.Exception_Actions.Register_Global_Unhandled_Action
        (Unhandled'Access);
      Set_Dependents_Fallback_Handler (Termination.Report'Access);
      Ada.Task_Initialization.Set_Initialization_Handler (Task_Starts'Access);
   end Log_Unhandled_Exceptions;

   ------------
   -- Reader --
   ------------

   task body Reader is
      Buffer : String (1 .. Max_Entry);
      Last   : Natural := 0;       --  Buffer (1 .. Last) has the text so far
      First  : Positive;
      Count  : int;
   begin
      loop
         Count := Read_Pipe
           (Fd, Buffer (Last + 1)'Address, int (Buffer'Last - Last));
         exit when Count = 0;
         if Count < 0 then
            delay 0.0;             --  Interrupted, maybe by an abort
         else
            First := 1;
            for J in Last + 1 .. Last + Natural (Count) loop
               if Buffer (J) = ASCII.LF then
                  Put (Buffer (First .. J - 1), Level, Output_Tag.Text);
                  First := J + 1;
               end if;
            end loop;
            Last := Last + Natural (Count);

            if First = 1 and then Last = Buffer'Last then
               First := Last + 1 - Partial (Buffer);
               Put (Buffer (1 .. First - 1), Level, Output_Tag.Text);
               Buffer (1 .. Last - First + 1) := Buffer (First .. Last);
               Last := Last - First + 1;
            else
               Buffer (1 .. Last - First + 1) := Buffer (First .. Last);
               Last := Last - First + 1;
            end if;
         end if;
      end loop;
   end Reader;

   ------------------------------
   -- Redirect_Standard_Output --
   ------------------------------

   procedure Redirect_Standard_Output (Tag : String := "Ada") is
      Fd : int;
   begin
      if Readers (1) /= null then
         return;
      end if;

      Output_Tag := To_Tag (Tag);
      for J in Readers'Range loop
         Fd := Open_Log_Pipe (int (J));
         if Fd < 0 then
            Put ("no pipe for file descriptor" & J'Image, Error, Tag);
         else
            Readers (J) := new Reader (Fd, (if J = 1 then Info else Warning));
         end if;
      end loop;
   end Redirect_Standard_Output;

end Android_Log;
