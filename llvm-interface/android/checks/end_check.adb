--  The end of a program with an interrupt handler: the runtime aborts the
--  task that waits for the signal and the manager of these tasks at the same
--  time, and the first one must not signal the thread of the other one after
--  its end, for which bionic ends the program. That is a matter of
--  microseconds, so this program runs itself many times.
--
--  Usage: end_check        end at once
--         end_check N      run "end_check" N times

with Ada.Command_Line; use Ada.Command_Line;
with GNAT.OS_Lib;      use GNAT.OS_Lib;

with Reports;          use Reports;
with Task_Units;
pragma Unreferenced (Task_Units);

procedure End_Check is
   None   : constant Argument_List (1 .. 0) := [];
   Status : Integer;
   Good   : Natural := 0;
begin
   if Argument_Count = 0 then
      return;
   end if;

   for J in 1 .. Positive'Value (Argument (1)) loop
      Status := Spawn (Command_Name, None);
      if Status = 0 then
         Good := Good + 1;
      else
         Info ("exit status" & Status'Image);
      end if;
   end loop;

   Report ("programs that ended in order:" & Good'Image,
           Good = Positive'Value (Argument (1)));
   Finish ("end_check");
end End_Check;
