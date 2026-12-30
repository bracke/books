with Ada.Directories; use Ada.Directories;
with Ada.Environment_Variables;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Project_Tools.Files;
with Project_Tools.Gcov; use Project_Tools.Gcov;
with Project_Tools.Processes; use Project_Tools.Processes;

procedure Check_Coverage is
   Dir : constant String := "obj/development";
   Alr : constant String := Locate_Command ("alr");
   Args : Argument_Vectors.Vector := Arguments
     ([Argument ("exec"), Argument ("--"), Argument ("gcov"), Argument ("-n")]);
   Output : Unbounded_String;
   Errors : Natural := 0;

   procedure Reset (Item : Directory_Entry_Type) is
   begin
      Delete_File (Full_Name (Item));
   end Reset;

   procedure Include (Item : Directory_Entry_Type) is
      Base : constant String := Base_Name (Simple_Name (Item));
      Note : constant String := Dir & "/" & Base & ".gcno";
   begin
      if Extension (Simple_Name (Item)) = "adb" or else not Exists ("src/" & Base & ".adb") then
         Project_Tools.Files.Require_File (Note, "missing instrumentation");
         Args.Append (Argument (Note));
      end if;
   end Include;
begin
   Ada.Environment_Variables.Set ("LC_ALL", "C");
   Ada.Environment_Variables.Set ("BOOKS_COVERAGE", "on");
   if Exists (Dir) then
      Search (Dir, "books*.gcda", [Ordinary_File => True, others => False], Reset'Access);
      Search (Dir, "b__books*.gcda", [Ordinary_File => True, others => False], Reset'Access);
   end if;
   Run ("instrument", ".", Alr, Arguments ([Argument ("-n"), Argument ("build")]));
   Run ("test", "tests", Alr, Arguments ([Argument ("-n"), Argument ("run"), Argument ("books_tests")]));
   Run ("catalogue", ".", "./bin/books", Arguments ([Argument ("--headless-smoke")]));
   Run ("render", ".", "./bin/books",
        Arguments ([Argument ("--headless-gui"), Argument ("tests/fixtures/basic.epub")]));
   Run ("commands", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/fixtures/basic.epub")]));
   --  The books the tests leave: a narrated one, one with a picture and
   --  one with videos.
   Run ("narration", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/obj/narrated.epub")]));
   Run ("picture", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/obj/picture.epub")]));
   Run ("video", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/obj/video.epub")]));
   Run ("help", ".", "./bin/books", Arguments ([Argument ("--help")]));
   Run ("version", ".", "./bin/books", Arguments ([Argument ("--version")]));
   Run ("empty", ".", "./bin/books", Arguments ([Argument ("--headless-gui")]));
   Run ("fixture", ".", "./bin/books", Arguments ([Argument ("--check"), Argument ("tests/fixtures/basic.epub")]));
   if Run_Status ("missing input", ".", "./bin/books", Arguments ([Argument ("--check"), Argument ("obj/absent")])) /= 1
   then
      raise Program_Error with "wrong failure status";
   end if;
   Search ("src", "*.ad?", [Ordinary_File => True, others => False], Include'Access);
   Run ("measure", ".", Alr, Args, Output);
   Project_Tools.Files.Write_Text_File ("obj/coverage-units.txt", Ada.Strings.Unbounded.To_String (Output));
   declare
      --  gcov ends with an unlabelled aggregate across all files, including GNAT generics.
      --  Only the preceding per-file records belong in the source-prefix calculation.
      Footer : constant Positive := Ada.Strings.Unbounded.Index
        (Output, ASCII.LF & "Lines executed:", Ada.Strings.Backward);
      Data : constant Coverage_Summary := Parse_Lines_Executed_Output
        (Ada.Strings.Unbounded.Slice (Output, 1, Footer), Current_Directory & "/src/");
   begin
      Ada.Text_IO.Put_Line (Percent_Image (Data) & Covered_Lines (Data)'Image & " /" & Total_Lines (Data)'Image);
      Require_Minimum_Line_Coverage (Errors, Data, 9_000, 1);
   end;
end Check_Coverage;
