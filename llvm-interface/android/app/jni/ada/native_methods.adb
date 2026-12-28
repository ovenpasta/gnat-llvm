--  SPDX-License-Identifier: Apache-2.0

with Ada.Containers.Generic_Array_Sort;
with Android_App;
with Android_Log;
with Checks;

pragma Warnings (Off, "*is an internal GNAT unit*");
with System.Tasking;
pragma Warnings (On, "*is an internal GNAT unit*");

package body Native_Methods is

   use type JNI.Int;

   Tag : constant String := "GnatLLVM";

   procedure Elaborate
   with Import, Convention => C, External_Name => "adajniinit";
   --  Made by gprbuild: the name of the library, and "init"

   procedure Start;
   --  What to do first, once the library is elaborated

   -------------
   -- On_Load --
   -------------

   function On_Load (VM, Reserved : System.Address) return JNI.Int is
      pragma Unreferenced (VM, Reserved);
   begin
      Android_App.Initialize (Elaborate'Access);
      Start;
      return JNI.Version_1_6;
   end On_Load;

   -----------
   -- Start --
   -----------

   procedure Start is
   begin
      Android_Log.Log_Unhandled_Exceptions (Tag);
      Android_Log.Redirect_Standard_Output (Tag);
   exception
      when others =>
         Android_Log.Put ("no log of Ada exceptions",
                          Android_Log.Error, Tag);
   end Start;

   -----------
   -- Greet --
   -----------

   function Greet
     (E : JNI.Env; Class : JNI.Object; Name : JNI.Object) return JNI.Object
   is
      pragma Unreferenced (Class);
   begin
      return JNI.New_String (E, "Hello " & JNI.Value (E, Name) & ", from Ada");
   exception
      when X : others =>
         JNI.Throw (E, X);
         return System.Null_Address;
   end Greet;

   ----------
   -- Sort --
   ----------

   function Sort
     (E : JNI.Env; Class : JNI.Object; Values : JNI.Object) return JNI.Object
   is
      pragma Unreferenced (Class);

      procedure Sort_Array is new Ada.Containers.Generic_Array_Sort
        (Natural, JNI.Int, JNI.Int_Array);

      Result : JNI.Int_Array := JNI.Value (E, Values);
   begin
      Sort_Array (Result);
      return JNI.New_Array (E, Result);
   exception
      when X : others =>
         JNI.Throw (E, X);
         return System.Null_Address;
   end Sort;

   --------------------
   -- Sum_With_Tasks --
   --------------------

   function Sum_With_Tasks
     (E : JNI.Env; Class : JNI.Object; Values : JNI.Object) return JNI.Int
   is
      pragma Unreferenced (Class);

      function Sum (Items : JNI.Int_Array) return JNI.Int;

      function Sum (Items : JNI.Int_Array) return JNI.Int is
         Middle : constant Natural := (Items'First + Items'Last) / 2;

         protected Total is
            procedure Add (Item : JNI.Int);
            function Get return JNI.Int;
         private
            Value : JNI.Int := 0;
         end Total;

         protected body Total is
            procedure Add (Item : JNI.Int) is
            begin
               Value := Value + Item;
            end Add;

            function Get return JNI.Int is (Value);
         end Total;

      begin
         declare
            task type Adder (First, Last : Natural);
            task body Adder is
            begin
               for J in First .. Last loop
                  Total.Add (Items (J));
               end loop;
            end Adder;

            Low  : Adder (Items'First, Middle);
            High : Adder (Middle + 1, Items'Last);
            pragma Unreferenced (Low, High);
         begin
            null;            --  Wait for the tasks
         end;
         return Total.Get;
      end Sum;

   begin
      return Sum (JNI.Value (E, Values));
   exception
      when X : others =>
         JNI.Throw (E, X);
         return 0;
   end Sum_With_Tasks;

   --------------------
   -- Divide_Or_Zero --
   --------------------

   function Divide_Or_Zero
     (E : JNI.Env; Class : JNI.Object; Left, Right : JNI.Int) return JNI.Int
   is
      pragma Unreferenced (E, Class);
   begin
      return Left / Right;
   exception
      when Constraint_Error => return 0;
   end Divide_Or_Zero;

   ------------
   -- Divide --
   ------------

   function Divide
     (E : JNI.Env; Class : JNI.Object; Left, Right : JNI.Int) return JNI.Int
   is
      pragma Unreferenced (Class);
   begin
      return Left / Right;
   exception
      when Constraint_Error =>
         JNI.Throw (E, "java/lang/ArithmeticException", "from Ada");
         return 0;
   end Divide;

   -----------
   -- Check --
   -----------

   function Check
     (E : JNI.Env; Class : JNI.Object; What : JNI.Int) return JNI.Object
   is
      pragma Unreferenced (Class);
   begin
      Android_App.Release_Thread_At_Exit;
      return JNI.New_String (E, Checks.Run (Checks.Kind'Val (What)));
   exception
      when X : others =>
         JNI.Throw (E, X);
         return System.Null_Address;
   end Check;

   ------------------
   -- Thread_Count --
   ------------------

   function Thread_Count (E : JNI.Env; Class : JNI.Object) return JNI.Int is
      pragma Unreferenced (E, Class);
      use type System.Tasking.Task_Id;

      T      : System.Tasking.Task_Id := System.Tasking.All_Tasks_List;
      Result : JNI.Int := 0;
   begin
      while T /= null loop
         Result := Result + 1;
         T := T.Common.All_Tasks_Link;
      end loop;
      return Result;
   end Thread_Count;

   ----------
   -- Fail --
   ----------

   procedure Fail (E : JNI.Env; Class : JNI.Object; How : JNI.Int) is
      pragma Unreferenced (E, Class);
   begin
      Checks.Fail (Checks.Failure'Val (How));
   end Fail;

end Native_Methods;
