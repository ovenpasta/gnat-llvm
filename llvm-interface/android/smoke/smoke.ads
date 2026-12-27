--  Phase 1 Android smoke test: an Ada unit with no run-time dependencies
--  (compile with -gnatp), called from a C main linked by the NDK clang.

with Interfaces.C; use Interfaces.C;
with System;

package Smoke is

   type Buf is array (1 .. 8) of int with Convention => C;

   function Sum (B : Buf) return int
     with Export, Convention => C, External_Name => "smoke_sum";

   --  One counter per thread
   Counter : int := 100;
   pragma Thread_Local_Storage (Counter);

   function Get_Counter return int
     with Export, Convention => C, External_Name => "smoke_get_counter";

   function Thread_Body (Arg : System.Address) return System.Address
     with Export, Convention => C, External_Name => "smoke_thread_body";
   --  Passed straight to pthread_create as the start routine.  Arg points
   --  to an int N: adds 1 to Counter N times (with Mix in between, which uses
   --  all the registers it may) and returns Counter - 100 cast to an address.

   function Mix (A, N : unsigned_long) return unsigned_long
     with Export, Convention => C, External_Name => "smoke_mix";
   --  High register pressure, to show whether x18 is left alone
end Smoke;
