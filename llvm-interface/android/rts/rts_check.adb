--  Android runtime check (ANDROID.md, Phase 2): exceptions, the signal to
--  exception path, tasking, delay and Ada.Calendar, with the full runtime.
--
--  rts_check            run every check, print "rts check: PASS" and exit
--                       with status 0 if they all pass
--  rts_check nosignal   the same, without the null dereferences (under
--                       qemu-aarch64, see ANDROID.md)
--  rts_check unhandled  end with an unhandled Program_Error
--  rts_check segv       end with an unhandled Storage_Error from SIGSEGV

with Ada.Calendar;            use Ada.Calendar;
with Ada.Calendar.Formatting;
with Ada.Command_Line;        use Ada.Command_Line;
with Ada.Exceptions;          use Ada.Exceptions;
with Ada.Strings.Fixed;       use Ada.Strings.Fixed;
with Ada.Text_IO;             use Ada.Text_IO;

procedure Rts_Check is

   Passed, Failed : Natural := 0;

   procedure Report (What : String; OK : Boolean; Detail : String := "");
   --  Print one check's result, and flush it, in case a later check
   --  crashes the program

   procedure Report (What : String; OK : Boolean; Detail : String := "") is
   begin
      Put_Line ((if OK then "ok:   " else "FAIL: ") & What
                & (if Detail = "" then "" else " (" & Detail & ")"));
      Flush;

      if OK then
         Passed := Passed + 1;
      else
         Failed := Failed + 1;
      end if;
   end Report;

   type Int_Access is access all Integer;

   Null_Ptr : Int_Access := null;
   pragma Volatile (Null_Ptr);
   --  Volatile, so that the compiler can't see that it is null

   Never : Boolean := False;
   pragma Volatile (Never);
   --  Always False, but the compiler can't know it

   function Deref (P : Int_Access) return Integer;
   pragma No_Inline (Deref);
   --  P.all, without the access check: a null P makes a SIGSEGV, which
   --  init.c or s-intman turn into Storage_Error. LLVM has no non-call
   --  exceptions: as far as the code is concerned, only a call can raise.
   --  So a handler around a faulting load in the same subprogram doesn't
   --  run, and the handlers must be in Deref's callers, with Deref out of
   --  line (No_Inline) and not known not to raise: at -O2, LLVM finds that
   --  a function without calls can't raise (nounwind), and then a call to
   --  it gets no handler either. Hence the raise on Never in Deref. This
   --  holds for GNAT-LLVM on every target, not just Android.

   function Deref (P : Int_Access) return Integer is
      pragma Suppress (Access_Check);
      Result : Integer;
      pragma Volatile (Result);
   begin
      if Never then
         raise Program_Error;
      end if;

      Result := P.all;
      return Result;
   end Deref;

   function Eleven return Integer is (Argument_Count + 11);
   --  At least 11, not known at compile time

   Signals : constant Boolean :=
     not (Argument_Count = 1 and then Argument (1) = "nosignal");
   --  Whether to check the exceptions raised from SIGSEGV

   ----------------
   -- Exceptions --
   ----------------

   procedure Check_Exceptions is
      A : array (1 .. 10) of Integer := (others => 0);
   begin
      begin
         raise Constraint_Error with "explicit raise";
      exception
         when E : Constraint_Error =>
            Report ("handled explicit Constraint_Error",
                    Exception_Message (E) = "explicit raise",
                    Exception_Message (E));
      end;

      begin
         A (Eleven) := 1;
         Report ("index check", False, "no exception");
      exception
         when E : Constraint_Error =>
            Report ("index check raises Constraint_Error",
                    Index (Exception_Message (E), "index check failed") > 0,
                    Exception_Message (E));
      end;

      declare
         Depth : Natural := 0;

         procedure Down (N : Natural) is
         begin
            if N = 0 then
               raise Program_Error with "deep";
            end if;

            Down (N - 1);
         exception
            when Program_Error =>
               Depth := Depth + 1;
               raise;
         end Down;
      begin
         Down (5);
         Report ("re-raise through 6 frames", False, "no exception");
      exception
         when E : Program_Error =>
            Report ("re-raise through 6 frames",
                    Depth = 6 and then Exception_Message (E) = "deep",
                    "depth" & Depth'Image);
      end;

      if not Signals then
         Put_Line ("skipped: null dereference");
         return;
      end if;

      begin
         Report ("null dereference", False, Deref (Null_Ptr)'Image);
      exception
         when E : Storage_Error =>
            Report ("null dereference raises Storage_Error (signal)", True,
                    Exception_Message (E));
         when E : others =>
            Report ("null dereference raises Storage_Error (signal)", False,
                    Exception_Information (E));
      end;
   end Check_Exceptions;

   -------------
   -- Tasking --
   -------------

   protected Counter is
      procedure Add (N : Integer);
      function Value return Integer;
   private
      Total : Integer := 0;
   end Counter;

   protected body Counter is
      procedure Add (N : Integer) is
      begin
         Total := Total + N;
      end Add;

      function Value return Integer is (Total);
   end Counter;

   task type Worker is
      entry Start (Id : Integer);
      entry Finish
        (Result : out Integer; Raise_OK, Signal_OK : out Boolean);
   end Worker;

   task body Worker is
      My_Id     : Integer;
      Caught_CE : Boolean := False;
      Caught_SE : Boolean := False;
   begin
      accept Start (Id : Integer) do
         My_Id := Id;
      end Start;

      for J in 1 .. 1000 loop
         Counter.Add (1);
      end loop;

      delay 0.05;

      --  An exception raised and handled in this task

      begin
         raise Constraint_Error with "in task";
      exception
         when E : Constraint_Error =>
            Caught_CE := Exception_Message (E) = "in task";
      end;

      --  The signal path again, on this task's own thread and stack

      if Signals then
         begin
            if Deref (Null_Ptr) = 0 then
               null;
            end if;
         exception
            when Storage_Error =>
               Caught_SE := True;
         end;
      end if;

      accept Finish
        (Result : out Integer; Raise_OK, Signal_OK : out Boolean)
      do
         Result    := My_Id * 10;
         Raise_OK  := Caught_CE;
         Signal_OK := Caught_SE;
      end Finish;
   end Worker;

   procedure Check_Tasking is
      Workers : array (1 .. 3) of Worker;
      Result  : Integer;
      EH_OK   : Boolean;
      Sig_OK  : Boolean;
      All_OK  : Boolean := True;
      All_EH  : Boolean := True;
      All_Sig : Boolean := True;
   begin
      for J in Workers'Range loop
         Workers (J).Start (J);
      end loop;

      for J in Workers'Range loop
         Workers (J).Finish (Result, EH_OK, Sig_OK);
         All_OK  := All_OK and then Result = J * 10;
         All_EH  := All_EH and then EH_OK;
         All_Sig := All_Sig and then Sig_OK;
      end loop;

      Report ("rendezvous with 3 tasks", All_OK);
      Report ("protected object updated by 3 tasks",
              Counter.Value = 3000, "total" & Counter.Value'Image);
      Report ("Constraint_Error raised and handled in each task", All_EH);
      if Signals then
         Report ("null dereference in each task raises Storage_Error",
                 All_Sig);
      end if;
   end Check_Tasking;

   --------------------
   -- Delay, Clock --
   --------------------

   procedure Check_Time is
      T0      : constant Time := Clock;
      Elapsed : Duration;
   begin
      delay 0.2;
      Elapsed := Clock - T0;
      Report ("delay 0.2 and Ada.Calendar.Clock",
              Elapsed >= 0.2 and then Elapsed < 5.0,
              "elapsed" & Elapsed'Image);
      Report ("Ada.Calendar.Clock is a plausible date",
              Year (T0) >= 2024,
              Ada.Calendar.Formatting.Image (T0) & " UTC");
   end Check_Time;

begin
   if Argument_Count = 1 and then Argument (1) = "unhandled" then
      Put_Line ("raising an unhandled Program_Error");
      Flush;
      raise Program_Error with "unhandled on purpose";

   elsif Argument_Count = 1 and then Argument (1) = "segv" then
      Put_Line ("dereferencing null, unhandled");
      Flush;
      Put_Line (Deref (Null_Ptr)'Image);
      return;
   end if;

   Check_Exceptions;
   Check_Tasking;
   Check_Time;

   if Failed = 0 then
      Put_Line ("rts check: PASS (" & Trim (Passed'Image, Ada.Strings.Left)
                & " checks)");
   else
      Put_Line ("rts check: FAIL (" & Trim (Failed'Image, Ada.Strings.Left)
                & " of" & Natural'Image (Passed + Failed) & " checks)");
      Set_Exit_Status (Failure);
   end if;
end Rts_Check;
