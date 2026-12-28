--  Reporting for the checks of this directory. Every line printed must be
--  the same on the device and natively, as run.sh compares them, except those
--  of Info.

package Reports is

   procedure Report (What : String; OK : Boolean);
   --  Print the result of a check

   procedure Failure (What : String; Detail : String);
   --  Report a failed check, with what happened

   procedure Info (What : String);
   --  Print something that may differ between targets

   procedure Finish (Name : String);
   --  Print the outcome of the program, and set its exit status

end Reports;
