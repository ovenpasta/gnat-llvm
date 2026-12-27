--  Android runtime check (ANDROID.md, Phase 2): a null dereference turned
--  into Storage_Error without tasking, so through init.c's handler (on its
--  alternate signal stack), not s-intman's. Prints "done" at the end.

with Ada.Exceptions; use Ada.Exceptions;
with Ada.Text_IO;    use Ada.Text_IO;

procedure Segv_Notask is

   type Int_Access is access all Integer;

   Null_Ptr : Int_Access := null;
   pragma Volatile (Null_Ptr);

   function Deref (P : Int_Access) return Integer;
   pragma No_Inline (Deref);
   --  Out of line, as in rts_check.adb, so that its caller's handler runs

   function Deref (P : Int_Access) return Integer is
      pragma Suppress (Access_Check);
      Result : Integer;
      pragma Volatile (Result);
   begin
      Result := P.all;
      return Result;
   end Deref;

begin
   Put_Line ("dereferencing null");
   Flush;

   begin
      Put_Line ("not reached:" & Deref (Null_Ptr)'Image);
   exception
      when E : Storage_Error =>
         Put_Line ("caught Storage_Error: " & Exception_Message (E));
   end;

   --  The frame and its locals are intact after the handler

   declare
      S : constant String := "done";
   begin
      Put_Line (S);
   end;
end Segv_Notask;
