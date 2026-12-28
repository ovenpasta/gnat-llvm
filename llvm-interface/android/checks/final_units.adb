with Ada.Text_IO; use Ada.Text_IO;

package body Final_Units is

   overriding procedure Finalize (X : in out Object) is
   begin
      Put_Line ("finalize " & X.Name.all);
   end Finalize;

   task body Library_Task is
      Local : Object (new String'("object of a task"));
      pragma Unreferenced (Local);
   begin
      select
         accept Never_Called;
      or
         terminate;
      end select;
   end Library_Task;

end Final_Units;
