--  For time_check: the handler of a timing event must be at library level

with Ada.Real_Time.Timing_Events; use Ada.Real_Time.Timing_Events;

package Time_Handlers is

   protected Handlers is
      procedure Fire (Event : in out Timing_Event);
      entry Wait;
   private
      Fired : Boolean := False;
   end Handlers;

end Time_Handlers;
