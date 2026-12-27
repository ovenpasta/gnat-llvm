--  An object accessed through a conversion to another type, while it's
--  also accessed as its own type. J and K are always equal.
with Ada.Text_IO; use Ada.Text_IO;
procedure Alias_Check is
   type T     is mod 2 ** 32;
   type Flt   is new Float;
   type Color is (Red, Green, Blue);
   type Color_2 is new Color;
   subtype Warm is Color range Red .. Green;
   type Acc   is access all Integer;
   type Acc_2 is access all Integer;
   subtype Small is Integer range 0 .. 1000;
   type Rec is record
      A, B : Positive;
   end record;

   type T_Arr   is array (Positive range 1 .. 3) of T;
   type Pos_Arr is array (Positive range 1 .. 3) of Positive;
   type Sml_Arr is array (Positive range 1 .. 3) of Small;
   type Flt_Arr is array (Positive range 1 .. 3) of Flt;
   type C2_Arr  is array (Positive range 1 .. 3) of Color_2;
   type W_Arr   is array (Positive range 1 .. 3) of Warm;
   type Acc_Arr is array (Positive range 1 .. 3) of Acc;
   type Rec_Arr is array (Positive range 1 .. 3) of Rec;

   Fails : Natural := 0;

   procedure Check (Name : String; OK : Boolean) is
   begin
      if not OK then
         Fails := Fails + 1;
         Put_Line ("FAIL " & Name);
      end if;
   end Check;

   function Get (X : Natural) return Integer is (X)     with No_Inline;
   function Get (X : Float)   return Float   is (X)     with No_Inline;
   function Get (X : Color)   return Color   is (X)     with No_Inline;
   function Get (X : Acc_2)   return Integer is (X.all) with No_Inline;

   procedure Modular
     (X : in out T_Arr; J, K : Positive; R : out Integer) with No_Inline is
   begin
      X (J) := 77; R := Get (Integer (X (K))); X (J) := 1;
   end Modular;

   procedure Subtypes
     (X : in out Pos_Arr; J, K : Positive; R : out Integer) with No_Inline is
   begin
      X (J) := 77; R := Get (Natural (X (K))); X (J) := 1;
   end Subtypes;

   procedure Qualified
     (X : in out Sml_Arr; J, K : Positive; R : out Integer) with No_Inline is
   begin
      X (J) := 77; R := Get (Natural'(X (K))); X (J) := 1;
   end Qualified;

   procedure Floats
     (X : in out Flt_Arr; J, K : Positive; R : out Float) with No_Inline is
   begin
      X (J) := 77.0; R := Get (Float (X (K))); X (J) := 1.0;
   end Floats;

   procedure Enums
     (X : in out C2_Arr; J, K : Positive; R : out Color) with No_Inline is
   begin
      X (J) := Blue; R := Get (Color (X (K))); X (J) := Green;
   end Enums;

   procedure Enum_Subtypes
     (X : in out W_Arr; J, K : Positive; R : out Color) with No_Inline is
   begin
      X (J) := Green; R := Get (Color (X (K))); X (J) := Red;
   end Enum_Subtypes;

   I1 : aliased Integer := 1;
   I2 : aliased Integer := 77;

   procedure Accesses
     (X : in out Acc_Arr; J, K : Positive; R : out Integer) with No_Inline is
   begin
      X (J) := I2'Unrestricted_Access;
      R := Get (Acc_2 (X (K)));
      X (J) := I1'Unrestricted_Access;
   end Accesses;

   procedure Components
     (X : in out Rec_Arr; J, K : Positive; R : out Integer) with No_Inline is
   begin
      X (J).B := 77; R := Get (Natural (X (K).B)); X (J).B := 1;
   end Components;

   procedure Image (X : in out T_Arr; I, J : Positive; V : T) is
   begin
      if I <= J then
         X (J) := V;
      end if;

      for N in X'Range loop
         declare
            S : constant String := X (N)'Image;
         begin
            Check ("image", S = (if N <= J then " 100" else " 7"));
         end;
      end loop;
   end Image;

   XT : T_Arr   := (others => 1);      XP : Pos_Arr := (others => 1);
   XS : Sml_Arr := (others => 1);      XF : Flt_Arr := (others => 1.0);
   XC : C2_Arr  := (others => Red);    XW : W_Arr   := (others => Red);
   XR : Rec_Arr := (others => (1, 1));
   XA : Acc_Arr := (others => I1'Unrestricted_Access);
   I  : Integer;
   F  : Float;
   C  : Color;
   N  : Positive := 2 with Volatile;

begin
   Modular   (XT, N, N, I);     Check ("modular", I = 77);
   Subtypes  (XP, N, N, I);     Check ("subtypes", I = 77);
   Qualified (XS, N, N, I);     Check ("qualified", I = 77);
   Floats    (XF, N, N, F);     Check ("float", F = 77.0);
   Enums     (XC, N, N, C);     Check ("enumeration", C = Blue);
   Enum_Subtypes (XW, N, N, C); Check ("enumeration subtype", C = Green);
   Accesses  (XA, N, N, I);     Check ("access", I = 77);
   Components (XR, N, N, I);    Check ("component", I = 77);
   XT := (others => 7);

   for J in 1 .. 3 loop
      Image (XT, 1, J, 100);
   end loop;

   Put_Line ("alias check: " & (if Fails = 0 then "PASS" else "FAIL"));
end Alias_Check;
