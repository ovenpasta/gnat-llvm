--  SPDX-License-Identifier: Apache-2.0

with GNAT.Threads;
with Interfaces.C;            use Interfaces.C;
pragma Warnings (Off, "*is an internal GNAT unit*");
with System.Task_Primitives.Operations;
with System.Tasking;
pragma Warnings (On, "*is an internal GNAT unit*");

package body Android_App is

   package STPO renames System.Task_Primitives.Operations;

   function Begin_Initialize return int
   with Import, Convention => C,
        External_Name => "gnat_android_begin_initialize";
   --  1 for the first call. The others return 0, after End_Initialize.

   procedure End_Initialize
   with Import, Convention => C,
        External_Name => "gnat_android_end_initialize";

   procedure Save_Signals
   with Import, Convention => C, External_Name => "gnat_android_save_signals";

   procedure Share_Signals
   with Import, Convention => C, External_Name => "gnat_android_share_signals";

   procedure At_Thread_Exit
   with Import, Convention => C,
        External_Name => "gnat_android_at_thread_exit";

   procedure Thread_Exit
   with Export, Convention => C, External_Name => "gnat_android_thread_exit";
   --  Called when a thread that called At_Thread_Exit ends

   ----------------
   -- Initialize --
   ----------------

   procedure Initialize (Elaborate : not null Elaboration_Procedure) is
   begin
      if Begin_Initialize /= 0 then
         Save_Signals;
         Elaborate.all;
         Share_Signals;
         End_Initialize;
      end if;
   end Initialize;

   ----------------------------
   -- Release_Thread_At_Exit --
   ----------------------------

   procedure Release_Thread_At_Exit is
      use type System.Tasking.Task_Id;
      Self : constant System.Tasking.Task_Id := STPO.Self;
   begin
      if Self.Master_Of_Task = System.Tasking.Foreign_Task_Level
        and then Self /= STPO.Environment_Task
      then
         At_Thread_Exit;
      end if;
   end Release_Thread_At_Exit;

   -----------------
   -- Thread_Exit --
   -----------------

   procedure Thread_Exit is
   begin
      GNAT.Threads.Unregister_Thread;
   end Thread_Exit;

end Android_App;
