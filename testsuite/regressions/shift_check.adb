--  Shifts and rotations whose operand or count has a narrow subtype, or
--  whose count doesn't fit in the type of the operand.
with Ada.Text_IO; use Ada.Text_IO;
with Interfaces;  use Interfaces;
procedure Shift_Check is
   subtype Bit    is Unsigned_32 range 0 .. 1;
   subtype Nibble is Unsigned_32 range 0 .. 15;
   type Rec is record
      B : Bit; N : Nibble;
   end record;
   for Rec use record
      B at 0 range 0 .. 0; N at 0 range 1 .. 4;
   end record;
   subtype Bit64  is Unsigned_64 range 0 .. 1;
   type I32 is range -2 ** 31 .. 2 ** 31 - 1;
   for I32'Size use 32;
   pragma Provide_Shift_Operators (I32);
   subtype S3     is I32 range -4 .. 3;
   subtype Cnt1   is Natural range 0 .. 1;
   type M5  is mod 2 ** 5;
   type M33 is mod 2 ** 33;
   type Der is new Unsigned_16;
   subtype Der3 is Der range 0 .. 7;

   V1   : Bit    := 1      with Volatile;
   V15  : Nibble := 15     with Volatile;
   V64  : Bit64  := 1      with Volatile;
   V8   : Unsigned_8 := 16#81# with Volatile;
   VS   : S3 := -4         with Volatile;
   VD   : Der3 := 5        with Volatile;
   C1   : Cnt1 := 1        with Volatile;
   C256 : Natural := 256   with Volatile;
   C257 : Natural := 257   with Volatile;
   R    : Rec := (1, 9) with Volatile;
   V5   : M5  := 31        with Volatile;
   V33  : M33 := M33'Last  with Volatile;
   I1FF : I32 := 16#1FF#   with Volatile;
   I3   : I32 := 3         with Volatile;
   U32  : Unsigned_32 := 16#8000_0001# with Volatile;

   Fails : Natural := 0;
   procedure Check (Name : String; Got, Want : Unsigned_64) is
   begin
      if Got /= Want then
         Fails := Fails + 1;
         Put_Line ("FAIL " & Name & Got'Image & " expected" & Want'Image);
      end if;
   end Check;
   function U (X : Unsigned_32) return Unsigned_64 is (Unsigned_64 (X));
begin
   for N in 0 .. 40 loop
      declare
         VN : Natural := N with Volatile;
         W  : constant Unsigned_64 := (if VN > 31 then 0 else 2 ** VN);
      begin
         Check ("sl bit" & N'Image, U (Shift_Left (V1, VN)), W);
         Check ("sl nib" & N'Image, U (Shift_Left (V15, VN)),
                (15 * W) and 16#FFFF_FFFF#);
         Check ("rl bit" & N'Image, U (Rotate_Left (V1, VN)), 2 ** (VN mod 32));
         Check ("rr bit" & N'Image, U (Rotate_Right (V1, VN)),
                2 ** ((32 - VN mod 32) mod 32));
         Check ("sl b64" & N'Image, Shift_Left (V64, VN), 2 ** VN);
      end;
   end loop;
   Check ("const 1",  U (Shift_Left (V1, 1)), 2);
   Check ("const 2",  U (Shift_Left (V1, 2)), 4);
   Check ("const 23", U (Shift_Left (V1, 23)), 2 ** 23);
   Check ("const 24", U (Shift_Left (V1, 24)), 2 ** 24);
   Check ("const 31", U (Shift_Left (V1, 31)), 2 ** 31);
   Check ("sra bit 0", U (Shift_Right_Arithmetic (V1, 1)), 0);
   Check ("sra nib",   U (Shift_Right_Arithmetic (V15, 2)), 3);
   Check ("sra u32",   U (Shift_Right_Arithmetic (U32, 31)), 16#FFFF_FFFF#);
   Check ("sr nib",    U (Shift_Right (V15, 3)), 1);
   Check ("signed sl", Unsigned_64 (-Shift_Left (VS, 4)), 64);
   Check ("signed sra", Unsigned_64 (-Shift_Right_Arithmetic (VS, 1)), 2);
   Check ("derived",   Unsigned_64 (Shift_Left (VD, 9)), 5 * 512);
   Check ("bit field", U (Shift_Left (R.B, 4)), 16);
   Check ("field",     U (Shift_Left (R.N, 8)), 9 * 256);
   Check ("narrow count l", U (Shift_Left (U32, C1)), 2);
   Check ("narrow count r", U (Shift_Right (U32, C1)), 2 ** 30);
   Check ("narrow count rl", U (Rotate_Left (U32, C1)), 3);
   Check ("u8 by 256", Unsigned_64 (Shift_Left (V8, C256)), 0);
   Check ("u8 r 257",  Unsigned_64 (Shift_Right (V8, C257)), 0);
   Check ("u8 sra 256", Unsigned_64 (Shift_Right_Arithmetic (V8, C256)), 255);
   Check ("u8 rl 257", Unsigned_64 (Rotate_Left (V8, C257)), 3);
   for N in 5 .. 7 loop
      declare
         VN : Natural := N with Volatile;
      begin
         Check ("m5 *" & N'Image, Unsigned_64 (V5 * 2 ** VN), 0);
         Check ("m5 /" & N'Image, Unsigned_64 (V5 / 2 ** VN), 0);
         Check ("m33 *" & N'Image, Unsigned_64 (V33 * 2 ** (VN + 28)), 0);
         Check ("m33 /" & N'Image, Unsigned_64 (V33 / 2 ** (VN + 28)), 0);
      end;
   end loop;
   Check ("signed wrap",
          Unsigned_64 (-Shift_Right_Arithmetic (Shift_Left (I1FF, 24), 24)),
          1);
   Check ("signed wrap 2",
          Boolean'Pos (Shift_Left (I3, 31) < 0), 1);
   Check ("signed rotate", Unsigned_64 (Rotate_Left (I3, 31) + I32'Last), 0);
   if Fails = 0 then Put_Line ("shift check: PASS");
   else Put_Line ("shift check: FAIL" & Fails'Image); end if;
end Shift_Check;
