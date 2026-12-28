with Ada.Command_Line;
with Ada.Text_IO; use Ada.Text_IO;

package body Reports is

   protected Output is
      procedure Put (Line : String; OK : Boolean := True);
      function All_Passed return Boolean;
   private
      Passed : Boolean := True;
   end Output;
   --  Tasks may report too

   protected body Output is
      function All_Passed return Boolean is (Passed);

      procedure Put (Line : String; OK : Boolean := True) is
      begin
         Put_Line (Line);
         Flush;
         Passed := Passed and then OK;
      end Put;
   end Output;

   -------------
   -- Failure --
   -------------

   procedure Failure (What : String; Detail : String) is
   begin
      Output.Put ("FAIL: " & What & ": " & Detail, False);
   end Failure;

   ------------
   -- Finish --
   ------------

   procedure Finish (Name : String) is
   begin
      if Output.All_Passed then
         Output.Put (Name & ": PASS");
      else
         Output.Put (Name & ": FAIL");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end Finish;

   ----------
   -- Info --
   ----------

   procedure Info (What : String) is
   begin
      Output.Put ("info: " & What);
   end Info;

   ------------
   -- Report --
   ------------

   procedure Report (What : String; OK : Boolean) is
   begin
      Output.Put ((if OK then "ok:   " else "FAIL: ") & What, OK);
   end Report;

end Reports;
