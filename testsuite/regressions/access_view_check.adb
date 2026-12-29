--  Conversions of an access object, as an actual parameter or a prefix. If
--  both types have the same representation, it's a view of the object. If not
--  (a thin and a fat pointer), the value has to be converted.
with Ada.Text_IO; use Ada.Text_IO;
procedure Access_View_Check is
   type Root is tagged record I : Integer := 1; end record;
   type Child is new Root with null record;
   type Root_Ptr is access all Root'Class;
   type Child_Ptr is access all Child;

   procedure Clear (P : access Root_Ptr) with No_Inline;
   procedure Clear (P : access Root_Ptr) is
   begin
      P.all := null;
   end Clear;

   procedure Close (P : in out Child_Ptr) with No_Inline;
   procedure Close (P : in out Child_Ptr) is
   begin
      Clear (Root_Ptr (P)'Unrestricted_Access);
   end Close;

   type Thin is access all String;
   for Thin'Size use Standard'Address_Size;
   type Fat is access all String;
   type Rec is record
      P : Thin;
      J : Long_Integer := 5;
   end record;

   function Len (S : Fat) return Natural is (S'Length) with No_Inline;
   procedure Set (S : in out Fat) with No_Inline;
   procedure Set (S : in out Fat) is
   begin
      S := new String'(S.all & "abc");
   end Set;

   C  : Child_Ptr := new Child;
   R  : Rec;
   OK : Boolean;
begin
   Close (C);
   R.P := new String'("hello");
   OK := C = null and then Len (Fat (R.P)) = 5;
   Set (Fat (R.P));
   OK := OK and then R.P.all = "helloabc" and then R.J = 5;
   Put_Line ("access view check: " & (if OK then "PASS" else "FAIL"));
end Access_View_Check;
