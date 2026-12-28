--  Tasks of a thread that Ada didn't create. Each raises an exception, or
--  hangs, if it goes wrong.

package Tests is
   procedure Run (Name : String);
   --  In a thread made by C, which unregisters itself at the end

   Failure : exception;
end Tests;
