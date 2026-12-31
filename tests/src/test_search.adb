with Books.Limits;
with Books.Localization;
with Books.Budgets;
with Test_CFI;
with Books.Locations;
with Books.Styles;
with Books.Documents;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Books.Containers;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Jobs;
with Books.Errors; use Books.Errors;
with Books.Reader;
with Books.Rendering;
with Books.Search; use Books.Search;
with Books.Types;
with Fixtures;
with Guikit.Utf8;
with Guikit.Vulkan;
with Textrender;

procedure Test_Search is
   use type Books.Types.Occurrence_ID;
   Token : Books.Jobs.Cancellation;
   Hit, Wrap : Span;
   Status : Code;
   File : constant String := "obj/search.epub";
   Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, "<spine>");
   OPF : constant String := Ada.Strings.Fixed.Replace_Slice
     (Fixtures.OPF, Start, Start + 6, "<spine><itemref idref='c'/><itemref idref='c' linear='no'/>");
   Font : Textrender.Renderer;
   S : aliased Books.Reader.Session;
   function UTF (C : Natural) return String renames Guikit.Utf8.Encode;
   Sample : constant String := "e" & UTF (16#301#) & "cole" & ASCII.LF & "Stra" & UTF (16#DF#) & "e";
begin
   Assert (Books.Rendering.Initialize (Font), "font");
   Scan (Sample, UTF (16#C9#) & "COLE", 0, False, Token, Hit, Wrap, Status);
   Assert (Status = OK and then Hit = (0, 7), "composed query, decomposed content");
   Scan (Sample, "ecole", 0, False, Token, Hit, Wrap, Status, (False, False, others => <>));
   Assert (Hit = (0, 7), "ignore accents");
   Scan (Sample, "STRASSE", 0, False, Token, Hit, Wrap, Status);
   Assert (Hit = (8, Sample'Length), "case expansion");
   Scan (Sample, "STRASSE", 0, False, Token, Hit, Wrap, Status, (True, True, others => <>));
   Assert (Hit = (0, 0), "match case");
   Scan (Sample, "le" & ASCII.LF & "ST", 0, True, Token, Hit, Wrap, Status);
   Assert (Hit = (0, 0) and then Wrap = (5, 10), "backward wrap over newline");
   Scan ("ababababac", "ababac", 0, False, Token, Hit, Wrap, Status);
   Assert (Hit = (4, 10), "overlapping prefix");
   Scan ("sample", "", 0, False, Token, Hit, Wrap, Status);
   Assert (Status = OK and then Hit = (0, 0), "empty");
   Scan ("sample", [1 .. 4097 => 'a'], 0, False, Token, Hit, Wrap, Status);
   Assert (Status = Too_Large, "query limit");
   --  Whole words: a match between characters that are no letters or
   --  digits, the text's ends and Books' own NUL bytes counting so.
   declare
      Whole : constant Options := (Whole_Word => True, others => <>);
      Pattern : constant Options := (Regular => True, others => <>);
      Found : Natural := 0;
      procedure Count (Value : Span) is
         pragma Unreferenced (Value);
      begin
         Found := Found + 1;
      end Count;
   begin
      Scan ("cat concat cat", "cat", 1, False, Token, Hit, Wrap, Status, Whole);
      Assert (Status = OK and then Hit = (11, 14) and then Wrap = (0, 3), "whole words pass over concat");
      Scan ("concatenate", "cat", 0, False, Token, Hit, Wrap, Status, Whole);
      Assert (Hit = (0, 0) and then Wrap = (0, 0), "none inside a word");
      Scan ("x" & ASCII.NUL & "cat" & ASCII.NUL, "cat", 0, False, Token, Hit, Wrap, Status, Whole);
      Assert (Hit = (2, 5), "NUL parts words");
      Scan (UTF (16#E9#) & "cat cat" & UTF (16#E9#) & " cat", "cat", 0, False, Token, Hit, Wrap, Status, Whole);
      Assert (Hit = (12, 15), "a letter outside ASCII goes on with the word");
      --  Regular expressions, case folded unless asked, in UTF-8.
      Scan ("Chapter 12, chapter 7", "chapter [0-9]+", 0, False, Token, Hit, Wrap, Status, Pattern);
      Assert (Status = OK and then Hit = (0, 10), "a pattern " & Status'Image & Hit.First'Image & Hit.Limit'Image);
      Scan ("Chapter 12, chapter 7", "chapter [0-9]+", 0, False, Token, Hit, Wrap, Status,
            (Regular => True, Match_Case => True, others => <>));
      Assert (Hit = (12, 21), "a pattern matching case");
      Scan ("Chapter 12, chapter 7", "chapter [0-9]+", 15, True, Token, Hit, Wrap, Status, Pattern);
      Assert (Hit = (0, 10) and then Wrap = (12, 21), "a pattern backwards, and its wrap");
      Scan ("cat concat cat", "c.t", 0, False, Token, Hit, Wrap, Status,
            (Regular => True, Whole_Word => True, others => <>), Count'Access);
      Assert (Found = 2, "a whole-word pattern" & Found'Image);
      Found := 0;
      Scan ("ab" & ASCII.LF & "ab" & ASCII.NUL & "b", "b.?", 0, False, Token, Hit, Wrap, Status, Pattern,
            Count'Access);
      Assert (Found = 3 and then Hit = (1, 2), "a pattern stops at a line and at NUL" & Found'Image);
      Scan (UTF (16#E9#) & "t" & UTF (16#E9#), "t.", 0, False, Token, Hit, Wrap, Status, Pattern);
      Assert (Hit = (2, 5), "a dot takes a whole character");
      Scan ("sample", "(unclosed", 0, False, Token, Hit, Wrap, Status, Pattern);
      Assert (Status = Invalid_Pattern and then Hit = (0, 0), "an invalid pattern");
      Scan ("sample", "", 0, False, Token, Hit, Wrap, Status, Pattern);
      Assert (Status = OK and then Hit = (0, 0), "an empty pattern");
      Scan ([1 .. 40_000 => 'a'], "b", 0, False, Token, Hit, Wrap, Status, Pattern);
      Assert (Status = Too_Large, "a paragraph past the limit");
      --  A pattern spans line breaks, never Books' NUL bytes; a dot stays
      --  on its line, and ^ and $ match at every line's start and end.
      declare
         LF : constant Character := ASCII.LF;
         --  Lines of a thousand bytes, line Line changed to Text at its start
         --  or, with At_End, at its end.
         function Lines (Count : Positive; Changes : String := ""; Line : Natural := 0; At_End : Boolean := False;
                         Then_Text : String := "") return String is
            Result : String (1 .. Count * 1000) := [others => 'x'];
         begin
            for I in 1 .. Count loop
               Result (I * 1000) := LF;
            end loop;
            if Line > 0 then
               if At_End then
                  Result ((Line - 1) * 1000 + 1000 - Changes'Length .. Line * 1000 - 1) := Changes;
               else
                  Result ((Line - 1) * 1000 + 1 .. (Line - 1) * 1000 + Changes'Length) := Changes;
               end if;
               if Then_Text /= "" then
                  Result (Line * 1000 + 1 .. Line * 1000 + Then_Text'Length) := Then_Text;
               end if;
            end if;
            return Result;
         end Lines;
         type Line_List is array (Positive range <>) of Positive;
         Edges : constant Line_List := [1, 15, 16, 17, 31, 32, 33, 97, 112, 113, 128, 129, 130, 250];
      begin
         Scan ("Kapitel" & LF & "Eins", "kapitel\seins", 0, False, Token, Hit, Wrap, Status, Pattern);
         Assert (Status = OK and then Hit = (0, 12), "a pattern across a line break" & Hit.First'Image);
         Scan ("Kapitel" & LF & "Eins", "^eins", 0, False, Token, Hit, Wrap, Status, Pattern);
         Assert (Hit = (8, 12), "^ at a line's start");
         Scan ("Kapitel" & LF & "Eins", "kapitel$", 0, False, Token, Hit, Wrap, Status, Pattern);
         Assert (Hit = (0, 7), "$ at its end");
         Scan ("Kapitel" & LF & "Eins", "l.e", 0, False, Token, Hit, Wrap, Status, Pattern);
         Assert (Hit = (0, 0), "a dot stays on its line");
         Scan ("a" & ASCII.NUL & "b", "a[^x]b", 0, False, Token, Hit, Wrap, Status, Pattern);
         Assert (Hit = (0, 0), "nor does a match cross Books' own text");
         --  Wherever two lines' match stands, at a window's edge too.
         for Line of Edges loop
            Scan (Lines (300, "end", Line, At_End => True, Then_Text => "word"), "end\sword", 0, False, Token, Hit,
                  Wrap, Status, Pattern);
            Assert (Status = OK and then Hit = ((Line - 1) * 1000 + 996, (Line - 1) * 1000 + 1004),
                    "two lines' match at line" & Line'Image & Hit.First'Image);
         end loop;
         --  A match forty lines long, found whole.
         declare
            Text : String := Lines (200, "start", 10);
         begin
            Text (49_996 .. 49_999) := "stop";
            Scan (Text, "start[^#]*stop", 0, False, Token, Hit, Wrap, Status, Pattern);
            Assert (Status = OK and then Hit = (9_000, 49_999), "a long match" & Hit.First'Image & Hit.Limit'Image);
            Scan (Text, "stop", 0, False, Token, Hit, Wrap, Status, Pattern);
            Assert (Hit = (49_995, 49_999), "and one far on");
         end;
         Scan ([1 .. 200_000 => 'a'] & LF & "b", "b", 0, False, Token, Hit, Wrap, Status, Pattern);
         Assert (Status = Too_Large, "a line past the limit");
      end;
   end;
   Token.Cancel;
   Scan ("abc", "ab", 0, False, Token, Hit, Wrap, Status, (Regular => True, others => <>));
   Assert (Status = Stopped, "a pattern cancelled");
   Scan ("abc", "ab", 0, False, Token, Hit, Wrap, Status);
   Assert (Status = Stopped, "cancel");
   --  A chapter DRM locks shows its notice, in the reader's words, which
   --  search passes over to the chapters Books can read.
   declare
      use Ada.Strings.Unbounded;
      Two_OPF : constant String := Ada.Strings.Fixed.Insert
        (Ada.Strings.Fixed.Insert
           (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "</spine>"), "<itemref idref='t'/>"),
         Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>"),
         "<item id='t' href='two.xhtml' media-type='application/xhtml+xml'/>");
   begin
      Fixtures.Write (File, Fixtures.Build
        (Package_XML => Two_OPF, Encryption =>
           Fixtures.Encryption_XML ("one.xhtml", "http://www.w3.org/2001/04/xmlenc#aes128-cbc"),
         Extra => Fixtures.File ("META-INF/rights.xml", "<rights/>")
                  & Fixtures.File ("two.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
                                   & "<p>Gesperrt? Second chapter</p></body></html>")));
      S.Locked_Text := To_Unbounded_String ("Gesperrt");
      Books.Reader.Open (S, File, Font, 400, 300);
      Assert (S.Status = OK and then S.Doc.Locked and then To_String (S.Doc.Visible) = "Gesperrt (Adobe ADEPT)",
              "a locked chapter's notice " & S.Status'Image & " " & To_String (S.Doc.Visible));
      Assert (Books.Reader.Find (S, Font, "Gesperrt") and then S.Doc.Occurrence = 2
              and then S.Match = Ada.Strings.Fixed.Index (To_String (S.Doc.Visible), "Gesperrt?") - 1,
              "search passes over the notice");
      --  Every match of the query in the chapter shown, found again only
      --  where the chapter, query or options changed.
      S.Query := To_Unbounded_String ("e");
      Books.Reader.Refresh_Hits (S);
      declare
         Seen : constant String := To_String (S.Doc.Visible);
         Count : Natural := 0;
      begin
         for C of Seen loop
            if C in 'e' | 'E' then
               Count := Count + 1;
            end if;
         end loop;
         Assert (Natural (S.Hits.Length) = Count and then Count > 2, "every match" & S.Hits.Length'Image);
         Assert (Books.Reader.Hit_Over (S, S.Hits (2).First, S.Hits (2).First + 1)
                 and then not Books.Reader.Hit_Over (S, 0, 1) and then not Books.Reader.Hit_Over (S, Seen'Length,
                 Seen'Length + 1), "a match met where it is, only");
         S.Hits.Clear;
         Books.Reader.Refresh_Hits (S);
         Assert (S.Hits.Is_Empty, "not found again for the same chapter, query and options");
         S.Search_Settings.Whole_Word := True;
         Books.Reader.Refresh_Hits (S);
         Assert (S.Hits.Is_Empty, "found again for new options: no whole word e");
         S.Search_Settings.Whole_Word := False;
         S.Query := To_Unbounded_String ("Second");
         Books.Reader.Refresh_Hits (S);
         Assert (Natural (S.Hits.Length) = 1
                 and then S.Hits (1).First = Ada.Strings.Fixed.Index (Seen, "Second") - 1, "found again for a query");
         S.Query := Null_Unbounded_String;
         Books.Reader.Refresh_Hits (S);
         Assert (S.Hits.Is_Empty, "none for no query");
      end;
      --  The notes panel filtered: by note, by quote, by "bookmark", the
      --  rows counting only those shown.
      declare
         use Books.Rendering;
         V : View;
         M : Books.Reader.Annotation;
         FX, FW, CX, CW : Natural;
         --  The toolbar's top, under Files' tab bar.
         Bar_Y : constant Natural := Toolbar_Top (V);
      begin
         M.Note := To_Unbounded_String ("Remember the " & UTF (16#C9#) & "cole");
         S.Marks.Append (M);
         M.Note := Null_Unbounded_String;
         M.Quote := To_Unbounded_String ("a quoted line");
         S.Marks.Append (M);
         M.Quote := Null_Unbounded_String;
         M.Is_Bookmark := True;
         S.Marks.Append (M);
         V.Width := 1200;
         V.Height := 800;
         V.Selected := 1;
         Assert ((for all I in 1 .. 3 => Note_Shown (V, S, I)) and then Note_At_Row (V, S, 3) = 3, "no filter");
         V.Note_Filter := To_Unbounded_String ("ECOLE");
         Assert (Note_Shown (V, S, 1) and then not Note_Shown (V, S, 2) and then not Note_Shown (V, S, 3)
                 and then Note_At_Row (V, S, 1) = 1 and then Note_At_Row (V, S, 2) = 0,
                 "by note, case and accents aside");
         V.Note_Filter := To_Unbounded_String ("quoted");
         Assert (Note_At_Row (V, S, 1) = 2, "by quote");
         V.Input := Filter_Notes;
         V.Buffer := To_Unbounded_String (Books.Localization.Text ("bookmark"));
         Assert (Note_At_Row (V, S, 1) = 3 and then Note_At_Row (V, S, 2) = 0, "the filter being typed");
         V.Input := Reading;
         S.Marks.Clear;
         --  The toolbar's search box, after the toolbar's buttons and before
         --  the menu, its chips at its right end.
         V.Note_Filter := Null_Unbounded_String;
         Search_Field (V, FX, FW);
         Assert (FW > 0 and then FX > Tool_X (V, Fullscreen) + Tool_Width (V)
                 and then FX + FW < Tool_X (V, Menu_Button), "the box" & FX'Image & FW'Image);
         Assert (Search_Field_At (V, FX + 4, Bar_Y + 20) and then not Search_Field_At (V, FX - 4, Bar_Y + 20)
                 and then not Search_Field_At (V, FX + 4, Bar_Y + 100), "on the box only");
         Assert (Search_Chip_At (V, FX + 4, Bar_Y + 20) = 0, "the box's text is no chip");
         for Chip in 1 .. 4 loop
            Search_Chip (V, Chip, CX, CW);
            Assert (CX >= FX and then CX + CW <= FX + FW and then Search_Chip_At (V, CX + CW / 2, Bar_Y + 20) = Chip,
                    "chip" & Chip'Image);
         end loop;
         S.Search_Settings := (Regular => True, others => <>);
         Assert (not Chip_On (S.Search_Settings, 1) and then Chip_On (S.Search_Settings, 2)
                 and then not Chip_On (S.Search_Settings, 3) and then Chip_On (S.Search_Settings, 4), "chips on");
         S.Search_Settings := (others => <>);
         V.Focus_Mode := True;
         Assert (not Search_Field_At (V, FX + 4, Bar_Y + 20), "none in focus mode");
         V.Focus_Mode := False;
         V.Input := Commands;
         Assert (not Search_Field_At (V, FX + 4, Bar_Y + 20), "none under the palette");
         V.Input := Reading;
         V.Width := 500;
         Search_Field (V, FX, FW);
         Assert (FW = 0 and then not Search_Field_At (V, 300, Bar_Y + 20), "none in a narrow window");
      end;
      declare
         Fresh : Books.Jobs.Cancellation;
         Read : constant Books.Containers.Resource := Books.Containers.Read (S.Book, "one.xhtml", Fresh);
      begin
         Assert (Read.Status = DRM_Protected, "locked after the loader hands the book over " & Read.Status'Image);
      end;
      --  A background turn back to it: still locked, in the reader's words,
      --  the book handed back with it.
      declare
         Turned : Books.Reader.Session;
         Fresh : Books.Jobs.Cancellation;
      begin
         S.Pending := Books.Reader.Turn;
         S.Destination := (1, 0);
         Books.Reader.Start_Work (S, Turned);
         Assert (Books.Containers.Read (Turned.Book, "one.xhtml", Fresh).Status = DRM_Protected
                 and then Books.Containers.Held (Turned.Book), "locked and held in the worker");
         Books.Reader.Process (Turned, Font);
         Books.Reader.Collect (S, Turned);
         Assert (S.Doc.Occurrence = 1 and then S.Doc.Locked
                 and then To_String (S.Doc.Visible) = "Gesperrt (Adobe ADEPT)"
                 and then Books.Containers.Read (S.Book, "one.xhtml", Fresh).Status = DRM_Protected,
                 "a background turn to a locked chapter " & To_String (S.Doc.Visible));
         Assert (Books.Limits."=" (Books.Budgets.Used (Books.Budgets.Snapshots),
                                  Books.Limits.Size (Ada.Directories.Size (File))), "its snapshot still charged");
      end;
      S.Locked_Text := To_Unbounded_String (Books.Documents.Default_Locked_Text);
   end;
   --  Generated content is drawn but neither searched nor copied: the
   --  book's own text is, across it.
   declare
      use Ada.Strings.Unbounded;
      function Has (Text, Part : String) return Boolean is (Ada.Strings.Fixed.Index (Text, Part) /= 0);
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>h2::before {content:'Chapter '} "
        & "p::after {content:' END'} q::before {content:open-quote} q::after {content:close-quote}</style></head>"
        & "<body><h2>Alpha</h2><p>own text</p><p>say <q>hi</q> now</p></body></html>"));
      Books.Reader.Open (S, File, Font, 400, 300);
      Assert (S.Status = OK and then Has (To_String (S.Doc.Visible), "Chapter Alpha")
              and then Has (To_String (S.Doc.Visible), "own text END"), "generated content is drawn");
      Assert (Books.Documents.Searchable (S.Doc)'Length = Length (S.Doc.Visible), "searched at Visible's offsets");
      Assert (not Books.Reader.Find (S, Font, "Chapter") and then not Books.Reader.Find (S, Font, "END"),
              "generated content is not found");
      Assert (Books.Reader.Find (S, Font, "Alpha") and then S.Match = Index (S.Doc.Visible, "Alpha") - 1,
              "the book's text is, where it is drawn");
      Assert (Books.Reader.Find (S, Font, "own text"), "next to generated content");
      S.Selection_Start := 0;
      S.Selection_End := Length (S.Doc.Visible);
      declare
         Copied : constant String := Books.Reader.Selected_Text (S);
      begin
         Assert (Has (Copied, "Alpha") and then Has (Copied, "own text") and then Has (Copied, "say hi now")
                 and then not Has (Copied, "Chapter") and then not Has (Copied, "END"),
                 "generated content is not copied: " & Copied);
      end;
      S.Selection_Start := Index (S.Doc.Visible, "Chapter") - 1 + 3;
      S.Selection_End := Index (S.Doc.Visible, "Alpha") - 1 + 3;
      Assert (Books.Reader.Selected_Text (S) = "Alp", "a selection from inside it: " & Books.Reader.Selected_Text (S));
      Books.Reader.Clear_Selection (S);
      --  Nor taken into a selection across chapters.
      Fixtures.Write (File, Fixtures.Build
        (Package_XML => Ada.Strings.Fixed.Replace_Slice
           (Fixtures.OPF, Start, Start + 6, "<spine><itemref idref='c'/><itemref idref='c'/>"),
         Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>h2::before {content:'Chapter '}</style>"
           & "</head><body><h2>Alpha</h2></body></html>"));
      Books.Reader.Open (S, File, Font, 400, 300);
      S.Selection_Start := 0;
      S.Selection_End := Length (S.Doc.Visible);
      Books.Reader.Extend_Across (S, Font, True, Whole => True);
      Assert (S.Doc.Occurrence = 2 and then S.Completed.Last_Index = 1 and then S.Completed (1).Content = "Alpha",
              "generated content is not taken across chapters");
      Books.Reader.Clear_Selection (S);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>h2::before {content:'Chapter '} "
        & "p::after {content:' END'} q::before {content:open-quote} q::after {content:close-quote}</style></head>"
        & "<body><h2>Alpha</h2><p>own text</p><p>say <q>hi</q> now</p></body></html>"));
      Books.Reader.Open (S, File, Font, 400, 300);
      --  A location quotes the book's own text, so it stays put when the
      --  generated content goes, here with the book's styles.
      declare
         Plain : Books.Documents.Chapter;
         Options : Books.Styles.Preferences := S.Options;
         Here : constant Natural := Index (S.Doc.Visible, "own text") - 1;
         A : Books.Locations.Anchor := Books.Locations.Capture (S.Doc, Here);
         Load_Status : Code;
      begin
         Options.Publisher := False;
         Books.Documents.Load (S.Book, S.Pub, S.Doc.Occurrence, S.Stop, Plain, Load_Status, Options);
         Assert (Load_Status = OK and then Index (Plain.Visible, "Chapter") = 0, "without the book's styles");
         Assert (Books.Locations.Resolve (Plain, A) = Index (Plain.Visible, "own text") - 1,
                 "a location stays put when generated content goes" & Books.Locations.Resolve (Plain, A)'Image);
         Assert (Books.Locations.Resolve (S.Doc, A) = Here, "and where it was");
         A := Books.Locations.Capture (S.Doc, Index (S.Doc.Visible, "hi") - 1, Books.Types.Before);
         Assert (Books.Locations.Resolve (S.Doc, A) < Index (S.Doc.Visible, "hi") - 1,
                 "before generated content, on its Before side");
         --  One kept before text offsets were, quoting the drawn text.
         A := (Spine => S.Doc.Occurrence, Path => S.Doc.Path, Offset => Here,
               Suffix => To_Unbounded_String ("own text END"), others => <>);
         Assert (Books.Locations.Resolve (S.Doc, A) = Here, "an older location");
      end;
      --  Nor listed, in the background.
      declare
         Listed : Books.Reader.Session;
      begin
         S.Pending := Books.Reader.List_Matches;
         S.Query := To_Unbounded_String ("END");
         Books.Reader.Start_Work (S, Listed);
         Books.Reader.Process (Listed, Font);
         Books.Reader.Collect (S, Listed);
         Assert (S.Matches.Is_Empty, "generated content is not listed");
         S.Pending := Books.Reader.List_Matches;
         S.Query := To_Unbounded_String ("own");
         Books.Reader.Start_Work (S, Listed);
         Books.Reader.Process (Listed, Font);
         Books.Reader.Collect (S, Listed);
         Assert (S.Matches.Last_Index = 1, "the book's text is" & S.Matches.Last_Index'Image);
      end;
   end;
   Fixtures.Write (File, Fixtures.Build (Package_XML => Ada.Strings.Fixed.Replace_Slice
     (Fixtures.OPF, Start, Start + 6, "<spine><itemref idref='c'/><itemref idref='n'/>"),
     Chapter_XML => "<broken>"));
   Assert (Books.Limits.">" (Books.Budgets.Used (Books.Budgets.Searches), 0), "the listed result charged");
   Books.Reader.Open (S, File, Font, 400, 300);
   Assert (Books.Limits."=" (Books.Budgets.Used (Books.Budgets.Searches), 0), "opening a book gives the results back");
   Assert (S.Status = OK and then S.Notice = Invalid_XML and then S.Doc.Occurrence = 2,
           "preserve chapter error while opening next readable occurrence");
   Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>one <i>two</i></p></body></html>"));
   Books.Reader.Open (S, File, Font, 400, 300);
   Assert (Books.Reader.Find (S, Font, "one two") and then S.Doc.Occurrence = 1, "inline boundary");
   Assert (Books.Reader.Find (S, Font, "one two") and then S.Doc.Occurrence = 3, "skip nonlinear occurrence");
   Assert (Books.Reader.Find (S, Font, "one two") and then S.Doc.Occurrence = 1 and then S.Wrapped, "book wrap");
   Assert (Books.Reader.Find (S, Font, "one two", True) and then S.Doc.Occurrence = 3, "reverse book wrap");
   Books.Reader.Execute (S, Font, Books.Reader.Previous);
   Assert (S.Doc.Occurrence = 1, "previous chapter");
   Books.Reader.Execute (S, Font, Books.Reader.Next);
   Assert (S.Doc.Occurrence = 3, "next chapter");
   --  Continuous scrolling: the neighbouring linear chapter is laid out in
   --  the background, shown below the last page, and adopted at once; the
   --  chapter left becomes the neighbour on the other side.
   declare
      use type Books.Reader.Operation;
      use Books.Reader;
      Worker : Session;
      V : Books.Rendering.View;
      Batch : Guikit.Vulkan.Submission_Batch;
      Alone : Natural;
   begin
      Assert (Neighbour (S, False) = 1 and then Neighbour (S, True) = 0 and then not Ready (S, False),
              "neighbours skip nonlinear occurrences");
      Look_Around (S, True);
      Assert (S.Pending = Idle, "nothing after the last chapter");
      Look_Around (S, False);
      Assert (S.Pending = Look_Around and then S.Destination.Spine = 1, "staged");
      Start_Work (S, Worker);
      Process (Worker, Font);
      Collect (S, Worker);
      Assert (S.Pending = Idle and then S.Notice = OK and then Ready (S, False) and then S.Doc.Occurrence = 3
              and then S.Behind.Doc.Occurrence = 1, "laid out behind");
      Look_Around (S, False);
      Assert (S.Pending = Idle, "not laid out twice");
      Adopt (S, False);
      Assert (S.Doc.Occurrence = 1 and then S.Page = S.Flow.Pages and then Ready (S, True)
              and then S.Ahead.Doc.Occurrence = 3 and then not Ready (S, False), "adopted the previous chapter");
      V.Display := Books.Rendering.Continuous;
      V.Scroll := Books.Rendering.Height (V) / 2;
      Books.Rendering.Draw (S'Access, V, Font, Batch);
      Alone := Batch.Glyph_Vertex_Count;
      S.Ahead.Options.Base_Size := S.Ahead.Options.Base_Size + 2;
      Assert (not Ready (S, True), "stale after restyle");
      Books.Rendering.Draw (S'Access, V, Font, Batch);
      Assert (Alone > Batch.Glyph_Vertex_Count, "the next chapter drawn below the last page");
      S.Ahead.Options.Base_Size := S.Ahead.Options.Base_Size - 2;
      Adopt (S, True);
      Assert (S.Doc.Occurrence = 3 and then S.Page = 1 and then Ready (S, False), "adopted the next chapter");
      --  A neighbour that fails is recorded and not tried again at these options.
      Look_Around (S, False);
      Assert (S.Pending = Idle, "ready already");
      S.Behind := (others => <>);
      Look_Around (S, False);
      Start_Work (S, Worker);
      Process (Worker, Font);
      Worker.Notice := Layout_Error;
      Collect (S, Worker);
      Assert (S.Pending = Idle and then S.Notice = OK and then not Ready (S, False), "failed quietly");
      Look_Around (S, False);
      Assert (S.Pending = Idle, "not retried");
   end;
   declare
      Candidate, Superseded, Retry, Listed, Capped, Pooled, Counted : Books.Reader.Session;
      use type Books.Reader.Operation;
   begin
      S.Pending := Books.Reader.Look_Up;
      S.Query := Ada.Strings.Unbounded.To_Unbounded_String ("one two");
      S.Match_End := 7;
      Books.Reader.Start_Work (S, Candidate);
      Assert (not Books.Containers.Ready (S.Book) and then Books.Containers.Ready (Candidate.Book), "worker owns file");
      Books.Reader.Process (Candidate, Font);
      Books.Reader.Collect (S, Candidate);
      Assert (S.Doc.Occurrence = 1 and then S.Match_End = 7 and then S.Pending = Books.Reader.Idle, "worker result");
      S.Pending := Books.Reader.Paginate;
      S.Target_Width := 200;
      S.Target_Height := 80;
      Books.Reader.Start_Work (S, Superseded);
      Superseded.Stop.Cancel;
      Books.Reader.Process (Superseded, Font);
      Books.Reader.Collect (S, Superseded);
      Assert (S.Options.Width = 400 and then Books.Containers.Ready (S.Book), "stale result discarded");
      S.Pending := Books.Reader.Look_Up;
      S.Query := Ada.Strings.Unbounded.To_Unbounded_String ("not there");
      Books.Reader.Start_Work (S, Retry);
      Books.Reader.Process (Retry, Font);
      Books.Reader.Collect (S, Retry);
      Assert (S.Notice = No_Match and then S.Match_End = 0, "missing result");
      S.Pending := Books.Reader.List_Matches;
      S.Query := Ada.Strings.Unbounded.To_Unbounded_String ("one two");
      Books.Reader.Start_Work (S, Listed);
      Books.Reader.Process (Listed, Font);
      Books.Reader.Collect (S, Listed);
      Assert (S.Matches.Last_Index = 2 and then not S.Truncated, "list linear occurrences");
      Books.Reader.Go_To_Result (S, Font, 2);
      Assert (S.Doc.Occurrence = 3 and then S.Match_End = 7, "jump to listed result");
      S.Pending := Books.Reader.List_Matches;
      S.Query := Ada.Strings.Unbounded.To_Unbounded_String ("a");
      Books.Reader.Start_Work (S, Capped);
      Capped.Doc.Visible := Ada.Strings.Unbounded.To_Unbounded_String ([1 .. 120 => 'a']);
      Books.Reader.Process (Capped, Font);
      Books.Reader.Collect (S, Capped);
      Assert (S.Matches.Last_Index = 100 and then S.Truncated, "bounded list reports truncation");
      --  The results are charged against the search pool, each with its
      --  snippet; past what other tabs' results leave, the list ends.
      declare
         use Books.Budgets;
         use type Books.Limits.Size;
         Item : constant Books.Limits.Size := Books.Reader.Result_Item'Size / 8;
         Held : Books.Limits.Size := 0;
         Full : Lease;
      begin
         for M of S.Matches loop
            Held := Held + Item + Books.Limits.Size (Ada.Strings.Unbounded.Length (M.Snippet));
         end loop;
         Assert (Used (Searches) = Held, "results charged" & Used (Searches)'Image & Held'Image);
         Assert (Reserve (Full, Searches, Capacity (Searches) - Held - Item
                          - Books.Limits.Size (Ada.Strings.Unbounded.Length (S.Matches (1).Snippet))),
                 "search pool taken");
         S.Pending := Books.Reader.List_Matches;
         Books.Reader.Start_Work (S, Pooled);
         Pooled.Doc.Visible := Ada.Strings.Unbounded.To_Unbounded_String ([1 .. 120 => 'a']);
         Books.Reader.Process (Pooled, Font);
         Books.Reader.Collect (S, Pooled);
         Assert (S.Matches.Last_Index = 1 and then S.Truncated, "the list ends where the pool does"
                 & S.Matches.Last_Index'Image);
         Release (Full);
      end;
      S.Pending := Books.Reader.Count_Pages;
      Books.Reader.Start_Work (S, Counted);
      Books.Reader.Process (Counted, Font);
      Books.Reader.Collect (S, Counted);
      Assert (Books.Reader.Book_Page (S) = 2 and then S.Page_Totals.Last_Element = 2, "linear totals");
      Books.Reader.Go_To_Page (S, Font, 1);
      Assert (S.Doc.Occurrence = 1 and then Books.Reader.Book_Page (S) = 1, "go to first page");
      Books.Reader.Go_To_Page (S, Font, 2);
      Assert (S.Doc.Occurrence = 3 and then Books.Reader.Book_Page (S) = 2, "skip nonlinear page");
      Books.Reader.Go_To_Page (S, Font, 3);
      Assert (S.Notice = Invalid_URI and then S.Doc.Occurrence = 3, "out of range");
      Books.Reader.Resize (S, Font, 360, 250);
      Assert (Books.Reader.Book_Page (S) = 0, "discard stale count after reflow");
      declare
         Turned, Styled : Books.Reader.Session;
      begin
         S.Pending := Books.Reader.Turn;
         S.Destination := (1, Natural'Last);
         Books.Reader.Start_Work (S, Turned);
         Books.Reader.Process (Turned, Font);
         Books.Reader.Collect (S, Turned);
         Assert (S.Pending = Books.Reader.Idle and then S.Doc.Occurrence = 1
                 and then S.Page = S.Flow.Pages, "background chapter turn");
         S.Pending := Books.Reader.Restyle;
         S.Target_Options := S.Options;
         S.Target_Options.Base_Size := 28;
         S.Target_Width := 320;
         S.Target_Height := 160;
         Books.Reader.Start_Work (S, Styled);
         Books.Reader.Process (Styled, Font);
         Books.Reader.Collect (S, Styled);
         Assert (S.Notice = OK and then S.Options.Base_Size = 28 and then S.Options.Width = 320, "worker style");
         Books.Reader.Execute (S, Font, Books.Reader.Next_Chapter);
      end;
   end;
   --  Deferred moves to another chapter stage a Leap, run it as the desktop's loader does, and settle on arrival.
   declare
      use type Books.Reader.Operation;
      use type Ada.Strings.Unbounded.Unbounded_String;
      procedure Land (Expect : Boolean := True) is
         Candidate : Books.Reader.Session;
      begin
         Assert (S.Pending = Books.Reader.Leap and then S.Queued = Expect, "staged leap");
         S.Queued := False;
         Books.Reader.Start_Work (S, Candidate);
         Books.Reader.Process (Candidate, Font);
         Books.Reader.Collect (S, Candidate);
         Assert (S.Pending = Books.Reader.Idle and then Books.Containers.Ready (S.Book), "leap collected");
      end Land;
      Link : constant Books.Reader.Location := (1, 0);
      Stale : Books.Reader.Session;
      --  An end in chapter 3, for a mark across chapters.
      Far : Books.Locations.Anchor;
   begin
      Books.Reader.Open (S, File, Font, 400, 300);
      Books.Reader.Follow (S, Font, (Occurrence => 3, Accessible => True, others => <>), Defer => True);
      Assert (S.Doc.Occurrence = 1 and then S.Past.Is_Empty and then S.Notice = OK, "deferred link keeps the page");
      Land;
      Assert (S.Notice = OK and then S.Doc.Occurrence = 3 and then S.Past.Last_Index = 1
              and then S.Past (1).Spine = Link.Spine, "link lands and records history");
      Books.Reader.Execute (S, Font, Books.Reader.Back, Defer => True);
      S.Queued := False;
      Books.Reader.Execute (S, Font, Books.Reader.Back, Defer => True);
      Assert (not S.Queued and then S.Doc.Occurrence = 3, "repeating a staged move keeps it on its way");
      Land (Expect => False);
      Assert (S.Doc.Occurrence = 1 and then S.Past.Is_Empty and then S.Future.Last_Index = 1, "back");
      Books.Reader.Execute (S, Font, Books.Reader.Forward, Defer => True);
      Land;
      Assert (S.Doc.Occurrence = 3 and then S.Past.Last_Index = 1 and then S.Future.Is_Empty, "forward");
      Books.Reader.Follow (S, Font, (Occurrence => 3, Accessible => True, others => <>), Defer => True);
      Assert (S.Pending = Books.Reader.Idle and then not S.Queued and then S.Past.Last_Index = 2,
              "a move inside the chapter runs at once");
      Books.Reader.Follow (S, Font, (Occurrence => 1, Accessible => True, others => <>), Defer => True);
      S.Queued := False;
      Books.Reader.Start_Work (S, Stale);
      Books.Reader.Follow (S, Font, (Occurrence => 3, Accessible => True, others => <>), Defer => True);
      Books.Reader.Process (Stale, Font);
      Books.Reader.Collect (S, Stale);
      Assert (S.Doc.Occurrence = 3 and then S.Past.Last_Index = 3 and then Books.Containers.Ready (S.Book),
              "a later move drops the leap still on its way");
      --  Starting over forgets marks and history at once and loads the
      --  first chapter on the loader; arriving there adds no history.
      Books.Reader.Execute (S, Font, Books.Reader.Bookmark);
      Assert (not S.Marks.Is_Empty, "a mark to forget");
      Books.Reader.Start_Over (S, Font, Defer => True);
      Assert (S.Doc.Occurrence = 3 and then S.Marks.Is_Empty and then S.Past.Is_Empty and then S.Future.Is_Empty,
              "starting over keeps the page while the first chapter loads");
      Land;
      Assert (S.Notice = OK and then S.Doc.Occurrence = 1 and then S.Page = 1 and then S.Past.Is_Empty,
              "started over without history");
      Books.Reader.Start_Over (S, Font, Defer => True);
      Assert (S.Pending = Books.Reader.Idle and then not S.Queued and then S.Doc.Occurrence = 1
              and then S.Past.Is_Empty, "starting over in the first chapter runs at once");
      Books.Reader.Follow (S, Font, (Occurrence => 3, Accessible => True, others => <>), Defer => True);
      Land;
      S.Pending := Books.Reader.List_Matches;
      S.Query := Ada.Strings.Unbounded.To_Unbounded_String ("one two");
      declare
         Listed : Books.Reader.Session;
      begin
         Books.Reader.Start_Work (S, Listed);
         Books.Reader.Process (Listed, Font);
         Books.Reader.Collect (S, Listed);
      end;
      Books.Reader.Go_To_Result (S, Font, 1, Defer => True);
      Assert (S.Match_End = 0, "deferred result shows no match yet");
      Land;
      Assert (S.Doc.Occurrence = 1 and then S.Match = 0 and then S.Match_End = 7, "deferred result");
      S.Pending := Books.Reader.Count_Pages;
      declare
         Counted : Books.Reader.Session;
      begin
         Books.Reader.Start_Work (S, Counted);
         Books.Reader.Process (Counted, Font);
         Books.Reader.Collect (S, Counted);
      end;
      Books.Reader.Go_To_Page (S, Font, 2, Defer => True);
      Land;
      Assert (S.Doc.Occurrence = 3 and then Books.Reader.Book_Page (S) = 2, "deferred page number");
      declare
         M : Books.Reader.Annotation;
      begin
         M.First := (Spine => 1, Path => Ada.Strings.Unbounded.To_Unbounded_String ("/missing"), others => <>);
         M.Limit := M.First;
         M.Is_Bookmark := True;
         S.Marks.Append (M);
         Books.Reader.Jump_To (S, Font, M.First, S.Marks.Last_Index, Defer => True);
         Land;
         Assert (S.Notice = Invalid_URI and then S.Doc.Occurrence = 3 and then not S.Marks.Last_Element.Resolved,
                 "a deferred mark that cannot be found is marked unresolved");
         Far := Books.Locations.Capture (S.Doc, 0);
      end;
      Books.Reader.Clear_Selection (S);
      S.Selection_End := 3;
      S.Extending_Left := True;
      Books.Reader.Extend_Across (S, Font, False, Whole => True, Defer => True);
      Assert (S.Doc.Occurrence = 3 and then S.Completed.Is_Empty, "deferred extension waits");
      Land;
      Assert (S.Doc.Occurrence = 1 and then S.Completed.Last_Index = 1 and then S.Selection_Start = 0
              and then S.Selection_End = Ada.Strings.Unbounded.Length (S.Doc.Visible)
              and then S.Completed (1).Content = "one", "deferred selection across chapters");
      --  A mark from chapter 1 to chapter 3 whose first end failed once:
      --  unresolved while it fails, resolved once both ends are found.
      declare
         M : Books.Reader.Annotation;
         Good : constant Books.Locations.Anchor := Books.Locations.Capture (S.Doc, 0);
      begin
         M.First := Good;
         M.First.Path := Ada.Strings.Unbounded.To_Unbounded_String ("/missing");
         M.Limit := Far;
         S.Marks.Append (M);
         Books.Reader.Go_To_Page (S, Font, 2, Defer => True);
         Land;
         Books.Reader.Go_To_Page (S, Font, 1, Defer => True);
         Land;
         Assert (S.Doc.Occurrence = 1 and then not S.Marks.Last_Element.Resolved, "its first end not found");
         S.Marks (S.Marks.Last_Index).First := Good;
         Books.Reader.Go_To_Page (S, Font, 2, Defer => True);
         Land;
         Books.Reader.Go_To_Page (S, Font, 1, Defer => True);
         Land;
         Assert (S.Doc.Occurrence = 1 and then S.Marks.Last_Element.Resolved, "found again: resolved");
         S.Marks.Delete_Last;
      end;
      Books.Reader.Clear_Selection (S);
      Books.Reader.Drag_Page (S, Font, (1, 0, 3), Forward => True, Defer => True);
      Land;
      Assert (S.Doc.Occurrence = 3 and then S.Page = 1 and then S.Completed.Last_Index = 1, "deferred drag turn");
   end;
   Ada.Directories.Delete_File (File);
   Assert (not Books.Reader.Find (S, Font, "missing") and then S.Notice /= Source_Changed
           and then Books.Reader.Find (S, Font, "one"), "the removed book searched from its snapshot");
   Test_CFI (Font);
end Test_Search;
