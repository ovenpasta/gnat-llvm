--  SPDX-License-Identifier: Apache-2.0

with Ada.Directories;
with Ada.Exceptions;
with Ada.Real_Time; use Ada.Real_Time;
with Ada.Text_IO;   use Ada.Text_IO;
with Android_App;
with Android_Log;
with Interfaces.C;  use Interfaces.C;
with Native_App;    use Native_App;
with System.Address_To_Access_Conversions;

package body App_Main is

   Tag : constant String := "GnatLLVM";

   procedure Elaborate
   with Import, Convention => C, External_Name => "adanativeinit";

   Activities : Natural := 0 with Atomic;
   --  How many this process has had

   Side : constant := 200;
   --  Of the square, in pixels

   type Command_Set is array (Command) of Boolean;

   type State is record
      Seen             : Command_Set := (others => False);
      Active           : Boolean := False;   --  Resumed, and with a window
      Touched          : Boolean := False;
      Touch_X, Touch_Y : Float := 0.0;
      Shade            : Natural := 0;
   end record;
   --  Of an activity. It is not in global variables, as a new activity may
   --  start in the same process before the last one has ended.

   package State_Access is new System.Address_To_Access_Conversions (State);

   procedure Run (App : not null App_Access);
   --  The main loop, once Ada is ready

   procedure On_Command (App : App_Access; Cmd : int)
   with Convention => C;
   function On_Input (App : App_Access; Event : Input_Event) return int
   with Convention => C;
   --  C calls these, so no exception may leave them

   procedure Draw
     (S                     : State;
      Pixels                : in out Pixel_Array;
      Width, Height, Stride : Natural);

   ------------------
   -- Android_Main --
   ------------------

   procedure Android_Main (App : not null App_Access) is
   begin
      Android_App.Initialize (Elaborate'Access);
      Run (App);
   end Android_Main;

   ----------
   -- Draw --
   ----------

   procedure Draw
     (S                     : State;
      Pixels                : in out Pixel_Array;
      Width, Height, Stride : Natural)
   is
      Background : constant Pixel := RGB (0, S.Shade, 255 - S.Shade);
      Square     : constant Pixel := RGB (255, 200, 0);

      Left : constant Integer := Integer (S.Touch_X) - Side / 2;
      Top  : constant Integer := Integer (S.Touch_Y) - Side / 2;
   begin
      for Y in 0 .. Height - 1 loop
         Pixels (Y * Stride .. Y * Stride + Width - 1) :=
           (others => Background);
      end loop;

      if S.Touched then
         for Y in Integer'Max (Top, 0)
           .. Integer'Min (Top + Side, Height) - 1
         loop
            for X in Integer'Max (Left, 0)
              .. Integer'Min (Left + Side, Width) - 1
            loop
               Pixels (Y * Stride + X) := Square;
            end loop;
         end loop;
      end if;
   end Draw;

   ----------------
   -- On_Command --
   ----------------

   procedure On_Command (App : App_Access; Cmd : int) is
      S : State renames State_Access.To_Pointer (App.User_Data).all;
   begin
      if Cmd not in 0 .. Command'Pos (Command'Last) then
         return;
      end if;

      Put_Line ("command " & Command'Val (Cmd)'Image);
      S.Seen (Command'Val (Cmd)) := True;

      --  The window is valid until the return from Term_Window

      case Command'Val (Cmd) is
         when Term_Window | Pause =>
            S.Active := False;
         when Init_Window | Resume =>
            S.Active := App.Window /= No_Window and then S.Seen (Resume);
         when others =>
            null;
      end case;
   exception
      when E : others =>
         Put_Line (Ada.Exceptions.Exception_Information (E));
   end On_Command;

   --------------
   -- On_Input --
   --------------

   function On_Input (App : App_Access; Event : Input_Event) return int is
      S    : State renames State_Access.To_Pointer (App.User_Data).all;
      Kind : Touch_Kind;
      X, Y : Float;
   begin
      Get_Touch (Event, Kind, X, Y);
      if Kind = None then
         return 0;                 --  The back key, for one
      end if;
      S.Touched := True;
      S.Touch_X := X;
      S.Touch_Y := Y;
      return 1;
   exception
      when E : others =>
         Put_Line (Ada.Exceptions.Exception_Information (E));
         return 0;
   end On_Input;

   ---------
   -- Run --
   ---------

   procedure Run (App : not null App_Access) is
      S : aliased State;

      procedure Main_Loop;
      --  Until the end of the activity

      procedure Main_Loop is
         Testing   : constant Boolean := Ada.Directories.Exists
           (Data_Directory (App.Activity) & "/test");
         --  For run.sh, which makes this file: draw for a while, and then end
         --  the activity

         Number    : constant Natural := Activities;
         Frames    : Natural := 0;
         Start     : constant Time := Clock;
         Finishing : Boolean := False;
         Done      : Boolean;

         procedure Draw
           (Pixels : in out Pixel_Array; Width, Height, Stride : Natural);
         procedure Draw_Frame is new Native_App.Draw_Frame (Draw);
         procedure Report (What : String; Good : Boolean);

         procedure Draw
           (Pixels : in out Pixel_Array; Width, Height, Stride : Natural) is
         begin
            Draw (S, Pixels, Width, Height, Stride);
         end Draw;

         procedure Report (What : String; Good : Boolean) is
         begin
            Put_Line ((if Good then "PASS: " else "FAIL: ") & What);
         end Report;

      begin
         while App.Destroy_Requested = 0 loop
            Process_Events
              (App, (if S.Active then 0 elsif Testing then 100 else -1));

            if S.Active and then App.Destroy_Requested = 0 then
               Draw_Frame (App.Window, Done);      --  Waits for the display
               if Done then
                  Frames := Frames + 1;
                  S.Shade := (S.Shade + 1) mod 256;
               end if;
            end if;

            if Testing and then not Finishing
              and then ((Frames >= 60 and then S.Touched)
                        or else Clock - Start > Seconds (10))
            then
               Finishing := True;
               Report ("window", S.Seen (Init_Window));
               Report ("60 frames (drew" & Frames'Image & ")", Frames >= 60);
               Report ("touch", S.Touched);
               if Number = 2 then
                  raise Program_Error with "in the main loop, on purpose";
               end if;
               Finish (App.Activity);
            end if;
         end loop;

         if Testing then
            Report ("activity ended in order",
                    S.Seen (Pause) and then S.Seen (Term_Window)
                    and then S.Seen (Stop) and then S.Seen (Destroy));
            Put_Line ("DONE: activity" & Number'Image);
         end if;
      end Main_Loop;

   begin
      Android_App.Release_Thread_At_Exit;
      Android_Log.Log_Unhandled_Exceptions (Tag);
      Android_Log.Redirect_Standard_Output (Tag);

      Activities := Activities + 1;
      App.User_Data := S'Address;
      App.On_Command := On_Command'Access;
      App.On_Input := On_Input'Access;
      Main_Loop;
   exception
      when E : others =>
         Put_Line ("error: " & Ada.Exceptions.Exception_Information (E));

         --  The callbacks of the activity, in the thread of the user
         --  interface, wait for this thread to process the commands: go on
         --  until the last one

         Finish (App.Activity);
         while App.Destroy_Requested = 0 loop
            Process_Events (App, -1);
         end loop;
         Put_Line ("ended after an error");
   end Run;

end App_Main;
