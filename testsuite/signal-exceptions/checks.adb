with Ada.Command_Line;  use Ada.Command_Line;
with Ada.Exceptions;    use Ada.Exceptions;
with Ada.Finalization;
with Ada.Text_IO;       use Ada.Text_IO;
with Interfaces;        use Interfaces;

package body Checks is

   Failed : Boolean := False;
   pragma Atomic (Failed);

   type Int_Access is access all Integer;

   Null_Ptr : Int_Access := null;
   pragma Volatile (Null_Ptr);
   Zero     : Integer    := 0;
   pragma Volatile (Zero);
   Minus_1  : Integer    := -1;
   pragma Volatile (Minus_1);
   --  Volatile, so that the compiler doesn't know the values

   Division_Traps : constant Boolean :=
     Argument_Count > 0 and then Argument (1) = "division-traps";
   --  Whether an invalid integer division must get a signal. It does on x86,
   --  but not on arm64; run.sh knows the target.

   --  The front end checks accesses for null and divisions for zero with
   --  explicit code that calls the runtime, unless told not to. These have no
   --  check and no call, so nothing but the hardware detects the error.

   function Load (P : Int_Access) return Integer with No_Inline;
   function Load_Local (P : Int_Access) return Integer with No_Inline;
   function Load_Constant (P : Int_Access) return Integer with No_Inline;
   function Load_2 (P : Int_Access) return Integer with No_Inline;
   procedure Store (P : Int_Access; V : Integer) with No_Inline;
   function Divide (L, R : Integer) return Integer with No_Inline;
   function Recurse (N : Unsigned_32) return Unsigned_32 with No_Inline;

   function Load (P : Int_Access) return Integer is
      pragma Suppress (Access_Check);
   begin
      return P.all;
   end Load;

   function Load_Local (P : Int_Access) return Integer is
      pragma Suppress (Access_Check);
   begin
      return P.all;
   end Load_Local;
   --  Only called by Test_Not_Moved

   function Load_Constant (P : Int_Access) return Integer is
      pragma Suppress (Access_Check);
   begin
      return P.all;
   end Load_Constant;
   --  Only called with a literal null, which the optimizer may propagate here

   function Load_2 (P : Int_Access) return Integer is (Load (P) / 2);
   --  Its only call is to a subprogram without calls

   procedure Store (P : Int_Access; V : Integer) is
      pragma Suppress (Access_Check);
   begin
      P.all := V;
   end Store;

   function Divide (L, R : Integer) return Integer is
      pragma Suppress (Division_Check);
      pragma Suppress (Overflow_Check);
   begin
      return L / R;
   end Divide;

   function Recurse (N : Unsigned_32) return Unsigned_32 is
      Local : Unsigned_32 := N;
      pragma Volatile (Local);
   begin
      return Recurse (N + Local) + Local;
   end Recurse;

   --  With their checks

   function Checked_Load (P : Int_Access) return Integer;
   pragma Inline_Always (Checked_Load);

   function Checked_Load (P : Int_Access) return Integer is
      pragma Unsuppress (Access_Check);
   begin
      return P.all;
   end Checked_Load;

   Finalized : Natural := 0;

   type Object is new Ada.Finalization.Limited_Controlled with null record;
   overriding procedure Finalize (X : in out Object);

   overriding procedure Finalize (X : in out Object) is
      pragma Unreferenced (X);
   begin
      Finalized := Finalized + 1;
   end Finalize;

   ----------------
   -- All_Passed --
   ----------------

   function All_Passed return Boolean is (not Failed);

   ----------------------
   -- Null_Dereference --
   ----------------------

   procedure Null_Dereference is
   begin
      Store (Null_Ptr, 1);
   end Null_Dereference;

   ------------
   -- Report --
   ------------

   procedure Report (What : String; OK : Boolean) is
   begin
      Put_Line ((if OK then "ok:   " else "FAIL: ") & What);
      Flush;

      if not OK then
         Failed := True;
      end if;
   end Report;

   ---------
   -- Run --
   ---------

   procedure Run (Where : String; Overflow : Boolean) is

      procedure Check (What : String; Proc : not null access procedure);
      --  Check that Proc returns normally. It must handle the exception; if
      --  its handler is lost, the one here probably isn't.

      procedure Check (What : String; Proc : not null access procedure) is
      begin
         Proc.all;
         Report (Where & ": " & What, True);
      exception
         when E : others =>
            Report
              (Where & ": " & What & ": " & Exception_Information (E), False);
      end Check;

      procedure Unexpected (I : Integer) with No_Return;
      --  Called if the exception wasn't raised

      procedure Unexpected (I : Integer) is
      begin
         raise Program_Error with "no exception, got" & I'Image;
      end Unexpected;

      procedure Test_Load is
      begin
         Unexpected (Load (Null_Ptr));
      exception
         when Storage_Error => null;
      end Test_Load;

      procedure Test_Not_Moved is
         Result : Integer;
         pragma Volatile (Result);
      begin
         begin
            Result := Load_Local (Null_Ptr);
         exception
            when Storage_Error => return;
         end;

         Unexpected (Result);
      end Test_Not_Moved;
      --  Load_Local's caller has no other call that its handler covers. If the
      --  optimizer moved the load to the caller, it wouldn't be covered.

      procedure Test_Constant is
      begin
         Unexpected (Load_Constant (null));
      exception
         when Storage_Error => null;
      end Test_Constant;

      procedure Test_Nested is
      begin
         Unexpected (Load_2 (Null_Ptr));
      exception
         when Storage_Error => null;
      end Test_Nested;

      procedure Test_Store is
      begin
         Store (Null_Ptr, 1);
         Unexpected (0);
      exception
         when Storage_Error => null;
      end Test_Store;

      procedure Test_Repeated is
         Count : Natural := 0;
      begin
         for J in 1 .. 1000 loop
            begin
               Store (Null_Ptr, J);
            exception
               when Storage_Error => Count := Count + J;
            end;
         end loop;

         if Count /= 500_500 then
            Unexpected (Count);
         end if;
      end Test_Repeated;
      --  The locals survive

      procedure Test_Finalization is
         Before : constant Natural := Finalized;

         procedure Inner is
            A, B : Object;
            pragma Unreferenced (A, B);
         begin
            Store (Null_Ptr, 1);
         end Inner;

      begin
         begin
            Inner;
         exception
            when Storage_Error => null;
         end;

         if Finalized /= Before + 2 then
            Unexpected (Finalized - Before);
         end if;
      end Test_Finalization;

      procedure Test_Divide (L, R : Integer) is
         Result : Integer;
         pragma Volatile (Result);
      begin
         begin
            Result := Divide (L, R);
         exception
            when Constraint_Error => return;
         end;

         if Division_Traps then
            Unexpected (Result);
         end if;
      end Test_Divide;

      procedure Test_Divide_Zero is
      begin
         Test_Divide (1, Zero);
      end Test_Divide_Zero;

      procedure Test_Divide_Overflow is
      begin
         Test_Divide (Integer'First, Minus_1);
      end Test_Divide_Overflow;

      procedure Test_Overflow is
      begin
         Unexpected (Integer (Recurse (1) and 1));
      exception
         when Storage_Error => null;
      end Test_Overflow;

      --  With checks, a handler in the same subprogram as the error works,
      --  inlined or not

      procedure Test_Same_Subprogram is
         pragma Unsuppress (Access_Check);
      begin
         Unexpected (Null_Ptr.all);
      exception
         when Constraint_Error => null;
      end Test_Same_Subprogram;

      procedure Test_Inlined is
      begin
         Unexpected (Checked_Load (Null_Ptr));
      exception
         when Constraint_Error => null;
      end Test_Inlined;

      procedure Test_Checked_Divide is
         pragma Unsuppress (Overflow_Check);
         pragma Unsuppress (Division_Check);
      begin
         begin
            Unexpected (Integer'First / Minus_1);
         exception
            when Constraint_Error => null;
         end;

         Unexpected (1 / Zero);
      exception
         when Constraint_Error => null;
      end Test_Checked_Divide;

   begin
      Check ("load, handler in the caller", Test_Load'Access);
      Check ("load, not moved to the caller", Test_Not_Moved'Access);
      Check ("load of a constant null", Test_Constant'Access);
      Check ("load, handler two levels up", Test_Nested'Access);
      Check ("store, handler in the caller", Test_Store'Access);
      Check ("repeated", Test_Repeated'Access);
      Check ("finalization", Test_Finalization'Access);
      Check ("division by zero", Test_Divide_Zero'Access);
      Check ("division overflow", Test_Divide_Overflow'Access);

      if Overflow then
         Check ("stack overflow", Test_Overflow'Access);
      end if;

      Check ("checked, same subprogram", Test_Same_Subprogram'Access);
      Check ("checked, inlined", Test_Inlined'Access);
      Check ("checked division", Test_Checked_Divide'Access);
   end Run;

end Checks;
