--  SPDX-License-Identifier: Apache-2.0

with Ada.Characters.Conversions;
with Ada.Strings.UTF_Encoding.Conversions;
with Ada.Unchecked_Conversion;
with Interfaces.C; use Interfaces.C;

package body JNI is

   use type Interfaces.Integer_32;
   use type System.Address;

   --  Indexes in the function table

   Find_Class            : constant := 6;
   Throw_New             : constant := 14;
   Get_String_Length     : constant := 164;
   New_String_UTF        : constant := 167;
   Get_Array_Length      : constant := 171;
   New_Int_Array         : constant := 179;
   Get_Int_Array_Region  : constant := 203;
   Set_Int_Array_Region  : constant := 211;
   Get_String_Region     : constant := 220;
   Exception_Check       : constant := 228;

   --  Their profiles

   type From_Env is access function (E : Env) return unsigned_char
   with Convention => C;
   type From_Chars is access function
     (E : Env; Text : char_array) return Object
   with Convention => C;
   type Throw_Function is access function
     (E : Env; Class : Object; Text : char_array) return Int
   with Convention => C;
   type Get_Length is access function (E : Env; Item : Object) return Int
   with Convention => C;
   type New_Of_Length is access function (E : Env; Length : Int) return Object
   with Convention => C;
   type Copy_Region is access procedure
     (E : Env; Item : Object; Start, Length : Int; Data : System.Address)
   with Convention => C;

   function To_Function is new Ada.Unchecked_Conversion
     (System.Address, From_Env);
   function To_Function is new Ada.Unchecked_Conversion
     (System.Address, From_Chars);
   function To_Function is new Ada.Unchecked_Conversion
     (System.Address, Throw_Function);
   function To_Function is new Ada.Unchecked_Conversion
     (System.Address, Get_Length);
   function To_Function is new Ada.Unchecked_Conversion
     (System.Address, New_Of_Length);
   function To_Function is new Ada.Unchecked_Conversion
     (System.Address, Copy_Region);

   function Has_Pending (E : Env) return Boolean is
     (From_Env'(To_Function (E.all (Exception_Check))).all (E) /= 0);

   procedure Check (Item : Object);
   --  Raise Constraint_Error if Item is null: most JNI functions end the
   --  process if they get that

   procedure Check (Item : Object) is
   begin
      if Item = System.Null_Address then
         raise Constraint_Error with "null reference from Java";
      end if;
   end Check;

   function To_Java (Item : String) return char_array;
   --  In what JNI calls modified UTF-8, and with a null character at the end.
   --  Each half of a surrogate pair has its own three bytes there, and a null
   --  character in Item has two.

   procedure Check_Length (Length : Natural);
   --  Raise Constraint_Error if a string is too long to be converted

   procedure Check_Length (Length : Natural) is
   begin
      if Length > Max_String_Length then
         raise Constraint_Error with "string too long for JNI";
      end if;
   end Check_Length;

   -------------
   -- To_Java --
   -------------

   function To_Java (Item : String) return char_array is
      use Ada.Strings.UTF_Encoding;

      function To_UTF_16 return Wide_String;

      function To_UTF_16 return Wide_String is
      begin
         return Conversions.Convert (Item);
      exception
         when Encoding_Error =>
            return Ada.Characters.Conversions.To_Wide_String (Item);
      end To_UTF_16;

      Source : constant Wide_String := To_UTF_16;
      Result : char_array (0 .. 3 * Source'Length);
      Last   : size_t := 0;

      procedure Add (Code : Natural);

      procedure Add (Code : Natural) is
      begin
         Result (Last) := char'Val (Code);
         Last := Last + 1;
      end Add;

      Code : Natural;
   begin
      for C of Source loop
         Code := Wide_Character'Pos (C);
         case Code is
            when 1 .. 16#7F# =>
               Add (Code);
            when 0 | 16#80# .. 16#7FF# =>
               Add (16#C0# + Code / 64);
               Add (16#80# + Code mod 64);
            when others =>
               Add (16#E0# + Code / 4096);
               Add (16#80# + Code / 64 mod 64);
               Add (16#80# + Code mod 64);
         end case;
      end loop;
      Result (Last) := nul;
      return Result (0 .. Last);
   end To_Java;

   -----------
   -- Value --
   -----------

   function Value (E : Env; Item : Object) return String is
      Length : Int;
   begin
      Check (Item);
      Length :=
        Get_Length'(To_Function (E.all (Get_String_Length))).all (E, Item);
      Check_Length (Natural (Length));
      declare
         Text : Wide_String (1 .. Natural (Length));
      begin
         Copy_Region'(To_Function (E.all (Get_String_Region))).all
           (E, Item, 0, Length, Text'Address);
         return Ada.Strings.UTF_Encoding.Conversions.Convert (Text);
      end;
   end Value;

   function Value (E : Env; Item : Object) return Int_Array is
      Length : Int;
   begin
      Check (Item);
      Length :=
        Get_Length'(To_Function (E.all (Get_Array_Length))).all (E, Item);
      return Result : Int_Array (1 .. Natural (Length)) do
         Copy_Region'(To_Function (E.all (Get_Int_Array_Region))).all
           (E, Item, 0, Length, Result'Address);
      end return;
   end Value;

   ----------------
   -- New_String --
   ----------------

   function New_String (E : Env; Item : String) return Object is
      Result : Object;
   begin
      Check_Length (Item'Length);
      Result := From_Chars'(To_Function (E.all (New_String_UTF))).all
        (E, To_Java (Item));
      if Result = System.Null_Address then
         raise Pending;
      end if;
      return Result;
   end New_String;

   ---------------
   -- New_Array --
   ---------------

   function New_Array (E : Env; Item : Int_Array) return Object is
      Result : constant Object :=
        New_Of_Length'(To_Function (E.all (New_Int_Array))).all
          (E, Item'Length);
   begin
      if Result = System.Null_Address then
         raise Pending;
      end if;
      Copy_Region'(To_Function (E.all (Set_Int_Array_Region))).all
        (E, Result, 0, Item'Length, Item'Address);
      return Result;
   end New_Array;

   -----------
   -- Throw --
   -----------

   procedure Throw (E : Env; Class, Message : String) is
      Java_Class : Object;
      Ignore     : Int;
   begin
      if Has_Pending (E) then
         return;
      end if;
      Java_Class := From_Chars'(To_Function (E.all (Find_Class))).all
        (E, To_Java (Class));
      if Java_Class /= System.Null_Address then
         Ignore := Throw_Function'(To_Function (E.all (Throw_New))).all
           (E, Java_Class, To_Java (Message));
      end if;
   end Throw;

   procedure Throw (E : Env; X : Ada.Exceptions.Exception_Occurrence) is
      use Ada.Exceptions;
   begin
      Throw (E, "java/lang/RuntimeException",
             Exception_Name (X) & ": " & Exception_Message (X));
   end Throw;

end JNI;
