package body Time_Handlers is

   protected body Handlers is
      procedure Fire (Event : in out Timing_Event) is
         pragma Unreferenced (Event);
      begin
         Fired := True;
      end Fire;

      entry Wait when Fired is
      begin
         Fired := False;
      end Wait;
   end Handlers;

end Time_Handlers;
