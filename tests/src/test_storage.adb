with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Files; use Books.Files;
with Books.Storage; use Books.Storage;
with Books.Pace;
with Books.Settings;
with Books.Statistics;
with Books.Styles;
with Books.Localization;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Books.Errors; use Books.Errors;
with Books.Sessions;
with Books.Locations;
with Books.Documents;
with Fixtures;
with Textrender;
with Jsonlib.Parsers;
with Jsonlib.Documents;
with Jsonlib.Errors;
with GNAT.OS_Lib;
with Hostkit.Fs;

procedure Test_Storage is
   use type Annotations.Vector;
   use type Books.Localization.Language;
   use type Books.Settings.Action, Books.Settings.Appearance, Books.Styles.Reader_Font;
   Root : constant String := "obj/state-" & Random_ID;
   File : constant String := Root & "/sample.epub";
   Copy : constant String := Root & "/copy.epub";
   Store : Owner;
   S, Other : Session;
   Font : Textrender.Renderer;
   Path : Unbounded_String;
   Note : constant String := "<b>hello</b> ""quote""" & ASCII.LF & "[]()";
   Initial : Unbounded_String;
   D : Jsonlib.Documents.Document;
   Error : Jsonlib.Errors.Error_Info;
   function Save_File return String is (To_String (Path));
   function Probe_Writer return Integer is
      package OS renames GNAT.OS_Lib;
      Arguments : OS.Argument_List := [new String'("--probe-writer"), new String'(Ada.Directories.Full_Name (Root))];
      Result : constant Integer := OS.Spawn (Hostkit.Fs.Own_Executable, Arguments);
   begin
      for Item of Arguments loop
         OS.Free (Item);
      end loop;
      return Result;
   end Probe_Writer;
   procedure Reject (From, Into : String) is
      Data : constant String := To_String (Initial);
      I : constant Positive := Ada.Strings.Fixed.Index (Data, From);
      Changed : constant String := Ada.Strings.Fixed.Replace_Slice (Data, I, I + From'Length - 1, Into);
   begin
      Assert (Write (Save_File, Changed, True), "inject malformed value");
      declare
         Got : constant Outcome := Load (Store, Other, Font);
      begin
         Assert (Got = Invalid and then not Other.Writable, "reject " & From & " " & Got'Image & Other.Writable'Image);
      end;
   end Reject;
begin
   Assert (Acquire (Store, Root), "lock");
   --  As in Files, another Books may use the folder at the same time.
   Assert (Probe_Writer = 0, "a second process can use the folder too");
   declare
      C, D : Books.Settings.Config;
   begin
      Assert (Books.Settings.Load (Store, C), "fresh settings");
      for I in 1 .. 21 loop
         Books.Settings.Remember (C, Root & "/sample" & I'Image);
      end loop;
      Books.Settings.Remember (C, Root & "/sample 2");
      C.Width := 990;
      C.Locale := Books.Localization.German;
      C.Bindings (3) := Books.Settings.Contents;
      C.Mode := 2;
      C.Margin := 48;
      C.Column := 600;
      C.Base_Size := 22;
      C.Publisher := False;
      Assert (C.Look = Books.Settings.System_Look, "the host's appearance unless one is chosen");
      C.Look := Books.Settings.Sepia_Look;
      C.Font := (Name => To_Unbounded_String ("Serif Font"), Regular => To_Unbounded_String ("/fonts/r.ttf"),
                 Italic => To_Unbounded_String ("/fonts/i.ttf"), others => <>);
      C.Spacing := 160;
      C.Paragraphs := 0;
      C.Align := Books.Styles.Justified;
      C.Hyphenate := Books.Styles.Hyphenation_Off;
      Assert (Books.Settings."=" (C.Turns, Books.Settings.System_Turn), "page turns follow the system at first");
      C.Turns := Books.Settings.Instant_Turn;
      Assert (C.Reading_Speed = Books.Pace.Default_Speed, "the reading speed starts at the default");
      C.Reading_Speed := 333;
      Assert (C.Narration_Speed = 100 and then C.Narration_Volume = 100, "narration at its own speed and volume");
      C.Narration_Speed := 150;
      Assert (C.Voice_Speed = 100, "the system's voice at its own speed");
      C.Voice_Speed := 180;
      C.Narration_Volume := 40;
      Assert (not C.Skip_Pages and then not C.Skip_Notes and then not C.Skip_Sidebars and then not C.Skip_Tables,
              "a narration skips nothing at first");
      C.Skip_Notes := True;
      C.Skip_Tables := True;
      Assert (C.Catalogs.Is_Empty and then Ada.Strings.Fixed.Index (Books.Settings.Encode (C), "catalogs") = 0,
              "no catalogues added, none written");
      C.Catalogs.Append ("https://cat.example.org/opds/");
      C.Catalogs.Append ("http://library.example/feed.xml");
      Assert (Books.Settings.Save (Store, C) and then Books.Settings.Load (Store, D), "config round trip");
      Assert (Books.Settings.Paths."=" (D.Catalogs, C.Catalogs), "the catalogues added are kept, in order");
      declare
         Many : Books.Settings.Config := C;
         E : Books.Settings.Config;
      begin
         for I in 1 .. Books.Settings.Max_Catalogs - 2 loop
            Many.Catalogs.Append ("https://cat" & I'Image (2 .. I'Image'Last) & ".example/");
         end loop;
         Assert (Books.Settings.Save (Store, Many) and then Books.Settings.Load (Store, E)
                 and then Natural (E.Catalogs.Length) = Books.Settings.Max_Catalogs, "as many as may be added");
         Many.Catalogs.Append ("https://one-too-many.example/");
         Assert (Books.Settings.Save (Store, Many) and then Books.Settings.Load (Store, E)
                 and then Natural (E.Catalogs.Length) /= Books.Settings.Max_Catalogs + 1, "one more is refused");
         Assert (Books.Settings.Save (Store, C), "saved as it was");
      end;
      --  Merged as the other settings: the catalogues this Books changed
      --  win, else the other's.
      declare
         Base, Mine, Theirs : Books.Settings.Config;
      begin
         Theirs.Catalogs.Append ("https://theirs.example/");
         Assert (Books.Settings.Paths."=" (Books.Settings.Merged (Base, Mine, Theirs).Catalogs, Theirs.Catalogs),
                 "the other's catalogues when this Books changed none");
         Mine.Catalogs.Append ("https://mine.example/");
         Assert (Books.Settings.Paths."=" (Books.Settings.Merged (Base, Mine, Theirs).Catalogs, Mine.Catalogs),
                 "this Books' catalogues when it changed them");
      end;
      Assert (D.Skip_Notes and then D.Skip_Tables and then not D.Skip_Pages and then not D.Skip_Sidebars,
              "what a narration skips is kept");
      Assert (D.Reading_Speed = 333, "the reading speed learned is kept");
      Assert (D.Narration_Speed = 150 and then D.Narration_Volume = 40, "the narration's speed and volume are kept");
      Assert (D.Voice_Speed = 180, "the voice's speed is kept");
      declare
         Saved : constant String := To_String (Read (Root & "/settings.toml"));
         At_Speed : constant Natural := Ada.Strings.Fixed.Index (Saved, "narration_speed = 150");
         At_Volume : constant Natural := Ada.Strings.Fixed.Index (Saved, "narration_volume = 40");
         E : Books.Settings.Config;
      begin
         Assert (At_Speed > 0 and then At_Volume > 0 and then Write (Root & "/settings.toml",
                 Ada.Strings.Fixed.Replace_Slice
                   (Ada.Strings.Fixed.Replace_Slice (Saved, At_Volume, At_Volume + 20, "narration_volume = 999"),
                    At_Speed, At_Speed + 20, "narration_speed = 3"), True)
                 and then Books.Settings.Load (Store, E) and then E.Narration_Speed = 50
                 and then E.Narration_Volume = 100, "values outside their ranges are brought within them");
      end;
      --  A speed written outside those learned is brought within them.
      declare
         Saved : constant String := To_String (Read (Root & "/settings.toml"));
         At_Speed : constant Natural := Ada.Strings.Fixed.Index (Saved, "reading_speed = 333");
         E : Books.Settings.Config;
      begin
         Assert (At_Speed > 0 and then Write (Root & "/settings.toml",
                 Ada.Strings.Fixed.Replace_Slice (Saved, At_Speed, At_Speed + 18, "reading_speed = 99999"), True)
                 and then Books.Settings.Load (Store, E) and then E.Reading_Speed = Books.Pace.Speed'Last,
                 "a speed too high is the highest");
         Assert (Write (Root & "/settings.toml",
                 Ada.Strings.Fixed.Replace_Slice (Saved, At_Speed, At_Speed + 18, "reading_speed = 1"), True)
                 and then Books.Settings.Load (Store, E) and then E.Reading_Speed = Books.Pace.Speed'First,
                 "and one too low the lowest");
         Assert (Books.Settings.Save (Store, C) and then Books.Settings.Load (Store, D), "saved again");
      end;
      Assert (D.Look = Books.Settings.Sepia_Look and then D.Font = C.Font and then D.Spacing = 160
              and then D.Paragraphs = 0 and then Books.Styles."=" (D.Align, Books.Styles.Justified)
              and then Books.Styles."=" (D.Hyphenate, Books.Styles.Hyphenation_Off)
              and then Books.Settings."=" (D.Turns, Books.Settings.Instant_Turn),
              "the appearance and the reader's text settings");
      Assert (Index (Read (Root & "/settings.toml"), "theme = ""THEME_LIGHT""") > 0,
              "a Books before the choice of appearance reads the theme it draws as");
      Assert (D.Recent.Last_Index = 20 and then D.Width = 990 and then D.Recent.First_Element = C.Recent.First_Element,
              "settings values");
      D.Recent.Clear;
      Assert (D.Mode = 2 and then D.Margin = 48 and then D.Column = 600 and then D.Base_Size = 22
              and then not D.Publisher, "reading defaults");
      Assert (Books.Settings.Save (Store, D) and then Books.Settings.Save (Store, D), "clear recent");
      --  Settings saved before the choice of appearance: the theme they had.
      declare
         Old : constant String := To_String (Read (Root & "/settings.toml"));
         At_Look : constant Natural := Ada.Strings.Fixed.Index (Old, "appearance = ");
         Line_End : constant Natural := Ada.Strings.Fixed.Index (Old, "" & ASCII.LF, At_Look);
         Older : constant String := Old (Old'First .. At_Look - 1) & Old (Line_End + 1 .. Old'Last);
         Theme : constant Natural := Ada.Strings.Fixed.Index (Older, "THEME_LIGHT");
         E : Books.Settings.Config;
      begin
         Assert (At_Look > 0 and then Theme > 0
                 and then Write (Root & "/settings.toml",
                                 Ada.Strings.Fixed.Replace_Slice (Older, Theme, Theme + 10, "THEME_DARK"), True),
                 "older settings");
         Assert (Books.Settings.Load (Store, E) and then E.Look = Books.Settings.Dark_Look
                 and then not E.Recovered, "a saved theme is the appearance");
         Assert (Books.Settings.Save (Store, D), "and saved again");
      end;
      Assert (Index (Read (Root & "/settings.toml.bak"), "sample") = 0, "forget backup paths");
      Assert (Write (Root & "/settings.toml", "schema = [", True), "truncate config");
      Assert (Books.Settings.Load (Store, C) and then C.Recovered and then C.Recent.Is_Empty
              and then C.Locale = D.Locale and then C.Width = 990 and then C.Bindings (3) = Books.Settings.Contents,
              "restore last safe settings");
      Books.Localization.Select_Language (C.Locale);
      Assert (Books.Localization.Text ("tool.OPEN_FILE") /= "Open", "German locale override");
      Books.Localization.Select_Language (Books.Localization.English);
      Assert (Books.Localization.Text ("tool.OPEN_FILE") = "Open", "English locale override");
      --  Every language Files speaks, each in its own words, its plurals
      --  in the forms CLDR gives it.
      Assert (Books.Localization.Complete, "every language has every text");
      for L in Books.Localization.Danish .. Books.Localization.Language'Last loop
         Books.Localization.Select_Language (L);
         Assert (Books.Localization.Locale_Code = Books.Localization.Tag (L)
                 and then Books.Localization.Text ("menu.QUIT") /= "Quit    Ctrl+Q"
                 and then Books.Localization.Text ("menu.QUIT") /= "menu.QUIT", "translated: " & L'Image);
      end loop;
      declare
         function Streak (L : Books.Localization.Language; Count : String) return String is
         begin
            Books.Localization.Select_Language (L);
            return Books.Localization.Text ("stats.streak", "count", Count);
         end Streak;
         use Books.Localization;
      begin
         Assert (Streak (Arabic, "0") /= Streak (Arabic, "1") and then Streak (Arabic, "1") /= Streak (Arabic, "2")
                 and then Streak (Arabic, "3") /= Streak (Arabic, "2")
                 and then Streak (Arabic, "11") /= Streak (Arabic, "3")
                 and then Streak (Arabic, "100") /= Streak (Arabic, "11"), "Arabic's six plural forms");
         Assert (Streak (Hebrew, "1") /= Streak (Hebrew, "2") and then Streak (Hebrew, "2") /= Streak (Hebrew, "5")
                 and then Ada.Strings.Fixed.Index (Streak (Hebrew, "5"), "5") > 0, "Hebrew's dual");
         Assert (Streak (French, "1") = "1 jour d'affil" & Character'Val (16#C3#) & Character'Val (16#A9#) & "e"
                 and then Streak (French, "0")
                   = "0 jour d'affil" & Character'Val (16#C3#) & Character'Val (16#A9#) & "e",
                 "French counts 0 as one");
         Assert (Streak (Finnish, "1") /= Streak (Finnish, "2"), "Finnish");
      end;
      Books.Localization.Select_Language (Books.Localization.English);
      Books.Localization.Select_Language (Books.Localization.Automatic);
      Assert (Write (Root & "/settings.toml", "schema = 2", True), "future settings");
      Assert (not Books.Settings.Load (Store, C) and then not Books.Settings.Save (Store, C)
              and then not Books.Settings.Save (Store, D), "protect unknown settings");
   end;
   Assert (Books.Rendering.Initialize (Font), "font");
   Fixtures.Write (File, Fixtures.Build);
   Fixtures.Write (Copy, Fixtures.Build);
   Open (S, File, Font, 150, 45);
   Assert (Load (Store, S, Font) = Absent, "fresh");
   S.Reading_Speed := 321;
   Path := To_Unbounded_String (Folder (Store) & Key (S.Pub.ID) & ".json");
   Annotate (S, "", Gold);
   Assert (S.Notice = No_Selection, "empty selection");
   Annotate (S, [1 .. 4097 => 'a'], Gold, True);
   Assert (S.Notice = Too_Large, "note limit");
   Edit (S, 5, "invalid", Purple);
   Assert (S.Notice = Save_Error, "invalid index");
   Execute (S, Font, Larger);
   Execute (S, Font, Last);
   Execute (S, Font, Bookmark);
   S.Selection_Start := 4;
   S.Selection_End := 9;
   Annotate (S, "old", Green);
   Edit (S, 2, Note, Blue);
   Assert (S.Marks (2).Quote = "Hello" and then S.Marks (2).Note = Note, "note");
   declare
      Pending : Pending_Save := Capture (S);
      Original : constant Annotations.Vector := S.Marks;
   begin
      S.Marks.Clear;
      Assert (Commit (Store, Pending) = Saved and then Index (Read (Save_File), "Hello") > 0,
              "snapshot owns immutable marks");
      S.Marks := Original;
   end;
   Assert (Save (Store, S) = Saved and then Save (Store, S) = Saved, "atomic save");
   Initial := Read (Save_File);
   Assert (Index (Initial, """reading_speed"":321") > 0, "the book's speed is saved");
   Open (Other, Copy, Font, 150, 45);
   Reject ("""schema"":1", """schema"":0");
   Reject ("""size"":20", """size"":false");
   Reject ("""size"":20", """size"":100");
   Reject ("""spine"":1", """spine"":99");
   Reject ("""prefix"":""", """prefix"":""123456789012345678901234567890123");
   Reject ("""suffix"":""", """suffix"":""no match");
   Reject ("""annotations"":[", """annotations"":[null,");
   --  State saved before locations kept their text offsets still loads.
   declare
      Older : Unbounded_String := Initial;
      I, J : Natural;
   begin
      Assert (Index (Older, """text_offset"":") /= 0, "text offsets are saved");
      loop
         I := Index (Older, """text_offset"":");
         exit when I = 0;
         J := I + 14;
         while Element (Older, J) in '0' .. '9' loop
            J := J + 1;
         end loop;
         Delete (Older, I, (if Element (Older, J) = ',' then J else J - 1));
      end loop;
      Assert (Index (Older, """cfi"":") /= 0, "CFIs are saved");
      loop
         I := Index (Older, """cfi"":");
         exit when I = 0;
         J := Index (Older, """,", I + 7);
         Delete (Older, I, J + 1);
      end loop;
      Assert (Write (Save_File, To_String (Older), True), "older state");
      Assert (Load (Store, Other, Font) = Saved and then not Other.Marks.Is_Empty
              and then (for all M of Other.Marks => M.Resolved and then M.First.Text_Offset < 0
                                                    and then Length (M.First.Local_CFI) > 0),
              "older state loads, its marks resolved");
   end;
   Assert (Write (Save_File, To_String (Initial), True), "restore clean state");
   Assert (Load (Store, Other, Font) = Saved and then Other.Page = S.Page and then Other.Options.Base_Size = 20
           and then Other.Marks = S.Marks and then Other.Reading_Speed = 321, "copy same bytes");
   declare
      Changed : constant String := To_String (Initial);
      At_Speed : constant Natural := Index (Initial, """reading_speed"":321");
   begin
      --  A speed out of range is not this book's.
      Assert (Write (Save_File, Changed (Changed'First .. At_Speed + 15) & "9"
                     & Changed (At_Speed + 19 .. Changed'Last),
                     True), "a speed out of range");
      Assert (Load (Store, Other, Font) = Saved and then Other.Reading_Speed = 0, "speed out of range ignored");
      Assert (Write (Save_File, To_String (Initial), True), "restore clean state again");
   end;
   Other.Marks (2).Limit.Suffix := To_Unbounded_String ("lost");
   Resolve_Marks (Other);
   Assert (not Other.Marks (2).Resolved, "unresolved limit suppresses entire highlight");
   Other.Marks (2).Limit := S.Marks (2).Limit;
   Other.Marks (2).First.Offset := 0;
   Resolve_Marks (Other);
   Assert (Other.Marks = S.Marks, "repair unique highlight context");
   Remove (Other, 1);
   Assert (Save (Store, Other) = Saved and then Read (Save_File & ".bak") = Initial, "backup");
   Assert (Write (Save_File, "{", True), "truncate");
   Assert (Load (Store, Other, Font) = Recovered and then Read (Save_File) = Initial, "recover");
   Other.Marks.Clear;
   Assert (Save (Store, Other, Reset => True) = Saved and then Read (Save_File & ".bak") = Read (Save_File),
           "clear marks from recovery snapshot");
   Assert (Write (Save_File, "{""schema"":99}", True), "seed future");
   Assert (Load (Store, Other, Font) = Newer_Schema and then Save (Store, Other) = Unavailable, "future");
   Assert (Save (Store, S) = Newer_Schema and then Read (Save_File) = "{""schema"":99}", "safe write");
   Assert (Export (S, Root & "/notes.json", False), "json");
   Jsonlib.Parsers.Parse (To_String (Read (Root & "/notes.json")), D, Error);
   Assert (not Jsonlib.Errors.Failed (Error), "parse export");
   Assert (Index (Read (Root & "/notes.json"), """epubcfi"":""epubcfi(/6/2[c]!/4/") /= 0,
           "the export gives each mark's EPUB CFI");
   Assert (Export (S, Root & "/notes.md", True) and then not Export (S, Root & "/notes.md", True)
           and then Index (Read (Root & "/notes.md"), "\<b\>") /= 0, "escaped markdown and refusal");
   Assert (Index (Read (Root & "/notes.md"), "`epubcfi(/6/2[c]!/4/") /= 0, "and the Markdown export");
   Assert (not Export (S, File, True, True) and then Read (File) = Fixtures.Build, "preserve source");
   Fixtures.Write (Copy, Fixtures.Build (Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'>"
                   & "<body><p>changed</p></body></html>"));
   Open (Other, Copy, Font, 150, 45);
   Assert (Load (Store, Other, Font) = Absent and then Other.Marks.Is_Empty, "changed identity");
   declare
      A : constant Books.Locations.Anchor := Books.Locations.Capture (S.Doc, 4);
      Doc : Books.Documents.Chapter := S.Doc;
   begin
      Doc.Visible := "xx" & S.Doc.Visible;
      Assert (Books.Locations.Resolve (Doc, A) = 6, "unique quote");
      Doc.Visible := Doc.Visible & S.Doc.Visible;
      Assert (Books.Locations.Resolve (Doc, A) = -1, "ambiguous");
   end;
   declare
      Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, "<spine>");
      OPF : constant String := Ada.Strings.Fixed.Replace_Slice
        (Fixtures.OPF, Start, Start + 6, "<spine><itemref idref='c'/><itemref idref='c' linear='no'/>");
      Name : constant String := Root & "/multi.epub";
      Word : constant String := "abcd";
      Both : constant String := Word & ASCII.LF & Word;
   begin
      Fixtures.Write (Name, Fixtures.Build (Package_XML => OPF, Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>abcd</p></body></html>"));
      Open (S, Name, Font, 400, 300);
      declare
         Origin : constant Drag_Origin := (S.Doc.Occurrence, 1, 2);
      begin
         Drag_Page (S, Font, Origin, True);
         Drag_To (S, Origin, S.Flow.Items (2).X + 1.0, 1.0, 1);
         Assert (Selected_Text (S) = "bcd" & ASCII.LF & "ab", "wheel drag crosses non-linear chapter");
         Drag_Page (S, Font, Origin, False);
         Drag_To (S, Origin, 1.0, 1.0, 1);
         Assert (Selected_Text (S) = "ab" and then S.Completed.Is_Empty, "pointer returns past anchor");
         Clear_Selection (S);
      end;
      Extend_Across (S, Font, True);
      Assert (Selected_Text (S) = "a", "ordinary cluster");
      Extend_Across (S, Font, True, Whole => True);
      Assert (Selected_Text (S) = Both, "forward selection skips nonlinear chapter");
      Annotate (S, "across", Green);
      Assert (S.Marks.First_Element.Quote = Both and then Covers (S, S.Marks.First_Element, 0, 1),
              "quote and trailing chapter highlight");
      Assert (Save (Store, S) = Saved, "save spanning note");
      Open (Other, Name, Font, 320, 220);
      Assert (Load (Store, Other, Font) = Saved and then Other.Marks = S.Marks, "spanning note restart");
      Jump_To (Other, Font, Other.Marks.First_Element.First);
      Assert (Covers (Other, Other.Marks.First_Element, 2, 4), "leading chapter highlight");
      Assert (Export (Other, Root & "/multi.md", True) and then Index (Read (Root & "/multi.md"), "( 3, 4)") > 0,
              "export both endpoints");
      Extend_Across (S, Font, False, Whole => True);
      Assert (Selected_Text (S) = Word, "retract across boundary");
      Extend_Across (S, Font, True);
      Assert (Selected_Text (S) = Word & ASCII.LF & "a", "one cluster across boundary");
      Extend_Across (S, Font, False);
      Extend_Across (S, Font, False);
      Assert (Selected_Text (S) = "abc", "reverse cursor crosses chapter boundary");
      Execute (S, Font, Next_Chapter);
      S.Selection_End := 4;
      S.Extending_Left := True;
      Extend_Across (S, Font, False, Whole => True);
      Assert (Selected_Text (S) = Both, "backward selection stays in logical order");
      Annotate (S, "backwards", Blue);
      Assert (S.Marks.Last_Element.Quote = Both, "reverse quote");
   end;
   --  The marks of a book's renditions are kept with their renditions.
   declare
      Book : constant String := Root & "/renditions.epub";
      R, Back : Session;
      Data : Unbounded_String;
   begin
      Fixtures.Write (Book, Fixtures.Renditions);
      Open (R, Book, Font, 1200, 100);
      Assert (Load (Store, R, Font) = Absent and then R.Pub.Rendition = 2, "wide: the second");
      Annotate (R, "in two", Green, Is_Bookmark => True);
      Resize (R, Font, 600, 100);
      Assert (R.Pub.Rendition = 1 and then R.Aside.Last_Index = 1, "the first, its mark aside");
      Execute (R, Font, Next);
      Annotate (R, "in one", Blue, Is_Bookmark => True);
      Assert (Save (Store, R) = Saved, "save both");
      Data := To_Unbounded_String (Snapshot (R));
      Assert (Ada.Strings.Fixed.Index (To_String (Data), """rendition"":""two.opf""") > 0
              and then Ada.Strings.Fixed.Index (To_String (Data), """rendition"":""book.opf""") > 0,
              "each mark names its rendition");
      --  Read back in the second: its mark is shown, the first's kept aside,
      --  and the position kept in the first is not looked for in it.
      Open (Back, Book, Font, 1200, 100);
      declare
         O : constant Outcome := Load (Store, Back, Font);
      begin
         Assert (O = Saved, "loads in the other rendition " & O'Image & " " & Back.Notice'Image);
      end;
      Assert (Back.Pub.Rendition = 2 and then Back.Marks.Last_Index = 1 and then Back.Marks (1).Note = "in two"
              and then Back.Aside.Last_Index = 1 and then Back.Aside (1).Note = "in one"
              and then To_String (Back.Aside (1).Rendition) = "book.opf", "marks by rendition");
      Assert (Back.Page = 1, "a position of another rendition is not looked for");
      Resize (Back, Font, 600, 100);
      Assert (Back.Marks.Last_Index = 1 and then Back.Marks (1).Note = "in one"
              and then Back.Aside (1).Note = "in two", "switched back");
      --  Read back in the first: at the position kept there.
      Open (Back, Book, Font, 600, 100);
      Assert (Load (Store, Back, Font) = Saved and then Back.Page = R.Page and then Back.Page > 1,
              "the position kept in its rendition" & Back.Page'Image);
      Assert (Export (Back, Root & "/marks.md", Markdown => True), "export");
      Assert (Ada.Strings.Fixed.Index (To_String (Read (Root & "/marks.md", 65_536)), "in two") > 0,
              "the export holds the marks set aside");
   end;
   --  Two Books using one folder, as Files does: each save takes in what
   --  the other saved since.
   declare
      use Books.Settings;
      Shared : constant String := Ada.Directories.Full_Name (Root & "/shared");
      First, Second : Owner;
      A, B : Session;
      C1, C2, C3 : Config;
      L1, L2, L3 : Books.Statistics.Log;
      Held : Hold;
      Book_Key : constant String := [1 .. 64 => 'a'];
      Other_Key : constant String := [1 .. 64 => 'b'];
      --  As Remember keeps them: full names, with this system's separators.
      One : constant String := Ada.Directories.Full_Name (Shared & "/one.epub");
      Two : constant String := Ada.Directories.Full_Name (Shared & "/two.epub");
      function Notes (Of_Session : Session) return String is
         Result : Unbounded_String;
      begin
         for M of Of_Session.Marks loop
            Append (Result, M.Note & ";");
         end loop;
         return To_String (Result);
      end Notes;
   begin
      Assert (Acquire (First, Shared) and then Acquire (Second, Shared), "both use the folder");
      --  Settings: each keeps what it changed and takes in the other's.
      Assert (Load (First, C1) and then Load (Second, C2), "both read the settings");
      C1.Look := Dark_Look;
      Remember (C1, One);
      Assert (Save (First, C1), "the first saves");
      C2.Margin := 50;
      Remember (C2, Two);
      Assert (Save (Second, C2) and then C2.Look = Dark_Look and then C2.Margin = 50, "the first's look taken in");
      Assert (C2.Recent.Last_Index = 2 and then C2.Recent (1) = Two
              and then C2.Recent (2) = One, "recent books merged");
      Assert (Load (First, C3) and then C3.Look = Dark_Look and then C3.Margin = 50, "both kept");
      --  The first saves again: what the second did stays; it forgets a book.
      C1.Bindings (2) := Contents;
      C1.Recent.Delete_First;
      Assert (Save (First, C1) and then C1.Margin = 50 and then C1.Bindings (2) = Contents
              and then C1.Recent.Last_Index = 1 and then C1.Recent (1) = Two,
              "a book forgotten stays forgotten" & C1.Recent.Last_Index'Image);
      Assert (Merged (C3, C3, C1).Margin = 50, "nothing changed, theirs");
      --  Every setting this one changed keeps its value.
      declare
         Base, Mine, Theirs, Result : Config;
      begin
         Mine.Width := 1200;
         Mine.Look := Sepia_Look;
         Mine.Font.Regular := To_Unbounded_String ("/fonts/a.ttf");
         Mine.Spacing := 150;
         Mine.Paragraphs := 4;
         Mine.Align := Books.Styles.Justified;
         Mine.Hyphenate := Books.Styles.Hyphenation_On;
         Mine.Turns := Slide_Turn;
         Mine.Narration_Speed := 120;
         Mine.Voice_Speed := 130;
         Mine.Narration_Volume := 40;
         Mine.Skip_Sidebars := True;
         Theirs.Skip_Pages := True;
         Mine.Reading_Speed := 400;
         Mine.Mode := 2;
         Mine.Margin := 60;
         Mine.Column := 700;
         Mine.Base_Size := 24;
         Mine.Publisher := False;
         Mine.Locale := Books.Localization.French;
         Theirs.Margin := 20;
         Theirs.Bindings (1) := Find;
         Result := Merged (Base, Mine, Theirs);
         Assert (Result.Width = 1200 and then Result.Look = Sepia_Look and then Result.Font = Mine.Font
                 and then Result.Spacing = 150 and then Result.Paragraphs = 4
                 and then Books.Styles."=" (Result.Align, Books.Styles.Justified)
                 and then Books.Styles."=" (Result.Hyphenate, Books.Styles.Hyphenation_On)
                 and then Result.Turns = Slide_Turn and then Result.Narration_Speed = 120
                 and then Result.Voice_Speed = 130 and then Result.Narration_Volume = 40
                 and then Result.Skip_Sidebars and then Result.Skip_Pages
                 and then Result.Reading_Speed = 400 and then Result.Mode = 2 and then Result.Margin = 60
                 and then Result.Column = 700 and then Result.Base_Size = 24 and then not Result.Publisher
                 and then Result.Locale = Books.Localization.French and then Result.Bindings (1) = Find,
                 "each changed setting is this one's, the others the other's");
      end;
      --  Statistics: what each counted is added.
      Assert (Books.Statistics.Load (First, L1) and then Books.Statistics.Load (Second, L2), "both read statistics");
      Books.Statistics.Add (L1, Book_Key, 20_000, 60);
      Books.Statistics.Finish (L1, Book_Key, 20_000);
      Assert (Books.Statistics.Save (First, L1), "the first counts");
      Books.Statistics.Add (L2, Book_Key, 20_000, 30);
      Books.Statistics.Add (L2, Other_Key, 20_001, 5);
      Assert (Books.Statistics.Save (Second, L2) and then Books.Statistics.Total (L2) = 95
              and then Books.Statistics.Book (L2, Book_Key).Seconds = 90
              and then Books.Statistics.Book (L2, Book_Key).Finished = 20_000, "the first's time added");
      --  Nothing more counted here: the other's left as they are.
      declare
         Same : constant Books.Statistics.Log := Books.Statistics.Merge (L2, L2, L3);
      begin
         Assert (Books.Statistics.Total (Same) = Books.Statistics.Total (L3), "nothing counted, theirs");
      end;
      declare
         Full, Base_Log, Mine_Log : Books.Statistics.Log;
      begin
         Books.Statistics.Add (Full, Book_Key, 20_002, Books.Statistics.Max_Seconds - 10);
         Books.Statistics.Add (Mine_Log, Book_Key, 20_002, 100);
         Assert (Books.Statistics.Between (Books.Statistics.Merge (Base_Log, Mine_Log, Full), 20_002, 20_002)
                 = Books.Statistics.Max_Seconds, "a day holds no more");
      end;
      Books.Statistics.Add (L1, Book_Key, 20_001, 10);
      Assert (Books.Statistics.Save (First, L1) and then Books.Statistics.Load (Second, L3)
              and then Books.Statistics.Total (L3) = 105 and then Books.Statistics.Book (L3, Book_Key).Seconds = 100
              and then Books.Statistics.Book (L3, Book_Key).Last = 20_001, "counted once each");
      --  A book's notes: each one's are kept, a note deleted goes.
      Open (A, File, Font, 150, 45);
      Open (B, File, Font, 150, 45);
      Assert (Load (First, A, Font) = Absent and then Load (Second, B, Font) = Absent, "both open the book");
      A.Selection_Start := 4;
      A.Selection_End := 9;
      Annotate (A, "from A", Green);
      Assert (Save (First, A) = Saved and then Notes (A) = "from A;", "the first's note");
      B.Selection_Start := 4;
      B.Selection_End := 9;
      Annotate (B, "from B", Blue);
      Assert (Save (Second, B) = Saved and then B.Marks.Last_Index = 2
              and then Ada.Strings.Fixed.Index (Notes (B), "from A;") > 0
              and then Ada.Strings.Fixed.Index (Notes (B), "from B;") > 0, "the first's note taken in: " & Notes (B));
      Remove (A, 1);
      Assert (Save (First, A) = Saved and then Notes (A) = "from B;", "a note deleted goes: " & Notes (A));
      Edit (B, (if B.Marks (1).Note = "from B" then 1 else 2), "B again", Purple);
      Assert (Save (Second, B) = Saved and then Notes (B) = "B again;", "edited, and the other's deletion kept");
      Edit (A, 1, "A edits it", Gold);
      Assert (Save (First, A) = Saved and then Notes (A) = "A edits it;", "edited on both: this one's");
      --  The lock: waited for, then given up.
      Assert (Lock (Shared & "/", Held), "the lock");
      declare
         Other_Hold : Hold;
      begin
         Assert (not Lock (Shared & "/", Other_Hold, Patience => 0.1), "a second waits, then gives up");
      end;
   end;
   Assert (not Acquire (Store, ""), "release");
   Assert (Probe_Writer = 0, "another process can acquire after release");
   Assert (Load (Store, Other, Font) = Unavailable, "no lock");
   begin
      Initial := Read (Save_File, 1);
      Assert (False, "read cap");
   exception
      when File_Error => null;
   end;
   Assert (not Write (Root & "/missing/path", "data"), "unwritable target");
   --  The session, as Files keeps its own: written, read back, taken once,
   --  with only the books still there, each tab with its history and what
   --  was selected.
   declare
      use Books.Sessions;
      Windows : Window_Vectors.Vector;
      One, Two : Saved_Window;
      Got : Window_Vectors.Vector;
      Full : Kept_Tab := Plain (File);
      Old : Kept_Tab := Plain (Root & "/old.epub");

      function Paths (Tabs : Tab_Vectors.Vector) return String is
         Result : Unbounded_String;
      begin
         for Each of Tabs loop
            Append (Result, Each.Path & ";");
         end loop;
         return To_String (Result);
      end Paths;

      function Same (A, B : Kept_Tab) return Boolean is
        (A.Path = B.Path and then Place_Vectors."=" (A.Back, B.Back) and then Place_Vectors."=" (A.Forward, B.Forward)
         and then A.Chapter = B.Chapter and then A.First = B.First and then A.Limit = B.Limit);
   begin
      Full.Back.Append (Place'(Chapter => 2, Offset => 10));
      Full.Back.Append (Place'(Chapter => 3, Offset => 0));
      Full.Forward.Append (Place'(Chapter => 4, Offset => 7));
      Full.Chapter := 3;
      Full.First := 5;
      Full.Limit := 9;
      Old.Back.Append (Place'(Chapter => 1, Offset => 1));
      One.Tabs.Append (Full);
      One.Tabs.Append (Plain (Root & "/gone.epub"));
      One.Tabs.Append (Plain (Copy));
      One.Active := 2;
      One.Closed.Append (Closed_Book'(Tab => Old, Place => 4));
      Two.Tabs.Append (Plain ("bad" & ASCII.LF & "name"));
      Two.Tabs.Append (Plain (Copy));
      Two.Active := 1;
      Windows.Append (One);
      Windows.Append (Two);
      Got := Parse (Text_Of (Windows));
      Assert (Got.Last_Index = 2 and then Paths (Got (1).Tabs) = Paths (One.Tabs) and then Got (1).Active = 2
              and then Got (1).Closed.Last_Index = 1 and then Got (1).Closed (1).Place = 4
              and then Got (1).Closed (1).Tab.Path = Root & "/old.epub", "a session read back");
      Assert (Same (Got (1).Tabs (1), Full) and then Same (Got (1).Closed (1).Tab, Old)
              and then Got (1).Tabs (3).Back.Is_Empty and then Got (1).Tabs (3).Chapter = 0,
              "each tab's history and selection read back");
      Assert (Got (2).Tabs.Last_Index = 1 and then Got (2).Tabs (1).Path = Copy and then Got (2).Active = 1,
              "a name with a line end left out, the one after it shown");
      Got := Parse ("tab=/a" & ASCII.LF & "active=9" & ASCII.LF & "junk" & ASCII.LF & "active=x" & ASCII.LF
                    & "closed=y:/b" & ASCII.LF & "closed=:/c" & ASCII.LF & "window" & ASCII.LF & "window");
      Assert (Got.Last_Index = 1 and then Got (1).Tabs.Last_Index = 1 and then Got (1).Active = 1
              and then Got (1).Closed.Is_Empty, "tabs before a window line, bad lines passed over, no empty window");
      Got := Parse ("back=1:2" & ASCII.LF & "window" & ASCII.LF & "tab=/a" & ASCII.LF & "back=x:1" & ASCII.LF
                    & "back=0:1" & ASCII.LF & "forward=2" & ASCII.LF & "back=3:" & ASCII.LF & "selected=1:5:5"
                    & ASCII.LF & "selected=1:9" & ASCII.LF & "selected=:1:2" & ASCII.LF & "selected=x:1:2"
                    & ASCII.LF & "back=5:6" & ASCII.LF & "closed=1:/b" & ASCII.LF & "forward=7:8" & ASCII.LF
                    & "selected=2:1:4");
      Assert (Got.Last_Index = 1 and then Got (1).Tabs (1).Back.Last_Index = 1
              and then Got (1).Tabs (1).Back (1) = Place'(Chapter => 5, Offset => 6)
              and then Got (1).Tabs (1).Forward.Is_Empty and then Got (1).Tabs (1).Chapter = 0
              and then Got (1).Closed (1).Tab.Forward.Last_Index = 1 and then Got (1).Closed (1).Tab.Chapter = 2
              and then Got (1).Closed (1).Tab.Limit = 4,
              "history before any tab, bad places and empty selections passed over");
      declare
         Many : Unbounded_String;
      begin
         for I in 1 .. Max_Windows + 2 loop
            Append (Many, "window" & ASCII.LF);
            for J in 1 .. Max_Tabs + 2 loop
               Append (Many, "tab=/t" & ASCII.LF);
               if J in 1 | Max_Tabs + 2 then
                  for H in 1 .. Max_History + 2 loop
                     Append (Many, "back=1:" & Natural'Image (H) (2 .. Natural'Image (H)'Last) & ASCII.LF);
                  end loop;
               end if;
            end loop;
            for J in 1 .. Max_Closed + 2 loop
               Append (Many, "closed=1:/c" & J'Image & ASCII.LF);
            end loop;
         end loop;
         Got := Parse (To_String (Many));
         Assert (Got.Last_Index = Max_Windows and then Got (1).Tabs.Last_Index = Max_Tabs
                 and then Got (1).Closed.Last_Index = Max_Closed
                 and then Got (1).Closed (Max_Closed).Tab.Path = "/c" & Natural'Image (Max_Closed + 2),
                 "held to the limits, the latest closed kept");
         Assert (Got (1).Tabs (1).Back.Last_Index = Max_History
                 and then Got (1).Tabs (1).Back (Max_History).Offset = Max_History + 2
                 and then Got (1).Tabs (Max_Tabs).Back.Is_Empty,
                 "a history held to its limit, the latest kept, and none for a tab past the limit");
      end;
      --  A session too large for its extras keeps the books, the open tabs'
      --  extras first, then the last closed.
      declare
         Big : Saved_Window;
         Heavy : Kept_Tab := Plain ("/h");
         Text : Unbounded_String;
      begin
         for J in 1 .. 14_000 loop
            Heavy.Back.Append (Place'(Chapter => 99_999, Offset => 99_999_999));
         end loop;
         Big.Tabs.Append (Heavy);
         Big.Tabs.Append (Heavy);
         Big.Closed.Append (Closed_Book'(Tab => Heavy, Place => 1));
         Big.Closed.Append (Closed_Book'(Tab => Heavy, Place => 2));
         Windows.Clear;
         Windows.Append (Big);
         Text := To_Unbounded_String (Text_Of (Windows));
         Assert (Length (Text) <= Max_Text and then Index (Text, "tab=/h") > 0
                 and then Index (Text, "closed=2:/h") > 0, "every book kept within the size");
         Got := Parse (To_String (Text));
         Assert (not Got (1).Tabs (1).Back.Is_Empty and then not Got (1).Tabs (2).Back.Is_Empty
                 and then Got (1).Closed (1).Tab.Back.Is_Empty and then not Got (1).Closed (2).Tab.Back.Is_Empty,
                 "the open tabs' history kept first, then the last closed one's");
         Windows.Clear;
         Windows.Append (One);
         Windows.Append (Two);
      end;
      Save (Root, Windows);
      Assert (Ada.Directories.Exists (Path_For (Root)), "a session kept");
      Got := Take (Root);
      Assert (not Ada.Directories.Exists (Path_For (Root)), "taken once");
      Assert (Got.Last_Index = 2 and then Got (1).Tabs.Last_Index = 2 and then Got (1).Tabs (2).Path = Copy
              and then Got (1).Active = 1 and then Got (1).Closed.Last_Index = 1 and then Same (Got (1).Tabs (1), Full),
              "a book gone left out, its shown tab giving way to the first");
      Assert (Take (Root).Is_Empty and then Take ("").Is_Empty and then Path_For ("") = "", "nothing left");
      Two.Tabs.Clear;
      Two.Tabs.Append (Plain (Root & "/gone.epub"));
      Windows.Replace_Element (2, Two);
      Save (Root, Windows);
      Assert (Take (Root).Last_Index = 1, "a window with no book there left out");
      Save ("", Windows);
      Save (Root & "/missing/folder", Windows);
   end;
   Ada.Directories.Delete_Tree (Root);
end Test_Storage;
