--  Components of a constant record that share a storage unit with others: they
--  were taken for the result of a conversion that overflows.
with Ada.Text_IO; use Ada.Text_IO;
procedure Bitfield_Check is
   type Small is mod 2 ** 2;
   type Rec is record
      S1 : Small;
      I  : Integer;
      S2 : Small;
   end record;
   for Rec use record
      S1 at 0 range  0 ..  1;
      I  at 0 range  2 .. 33;
      S2 at 0 range 34 .. 35;
   end record;
   for Rec'Size use 64;

   function Id (X : Integer) return Integer is (X) with No_Inline;

   P  : constant Rec := (S1 => 2, I => 16#12345678#, S2 => 1);
   N  : constant Rec := (S1 => 1, I => -5, S2 => 3);
   OK : Boolean;
begin
   OK := Id (P.I + 1) = 16#12345679# and then Id (P.I) = 16#12345678#
     and then Id (N.I - 1) = -6 and then Id (N.I) = -5
     and then N.S2 = 3 and then P.S1 = 2;
   Put_Line (if OK then "bitfield check: PASS" else "bitfield check: FAIL");
end Bitfield_Check;
