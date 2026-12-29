with Ada.Text_IO; use Ada.Text_IO;
with TLS_Ada;
with TLS_Import;
procedure TLS_Check is
   OK : constant Boolean := TLS_Import.Get = 42 and then TLS_Ada.Value = 5;
begin
   Put_Line ("tls check: " & (if OK then "PASS" else "FAIL"));
end TLS_Check;
