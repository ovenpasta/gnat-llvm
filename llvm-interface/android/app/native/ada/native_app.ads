--  SPDX-License-Identifier: Apache-2.0

--  What this example needs of the NDK: android_native_app_glue.h,
--  native_activity.h, native_window.h, input.h and looper.h

with Interfaces.C.Strings; use Interfaces.C;
with System;

package Native_App is

   type Window_Access is new System.Address;
   type Input_Event is new System.Address;

   No_Window : constant Window_Access := Window_Access (System.Null_Address);

   type Activity_State is limited record
      Callbacks, VM, Env, Object : System.Address;
      Internal_Data_Path         : Interfaces.C.Strings.chars_ptr;
      --  And more
   end record
   with Convention => C;

   type Activity_Access is access all Activity_State with Convention => C;

   --  android_native_app_glue: it runs android_main in a thread of its own,
   --  and gives it the callbacks of the activity as commands

   type Command is
     (Input_Changed, Init_Window, Term_Window, Window_Resized,
      Window_Redraw_Needed, Content_Rect_Changed, Gained_Focus, Lost_Focus,
      Config_Changed, Low_Memory, Start, Resume, Save_State, Pause, Stop,
      Destroy)
   with Convention => C;

   type App_State;
   type App_Access is access all App_State with Convention => C;

   type Command_Handler is access procedure (App : App_Access; Cmd : int)
   with Convention => C;
   --  Cmd is a Command'Pos, or some later addition

   type Input_Handler is access function
     (App : App_Access; Event : Input_Event) return int
   with Convention => C;
   --  Return 1 if the event was handled, 0 for what Android does with it

   type Rectangle is record
      Left, Top, Right, Bottom : int;
   end record
   with Convention => C;

   type App_State is limited record
      User_Data         : System.Address;
      On_Command        : Command_Handler;
      On_Input          : Input_Handler;
      Activity          : Activity_Access;
      Config            : System.Address;
      Saved_State       : System.Address;
      Saved_State_Size  : size_t;
      Looper            : System.Address;
      Input_Queue       : System.Address;
      Window            : Window_Access;
      Content_Rect      : Rectangle;
      Activity_State    : int;
      Destroy_Requested : int with Atomic;
      --  The rest is private to the glue
   end record
   with Convention => C;

   procedure Process_Events (App : App_Access; Timeout_In_Ms : int);
   --  Wait for an event until the timeout, forever if it is negative, and call
   --  the handlers for all there are

   procedure Finish (Activity : Activity_Access)
   with Import, Convention => C, External_Name => "ANativeActivity_finish";

   function Data_Directory (Activity : Activity_Access) return String;
   --  The app's private one

   --  Drawing

   type Pixel is mod 2 ** 32;
   function RGB (Red, Green, Blue : Natural) return Pixel is
     (Pixel (Red) + Pixel (Green) * 2 ** 8 + Pixel (Blue) * 2 ** 16
      + 16#FF00_0000#);

   type Pixel_Array is array (Natural range <>) of aliased Pixel
   with Convention => C;

   generic
      with procedure Draw
        (Pixels : in out Pixel_Array; Width, Height, Stride : Natural);
      --  Pixel (X, Y) is Pixels (Y * Stride + X), for X in 0 .. Width - 1 and
      --  Y in 0 .. Height - 1
   procedure Draw_Frame (Window : Window_Access; Done : out Boolean);

   --  Touches

   type Touch_Kind is (None, Down, Up, Move);
   procedure Get_Touch
     (Event : Input_Event; Kind : out Touch_Kind; X, Y : out Float);

end Native_App;
