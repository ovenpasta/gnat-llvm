--  Ada.Calendar with time zones (run.sh sets TZ), Ada.Real_Time, timing events
--  and execution time

with Ada.Calendar;                     use Ada.Calendar;
with Ada.Calendar.Arithmetic;          use Ada.Calendar.Arithmetic;
with Ada.Calendar.Formatting;          use Ada.Calendar.Formatting;
with Ada.Calendar.Time_Zones;          use Ada.Calendar.Time_Zones;
with Ada.Environment_Variables;
with Ada.Exceptions;                   use Ada.Exceptions;
with Ada.Execution_Time;
with Ada.Real_Time;
with Ada.Real_Time.Timing_Events;
with GNAT.Calendar.Time_IO;
with Reports;                          use Reports;
with Time_Handlers;                    use Time_Handlers;

procedure Time_Check is

   package RT renames Ada.Real_Time;

   use type RT.Time;
   use type RT.Time_Span;

   procedure Check_Calendar;
   procedure Check_Execution_Time;
   procedure Check_Real_Time;

   --------------------
   -- Check_Calendar --
   --------------------

   procedure Check_Calendar is
      --  GNAT's Time_Of of Formatting takes a time in UTC by default

      Winter : constant Time :=
        Ada.Calendar.Formatting.Time_Of (2026, 1, 15, 12, 0, 0);
      Summer : constant Time :=
        Ada.Calendar.Formatting.Time_Of (2026, 7, 15, 12, 0, 0);
      Old    : constant Time :=
        Ada.Calendar.Formatting.Time_Of (1960, 2, 29, 23, 59, 59);
      Now    : constant Time := Clock;
      Days   : Day_Count;
      Secs   : Duration;
      Leaps  : Leap_Seconds_Count;

      procedure Show (Name : String; T : Time);

      procedure Show (Name : String; T : Time) is
      begin
         Report
           (Name & ": offset" & UTC_Time_Offset (T)'Image & ", "
            & Image (T) & " UTC, "
            & Image (T, Time_Zone => UTC_Time_Offset (T)) & " local, day"
            & Ada.Calendar.Day (T)'Image & Ada.Calendar.Seconds (T)'Image
            & " " & Day_Of_Week (T)'Image & " "
            & GNAT.Calendar.Time_IO.Image (T, "%Y-%m-%d %H:%M:%S %a %b"),
            True);
      end Show;
   begin
      Report ("TZ=" & Ada.Environment_Variables.Value ("TZ", "none"), True);
      Show ("winter", Winter);
      Show ("summer", Summer);
      Show ("1960", Old);

      Report ("Time_Of and Seconds, in local time",
              Ada.Calendar.Seconds
                (Ada.Calendar.Time_Of (2026, 7, 15, 3600.5)) = 3600.5);
      Report ("Value", Value ("2026-07-15 12:00:00") = Summer);
      Difference (Summer, Winter, Days, Secs, Leaps);
      Report ("Difference" & Days'Image & Secs'Image & Leaps'Image,
              Days = 181);

      declare
         T : constant Time := Clock + 0.1;
      begin
         delay until T;
         Report ("delay until, Calendar",
                 Clock >= T and then Clock - T < 1.0);
      end;

      Report ("Clock", Now > Summer and then Clock > Now);
   end Check_Calendar;

   --------------------------
   -- Check_Execution_Time --
   --------------------------

   procedure Check_Execution_Time is
      use type Ada.Execution_Time.CPU_Time;

      Start : constant Ada.Execution_Time.CPU_Time := Ada.Execution_Time.Clock;
      Slept : RT.Time_Span;
      Used  : RT.Time_Span;
   begin
      delay 0.2;
      Slept := Ada.Execution_Time.Clock - Start;

      while Ada.Execution_Time.Clock - Start < RT.Milliseconds (50) loop
         null;
      end loop;

      Used := Ada.Execution_Time.Clock - Start;
      Report ("Execution_Time", Slept < RT.Milliseconds (50)
              and then Used >= RT.Milliseconds (50));
   end Check_Execution_Time;

   ---------------------
   -- Check_Real_Time --
   ---------------------

   procedure Check_Real_Time is
      Start  : constant RT.Time := RT.Clock;
      Last   : RT.Time := Start;
      Next   : RT.Time := Start;
      Worst  : RT.Time_Span := RT.Time_Span_Zero;
      After  : RT.Time;
      Early  : Natural := 0;
      First  : Natural := 0;
      Most   : RT.Time_Span := RT.Time_Span_Zero;
      Back   : Boolean := False;
      Event  : RT.Timing_Events.Timing_Event;
      Gone   : Boolean;
      Secs   : RT.Seconds_Count;
      Rest   : RT.Time_Span;
   begin
      for J in 1 .. 100_000 loop
         declare
            Now : constant RT.Time := RT.Clock;
         begin
            Back := Back or else Now < Last;
            Last := Now;
         end;
      end loop;

      Report ("Real_Time.Clock is monotonic", not Back);

      for J in 1 .. 50 loop
         Next := RT.Clock + RT.Milliseconds (5);
         delay until Next;
         After := RT.Clock;

         if After < Next then
            Early := Early + 1;

            if Early = 1 then
               First := J;
            end if;

            if Next - After > Most then
               Most := Next - After;
            end if;

         elsif After - Next > Worst then
            Worst := After - Next;
         end if;
      end loop;

      Report ("delay until, Real_Time", Early = 0
              and then Worst < RT.Seconds (1));
      Info ("latest wake-up" & RT.To_Duration (Worst)'Image & " s, Tick"
            & RT.To_Duration (RT.Tick)'Image & " s");

      --  A wake-up before the time fails the check. To tell a clock that
      --  differs a little between processors from a wait that ends too
      --  soon, say how many there were and how early.

      if Early > 0 then
         Info ("early wake-ups:" & Early'Image & " of 50, the first in round"
               & First'Image & ", at most" & RT.To_Duration (Most)'Image
               & " s before the time");
      end if;

      RT.Split (RT.Time_Of (5, RT.Milliseconds (250)), Secs, Rest);
      Report ("Split and Time_Of", Integer (Secs) = 5
              and then Rest = RT.Milliseconds (250));

      RT.Timing_Events.Set_Handler
        (Event, RT.Milliseconds (50), Handlers.Fire'Access);
      select
         Handlers.Wait;
         Report ("timing event", True);
      or
         delay 5.0;
         Report ("timing event", False);
      end select;

      RT.Timing_Events.Set_Handler
        (Event, RT.Seconds (50), Handlers.Fire'Access);
      RT.Timing_Events.Cancel_Handler (Event, Gone);
      Report ("Cancel_Handler", Gone);
   end Check_Real_Time;

begin
   Check_Calendar;
   Check_Real_Time;
   Check_Execution_Time;
   Finish ("time_check");
exception
   when E : others =>
      Failure ("unexpected exception", Exception_Information (E));
      Finish ("time_check");
end Time_Check;
