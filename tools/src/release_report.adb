with Ada.Command_Line;
with Ada.Strings.Unbounded;
with Ada.Text_IO; use Ada.Text_IO;
with Books_Config;
with Fixtures;
with Jsonlib.Serializers;
with Project_Tools.Files; use Project_Tools.Files;
with Project_Tools.Processes; use Project_Tools.Processes;

procedure Release_Report is
   package U renames Ada.Strings.Unbounded;
   Validate : constant Boolean := Has_Argument ("--validate");
   Alr : constant String := Locate_Command ("alr");
   Fixture : constant String := "tests/fixtures/basic.epub";
   Base : constant String := "obj/package/books-" & Books_Config.Crate_Version & "-linux/";
   Failed : Boolean := False;
   First : Boolean := True;
   procedure Gate (ID, Status, Evidence : String; Code : Integer := -1) is
   begin
      if not First then
         Put_Line (",");
      end if;
      First := False;
      Failed := Failed or else Status /= "passed";
      Put ("    {""id"": """ & ID & """, ""required"": true, ""status"": """ & Status
           & """, ""evidence"": """ & Jsonlib.Serializers.Escape (Evidence) & """");
      if Code >= 0 then
         Put (", ""exit_code"":" & Code'Image);
      end if;
      Put ("}");
   end Gate;

   procedure Probe (ID, Dir, Program : String; Args : Argument_Vectors.Vector := No_Arguments;
                    Extended : Boolean := False) is
      Cmd : U.Unbounded_String := Argument (Dir & " $ " & (if Program = Alr then "alr" else Program));
      Log : constant String := "obj/" & ID & ".log";
      Child : Captured_Process;
   begin
      for A of Args loop
         U.Append (Cmd, " " & U.To_String (A));
      end loop;
      if Extended and then not Validate then
         Gate (ID, "unverified", "requires --validate for " & U.To_String (Cmd));
      elsif Program = "" or else not File_Exists
        ((if Program (Program'First) = '/' then Program else Dir & "/" & Program))
      then
         Gate (ID, "missing", U.To_String (Cmd));
      else
         Child := Capture (ID, Dir, Program, Args);
         Write_Text_File (Log, U.To_String (Child.Output));
         if Child.Status = 77 and then ID = "run_live_smoke" then
            Gate (ID, "skipped", "no window server for " & U.To_String (Cmd), Child.Status);
         else
            Gate (ID, (if Child.Status = 0 then "passed" else "failed"),
                  U.To_String (Cmd) & " > " & Log, Child.Status);
         end if;
      end if;
   exception
      when others => Gate (ID, "failed", "could not capture " & U.To_String (Cmd));
   end Probe;

   procedure Build (ID, Dir : String) is
   begin
      Probe (ID, Dir, Alr, Arguments ([Argument ("-n"), Argument ("build"),
             Argument ("--profiles=*=release")]), True);
   end Build;
begin
   Put_Line ("{""tool"": ""books release_report"", ""schema"": 1, ""platform"": """
             & Books_Config.Alire_Host_OS & "-" & Books_Config.Alire_Host_Arch & """, ""release_gates"": [");
   Gate ("run_fixture_validation",
         (if File_Exists (Fixture) and then Read_Raw_File (Fixture) = Fixtures.Build
          then "passed" else "failed"), Fixture);
   Probe ("development", ".", "./tools/bin/check_all", Extended => True);
   Probe ("coverage", ".", "./tools/bin/check_coverage", Extended => True);
   Probe ("flow", ".", Alr, Arguments ([Argument ("exec"), Argument ("--"), Argument ("gnatprove"),
          Argument ("-Pbooks_proof.gpr"), Argument ("--mode=flow"), Argument ("-u"), Argument ("books-limits.ads")]),
          True);
   Probe ("run_gnatprove", ".", Alr, Arguments ([Argument ("exec"), Argument ("--"), Argument ("gnatprove"),
          Argument ("-Pbooks_proof.gpr"), Argument ("--mode=prove"), Argument ("--level=1"),
          Argument ("--checks-as-errors=on"),
          Argument ("-u"), Argument ("books-limits.ads")]), True);
   Probe ("generate_docs", ".", Alr, Arguments ([Argument ("exec"), Argument ("--"), Argument ("gnatdoc"),
          Argument ("-Pbooks.gpr"), Argument ("--generate"), Argument ("public"), Argument ("-O"),
          Argument ("obj/books-api")]), True);
   Gate ("api_index", (if File_Exists ("obj/books-api/index.html") then "passed" else "missing"),
         "obj/books-api/index.html");
   Build ("build_full_graph_release", ".");
   Build ("build_tests_release", "tests");
   Build ("build_tools_release", "tools");
   Probe ("run_aunit_suite", "tests", "./bin/books_tests");
   Probe ("run_localization_coverage", ".", "./bin/books", Arguments ([Argument ("--headless-smoke")]));
   Probe ("run_integration_tests", ".", "./bin/books", Arguments ([Argument ("--check"), Argument (Fixture)]));
   Probe ("run_reader_commands", ".", "./bin/books", Arguments ([Argument ("--headless-smoke"), Argument (Fixture)]));
   Probe ("run_text_probe", ".", "./tools/bin/probe_text",
          Arguments ([Argument ("share/fonts/DejaVuSans.ttf"), Argument ("share/i18n")]));
   Probe ("prepare_package", ".", "./tools/bin/package_release", Extended => True);
   Probe ("verify_package", ".", "./tools/bin/package_release", Arguments ([Argument ("--check")]));
   Probe ("run_packaged_smoke_test", ".", Base & "bin/books",
          Arguments ([Argument ("--headless-gui"), Argument (Fixture)]));
   Probe ("run_live_smoke", ".", Base & "bin/books", Arguments ([Argument ("--live-smoke"), Argument (Fixture)]));
   Gate ("platform_accessibility", "unverified", "requires live screen reader checks");
   Gate ("file_association", "unverified", "requires opening through a live desktop association");
   New_Line;
   Put_Line ("  ], ""status"": """ & (if Failed then "failed" else "ready") & """}");
   if Has_Argument ("--check") and then Failed then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Release_Report;
