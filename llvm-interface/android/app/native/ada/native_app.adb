--  SPDX-License-Identifier: Apache-2.0

package body Native_App is

   pragma Linker_Options ("-landroid");

   type Poll_Source;
   type Poll_Source_Access is access all Poll_Source with Convention => C;
   type Process_Access is access procedure
     (App : App_Access; Source : Poll_Source_Access)
   with Convention => C;
   type Poll_Source is record
      Id      : int;
      App     : App_Access;
      Process : Process_Access;
   end record
   with Convention => C;

   function Poll_Once
     (Timeout     : int;
      Fd, Events  : System.Address;
      Data        : access Poll_Source_Access) return int
   with Import, Convention => C, External_Name => "ALooper_pollOnce";

   --------------------
   -- Process_Events --
   --------------------

   procedure Process_Events (App : App_Access; Timeout_In_Ms : int) is
      Source  : aliased Poll_Source_Access;
      Timeout : int := Timeout_In_Ms;
   begin
      loop
         Source := null;
         exit when Poll_Once
           (Timeout, System.Null_Address, System.Null_Address,
            Source'Access) < 0;
         if Source /= null then
            Source.Process (App, Source);
         end if;
         exit when App.Destroy_Requested /= 0;
         Timeout := 0;
      end loop;
   end Process_Events;

   --------------------
   -- Data_Directory --
   --------------------

   function Data_Directory (Activity : Activity_Access) return String is
     (Interfaces.C.Strings.Value (Activity.Internal_Data_Path));

   ----------------
   -- Draw_Frame --
   ----------------

   procedure Draw_Frame (Window : Window_Access; Done : out Boolean) is

      type Reserved_Array is array (1 .. 6) of unsigned;
      type Buffer is record
         Width, Height, Stride, Format : int := 0;
         Bits                          : System.Address;
         Reserved                      : Reserved_Array;
      end record
      with Convention => C;

      function Set_Geometry
        (Window : Window_Access; Width, Height, Format : int) return int
      with Import, Convention => C,
           External_Name => "ANativeWindow_setBuffersGeometry";

      function Lock
        (Window : Window_Access;
         Buf    : access Buffer;
         Dirty  : System.Address) return int
      with Import, Convention => C, External_Name => "ANativeWindow_lock";

      function Unlock_And_Post (Window : Window_Access) return int
      with Import, Convention => C,
           External_Name => "ANativeWindow_unlockAndPost";

      RGBX_8888 : constant := 2;
      Buf       : aliased Buffer;
   begin
      Done := False;
      if Set_Geometry (Window, 0, 0, RGBX_8888) = 0
        and then Lock (Window, Buf'Access, System.Null_Address) = 0
      then
         declare
            Pixels : Pixel_Array (0 .. Natural (Buf.Stride * Buf.Height) - 1)
            with Import, Address => Buf.Bits;
         begin
            Draw (Pixels, Natural (Buf.Width), Natural (Buf.Height),
                  Natural (Buf.Stride));
         exception
            when others =>
               if Unlock_And_Post (Window) /= 0 then
                  null;            --  The first problem is what matters
               end if;
               raise;
         end;
         Done := Unlock_And_Post (Window) = 0;
      end if;
   end Draw_Frame;

   ---------------
   -- Get_Touch --
   ---------------

   procedure Get_Touch
     (Event : Input_Event; Kind : out Touch_Kind; X, Y : out Float)
   is
      function Event_Type (Event : Input_Event) return int
      with Import, Convention => C, External_Name => "AInputEvent_getType";

      function Action (Event : Input_Event) return unsigned
      with Import, Convention => C, External_Name => "AMotionEvent_getAction";

      function Get_X (Event : Input_Event; Pointer : size_t) return Float
      with Import, Convention => C, External_Name => "AMotionEvent_getX";

      function Get_Y (Event : Input_Event; Pointer : size_t) return Float
      with Import, Convention => C, External_Name => "AMotionEvent_getY";

      Motion : constant := 2;
   begin
      Kind := None;
      X := 0.0;
      Y := 0.0;
      if Event_Type (Event) = Motion then
         case Action (Event) and 16#FF# is
            when 0      => Kind := Down;
            when 1      => Kind := Up;
            when 2      => Kind := Move;
            when others => return;
         end case;
         X := Get_X (Event, 0);
         Y := Get_Y (Event, 0);
      end if;
   end Get_Touch;

end Native_App;
