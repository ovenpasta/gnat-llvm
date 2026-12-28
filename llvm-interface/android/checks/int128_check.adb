--  128-bit integers and decimals, which 32-bit targets don't have, and big
--  integers

with Ada.Exceptions; use Ada.Exceptions;
with Ada.Numerics.Big_Numbers.Big_Integers;
with Ada.Text_IO;    use Ada.Text_IO;
with Interfaces;     use Interfaces;
with Reports;        use Reports;

procedure Int128_Check is
   subtype LLLI is Long_Long_Long_Integer;
   package Big renames Ada.Numerics.Big_Numbers.Big_Integers;
   package LLLI_IO is new Integer_IO (LLLI);
   use type Big.Big_Integer;

   type Money is delta 0.0001 digits 38;

   function Id (X : LLLI) return LLLI with No_Inline;
   function Id (X : LLLI) return LLLI is (X);

   function Id (X : Long_Float) return Long_Float with No_Inline;
   function Id (X : Long_Float) return Long_Float is (X);

   A    : constant LLLI := Id (123_456_789_012_345_678_901_234_567);
   B    : constant LLLI := Id (-987_654_321_987);
   U    : Unsigned_128 := 1;
   Text : String (1 .. 50);
   F    : Big.Big_Integer := 1;
   M    : Money := 12345678901234567890123456789012.5;
begin
   Report ("128-bit arithmetic" & LLLI'Image (A + B) & LLLI'Image (A * 3)
           & LLLI'Image (A / B) & LLLI'Image (A rem B)
           & LLLI'Image (A mod B), (A / B) * B + A rem B = A);
   Report ("bounds" & LLLI'First'Image & LLLI'Last'Image,
           LLLI'Value (LLLI'First'Image) = LLLI'First
           and then LLLI'Value (LLLI'Last'Image) = LLLI'Last);
   LLLI_IO.Put (Text, A, Base => 16);
   Report ("128-bit Put " & Text, LLLI'Value (Text) = A);

   begin
      Report ("128-bit overflow" & LLLI'Image (A * A), False);
   exception
      when Constraint_Error =>
         Report ("128-bit overflow raises Constraint_Error", True);
   end;

   begin
      Report ("128-bit overflow" & LLLI'Image (Id (LLLI'Last) + 1), False);
   exception
      when Constraint_Error =>
         Report ("128-bit overflow raises Constraint_Error", True);
   end;

   U := Rotate_Right (Shift_Left (U, 100) + 5, 1);
   Report ("Unsigned_128" & U'Image, U = 2 ** 127 + 2 ** 99 + 2);
   Report ("128 bits to Long_Float" & Long_Float (A)'Image
           & LLLI (Id (Long_Float'(1.0E30)))'Image, True);
   M := M * 2;
   Report ("128-bit decimal" & M'Image, True);

   for J in 1 .. 40 loop
      F := F * Big.To_Big_Integer (J);
   end loop;

   Report ("big integer" & Big.To_String (F), F mod 41 = 40);
   Finish ("int128_check");
exception
   when E : others =>
      Failure ("unexpected exception", Exception_Information (E));
      Finish ("int128_check");
end Int128_Check;
