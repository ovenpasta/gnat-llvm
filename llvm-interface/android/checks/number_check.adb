--  Long_Long_Float, floating-point input and output, elementary functions, and
--  wide text and encodings (compiled with -gnatW8).
--  Results are printed, for the comparison with the native ones; those of
--  functions from the C library with 12 digits only.

with Ada.Characters.Handling;
with Ada.Exceptions;          use Ada.Exceptions;
with Ada.Numerics.Elementary_Functions;
with Ada.Numerics.Generic_Elementary_Functions;
with Ada.Numerics.Long_Complex_Types;
with Ada.Numerics.Long_Complex_Elementary_Functions;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Unbounded;
with Ada.Strings.Wide_Wide_Fixed;
with Ada.Text_IO;             use Ada.Text_IO;
with Ada.Wide_Text_IO;
with Ada.Wide_Wide_Characters.Handling;
with Ada.Wide_Wide_Text_IO;
with Reports;                 use Reports;

procedure Number_Check is

   package LF_IO is new Float_IO (Long_Float);
   package LLF_IO is new Float_IO (Long_Long_Float);

   procedure Check_Elementary;
   procedure Check_Float_IO;
   procedure Check_Long_Long_Float;
   procedure Check_Wide;

   function Img (X : Long_Float) return String;
   --  X with 12 digits

   function Id (X : Long_Float) return Long_Float with No_Inline;
   --  X, not known to the compiler

   ----------------------
   -- Check_Elementary --
   ----------------------

   procedure Check_Elementary is
      use Ada.Numerics.Long_Elementary_Functions;
      use Ada.Numerics.Long_Complex_Types;
      use Ada.Numerics.Long_Complex_Elementary_Functions;

      procedure Show (Name : String; X : Long_Float);

      procedure Show (Name : String; X : Long_Float) is
      begin
         Report (Name & " " & Img (X), True);
      end Show;

      X : constant Long_Float := Id (0.7);
      Z : Complex;
   begin
      Show ("Sqrt", Sqrt (X));
      Show ("Log", Log (X));
      Show ("Log base 10", Log (X, 10.0));
      Show ("Exp", Exp (X));
      Show ("**", X ** 2.5);
      Show ("Sin", Sin (X));
      Show ("Cos", Cos (X));
      Show ("Tan", Tan (X));
      Show ("Sin, large", Sin (Id (1.0E10)));
      Show ("Sin, cycle", Sin (Id (30.0), 360.0));
      Show ("Arcsin", Arcsin (X));
      Show ("Arccos", Arccos (X));
      Show ("Arctan", Arctan (X, Id (-2.0)));
      Show ("Sinh", Sinh (X));
      Show ("Cosh", Cosh (X));
      Show ("Tanh", Tanh (X));
      Show ("Arcsinh", Arcsinh (X));
      Show ("Arccosh", Arccosh (X + 1.0));
      Show ("Arctanh", Arctanh (X));

      Z := Exp (Complex'(X, 1.0));
      Show ("complex Exp, Re", Z.Re);
      Show ("complex Exp, Im", Z.Im);

      Report ("Float Sqrt"
              & Ada.Numerics.Elementary_Functions.Sqrt
                  (Float (Id (2.0)))'Image, True);

      begin
         Show ("Log of a negative number", Log (-X));
         Report ("Log of a negative number", False);
      exception
         when Ada.Numerics.Argument_Error =>
            Report ("Argument_Error", True);
      end;

      Report ("attributes" & Long_Float'Floor (-X)'Image
              & Long_Float'Rounding (Id (2.5))'Image
              & Long_Float'Unbiased_Rounding (Id (2.5))'Image
              & Long_Float'Exponent (Id (1.0E300))'Image
              & Long_Float'Succ (Id (1.0))'Image
              & Long_Float'Remainder (Id (10.0), 3.0)'Image,
              True);
   end Check_Elementary;

   --------------------
   -- Check_Float_IO --
   --------------------

   procedure Check_Float_IO is
      Text : String (1 .. 30);
      X    : Long_Float;
      Last : Positive;
      Same : Boolean := True;

      Values : constant array (Positive range <>) of Long_Float :=
        [0.0, 1.0, -0.1, 1.0E-300, 1.7976931348623157E308, 123456.789,
         4.9406564584124654E-324];
   begin
      for V of Values loop
         LF_IO.Put (Text, Id (V), Aft => 16, Exp => 4);
         Report ("Put " & Text & Id (V)'Image, True);
         Same := Same and then Long_Float'Value (Text) = V;
      end loop;

      Report ("Value of what Put writes", Same);
      LF_IO.Put (Text, Id (1234.5678), Aft => 2, Exp => 0);
      Report ("Put, fixed notation " & Text, True);
      LF_IO.Get (" 16#1.8#E1 ", X, Last);
      Report ("Get" & X'Image & Last'Image, X = 24.0);

      declare
         Zero : constant Long_Float := Id (0.0);
      begin
         Report ("infinity and NaN" & Long_Float'(1.0 / Zero)'Image
                 & Long_Float'(-1.0 / Zero)'Image, True);
         Report ("not 'Valid", not Long_Float'(Zero / Zero)'Valid);
      end;
   end Check_Float_IO;

   ---------------------------
   -- Check_Long_Long_Float --
   ---------------------------

   procedure Check_Long_Long_Float is
      package Functions is new
        Ada.Numerics.Generic_Elementary_Functions (Long_Long_Float);

      function Id (X : Long_Long_Float) return Long_Long_Float
        with No_Inline;
      function Id (X : Long_Long_Float) return Long_Long_Float is (X);

      Third : constant Long_Long_Float := Id (1.0) / 3.0;
      Text  : String (1 .. 40);
   begin
      Info ("Long_Long_Float:" & Long_Long_Float'Digits'Image & " digits,"
            & Long_Long_Float'Machine_Mantissa'Image & " bits, 1/3 ="
            & Third'Image);
      LLF_IO.Put (Text, Id (0.1) + 0.2, Aft => 12, Exp => 3);
      Report ("Long_Long_Float Put " & Text, True);
      Report ("Long_Long_Float Value",
              Long_Long_Float'Value ("1.5E+10") = Id (1.5E10));
      Report ("Long_Long_Float functions "
              & Img (Long_Float (Functions.Sqrt (Id (2.0)))) & " "
              & Img (Long_Float (Functions.Exp (Id (1.0)))) & " "
              & Img (Long_Float (Functions.Sin (Id (1.0)))) & " "
              & Img (Long_Float (Functions.Arctan (Id (1.0)))), True);
      Report ("Long_Long_Float arithmetic",
              abs (Third * 3.0 - 1.0) <= Long_Long_Float'Model_Epsilon
              and then Long_Long_Float'Truncation (Id (-2.7)) = -2.0);
   end Check_Long_Long_Float;

   ----------------
   -- Check_Wide --
   ----------------

   procedure Check_Wide is
      package UTF renames Ada.Strings.UTF_Encoding;
      package WWIO renames Ada.Wide_Wide_Text_IO;
      package WIO renames Ada.Wide_Text_IO;
      package WWU renames Ada.Strings.Wide_Wide_Unbounded;
      use type WWU.Unbounded_Wide_Wide_String;

      Text : constant Wide_Wide_String := "Grüße, κόσμε, 世界 😀";
      Utf8 : constant UTF.UTF_8_String :=
        UTF.Wide_Wide_Strings.Encode (Text);
      File : WWIO.File_Type;
      Wide : WIO.File_Type;
      Raw  : File_Type;
      S    : WWU.Unbounded_Wide_Wide_String;
   begin
      Report ("characters" & Text'Length'Image & ", in UTF-8"
              & Utf8'Length'Image, Text'Length = 18
              and then UTF.Wide_Wide_Strings.Decode (Utf8) = Text
              and then UTF.Wide_Wide_Strings.Encode
                         (Text, UTF.UTF_16LE)'Length = 38);

      WWIO.Create (File, WWIO.Out_File, "number_check.txt",
                   Form => "WCEM=8");
      WWIO.Put_Line (File, Text);
      WWIO.Close (File);

      --  The bytes that are in the file

      Open (Raw, In_File, "number_check.txt", Form => "WCEM=b");
      Report ("Wide_Wide_Text_IO.Put_Line", Get_Line (Raw) = Utf8);
      Close (Raw);

      WWIO.Open (File, WWIO.In_File, "number_check.txt", Form => "WCEM=8");
      Report ("Wide_Wide_Text_IO.Get_Line", WWIO.Get_Line (File) = Text);
      WWIO.Delete (File);

      WIO.Create (Wide, WIO.Out_File, "number_check.txt", Form => "WCEM=8");
      WIO.Put_Line (Wide, "κόσμε");
      WIO.Reset (Wide, WIO.In_File);
      Report ("Wide_Text_IO", WIO.Get_Line (Wide) = "κόσμε");
      WIO.Delete (Wide);

      WWIO.Put_Line ("ok:   standard output: " & Text);

      Report ("Wide_Wide_Characters.Handling",
              Ada.Wide_Wide_Characters.Handling.To_Upper (Text)
                = "GRÜßE, ΚΌΣΜΕ, 世界 😀");
      Report ("Characters.Handling",
              Ada.Characters.Handling.To_Upper (Character'Val (16#E9#))
                = Character'Val (16#C9#));
      S := WWU.To_Unbounded_Wide_Wide_String (Text);
      S := S & Text;
      Report ("Wide_Wide_Unbounded", WWU.Length (S) = 36
              and then WWU.Index (S, "世界", 20) = 33
              and then Ada.Strings.Wide_Wide_Fixed.Count (Text, "σ") = 1);
      Report ("images of characters " & Wide_Wide_Character'Image ('世')
              & Wide_Wide_Character'Image ('é') & Character'Image ('a'),
              Wide_Wide_Character'Wide_Wide_Value
                (Wide_Wide_Character'Wide_Wide_Image ('世')) = '世');
   end Check_Wide;

   function Id (X : Long_Float) return Long_Float is (X);

   function Img (X : Long_Float) return String is
      Text : String (1 .. 20);
   begin
      LF_IO.Put (Text, X, Aft => 11, Exp => 4);
      return Text (Text'First + (if X < 0.0 then 1 else 2) .. Text'Last);
   end Img;

begin
   Check_Long_Long_Float;
   Check_Float_IO;
   Check_Elementary;
   Check_Wide;
   Finish ("number_check");
exception
   when E : others =>
      Failure ("unexpected exception", Exception_Information (E));
      Finish ("number_check");
end Number_Check;
