with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.CFI;
with Books.Errors; use Books.Errors;
with Books.Exchange; use Books.Exchange;
with Books.Files;
with Books.Quotes;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Books.Storage;
with Fixtures;
with Jsonlib.Documents; use Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Textrender;

--  Marks in other readers' files (Books.Exchange), the XPointers KOReader
--  keeps them by (Books.CFI), and passages copied as quotes (Books.Quotes).
procedure Test_Exchange is
   Root : constant String := "obj/exchange-" & Books.Files.Random_ID;
   File : constant String := Root & "/book.epub";
   Chapter : constant String :=
     "<html xmlns=""http://www.w3.org/1999/xhtml""><head><title>T</title></head><body>"
     & "<h1>Title</h1><p>First paragraph with <em>emphasis</em> here.</p>"
     & "<div>" & ASCII.LF & "<p>Second one, in a div.</p><p>Third: the end.</p>Tail.</div>"
     & "<section><p>" & [1 .. 511 => 'a'] & Character'Val (16#C3#) & Character'Val (16#A9#) & "z</p></section>"
     & "</body></html>";
   Font : Textrender.Renderer;
   S : Session;
   function U (Value : String) return Unbounded_String renames To_Unbounded_String;
   function Contains (Text, Part : String) return Boolean is (Ada.Strings.Fixed.Index (Text, Part) > 0);

   --  Where Part starts in the open chapter's Visible, from 0.
   function At_Text (Into : Session; Part : String) return Natural is
     (Ada.Strings.Unbounded.Index (Into.Doc.Visible, Part) - 1);

   procedure Fresh (Into : in out Session) is
   begin
      Open (Into, File, Font, 400, 600);
      Assert (Into.Status = OK and then Into.Marks.Is_Empty, "the book opens");
   end Fresh;

   procedure Select_Text (Into : in out Session; Part : String) is
   begin
      Into.Selection_Start := At_Text (Into, Part);
      Into.Selection_End := Into.Selection_Start + Part'Length;
   end Select_Text;

   procedure Take (Into : in out Session; Data : String; Expected : Natural; Wanted : Code; What : String) is
      Added : Natural;
      Status : Code;
   begin
      Import_Text (Into, Data, Added, Status);
      Assert (Added = Expected and then Status = Wanted,
              What & ": " & Added'Image & " " & Status'Image);
   end Take;

   E_Acute : constant String := Character'Val (16#C3#) & Character'Val (16#A9#);
   Left : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9C#);
   Right : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9D#);
   Low : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9E#);
   Dash : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);
   Angle : constant String := Character'Val (16#C2#) & Character'Val (16#AB#);
   No_Break : constant String := Character'Val (16#C2#) & Character'Val (16#A0#);
begin
   --  Quotes.
   Assert (Books.Quotes.Plain ("  Hello" & ASCII.LF, "Ann Author", "A Book", "en-GB")
           = Left & "Hello" & Right & ASCII.LF & Dash & " Ann Author, A Book", "a quote in English");
   Assert (Books.Quotes.Plain ("Hallo", "", "Ein Buch", "de")
           = Low & "Hallo" & Left & ASCII.LF & Dash & " Ein Buch", "German marks, no author");
   Assert (Books.Quotes.Opening ("fr-CA") = Angle & No_Break and then Books.Quotes.Opening ("xx") = Left
           and then Books.Quotes.Closing ("da") = Angle and then Books.Quotes.Opening ("ja")'Length = 3,
           "marks by language");
   Assert (Books.Quotes.Plain ("x", "", "", "en") = Left & "x" & Right, "no line without author or title");
   Assert (Books.Quotes.HTML ("a & b" & ASCII.LF & ASCII.LF & "c", "Ann", "T<1>", "en")
           = "<blockquote lang=""en""><p>a &amp; b</p><p>c</p></blockquote><p>" & Dash
             & " Ann, <cite>T&lt;1&gt;</cite></p>", "a quote as HTML");
   Assert (Books.Quotes.HTML ("x", "", "", "") = "<blockquote><p>x</p></blockquote>", "bare HTML");

   Assert (Books.Rendering.Initialize (Font), "font");
   Ada.Directories.Create_Path (Root);
   Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter));
   Fresh (S);

   --  XPointers: one of a name without an index, several with one, text
   --  between elements counted, offsets in characters.
   declare
      Emphasis : constant Natural := At_Text (S, "emphasis");
      Here : constant Natural := At_Text (S, "here");
      One : constant Natural := At_Text (S, "one,");
      Third : constant Natural := At_Text (S, "the end");
      type Offsets is array (1 .. 4) of Natural;
   begin
      Assert (Books.CFI.XPointer (S.Doc, Emphasis, 1) = "/body/DocFragment[1]/body/p/em/text().0",
              "an element alone of its name " & Books.CFI.XPointer (S.Doc, Emphasis, 1));
      Assert (Books.CFI.XPointer (S.Doc, Here, 1) = "/body/DocFragment[1]/body/p/text()[2].1",
              "the second text " & Books.CFI.XPointer (S.Doc, Here, 1));
      Assert (Books.CFI.XPointer (S.Doc, One, 2) = "/body/DocFragment[2]/body/div/p[1]/text().7",
              "one of two " & Books.CFI.XPointer (S.Doc, One, 2));
      Assert (Books.CFI.XPointer (S.Doc, Third, 1) = "/body/DocFragment[1]/body/div/p[2]/text().7", "the second");
      Assert (Books.CFI.XPointer (S.Doc, At_Text (S, "Tail"), 1) = "/body/DocFragment[1]/body/div/text().0"
              and then Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[1]/body/div/text().0") = At_Text (S, "Tail"),
              "white space between blocks not counted " & Books.CFI.XPointer (S.Doc, At_Text (S, "Tail"), 1));
      for Offset of Offsets'(Emphasis, Here, One, Third) loop
         Assert (Books.CFI.From_XPointer (S.Doc, Books.CFI.XPointer (S.Doc, Offset, 1)) = Offset,
                 "back to its place" & Offset'Image);
      end loop;
      Assert (Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[1]/body[1]/p[1]/em[1]/text()[1].0") = Emphasis,
              "every index written, as KOReader since 2026 writes them");
      Assert (Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[1]/body/div/p[2]") = Third - 7,
              "an element: where its text starts");
      Assert (Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[1]/body/div/p[3]/text().0") = -1
              and then Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[1]/body/p/em/text().9") = -1
              and then Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[1]/head/title/text().0") = -1
              and then Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[1]/body/p/text()[3].0") = -1
              and then Books.CFI.From_XPointer (S.Doc, "body/p") = -1
              and then Books.CFI.From_XPointer (S.Doc, "/body/DocFragment[x]/body") = -1,
              "nothing there");
      Assert (Books.CFI.XPointer_Fragment ("/body/DocFragment[12]/body/p/text().3") = 12
              and then Books.CFI.XPointer_Fragment ("/body/p") = 0 and then Books.CFI.XPointer_Fragment ("") = 0
              and then Books.CFI.XPointer_Fragment ("/body/DocFragment[1]x/body") = 0, "the chapter");
   end;

   --  Formats by extension.
   Assert (Format_Of ("a/b.CALIBRE_HIGHLIGHTS", False) = Calibre and then Format_Of ("m.epub.lua", False) = KOReader
           and then Format_Of ("x.csv", True) = Readwise and then Format_Of ("x.md", False) = Markdown
           and then Format_Of ("x.json", True) = Books_JSON and then Format_Of ("x.txt", True) = Markdown
           and then Format_Of ("x", False) = Books_JSON, "formats");

   --  Marks: a highlight with a note, a bookmark, a highlight with a quote.
   Select_Text (S, "emphasis");
   Annotate (S, "a ""note""" & ASCII.LF & "\two", Gold);
   Select_Text (S, "the end");
   Annotate (S, "", Blue);
   Annotate (S, "", Green, Is_Bookmark => True);
   Assert (S.Marks.Last_Index = 3 and then S.Notice = OK, "three marks");

   --  Calibre.
   declare
      Text : constant String := Calibre_Text (S);
      D : Document;
      Error : Jsonlib.Errors.Error_Info;
      List, First : Node;
      function Field (Obj : Node; Name : String) return String is (D.As_String (D.Member (Obj, Name)));
   begin
      Jsonlib.Parsers.Parse (Text, D, Error);
      Assert (not Jsonlib.Errors.Failed (Error), "calibre's JSON");
      Assert (D.As_Integer (D.Member (D.Root, "version")) = 1 and then Field (D.Root, "type") = "calibre_highlights",
              "calibre's header");
      List := D.Member (D.Root, "highlights");
      Assert (D.Length (List) = 2, "highlights only");
      First := D.Element (List, 1);
      Assert (Field (First, "type") = "highlight" and then Field (First, "start_cfi") = "/2/4/4/2/1:0"
              and then Field (First, "end_cfi") = "/2/4/4/2/1:8" and then Field (First, "highlighted_text") = "emphasis"
              and then Field (First, "spine_name") = "one.xhtml"
              and then D.As_Integer (D.Member (First, "spine_index")) = 0
              and then Field (D.Member (First, "style"), "which") = "yellow"
              and then Field (First, "uuid") = To_String (S.Marks (1).ID)
              and then Contains (Field (First, "notes"), "\two")
              and then Field (First, "timestamp")'Length = 24
              and then Field (First, "timestamp") (11) = 'T',
              "a calibre highlight " & Field (First, "end_cfi"));
      Assert (not Is_Present (D.Member (D.Element (List, 2), "notes"))
              and then Field (D.Member (D.Element (List, 2), "style"), "which") = "blue", "no empty notes");
      declare
         Other : Session;
      begin
         Fresh (Other);
         Take (Other, Text, 2, Marks_Imported, "calibre's taken in");
         Assert (Other.Marks (1).Quote = "emphasis" and then Other.Marks (1).Resolved
                 and then Other.Marks (1).First.Offset = At_Text (Other, "emphasis")
                 and then Other.Marks (1).Limit.Offset = At_Text (Other, "emphasis") + 8
                 and then Other.Marks (1).Note = S.Marks (1).Note and then Other.Marks (1).Color = Gold
                 and then Other.Marks (2).Color = Blue and then not Other.Marks (1).Is_Bookmark
                 and then Slice (Other.Marks (1).Created, 1, 16) = Slice (S.Marks (1).Modified, 1, 16)
                 and then Other.Marks (1).ID /= S.Marks (1).ID,
                 "where calibre had it");
         Take (Other, Text, 0, Nothing_Imported, "calibre's again");
      end;
      --  A CFI that no longer fits: where the text is. A quote nowhere: left out.
      declare
         Other : Session;
         Moved : constant String :=
           "{""type"": ""calibre_highlights"", ""version"": 1, ""highlights"": ["
           & "{""type"": ""highlight"", ""spine_index"": 0, ""spine_name"": ""one.xhtml"","
           & """start_cfi"": ""/2/4/2/1:0"", ""end_cfi"": ""/2/4/2/1:3"", ""highlighted_text"": ""Third: the"","
           & """timestamp"": ""2025-02-03T04:05:06.789Z"", ""style"": {""kind"": ""color"", ""which"": ""red""}},"
           & "{""type"": ""highlight"", ""spine_index"": 0, ""start_cfi"": ""/2/4/2/1:0"","
           & """end_cfi"": ""/2/4/2/1:3"", ""highlighted_text"": ""nowhere at all""},"
           & "{""type"": ""highlight"", ""removed"": true, ""spine_index"": 0, ""start_cfi"": ""/2/4/2/1:0""},"
           & "{""type"": ""bookmark"", ""pos"": ""epubcfi(/2/4)""},"
           & "{""type"": ""highlight"", ""spine_index"": 0, ""spine_name"": ""gone.xhtml"","
           & """start_cfi"": ""/2/4/2/1:0"", ""end_cfi"": ""/2/4/2/1:3""}]}";
      begin
         Fresh (Other);
         Take (Other, Moved, 1, Marks_Imported, "found by its text");
         Assert (Other.Marks (1).First.Offset = At_Text (Other, "Third")
                 and then Other.Marks (1).Limit.Offset = At_Text (Other, "Third") + 10
                 and then Other.Marks (1).Color = Purple
                 and then Slice (Other.Marks (1).Created, 1, 19) = "2025-02-03 04:05:06",
                 "the text's place" & Other.Marks (1).First.Offset'Image);
         Take (Other, "{""type"": ""calibre_highlights"", ""highlights"": [{""type"": ""highlight"","
               & """spine_index"": 0, ""start_cfi"": ""/9/9"", ""end_cfi"": ""/9/9"","
               & """highlighted_text"": ""absent""}]}", 0, Unreadable_Marks, "none found");
         Take (Other, "{""type"": ""calibre_highlights"", ""highlights"": []}", 0, Nothing_Imported, "none held");
         Take (Other, "{""type"": ""calibre_annotation_collection"", ""annotations"": [{""type"": ""highlight"","
               & """spine_index"": 0, ""start_cfi"": ""/2/4/6/4/1:0"", ""end_cfi"": ""/2/4/6/4/1:10"","
               & """highlighted_text"": ""Third: the""}]}", 0, Nothing_Imported, "the web viewer's, known");
         Take (Other, "{""type"": ""calibre_highlights"", ""highlights"": [{""type"": ""highlight"","
               & """spine_index"": 0, ""start_cfi"": ""/2/4/6/4/1:0"", ""end_cfi"": ""/2/4/6/4/1:5"","
               & """highlighted_text"": ""Third""}]}", 1, Marks_Imported, "the same start, another end");
         Take (Other, "{""type"": ""calibre_highlights"", ""highlights"": [{""type"": ""highlight"","
               & """spine_index"": 0, ""start_cfi"": ""/4/4/2/1:0"", ""end_cfi"": ""/4/4/2/1:3""}]}", 0,
               Unreadable_Marks, "a CFI not from the document's root");
      end;
   end;

   --  KOReader.
   declare
      Text : constant String := KOReader_Text (S);
   begin
      Assert (Contains (Text, "return {" & ASCII.LF & "    [""annotations""] = {" & ASCII.LF & "        [1] = {")
              and then Contains (Text, "[""pos0""] = ""/body/DocFragment[1]/body/p/em/text().0"",")
              and then Contains (Text, "[""pos1""] = ""/body/DocFragment[1]/body/p/em/text().8"",")
              and then Contains (Text, "[""text""] = ""emphasis"",")
              and then Contains (Text, "[""note""] = ""a \""note\""\n\\two"",")
              and then Contains (Text, "[""drawer""] = ""lighten"",")
              and then Contains (Text, "[""color""] = ""blue"",")
              and then Contains (Text, "[3] = {") and then not Contains (Text, "[4] = {"),
              "KOReader's sidecar" & ASCII.LF & Text);
      declare
         Other : Session;
      begin
         Fresh (Other);
         Take (Other, Text, 3, Marks_Imported, "KOReader's taken in");
         Assert ((for some M of Other.Marks => M.Is_Bookmark and then M.First.Offset = S.Marks (3).First.Offset)
                 and then (for some M of Other.Marks => M.Quote = "emphasis" and then M.Note = S.Marks (1).Note
                             and then M.Limit.Offset = At_Text (Other, "emphasis") + 8
                             and then Slice (M.Created, 1, 16) = Slice (S.Marks (1).Created, 1, 16)),
                 "where KOReader had them");
         Take (Other, Text, 0, Nothing_Imported, "KOReader's again");
      end;
   end;
   declare
      Other : Session;
      Older : constant String :=
        "-- ./book.sdr/metadata.epub.lua" & ASCII.LF & "return {" & ASCII.LF
        & "    [""bookmarks""] = {" & ASCII.LF
        & "        [1] = {[""highlighted""] = true, [""notes""] = ""Second one"","
        & " [""datetime""] = ""2025-03-04 05:06:07"","
        & " [""pos0""] = ""/body/DocFragment[1]/body/div/p[1]/text().0"","
        & " [""pos1""] = ""/body/DocFragment[1]/body/div/p[1]/text().10"","
        & " [""text""] = ""Page 1 \065\q \x41\z  B""},"
        & ASCII.LF & "        [2] = { page = ""/body/DocFragment[1]/body/h1/text().0"", notes = 'Page 1'; },"
        & ASCII.LF & "    }," & ASCII.LF
        & "    [""doc_props""] = {[""title""] = [==[a ]] b]==], [""n""] = -1.5e3, x = nil},"
        & ASCII.LF & "    --[[ a long" & ASCII.LF & "comment ]]" & ASCII.LF & "}" & ASCII.LF;
   begin
      Fresh (Other);
      Take (Other, Older, 0, Unreadable_Marks, "an escape Lua lacks");
      Take (Other, Ada.Strings.Fixed.Replace_Slice (Older, Ada.Strings.Fixed.Index (Older, "\q"),
                                                    Ada.Strings.Fixed.Index (Older, "\q") + 1, ""),
            2, Marks_Imported, "KOReader's older list");
      Assert (Other.Marks (1).Quote = "Second one" and then not Other.Marks (1).Is_Bookmark
              and then Other.Marks (1).First.Offset = At_Text (Other, "Second")
              and then Other.Marks (2).Is_Bookmark and then Other.Marks (2).First.Offset = At_Text (Other, "Title"),
              "older marks where they were");
      Take (Other, "return {" & ASCII.LF & "    [""doc_props""] = {}," & ASCII.LF & "}", 0, Nothing_Imported,
            "a sidecar of no marks");
      Take (Other, "return { [""annotations""] = { [1] = { [""page""] = ""/body/p"" } } }", 0, Nothing_Imported,
            "a mark of no chapter");
      Take (Other, "return { [""annotations""] = { { [""page""] = ""/body/DocFragment[1]/body/div/text().0"","
            & " [""pos0""] = ""/body/DocFragment[1]/body/div/text().0"","
            & " [""pos1""] = ""/body/DocFragment[1]/body/div/text().4"", [""text""] = ""Tail"" } } }", 1,
            Marks_Imported, "no drawer: a bookmark");
      Assert (Other.Marks.Last_Element.Is_Bookmark and then Other.Marks.Last_Element.Quote = "", "a bookmark's");
      Take (Other, "return {", 0, Unreadable_Marks, "a table not closed");
      Take (Other, "return ""text""", 0, Unreadable_Marks, "not a table");
   end;

   --  Readwise.
   declare
      Text : constant String := Readwise_Text (S);
      CRLF : constant String := ASCII.CR & ASCII.LF;
   begin
      Assert (Text = "Highlight,Title,Author,Note" & CRLF
              & """emphasis"",""Fixture"","""",""a """"note""""" & ASCII.LF & "\two""" & CRLF
              & """the end"",""Fixture"","""",""""" & CRLF, "Readwise's CSV" & ASCII.LF & Text);
   end;

   --  Files: written by extension, the KOReader folder made, the book kept;
   --  read back, Books' own JSON too.
   declare
      Lua : constant String := Root & "/book.sdr/metadata.epub.lua";
      Other : Session;
      Added : Natural;
      Status : Code;
   begin
      Assert (Export (S, Lua, KOReader) and then Ada.Directories.Exists (Lua), "a sidecar written");
      Assert (not Export (S, Lua, KOReader) and then Export (S, Lua, KOReader, Replace => True), "replaced if asked");
      Assert (Export (S, Root & "/marks.calibre_highlights", Calibre)
              and then Export (S, Root & "/marks.csv", Readwise)
              and then Export (S, Root & "/marks.json", Books_JSON)
              and then Export (S, Root & "/marks.md", Markdown), "every format");
      Assert (not Export (S, File, Calibre, True) and then not Export (S, Root & "/x.epub", KOReader)
              and then not Export (S, "", Readwise), "never over the book");
      Fresh (Other);
      Import (Other, Lua, Added, Status);
      Assert (Added = 3 and then Status = Marks_Imported, "a sidecar read");
      Fresh (Other);
      Import (Other, Root & "/marks.json", Added, Status);
      Assert (Added = 3 and then Status = Marks_Imported and then Other.Marks (1).ID = S.Marks (1).ID,
              "Books' own " & Added'Image & Status'Image);
      Import (Other, Root & "/marks.json", Added, Status);
      Assert (Added = 0 and then Status = Nothing_Imported, "Books' own again");
      Import (Other, Root & "/marks.calibre_highlights", Added, Status);
      Assert (Added = 0 and then Status = Nothing_Imported, "the same marks from calibre");
      Import (Other, Root & "/marks.csv", Added, Status);
      Assert (Added = 0 and then Status = Unreadable_Marks, "Readwise's is written only");
      Import (Other, Root & "/missing.lua", Added, Status);
      Assert (Status = Read_Error, "a file not there");
      Import (Other, Root, Added, Status);
      Assert (Status = Read_Error, "a folder");
      Take (Other, Character'Val (16#EF#) & Character'Val (16#BB#) & Character'Val (16#BF#)
            & Books.Files.Read (Root & "/marks.calibre_highlights").To_String, 0, Nothing_Imported,
            "a byte order mark");
      Take (Other, "{}", 0, Unreadable_Marks, "an empty object");
      Take (Other, "[1]", 0, Unreadable_Marks, "an array");
      Take (Other, Books.Storage.Snapshot (S), 0, Nothing_Imported, "Books' saved state, of the same marks");
   end;

   --  More than a book holds: the first that fit taken in, and said so.
   declare
      Other : Session;
      Many : Unbounded_String := U ("return { [""annotations""] = {");
   begin
      Fresh (Other);
      for I in 1 .. 260 loop
         Append (Many, "{ [""page""] = ""/body/DocFragment[1]/body/p/text().0"", [""note""] = ""n" & I'Image
                 & """, [""datetime""] = ""2025-01-01 00:00:" & (if I mod 60 < 10 then "0" else "")
                 & Ada.Strings.Fixed.Trim (Natural'Image (I mod 60), Ada.Strings.Left) & """ },");
      end loop;
      Append (Many, "} }");
      Take (Other, To_String (Many), 1, Marks_Imported, "one place, one bookmark");
      for I in 1 .. 255 loop
         Annotate (Other, "", Gold, Is_Bookmark => True);
         exit when Other.Marks.Last_Index = 256;
         Other.Selection_Start := 0;
      end loop;
      Select_Text (Other, "emphasis");
      Take (Other, Calibre_Text (S), 0, Too_Large, "a full book");
   end;

   --  A note that is not UTF-8 is left out; a long quote cut at a character.
   declare
      Other : Session;
   begin
      Fresh (Other);
      Take (Other, "return { [""annotations""] = { { [""drawer""] = ""lighten"", [""note""] = ""\255"","
            & " [""pos0""] = ""/body/DocFragment[1]/body/section/p/text().0"","
            & " [""pos1""] = ""/body/DocFragment[1]/body/section/p/text().513"","
            & " [""text""] = """ & [1 .. 511 => 'a'] & E_Acute & "z"" } } }", 1, Marks_Imported, "a long quote");
      Assert (Other.Marks (1).Note = "" and then Length (Other.Marks (1).Quote) = 511, "cut and left out");
   end;
   Ada.Directories.Delete_Tree (Root);
end Test_Exchange;
