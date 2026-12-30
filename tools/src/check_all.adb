with Project_Tools.Files;
with Fixtures;
with Project_Tools.Processes; use Project_Tools.Processes;
procedure Check_All is
begin
   Run ("build Books", ".", Locate_Command ("alr"), Arguments ([Argument ("-n"), Argument ("build")]));
   Run ("build tests", "tests", Locate_Command ("alr"), Arguments ([Argument ("-n"), Argument ("build")]));
   Run ("AUnit", "tests", "./bin/books_tests", No_Arguments);
   --  The tests again with every crate optimized, as a release is built,
   --  then back to the development build.
   Run ("build tests (release)", "tests", Locate_Command ("alr"),
        Arguments ([Argument ("-n"), Argument ("build"), Argument ("--profiles=*=release")]));
   Run ("AUnit (release)", "tests", "./bin/books_tests", No_Arguments);
   Run ("build tests again", "tests", Locate_Command ("alr"),
        Arguments ([Argument ("-n"), Argument ("build"), Argument ("--profiles=*=development")]));
   Run ("headless", ".", "./bin/books", Arguments ([Argument ("--headless-smoke")]));
   Run ("version", ".", "./bin/books", Arguments ([Argument ("--version")]));
   Run ("empty", ".", "./bin/books", Arguments ([Argument ("--headless-gui")]));
   Run ("render", ".", "./bin/books",
        Arguments ([Argument ("--headless-gui"), Argument ("tests/fixtures/basic.epub")]));
   Run ("commands", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/fixtures/basic.epub")]));
   --  A narrated book, written by the tests: its narration played from
   --  clip to clip (silence), or refused where there is no sound output.
   Run ("narration", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/obj/narrated.epub")]));
   --  A book with a picture, written by the tests: opened in the viewer.
   Run ("picture", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/obj/picture.epub")]));
   --  A book with videos, written by the tests: one played in place,
   --  paused and stopped.
   Run ("video", ".", "./bin/books",
        Arguments ([Argument ("--headless-smoke"), Argument ("tests/obj/video.epub")]));
   Run ("open at a CFI", ".", "./bin/books",
        Arguments ([Argument ("--headless-gui"),
                    Argument ("tests/fixtures/basic.epub#epubcfi(/6/2[c]!/4/2[one]/1:1)")]));
   if Project_Tools.Files.Read_Raw_File ("tests/fixtures/basic.epub") /= Fixtures.Build then
      raise Program_Error with "stale fixture";
   end if;
   Run ("package", ".", "./bin/books", Arguments ([Argument ("--check"), Argument ("tests/fixtures/basic.epub")]));
end Check_All;
