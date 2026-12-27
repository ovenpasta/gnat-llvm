--  Known limitation: a handler in the same subprogram as the instruction that
--  gets the signal may not be found, as here. With GCC, this prints "caught".

with Ada.Text_IO; use Ada.Text_IO;

procedure Limit_Same is
   pragma Suppress (Access_Check);

   type Int_Access is access all Integer;

   Null_Ptr : Int_Access := null;
   pragma Volatile (Null_Ptr);

begin
   Put_Line ("not reached:" & Integer'Image (Null_Ptr.all));
exception
   when Storage_Error =>
      Put_Line ("caught");
end Limit_Same;
