with Ada.Exceptions;
with Ada.Text_IO;

procedure Hello_Android is
   task Worker is
      entry Greet (Name : String);
   end Worker;

   task body Worker is
   begin
      accept Greet (Name : String) do
         Ada.Text_IO.Put_Line ("hello " & Name & ", from an Ada task");
         raise Constraint_Error with "and exceptions work";
      end Greet;
   exception
      when Constraint_Error => null;
   end Worker;
begin
   Worker.Greet ("Android");
exception
   when E : Constraint_Error =>
      Ada.Text_IO.Put_Line ("caught: " & Ada.Exceptions.Exception_Message (E));
end Hello_Android;
