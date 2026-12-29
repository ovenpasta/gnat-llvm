--  The same array seen as two array types, neither of which is derived from
--  the other: a store through one view was lost.
with Ada.Text_IO; use Ada.Text_IO;
procedure Array_View_Check is
   Fails : Natural := 0;
   generic
      type Comp is private;
      type A1 is array (Positive range <>) of Comp;
      type A2 is array (Positive range <>) of Comp;
      One, Two : Comp;
   procedure Check (Name : String);
   procedure Check (Name : String) is
      subtype C1 is A1 (1 .. 3);
      subtype C2 is A2 (1 .. 3);
      procedure Set (X : in out C1; K : Integer) with Inline_Always;
      procedure Set (X : in out C1; K : Integer) is begin X (K) := Two; end Set;
      procedure T (X : in out C2; J, K : Integer; R : out Comp) with No_Inline;
      procedure T (X : in out C2; J, K : Integer; R : out Comp) is
      begin X (J) := One; Set (C1 (X), K); R := X (J); end T;
      X : C2; R : Comp;
   begin
      for J in 1 .. 3 loop
         for K in 1 .. 3 loop
            T (X, J, K, R);
            if R /= (if J = K then Two else One) then
               Fails := Fails + 1; Put_Line ("FAIL " & Name);
            end if;
         end loop;
      end loop;
   end Check;
   type I1 is array (Positive range <>) of Integer;
   type I2 is array (Positive range <>) of Integer;
   type N1 is array (Positive range <>) of Natural;
   type N2 is array (Positive range <>) of Integer range 0 .. Integer'Last;
   type Rec is record A, B : Integer; end record;
   type R1 is array (Positive range <>) of Rec;
   type R2 is array (Positive range <>) of Rec;
   type S1 is array (Positive range <>) of aliased Long_Float;
   type S2 is array (Positive range <>) of aliased Long_Float;
   type Sm is range 0 .. 100;
   type P1 is array (Positive range <>) of Sm with Component_Size => 32;
   type P2 is array (Positive range <>) of Sm with Component_Size => 32;
   procedure CI is new Check (Integer, I1, I2, 1, 2);
   procedure CR is new Check (Rec, R1, R2, (1, 1), (2, 2));
   procedure CS is new Check (Long_Float, S1, S2, 1.0, 2.0);
   procedure CP is new Check (Sm, P1, P2, 1, 2);
   procedure Set (X : in out N1; K : Integer) with Inline_Always;
   procedure Set (X : in out N1; K : Integer) is begin X (K) := 2; end Set;
   procedure T (X : in out N2; J, K : Integer; R : out Integer) with No_Inline;
   procedure T (X : in out N2; J, K : Integer; R : out Integer) is
   begin X (J) := 1; Set (N1 (X), K); R := X (J); end T;
   type A1 is array (1 .. 3) of access Integer;
   type A2 is array (1 .. 3) of access Integer;
   V1 : aliased Integer := 1; V2 : aliased Integer := 2;
   procedure Set (X : in out A1; K : Integer) with Inline_Always;
   procedure Set (X : in out A1; K : Integer) is
   begin X (K) := V2'Access; end Set;
   procedure T (X : in out A2; J, K : Integer; R : out Integer) with No_Inline;
   procedure T (X : in out A2; J, K : Integer; R : out Integer) is
   begin X (J) := V1'Access; Set (A1 (X), K); R := X (J).all; end T;

   --  One type with aliased components, the other without: a value conversion
   type AA is array (1 .. 90) of aliased Integer;
   type NA is array (1 .. 90) of Integer;
   type IP is access all Integer;
   type AP is access all AA;
   function Get (X : NA; K : Integer) return Integer is (X (K))
     with Inline_Always;
   function Direct (X : AP; Q : IP; K : Integer) return Integer
     with No_Inline;
   function Direct (X : AP; Q : IP; K : Integer) return Integer is
      Old : constant Integer := NA (X.all) (K);
   begin
      Q.all := 5; return Old * 10 + NA (X.all) (K);
   end Direct;
   function Actual (X : AP; Q : IP; K : Integer) return Integer
     with No_Inline;
   function Actual (X : AP; Q : IP; K : Integer) return Integer is
      Old : constant Integer := Get (NA (X.all), K);
   begin
      Q.all := 6; return Old * 10 + Get (NA (X.all), K);
   end Actual;
   function Store (X : AP; J, K : Integer) return Integer with No_Inline;
   function Store (X : AP; J, K : Integer) return Integer is
      Old : constant Integer := Get (NA (X.all), K);
   begin
      X (J) := 7; return Old * 10 + Get (NA (X.all), K);
   end Store;

   X : N2 (1 .. 3); Y : A2; R : Integer;
   Z : constant AP := new AA'(others => 0);
begin
   CI ("integer"); CR ("record"); CS ("aliased"); CP ("component size");
   for J in 1 .. 3 loop
      for K in 1 .. 3 loop
         T (X, J, K, R);
         if R /= (if J = K then 2 else 1) then
            Fails := Fails + 1; Put_Line ("FAIL natural");
         end if;
         T (Y, J, K, R);
         if R /= (if J = K then 2 else 1) then
            Fails := Fails + 1; Put_Line ("FAIL anonymous access");
         end if;
      end loop;
   end loop;
   if Direct (Z, Z (4)'Access, 4) /= 5
     or else Actual (Z, Z (4)'Access, 4) /= 56
     or else Store (Z, 4, 4) /= 67
   then
      Fails := Fails + 1; Put_Line ("FAIL aliased and not aliased");
   end if;
   Put_Line (if Fails = 0 then "array view check: PASS"
             else "array view check: FAIL");
end;
