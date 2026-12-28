with Ada.Command_Line;
with Tests;

procedure Foreign_Check is
begin
   Tests.Run (Ada.Command_Line.Argument (1));
end Foreign_Check;
