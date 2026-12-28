package body Task_Units is

   protected body Interrupts is
      procedure Handle is
      begin
         Pending := True;
      end Handle;

      entry Wait when Pending is
      begin
         Pending := False;
      end Wait;
   end Interrupts;

   protected body Terminations is
      procedure Ended
        (Cause : Ada.Task_Termination.Cause_Of_Termination;
         T     : Ada.Task_Identification.Task_Id;
         X     : Ada.Exceptions.Exception_Occurrence)
      is
         pragma Unreferenced (T, X);
      begin
         Last  := Cause;
         Known := True;
      end Ended;

      entry Next (Cause : out Ada.Task_Termination.Cause_Of_Termination)
        when Known
      is
      begin
         Cause := Last;
         Known := False;
      end Next;
   end Terminations;

   --------------
   -- Overflow --
   --------------

   function Overflow (N : Integer) return Integer is
      Local : array (1 .. 256) of Integer := [others => N];
      pragma Volatile (Local);
   begin
      if N < 0 then
         return 0;
      end if;

      return (Overflow (N + 1) + Local (N mod 256 + 1)) mod 1000;
   end Overflow;

end Task_Units;
