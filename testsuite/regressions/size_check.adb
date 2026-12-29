--  Switches: -g -gnatR3
--  Compiler: A at 8 range  0 .. ??;
--  Compiler: for By_Index'Value_Size use (if (#1 == 1) then
--  Not compiler: for Simple'Value_Size
--  Not compiler: for Variant'Value_Size
--
--  Records whose size the compiler can't describe, as it depends on the
--  representation of an enumeration type. A debug build of the compiler failed
--  an assertion for the first two, and another build could give a wrong size.
with Ada.Text_IO; use Ada.Text_IO;
procedure Size_Check is
   type Enum is (Zero, Ten, Twenty);
   for Enum use (0, 10, 20);
   type By_Enum is array (Enum range <>) of Integer;
   type By_Integer is array (Integer range <>) of Integer;

   type Simple (E : Enum) is record
      A : By_Enum (Zero .. E);
   end record;

   type Variant (K : Integer; E : Enum) is record
      case K is
         when 1      => A : By_Enum (Zero .. E);
         when 2      => I : Integer;
         when others => L : Long_Float;
      end case;
   end record;

   --  This one has a size that can be described
   type By_Index (K, N : Integer) is record
      case K is
         when 1      => A : By_Integer (1 .. N);
         when 2      => I : Integer;
         when others => L : Long_Float;
      end case;
   end record;

   function Id (E : Enum) return Enum is (E) with No_Inline;
   function Id (I : Integer) return Integer is (I) with No_Inline;

   S : constant Simple := (Id (Twenty), (others => 1));
   V : constant Variant := (1, Id (Ten), (others => 2));
   B : constant By_Index := (1, Id (5), (others => 3));
begin
   Put_Line
     (if S.A'Length = 3 and then S'Size = 128
        and then V.A'Length = 2 and then V.A (Ten) = 2 and then B.A'Length = 5
      then "size check: PASS" else "size check: FAIL" & S'Size'Image);
end Size_Check;
