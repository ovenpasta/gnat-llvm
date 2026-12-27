with System.Storage_Elements; use System.Storage_Elements;

package body Smoke is

   function Sum (B : Buf) return int is
      S : int := 0;
   begin
      for X of B loop
         S := S + X;
      end loop;
      return S;
   end Sum;

   function Get_Counter return int is (Counter);

   function Mix (A, N : unsigned_long) return unsigned_long is
      --  30 accumulators live across the loop: more than the integer
      --  registers available, so the register allocator uses every one it
      --  may, x18 included unless the target reserves it.
      A01 : unsigned_long := A + 1;
      A02 : unsigned_long := A + 2;
      A03 : unsigned_long := A + 3;
      A04 : unsigned_long := A + 4;
      A05 : unsigned_long := A + 5;
      A06 : unsigned_long := A + 6;
      A07 : unsigned_long := A + 7;
      A08 : unsigned_long := A + 8;
      A09 : unsigned_long := A + 9;
      A10 : unsigned_long := A + 10;
      A11 : unsigned_long := A + 11;
      A12 : unsigned_long := A + 12;
      A13 : unsigned_long := A + 13;
      A14 : unsigned_long := A + 14;
      A15 : unsigned_long := A + 15;
      A16 : unsigned_long := A + 16;
      A17 : unsigned_long := A + 17;
      A18 : unsigned_long := A + 18;
      A19 : unsigned_long := A + 19;
      A20 : unsigned_long := A + 20;
      A21 : unsigned_long := A + 21;
      A22 : unsigned_long := A + 22;
      A23 : unsigned_long := A + 23;
      A24 : unsigned_long := A + 24;
      A25 : unsigned_long := A + 25;
      A26 : unsigned_long := A + 26;
      A27 : unsigned_long := A + 27;
      A28 : unsigned_long := A + 28;
      A29 : unsigned_long := A + 29;
      A30 : unsigned_long := A + 30;
   begin
      for I in 1 .. N loop
         A01 := A01 * 3 + A30;
         A02 := A02 * 5 + A01;
         A03 := A03 * 7 + A02;
         A04 := A04 * 9 + A03;
         A05 := A05 * 11 + A04;
         A06 := A06 * 13 + A05;
         A07 := A07 * 15 + A06;
         A08 := A08 * 17 + A07;
         A09 := A09 * 19 + A08;
         A10 := A10 * 21 + A09;
         A11 := A11 * 23 + A10;
         A12 := A12 * 25 + A11;
         A13 := A13 * 27 + A12;
         A14 := A14 * 29 + A13;
         A15 := A15 * 31 + A14;
         A16 := A16 * 33 + A15;
         A17 := A17 * 35 + A16;
         A18 := A18 * 37 + A17;
         A19 := A19 * 39 + A18;
         A20 := A20 * 41 + A19;
         A21 := A21 * 43 + A20;
         A22 := A22 * 45 + A21;
         A23 := A23 * 47 + A22;
         A24 := A24 * 49 + A23;
         A25 := A25 * 51 + A24;
         A26 := A26 * 53 + A25;
         A27 := A27 * 55 + A26;
         A28 := A28 * 57 + A27;
         A29 := A29 * 59 + A28;
         A30 := A30 * 61 + A29;
      end loop;
      return A01 xor A02 xor A03 xor A04 xor A05 xor A06
        xor A07 xor A08 xor A09 xor A10 xor A11 xor A12
        xor A13 xor A14 xor A15 xor A16 xor A17 xor A18
        xor A19 xor A20 xor A21 xor A22 xor A23 xor A24
        xor A25 xor A26 xor A27 xor A28 xor A29 xor A30;
   end Mix;

   function Thread_Body (Arg : System.Address) return System.Address is
      N : int with Import, Address => Arg;
      Junk : unsigned_long := 0;
   begin
      for I in 1 .. N loop
         Counter := Counter + 1;
         Junk := Junk + Mix (unsigned_long (I), 3);
      end loop;
      if Junk = 0 then
         Counter := Counter + 1_000_000;   --  not expected
      end if;
      return To_Address (Integer_Address (Counter - 100));
   end Thread_Body;

end Smoke;
