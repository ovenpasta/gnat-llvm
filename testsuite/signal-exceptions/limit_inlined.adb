--  Known limitation: likewise if the instruction is in the subprogram of the
--  handler because of inlining. With GCC, this prints "caught".

with Ada.Text_IO; use Ada.Text_IO;

procedure Limit_Inlined is
   type Int_Access is access all Integer;

   Null_Ptr : Int_Access := null;
   pragma Volatile (Null_Ptr);

   function Load (P : Int_Access) return Integer;
   pragma Inline_Always (Load);

   function Load (P : Int_Access) return Integer is
      pragma Suppress (Access_Check);
   begin
      return P.all;
   end Load;

begin
   Put_Line ("not reached:" & Integer'Image (Load (Null_Ptr)));
exception
   when Storage_Error =>
      Put_Line ("caught");
end Limit_Inlined;
