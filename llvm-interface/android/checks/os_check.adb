--  GNAT.OS_Lib, Ada.Directories, Ada.Command_Line, Ada.Environment_Variables,
--  and files of every kind, in the current directory, which must be writable.
--
--  os_check child ARGS...   what the program spawns: itself, to print its
--                           arguments and an environment variable, and exit
--                           with status 7

with Ada.Calendar;              use Ada.Calendar;
with Ada.Command_Line;          use Ada.Command_Line;
with Ada.Direct_IO;
with Ada.Directories;           use Ada.Directories;
with Ada.Environment_Variables;
with Ada.Exceptions;            use Ada.Exceptions;
with Ada.IO_Exceptions;
with Ada.Sequential_IO;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;               use Ada.Text_IO;
with GNAT.OS_Lib;
with Reports;                   use Reports;

procedure Os_Check is

   package Env renames Ada.Environment_Variables;
   package OS renames GNAT.OS_Lib;

   use type OS.File_Descriptor;
   use type OS.Process_Id;
   use type OS.String_Access;

   Work : constant String := "os_check.dir";

   procedure Child;
   procedure Check_Directories;
   procedure Check_Environment;
   procedure Check_Files;
   procedure Check_OS_Files;
   procedure Check_Spawn;

   function Contents (Name : String) return String;
   --  The lines of a text file, each followed by "|"

   -----------------------
   -- Check_Directories --
   -----------------------

   procedure Check_Directories is
      Top   : constant String := Current_Directory;
      File  : File_Type;
      Item  : Directory_Entry_Type;
      Look  : Search_Type;
      Files : Natural := 0;
      Dirs  : Natural := 0;
      Bytes : File_Size := 0;
   begin
      Create_Path (Compose (Work, "a") & "/b/c");
      Report ("Create_Path", Kind (Work & "/a/b/c") = Directory);

      for J in 1 .. 20 loop
         Create (File, Out_File, Work & "/f" & Character'Val (64 + J));
         Put (File, String'(1 .. J => 'x'));
         Close (File);
      end loop;

      Start_Search (Look, Work, "*");
      while More_Entries (Look) loop
         Get_Next_Entry (Look, Item);

         case Kind (Item) is
            when Ordinary_File =>
               Files := Files + 1;
               Bytes := Bytes + Size (Item);
            when Directory =>
               Dirs := Dirs + 1;
            when Special_File =>
               null;
         end case;
      end loop;
      End_Search (Look);

      --  The directory entries are "a", "." and "..". Files have a line
      --  terminator.

      Report ("Search:" & Files'Image & " files," & Dirs'Image
              & " directories," & Bytes'Image & " bytes",
              Files = 20 and then Dirs = 3);

      Report ("Modification_Time",
              abs (Clock - Modification_Time (Work & "/fA")) < 60.0);

      Copy_File (Work & "/fC", Work & "/a/copy");
      Report ("Copy_File", Contents (Work & "/a/copy") = "xxx|");

      Rename (Work & "/a/copy", Work & "/a/b/moved");
      Report ("Rename", Exists (Work & "/a/b/moved")
              and then not Exists (Work & "/a/copy"));

      Delete_File (Work & "/a/b/moved");
      Report ("Delete_File", not Exists (Work & "/a/b/moved"));

      Set_Directory (Work & "/a");
      Report ("Set_Directory",
              Simple_Name (Current_Directory) = "a"
              and then Exists ("b")
              and then Full_Name ("b") = Top & "/" & Work & "/a/b"
              and then Containing_Directory (Full_Name ("b"))
                         = Current_Directory);
      Set_Directory (Top);

      Report ("names", Extension ("x/y.tar.gz") = "gz"
              and then Base_Name ("x/y.tar.gz") = "y.tar"
              and then Compose ("x", "y", "z") = "x/y.z");

      begin
         Delete_Directory (Work);
         Report ("Delete_Directory of a full directory", False);
      exception
         when Ada.IO_Exceptions.Use_Error =>
            Report ("Delete_Directory of a full directory", True);
      end;

      begin
         Create_Directory ("/system/os_check");
         Report ("Create_Directory where it isn't allowed", False);
      exception
         when Ada.IO_Exceptions.Use_Error =>
            Report ("Create_Directory where it isn't allowed", True);
      end;

      Delete_Tree (Work);
      Report ("Delete_Tree", not Exists (Work));
   end Check_Directories;

   -----------------------
   -- Check_Environment --
   -----------------------

   procedure Check_Environment is
      Found : Boolean := False;

      procedure Look (Name, Value : String);

      procedure Look (Name, Value : String) is
      begin
         Found := Found
           or else (Name = "OS_CHECK_VAR" and then Value = "a value");
      end Look;
   begin
      Report ("PATH is set", Env.Exists ("PATH"));
      Report ("no such variable", not Env.Exists ("OS_CHECK_VAR"));

      begin
         Report ("value of no variable", Env.Value ("OS_CHECK_VAR") = "?");
      exception
         when Constraint_Error =>
            Report ("Value raises Constraint_Error", True);
      end;

      Env.Set ("OS_CHECK_VAR", "a value");
      Report ("Set and Value", Env.Value ("OS_CHECK_VAR") = "a value"
              and then OS.Getenv ("OS_CHECK_VAR").all = "a value");
      Env.Iterate (Look'Access);
      Report ("Iterate", Found);
      Env.Clear ("OS_CHECK_VAR");
      Report ("Clear", not Env.Exists ("OS_CHECK_VAR"));
      OS.Setenv ("OS_CHECK_VAR", "for the child");
      Report ("Setenv", Env.Value ("OS_CHECK_VAR") = "for the child");
   end Check_Environment;

   -----------------
   -- Check_Files --
   -----------------

   procedure Check_Files is

      type Kind_Type is (Small, Large);

      subtype Name_Length is Natural range 0 .. 100;

      type Rec (Kind : Kind_Type := Small; Last : Name_Length := 0) is record
         Name : String (1 .. Last);
         case Kind is
            when Small => S : Short_Integer;
            when Large => L : Long_Float;
         end case;
      end record;

      package Int_IO is new Ada.Direct_IO (Integer);
      package Rec_IO is new Ada.Sequential_IO (Long_Float);
      package SIO renames Ada.Streams.Stream_IO;

      use type SIO.Count;

      DF : Int_IO.File_Type;
      SF : Rec_IO.File_Type;
      BF : SIO.File_Type;
      TF : File_Type;
      N  : Integer;
      F  : Long_Float;
   begin
      Create (TF, Out_File, "os_check.txt");
      Put_Line (TF, "first");
      Put_Line (TF, "second");
      Close (TF);
      Open (TF, Append_File, "os_check.txt");
      Put_Line (TF, "third");
      Reset (TF, In_File);
      Skip_Line (TF);
      Report ("Text_IO", Get_Line (TF) = "second"
              and then Line (TF) = 3
              and then Get_Line (TF) = "third"
              and then End_Of_File (TF));
      Delete (TF);

      Create (TF);
      Put_Line (TF, "temporary");
      Reset (TF, In_File);
      Report ("Text_IO, temporary file", Get_Line (TF) = "temporary");
      Close (TF);

      begin
         Open (TF, In_File, "os_check.none");
         Report ("opening no file", False);
      exception
         when Ada.IO_Exceptions.Name_Error =>
            Report ("opening no file raises Name_Error", True);
      end;

      Int_IO.Create (DF, Int_IO.Inout_File, "os_check.direct");
      for J in 1 .. 100 loop
         Int_IO.Write (DF, J * J);
      end loop;
      Int_IO.Read (DF, N, From => 50);
      Report ("Direct_IO",
              N = 2500 and then Integer (Int_IO.Size (DF)) = 100);
      Int_IO.Delete (DF);

      Rec_IO.Create (SF, Rec_IO.Out_File, "os_check.seq");
      Rec_IO.Write (SF, 1.5);
      Rec_IO.Write (SF, 2.5);
      Rec_IO.Reset (SF, Rec_IO.In_File);
      Rec_IO.Read (SF, F);
      Rec_IO.Read (SF, F);
      Report ("Sequential_IO", F = 2.5 and then Rec_IO.End_Of_File (SF));
      Rec_IO.Delete (SF);

      SIO.Create (BF, SIO.Out_File, "os_check.stream");
      Integer'Write (SIO.Stream (BF), 16#01020304#);
      String'Output (SIO.Stream (BF), "a string");
      Rec'Output (SIO.Stream (BF), (Large, 3, "abc", 0.1));
      Rec'Output (SIO.Stream (BF), (Small, 0, "", -5));
      Wide_String'Output (SIO.Stream (BF), "wide");
      SIO.Close (BF);
      SIO.Open (BF, SIO.In_File, "os_check.stream");
      Report ("Stream_IO: integer",
              Integer'Input (SIO.Stream (BF)) = 16#01020304#);
      Report ("Stream_IO: string",
              String'Input (SIO.Stream (BF)) = "a string");
      Report ("Stream_IO: records with discriminants",
              Rec'Input (SIO.Stream (BF)) = (Large, 3, "abc", 0.1)
              and then Rec'Input (SIO.Stream (BF)) = (Small, 0, "", -5));
      Report ("Stream_IO: wide string",
              Wide_String'Input (SIO.Stream (BF)) = "wide"
              and then SIO.End_Of_File (BF));
      Report ("Stream_IO: size" & SIO.Size (BF)'Image, SIO.Size (BF) > 50);

      begin
         N := Integer'Input (SIO.Stream (BF));
         Report ("Stream_IO: reading at the end" & N'Image, False);
      exception
         when Ada.IO_Exceptions.End_Error =>
            Report ("Stream_IO: End_Error", True);
      end;

      SIO.Delete (BF);
   end Check_Files;

   --------------------
   -- Check_OS_Files --
   --------------------

   procedure Check_OS_Files is
      FD     : OS.File_Descriptor;
      Name   : OS.String_Access;
      OK     : Boolean;
      Text   : aliased String := "0123456789";
      Buffer : aliased String (1 .. 4);
   begin
      FD := OS.Create_File ("os_check.a", OS.Binary);
      Report ("Create_File", FD /= OS.Invalid_FD
              and then OS.Write (FD, Text'Address, 10) = 10);
      OS.Close (FD);

      FD := OS.Open_Read ("os_check.a", OS.Binary);
      OS.Lseek (FD, 3, OS.Seek_Set);
      Report ("Lseek and Read", OS.Read (FD, Buffer'Address, 4) = 4
              and then Buffer = "3456"
              and then Long_Integer'(OS.File_Length (FD)) = 10);
      OS.Close (FD);

      Report ("Is_Regular_File, Is_Directory",
              OS.Is_Regular_File ("os_check.a")
              and then not OS.Is_Directory ("os_check.a")
              and then OS.Is_Directory (".")
              and then not OS.Is_Regular_File ("os_check.none"));
      Report ("Is_Readable_File, Is_Writable_File",
              OS.Is_Readable_File ("os_check.a")
              and then OS.Is_Writable_File ("os_check.a"));

      OS.Set_Executable ("os_check.a");
      Report ("Set_Executable", OS.Is_Executable_File ("os_check.a"));
      OS.Set_Non_Writable ("os_check.a");
      Report ("Set_Non_Writable",
              not OS.Is_Owner_Writable_File ("os_check.a"));

      OS.Copy_File ("os_check.a", "os_check.b", OK);
      Report ("Copy_File of OS_Lib",
              OK and then Contents ("os_check.b") = "0123456789|");
      OS.Rename_File ("os_check.b", "os_check.c", OK);
      Report ("Rename_File", OK and then OS.Is_Regular_File ("os_check.c"));
      Report ("File_Time_Stamp",
              Integer (OS.GM_Year (OS.File_Time_Stamp ("os_check.a")))
                >= 2024);
      OS.Delete_File ("os_check.a", OK);
      Report ("Delete_File of OS_Lib",
              OK and then not OS.Is_Regular_File ("os_check.a"));
      OS.Delete_File ("os_check.c", OK);

      OS.Create_Temp_File (FD, Name);
      Report ("Create_Temp_File", FD /= OS.Invalid_FD
              and then OS.Is_Regular_File (Name.all));
      OS.Close (FD);
      OS.Delete_File (Name.all, OK);

      Report ("Normalize_Pathname",
              OS.Normalize_Pathname ("/a/./b/../c", Resolve_Links => False)
                = "/a/c");
   end Check_OS_Files;

   -----------------
   -- Check_Spawn --
   -----------------

   procedure Check_Spawn is
      Args   : OS.Argument_List :=
        [new String'("child"), new String'("two words"), new String'(""),
         new String'("quote "" and $HOME")];
      Status : Integer;
      OK     : Boolean;
      Pid    : OS.Process_Id;
      Ended  : OS.Process_Id;
      Shell  : OS.String_Access;
   begin
      OS.Spawn (Command_Name, Args, "os_check.out", OK, Status);
      Report ("Spawn: exit status" & Status'Image, OK and then Status = 7);
      Report ("Spawn: arguments and environment: "
              & Contents ("os_check.out"),
              Contents ("os_check.out")
              = "two words||quote "" and $HOME|for the child|");
      Delete_File ("os_check.out");

      Pid := OS.Non_Blocking_Spawn (Command_Name, Args, "os_check.out");
      OS.Wait_Process (Ended, OK);
      Report ("Non_Blocking_Spawn and Wait_Process",
              Pid /= OS.Invalid_Pid and then Ended = Pid and then not OK);
      Delete_File ("os_check.out");

      Shell := OS.Locate_Exec_On_Path ("sh");
      Report ("Locate_Exec_On_Path", Shell /= null);

      if Shell /= null then
         Status := OS.Spawn
           (Shell.all, [new String'("-c"), new String'("exit 3")]);
         Report ("Spawn of a shell", Status = 3);
      end if;

      OS.Spawn ("./os_check.none", Args, OK);
      Report ("Spawn of no program", not OK);

      for A of Args loop
         OS.Free (A);
      end loop;
   end Check_Spawn;

   -----------
   -- Child --
   -----------

   procedure Child is
   begin
      for J in 2 .. Argument_Count loop
         Put_Line (Argument (J));
      end loop;

      Put_Line (Env.Value ("OS_CHECK_VAR"));
      Set_Exit_Status (7);
   end Child;

   --------------
   -- Contents --
   --------------

   function Contents (Name : String) return String is
      File : File_Type;

      function Rest return String is
        (if End_Of_File (File) then "" else Get_Line (File) & "|" & Rest);
   begin
      Open (File, In_File, Name);
      return Result : constant String := Rest do
         Close (File);
      end return;
   end Contents;

begin
   if Argument_Count > 0 and then Argument (1) = "child" then
      Child;
      return;
   end if;

   --  run.sh gives these arguments

   Report ("Command_Line",
           Argument_Count = 3 and then Argument (1) = "one"
           and then Argument (2) = "two words" and then Argument (3) = "");
   Report ("Command_Name", Simple_Name (Command_Name) = "os_check");
   Report ("End_Of_File of empty standard input", End_Of_File);

   Check_Environment;
   Check_Directories;
   Check_Files;
   Check_OS_Files;
   Check_Spawn;
   Finish ("os_check");
exception
   when E : others =>
      Reports.Failure ("unexpected exception", Exception_Information (E));
      Finish ("os_check");
end Os_Check;
