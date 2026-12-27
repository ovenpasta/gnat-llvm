--  Exceptions raised by a signal, in a program without tasks: the signal
--  handler is that of init.c

with Ada.Command_Line;
with Checks;

procedure Sig_Notask is
begin
   Checks.Run ("no tasks", Overflow => True);

   if not Checks.All_Passed then
      Ada.Command_Line.Set_Exit_Status (1);
   end if;
end Sig_Notask;
