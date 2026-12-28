--  Finalization at the end of the program, which only the comparison with the
--  native output checks.
--
--  final_check              end normally, with exit status 3
--  final_check exception    end with an unhandled exception
--  final_check exit         end with GNAT.OS_Lib.OS_Exit, that finalizes
--                           nothing

with Ada.Command_Line; use Ada.Command_Line;
with Ada.Text_IO;      use Ada.Text_IO;
with Final_Units;      use Final_Units;
with GNAT.OS_Lib;

procedure Final_Check is
   Local : Object (new String'("object of the main subprogram"));
   pragma Unreferenced (Local);
begin
   On_Heap := new Object (new String'("object on the heap"));
   Put_Line ("main subprogram");
   Set_Exit_Status (3);

   if Argument_Count > 0 and then Argument (1) = "exception" then
      raise Program_Error with "at the end";
   elsif Argument_Count > 0 and then Argument (1) = "exit" then
      GNAT.OS_Lib.OS_Exit (4);
   end if;
end Final_Check;
