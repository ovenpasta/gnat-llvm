--  For final_check: objects finalized at the end of the program

with Ada.Finalization;

package Final_Units is

   type Name_Access is not null access constant String;

   type Object (Name : Name_Access) is
     new Ada.Finalization.Limited_Controlled with null record;
   overriding procedure Finalize (X : in out Object);
   --  Print the name

   First  : Object (new String'("first library object"));
   Second : Object (new String'("second library object"));

   type Object_Access is access Object;
   On_Heap : Object_Access;

   task Library_Task is
      entry Never_Called;
   end Library_Task;
   --  Waits with a terminate alternative, so that it ends with the program

end Final_Units;
