with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Books.Containers;
with Books.Limits;
with Books.Budgets;
with Ada.Containers;
with Ada.Strings.Fixed;
with Books.Documents;
with Test_Endurance;
with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Reader; use Books.Reader;
with Books.Chooser;
with Books.Sentences;
with Books.Types;
with Books.Colors;
with Books.Looks;
with Books.Localization;
with Books.Settings;
with Books.Styles;
with Books.Rendering; use Books.Rendering;
with Books.Printing;
with Hostkit.Printing;
with Books.Errors; use Books.Errors;
with Books.Navigation;
with Books.CFI;
with Books.Layout;
with Books.Hyphenation;
with Books.Pace;
with Books.Last_Resort;
with Books.Jobs;
with Guikit.Settings_Panel;
with Guikit.Vulkan;
with Guikit.Utf8;
with Guikit.Draw;
with Guikit.Accessibility;
with A11y.Hosts;
with Textrender;
with Fixtures;

procedure Test_Reader is
   use type Guikit.Draw.Accessibility_Role;
   Font : Textrender.Renderer;
   S : aliased Session;
   V : View;
   Batch : Guikit.Vulkan.Submission_Batch;
   --  The extents of the rectangles drawn in the color a CSS lime paper is,
   --  in pixels, in drawing order; six vertices each.
   type Extent is record
      Left, Right, Top, Bottom : Float := 0.0;
   end record;
   type Extents is array (Positive range <>) of Extent;
   function Greens return Extents is
      use type Guikit.Draw.Render_Color;
      Green : constant Guikit.Draw.Render_Color :=
        Books.Colors.Resolve (To_Unbounded_String ("lime"), V.Theme, Guikit.Draw.Main_Color, True);
      Count : Natural := 0;
   begin
      for I in 1 .. Batch.Vertices.Last_Index loop
         if Batch.Vertices (I).Color = Green then
            Count := Count + 1;
         end if;
      end loop;
      return Result : Extents (1 .. Count / 6) := [others => (Float'Last, Float'First, Float'Last, Float'First)] do
         Count := 0;
         for I in 1 .. Batch.Vertices.Last_Index loop
            if Batch.Vertices (I).Color = Green and then Count / 6 < Result'Length then
               declare
                  E : Extent renames Result (Count / 6 + 1);
                  X : constant Float := (Batch.Vertices (I).X + 1.0) / 2.0 * Float (Batch.Width);
                  Y : constant Float := (Batch.Vertices (I).Y + 1.0) / 2.0 * Float (Batch.Height);
               begin
                  E := (Float'Min (E.Left, X), Float'Max (E.Right, X), Float'Min (E.Top, Y), Float'Max (E.Bottom, Y));
               end;
               Count := Count + 1;
            end if;
         end loop;
      end return;
   end Greens;
   File : constant String := "obj/layout.epub";
   Sample : constant String :=
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p><a href='#end'>go</a> here</p>"
     & "<p>logical e" & Guikit.Utf8.Encode (16#301#) & " sample " & Guikit.Utf8.Encode (16#5D0#)
     & Guikit.Utf8.Encode (16#5D1#) & "</p><p id='end'>here again</p></body></html>";
   procedure Act (C : Command) is
   begin
      Execute (S, Font, C);
      Assert (S.Notice = OK, C'Image & S.Notice'Image);
   end Act;
   --  Khmer ka and vowel sign e, Myanmar ka and vowel sign e.
   type Pair_Type is array (1 .. 2) of Natural;
   Pre_Base_Pairs : constant array (1 .. 2) of Pair_Type := [[16#1780#, 16#17C1#], [16#1000#, 16#1031#]];
begin
   Assert (Initialize (Font), "font");
   Draw (null, V, Font, Batch);
   Assert (Batch.Glyph_Vertex_Count > 0 and then Batch.Width = V.Width, "startup");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML => Sample));
   declare
      use Books.Chooser;
      Picker : Listing;
   begin
      Browse (Picker, "obj");
      Assert (not Picker.Failed and then Picker.Names.Find_Index ("layout.epub") > 0, "picker finds EPUB");
      Assert (Resolve (Picker, "layout.epub") = Ada.Directories.Full_Name (File)
              and then Resolve (Picker, "/absolute") = "/absolute", "picker paths");
      Assert (Picker.Names.First_Element = "../", "a folder: up to the one above");
      --  A root has no folder above it: none offered, and asking for it
      --  stays at the root.
      Browse (Picker, "/");
      Assert (Picker.Names.Find_Index ("../") = 0
              and then Resolve (Picker, "../") = Ada.Strings.Unbounded.To_String (Picker.Folder),
              "the root (on Windows the drive's): " & Ada.Strings.Unbounded.To_String (Picker.Folder));
      Browse (Picker, "obj/not-a-folder-for-picker");
      Assert (Picker.Failed and then Picker.Names.Is_Empty, "no stale files");
   end;
   Open (S, File, Font, 84, 36);
   Assert (S.Status = OK and then S.Flow.Pages >= 3, S.Status'Image & S.Flow.Pages'Image);
   Extend_Selection (S, True);
   Assert (Selected_Text (S) = "g", "keyboard start");
   for I in 1 .. 100 loop
      exit when S.Page > 1;
      Extend_Selection (S, True);
   end loop;
   Assert (S.Page > 1 and then Selected_Text (S)'Length > 1, "extend across page break");
   for I in 1 .. 101 loop
      exit when S.Selection_End = 0;
      Extend_Selection (S, False);
   end loop;
   Assert (S.Page = 1 and then Selected_Text (S) = "", "shrink back to origin");
   --  Sentences, for reading aloud.
   declare
      function Sentence (Text : String; From : Natural := 0) return String is
         First, Limit : Natural;
      begin
         if not Books.Sentences.Next (Text, From, First, Limit) then
            return "(none)";
         end if;
         return Text (Text'First + First .. Text'First + Limit - 1);
      end Sentence;
      Ellipsis : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#);
      Closing : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9D#);
      NBSP : constant String := Character'Val (16#C2#) & Character'Val (16#A0#);
      Long : Unbounded_String;
      First, Limit : Natural;
   begin
      Assert (Sentence ("  Hello world. Next one!") = "Hello world.", "the first");
      Assert (Sentence ("  Hello world. Next one!", 14) = "Next one!", "the next, from its space");
      Assert (Sentence ("He said ""Stop."" Then") = "He said ""Stop.""", "a closing mark kept");
      Assert (Sentence ("Er sagte Halt!" & Closing & " Dann") = "Er sagte Halt!" & Closing,
              "a closing quotation mark kept");
      Assert (Sentence ("Pi is 3.14 or so. Yes") = "Pi is 3.14 or so.", "a stop inside a number goes on");
      Assert (Sentence ("Wait" & Ellipsis & " what?") = "Wait" & Ellipsis, "an ellipsis ends one");
      Assert (Sentence ("Title" & ASCII.LF & "Text.") = "Title", "a line break ends one");
      Assert (Sentence ("Ends here  " & ASCII.LF & "x") = "Ends here", "spaces before the break left out");
      Assert (Sentence (NBSP & " Text") = "Text", "no-break space before it left out");
      Assert (Sentence ("No stop at all") = "No stop at all", "the text's end ends one");
      Assert (Sentence ("Dr. Smith came. Then") = "Dr. Smith came.", "a title's full stop ends none");
      Assert (Sentence ("J. R. R. Tolkien wrote. Then") = "J. R. R. Tolkien wrote.", "initials end none");
      Assert (Sentence ("Fruit, e.g. Apples, is good. Then") = "Fruit, e.g. Apples, is good.",
              "an abbreviation with stops inside it ends none");
      Assert (Sentence ("Das ist z.B. Obst. Ja") = "Das ist z.B. Obst.", "nor a German one, its case aside");
      Assert (Sentence ("It was 5 p.m. and late. Then") = "It was 5 p.m. and late.",
              "a word in lower case after a full stop goes on");
      Assert (Sentence ("We met Dr. Then") = "We met Dr. Then" and then Sentence ("The end. The") = "The end.",
              "a known abbreviation ends none even before a capital, an ordinary word does");
      Assert (Sentence (" " & ASCII.LF & "  ") = "(none)" and then Sentence ("") = "(none)"
              and then Sentence ("Done.", 5) = "(none)", "none left");
      for I in 1 .. 600 loop
         Append (Long, "words ");
      end loop;
      Assert (Books.Sentences.Next (To_String (Long), 0, First, Limit)
              and then Limit - First <= Books.Sentences.Max_Length and then Limit - First > 1_900
              and then Element (Long, Limit) = 's', "a long one cut at a space:" & Limit'Image);
   end;
   --  Reading aloud from the page shown: its first sentence, highlighted
   --  where drawn, then the next; past the last, none.
   declare
      Count : Natural := 0;
   begin
      Assert (Reading_Start (S) = Here (S).Offset, "from the page's start");
      Assert (Speak_From (S, Reading_Start (S)) and then S.Spoken_End > S.Spoken, "a sentence");
      Assert (not Moved_Away (S), "its page shown");
      declare
         use type Books.Types.Occurrence_ID;
         Was_In : constant Books.Types.Occurrence_ID := S.Spoken_In;
      begin
         S.Spoken_In := S.Doc.Occurrence + 1;
         Assert (Moved_Away (S), "another chapter shown");
         S.Spoken_In := Was_In;
      end;
      if S.Flow.Pages > 1 then
         --  A page turned by hand: away from it, and read on from there.
         declare
            Was : constant Positive := S.Page;
         begin
            S.Page := (if Was < S.Flow.Pages then Was + 1 else Was - 1);
            Assert (Moved_Away (S), "a page turned to by hand");
            Assert (Speak_From (S, Here (S).Offset) and then not Moved_Away (S) and then S.Page /= Was,
                    "read on from the page turned to");
            Assert (Speak_From (S, Reading_Start (S)), "again from the page");
         end;
      else
         Assert (False, "a chapter of more than one page, for turning by hand");
      end if;
      Assert (Spoken_Text (S) /= "" and then Ada.Strings.Fixed.Index (Spoken_Text (S), [ASCII.LF]) = 0
              and then Spoken_Text (S) = Slice (S.Doc.Visible, S.Spoken + 1, S.Spoken_End)
              and then Speaking_Over (S, S.Spoken, S.Spoken + 1)
              and then not Speaking_Over (S, S.Spoken_End, S.Spoken_End + 1),
              "its text, spaced, and where it is: " & Spoken_Text (S));
      while Speak_From (S, S.Spoken_End) loop
         Count := Count + 1;
         Assert (S.Page = Books.Layout.Page_At (S.Flow, S.Spoken), "its page shown");
         exit when Count > 10_000;
      end loop;
      Assert (Count > 0 and then S.Spoken_End = 0 and then Spoken_Text (S) = "", "past the last, none");
      Assert (Speak_From (S, 0), "again from the start");
      Stop_Speaking (S);
      Assert (S.Spoken_End = 0 and then not Speaking_Over (S, 0, 1_000_000), "stopped");
      S.Page := S.Flow.Pages;
      Assert (not Moved_Away (S), "nothing read, so nothing moved away from");
      S.Selection_Start := 3;
      S.Selection_End := 6;
      Assert (Reading_Start (S) = 3, "from the selection");
      Clear_Selection (S);
      S.Page := 1;
   end;
   V.Display := Spread;
   Draw (S'Access, V, Font, Batch);
   Assert (Two (V) and then V.Access_Tree.Last_Index > 12, "second column");
   Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Link and then N.Name = "go"),
           "accessible link");
   --  What a screen reader reads of a page: the page, as a document named by
   --  where it is; each paragraph whole, as one text node, however many lines
   --  it takes; a heading with its level; the selection in characters.
   declare
      Book : constant String := "obj/screen-reader.epub";
      Long : constant String := "Words run on " & Guikit.Utf8.Encode (16#E9#) & "nough to fill several lines of"
        & " the narrow column, and then some more, and then the end.";
      R : aliased Session;
      Saved : constant Display_Mode := V.Display;
      function Count (Role : Guikit.Draw.Accessibility_Role) return Natural is
         Result : Natural := 0;
      begin
         for N of V.Access_Tree loop
            Result := Result + Boolean'Pos (N.Role = Role);
         end loop;
         return Result;
      end Count;
      function Index_Of (Name : String) return Natural is
      begin
         for I in V.Access_Tree.First_Index .. V.Access_Tree.Last_Index loop
            if To_String (V.Access_Tree (I).Name) = Name then
               return I;
            end if;
         end loop;
         return 0;
      end Index_Of;
   begin
      Fixtures.Write (Book, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><h2>Two</h2><p>" & Long & "</p></body></html>"));
      Open (R, Book, Font, 200, 400);
      Assert (R.Status = OK and then R.Flow.Pages = 1, "a book for the screen reader" & R.Flow.Pages'Image);
      Assert (R.Bytes = Long_Long_Integer (Ada.Directories.Size (Book)), "its size on disk" & R.Bytes'Image);
      --  The print panel's fields, by key: copies held to 1 .. 99, and a
      --  value that does not read keeping the field.
      declare
         Panel : View;
         use type Books.Printing.Extent;
         use type Hostkit.Printing.Paper_Size;
         use type Hostkit.Printing.Paper_Orientation;
      begin
         Apply_Print (Panel, "PRINTER", "Office");
         Apply_Print (Panel, "PAGES", "WHOLE_BOOK");
         Apply_Print (Panel, "COPIES", "500");
         Apply_Print (Panel, "SIDES", "TWO");
         Apply_Print (Panel, "PAPER", "A5");
         Apply_Print (Panel, "ORIENTATION", "LANDSCAPE");
         Apply_Print (Panel, "PAPER", "napkin");
         Apply_Print (Panel, "NOTHING", "x");
         Assert (To_String (Panel.Print_Choice.Printer) = "Office"
                 and then Panel.Print_Choice.Pages = Books.Printing.Whole_Book
                 and then Panel.Print_Choice.Copies = Books.Printing.Most_Copies and then Panel.Print_Choice.Two_Sided
                 and then Panel.Print_Choice.Paper = Hostkit.Printing.A5
                 and then Panel.Print_Choice.Orientation = Hostkit.Printing.Landscape, "print fields");
         Apply_Print (Panel, "COPIES", "0");
         Assert (Panel.Print_Choice.Copies = 1, "at least one copy");
      end;
      --  A book kept as a folder: the bytes of its files, those below too;
      --  -1 for a path that cannot be read.
      declare
         Folder : constant String := "obj/sized-folder";
         Measured : Session;
      begin
         if Ada.Directories.Exists (Folder) then
            Ada.Directories.Delete_Tree (Folder);
         end if;
         Ada.Directories.Create_Path (Folder & "/OEBPS/text");
         Fixtures.Write (Folder & "/mimetype", "application/epub+zip");
         Fixtures.Write (Folder & "/OEBPS/a.css", "p {}");
         Fixtures.Write (Folder & "/OEBPS/text/c.xhtml", "<html/>");
         Prepare (Measured, Folder, 200, 400);
         Assert (Measured.Bytes = 20 + 4 + 7, "a folder's size" & Measured.Bytes'Image);
         Ada.Directories.Delete_Tree (Folder);
         Prepare (Measured, Folder, 200, 400);
         Assert (Measured.Bytes = -1, "a missing one's" & Measured.Bytes'Image);
      end;
      V.Display := Single;
      V.Spoken := Null_Unbounded_String;
      V.Announcement := Null_Unbounded_String;
      Draw (R'Access, V, Font, Batch);
      Assert (Count (Guikit.Draw.Role_Document) = 1, "one document for the page");
      Assert ((for some I in V.Access_Tree.First_Index .. V.Access_Tree.Last_Index =>
                 V.Access_Tree (I).Role = Guikit.Draw.Role_Document
                 and then Index (V.Access_Tree (I).Name, "1") > 0),
              "the page is named by where it is");
      Assert (Natural (V.Access_Details.Length) = Natural (V.Access_Tree.Length)
              and then Natural (V.Access_Spans.Length) = Natural (V.Access_Tree.Length),
              "each node has its details and its span");
      declare
         Heading : constant Natural := Index_Of ("Two" & ASCII.LF);
         Para    : constant Natural := Index_Of (Long);
      begin
         Assert (Heading > 0 and then V.Access_Tree (Heading).Role = Guikit.Draw.Role_Heading
                 and then V.Access_Details (Heading).Level = 2, "a heading with its level");
         Assert (Para > 0 and then V.Access_Tree (Para).Role = Guikit.Draw.Role_Static_Text
                 and then V.Access_Details (Para).Has_Content
                 and then To_String (V.Access_Details (Para).Content) = Long,
                 "a paragraph is one text node, whole");
         Assert ((for some Row of R.Flow.Rows => Row.First > V.Access_Spans (Para).First
                    and then Row.Limit <= V.Access_Spans (Para).Limit),
                 "the paragraph takes several lines");
         Assert (V.Access_Tree (Para).Height > 2 * Natural (R.Flow.Rows (R.Flow.Rows.Last_Index).Height) - 2,
                 "its node covers its lines");
         --  Its lines: one per row, each from the character its row starts at,
         --  where the row is drawn.
         declare
            Rows : Natural := 0;
            Second : Natural := 0;
            Lines : Guikit.Draw.Accessibility_Line_Vectors.Vector renames V.Access_Details (Para).Lines;
         begin
            for Row of R.Flow.Rows loop
               if Row.First >= V.Access_Spans (Para).First and then Row.Limit <= V.Access_Spans (Para).Limit then
                  Rows := Rows + 1;
                  if Rows = 2 then
                     Second := Row.First;
                  end if;
               end if;
            end loop;
            Assert (Natural (Lines.Length) = Rows and then Lines (1).First = 0
                    and then Lines (1).X = V.Access_Tree (Para).X and then Lines (1).Y = V.Access_Tree (Para).Y,
                    "a line per row, the first where the node starts" & Lines.Length'Image & Rows'Image);
            Assert (Byte_At (R.Doc.Visible, V.Access_Spans (Para), Lines (2).First) = Second
                    and then Lines (2).Y >= Lines (1).Y + Lines (1).Height and then Lines (2).Height > 0,
                    "the second from its row's first character, below the first");
            Assert (V.Access_Details (Heading).Lines.Is_Empty, "a one-line node has no lines");
         end;
         --  A selection of "nough" (characters 14 .. 19, the é one), shown in characters.
         Select_Bytes (R, Byte_At (R.Doc.Visible, V.Access_Spans (Para), 14),
                       Byte_At (R.Doc.Visible, V.Access_Spans (Para), 19));
         Assert (Selected_Text (R) = "nough", "a screen reader's selection selects its run");
         Draw (R'Access, V, Font, Batch);
         Assert (V.Access_Tree (Para).Selected and then V.Access_Details (Para).Selection_First = 14
                 and then V.Access_Details (Para).Selection_Last = 19, "the selection in characters");
         Assert (Byte_At (R.Doc.Visible, V.Access_Spans (Para), 13) + 2
                   = Byte_At (R.Doc.Visible, V.Access_Spans (Para), 14),
                 "a character of two bytes counts as one");
         Assert (Byte_At (R.Doc.Visible, V.Access_Spans (Para), 10_000) = V.Access_Spans (Para).Limit,
                 "an offset past the text is its end");
         Assert (Caret_At (R) = Byte_At (R.Doc.Visible, V.Access_Spans (Para), 19)
                 and then V.Access_Details (Para).Caret = 19, "the caret at the selection's end");
         --  The reading caret a screen reader moves: reported in characters,
         --  drawn before its character, and in no other node.
         declare
            Without : Natural;
         begin
            Clear_Selection (R);
            R.Caret_Chapter := 0;
            Draw (R'Access, V, Font, Batch);
            Without := Batch.Rectangle_Vertex_Count;
            Assert (V.Access_Details (Para).Caret = -1, "no caret before one is set");
            Set_Caret (R, Byte_At (R.Doc.Visible, V.Access_Spans (Para), 3));
            Draw (R'Access, V, Font, Batch);
            Assert (R.Selection_End = 0 and then V.Access_Details (Para).Caret = 3
                    and then V.Access_Details (Heading).Caret = -1
                    and then not V.Access_Tree (Para).Selected, "the caret moved, the selection gone");
            Assert (Batch.Rectangle_Vertex_Count > Without, "the caret is drawn");
            R.Caret_Chapter := Natural (R.Doc.Occurrence) + 1;
            Assert (Caret_At (R) = -1, "a caret in another chapter is not here");
         end;
         Select_Bytes (R, 2, 6);
         Set_Caret (R, Natural'Last);
         Assert (Caret_At (R) = Length (R.Doc.Visible) and then R.Selection_End = 0,
                 "a caret past the chapter is at its end, and moving it clears the selection");
         Select_Bytes (R, 5, 5);
         Assert (R.Selection_End = 0, "an empty run clears the selection");
         Select_Bytes (R, 2, Natural'Last);
         Assert (R.Selection_End = Length (R.Doc.Visible), "a run past the chapter is clamped");
         Clear_Selection (R);
      end;
      --  The settings panel: five sections, each list's value among its
      --  options, the book's text size its own, and the fields drawn with
      --  their names for a screen reader.
      declare
         use Guikit.Settings_Panel;
         Fields : constant Field_Vectors.Vector := Setting_Fields (V, R'Access);
         Sections : Natural := 0;
         Lists : Natural := 0;
         Spacing_Seen : Boolean := False;
      begin
         for F of Fields loop
            if F.Kind = Section then
               Sections := Sections + 1;
            elsif F.Kind = Toggle then
               Assert (To_String (F.Value) in "true" | "false", "a toggle on or off: " & To_String (F.Key));
            else
               Assert (F.Option_Values.Contains (F.Value), "a value among its options: " & To_String (F.Key));
               Assert (Ada.Containers."=" (F.Option_Values.Length, F.Option_Labels.Length),
                       "each option named: " & To_String (F.Key));
            end if;
            if To_String (F.Key) = "SIZE" then
               Assert (To_String (F.Value) = Ada.Strings.Fixed.Trim (R.Options.Base_Size'Image, Ada.Strings.Left),
                       "the book's text size");
            end if;
         end loop;
         Assert (Sections = 5, "five sections" & Sections'Image);
         V.Input := Settings_Form;
         Open_Settings (V, R'Access);
         Draw (R'Access, V, Font, Batch);
         Assert ((for some N of V.Access_Tree => Ada.Strings.Fixed.Index
                    (To_String (N.Name), Books.Localization.Text ("typeset.SPACING_ROW")) > 0), "its fields named");
         --  Each list a screen reader reaches tells it its value: the line
         --  spacing the book's own.
         for I in V.Access_Tree.First_Index .. V.Access_Tree.Last_Index loop
            if V.Access_Tree (I).Role = Guikit.Draw.Role_Combo_Box then
               Lists := Lists + 1;
               Assert (Length (V.Access_Details (I).Value) > 0, "a value: " & To_String (V.Access_Tree (I).Name));
               if To_String (V.Access_Tree (I).Name) = Books.Localization.Text ("typeset.SPACING_ROW") then
                  Assert (To_String (V.Access_Details (I).Value) = Books.Localization.Text ("typeset.book"),
                          "the spacing's value");
                  Spacing_Seen := True;
               end if;
            end if;
         end loop;
         Assert (Lists > 3 and then Spacing_Seen, "lists drawn" & Lists'Image);
         Assert (Settings_Close_At (V, 1, V.Height - 1), "closed by a click outside");
         V.Input := Reading;
         V.Announcement := Null_Unbounded_String;
      end;
      Assert (Length (V.Announcement) = 0, "the first page shown is not announced");
      --  Turning a page of a longer book: where to is announced, once.
      declare
         Page : constant Positive := S.Page;
      begin
         V.Spoken := Null_Unbounded_String;
         Draw (S'Access, V, Font, Batch);
         Assert (Length (V.Announcement) = 0, "a book's first frame is not announced");
         Execute (S, Font, Next);
         Draw (S'Access, V, Font, Batch);
         Assert (S.Page = Page + 1 and then Index (V.Announcement, S.Page'Image) > 0
                 and then Index (V.Announcement, S.Flow.Pages'Image) > 0,
                 "a turned page is announced: " & To_String (V.Announcement));
         V.Announcement := Null_Unbounded_String;
         Draw (S'Access, V, Font, Batch);
         Assert (Length (V.Announcement) = 0, "a page shown again is not announced again");
         Execute (S, Font, Previous);
         Draw (S'Access, V, Font, Batch);
         Assert (S.Page = Page and then Length (V.Announcement) > 0, "turning back is announced too");
         V.Announcement := Null_Unbounded_String;
      end;
      V.Display := Saved;
   end;
   declare
      Tree : constant A11y.Hosts.Tree := Guikit.Accessibility.Tree_Of (V.Access_Tree);
      pragma Unreferenced (Tree);
      X : Float := Float (Left (V) + Width (V) + 35);
      Y : Float := Float (Top (V) + 1);
      P : Positive;
   begin
      Locate (V, S, X, Y, P);
      Assert (P = 2 and then X = 3.0 and then Y = 1.0, "spread hit");
      V.Display := Continuous;
      V.Scroll := 20;
      X := Float (Left (V));
      Y := Float (Top (V) + Height (V) - 17);
      Locate (V, S, X, Y, P);
      Assert (P = 2 and then Y = 3.0, "scroll hit");
      Draw (S'Access, V, Font, Batch);
      V.Display := Single;
      V.Scroll := 0;
   end;
   for R of S.Flow.Rows loop
      Assert (Books.Layout.Page_At (S.Flow, R.First) = R.Page, "offset");
      Assert (Guikit.Utf8.Is_Valid (Slice (S.Doc.Visible, R.First + 1, R.Limit)), "line utf8");
   end loop;
   Activate (S, Font, S.Flow.Rows (1).X + 1.0, S.Flow.Rows (1).Y + 1.0);
   Assert (S.Page > 1, "fragment");
   Act (Back);
   Assert (S.Page = 1, "back");
   Act (Forward);
   Assert (S.Page > 1, "forward");
   Act (First);
   Act (Bookmark);
   Act (Next);
   Assert (S.Page = 2, "next");
   Act (Previous);
   Act (Last);
   Act (Next_Mark);
   Assert (S.Page = 1, "mark");
   Act (Bookmark);
   Assert (S.Marks.Is_Empty, "remove mark");
   Assert (Find (S, Font, "here") and then Find (S, Font, "here") and then S.Page > 1, "find next");
   Assert (Find (S, Font, "here", True) and then S.Match = 3, "find previous");
   Assert (not Find (S, Font, "never") and then not Find (S, Font, ""), "missing");
   Act (Larger);
   Act (Smaller);
   Act (Reset);
   Act (Toggle_Styles);
   Resize (S, Font, 600, 500);
   Assert (S.Notice = OK and then S.Flow.Pages = 1, "resize");
   declare
      R : constant Books.Layout.Line := S.Flow.Rows (1);
      Y : constant Float := R.Y + 1.0;
   begin
      Drag (S, R.X + R.Width - 1.0, Y, R.X + 1.0, Y);
      Assert (Selected_Text (S) = "go here", "reverse drag in logical order");
      Drag (S, -1.0, Y, 1.0, Y);
      Assert (Selected_Text (S) = "", "clear selection");
      Activate (S, Font, -2.0, Y);
      Activate (S, Font, R.X + R.Width - 1.0, Y);
   end;
   V.Panel := True;
   V.Input := Searching;
   Assert (Find (S, Font, "again"), "highlight");
   Draw (S'Access, V, Font, Batch);
   Assert (Batch.Rectangle_Vertex_Count > 18 and then Batch.Atlas_Width = 2048, "submission");
   Follow (S, Font, S.Guide.Lists (Books.Navigation.Contents).First_Element);
   Assert (S.Notice = Invalid_URI, "broken anchor");
   Draw (S'Access, V, Font, Batch);
   declare
      Stop : Books.Jobs.Cancellation;
      Flow : Books.Layout.Flow;
      Status : Code;
   begin
      S.Doc.Visible := To_Unbounded_String (String'(1 .. 32_769 => 'A'));
      Books.Layout.Reflow (S.Doc, Font, 200, 200, Stop, Flow, Status);
      Assert (Status = Too_Large and then Flow.Items.Is_Empty, "long paragraph");
      Stop.Cancel;
      Books.Layout.Reflow (S.Doc, Font, 200, 200, Stop, Flow, Status);
      Assert (Status = Stopped and then Flow.Rows.Is_Empty, "cancelled reflow");
   end;
   --  A layout in progress is charged against the reflow pool as its vectors
   --  grow, and the charge moves to the layout pool once it is built.
   declare
      use Books.Budgets;
      use type Books.Limits.Size;
      Stop : Books.Jobs.Cancellation;
      Flow : Books.Layout.Flow;
      Status : Code;
      Full : Lease;
      Text : Unbounded_String;
      Before : Books.Limits.Size;
      Long : Books.Reader.Session;
   begin
      for I in 1 .. 400 loop
         Append (Text, "<p>a few words in a paragraph</p>");
      end loop;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
                                            & To_String (Text) & "</body></html>"));
      Books.Reader.Open (Long, File, Font, 200, 200);
      Assert (Long.Status = OK, "long chapter");
      Before := Used (Layouts);
      Books.Layout.Reflow (Long.Doc, Font, 200, 200, Stop, Flow, Status);
      Assert (Status = OK and then Used (Reflows) = 0 and then Used (Layouts) > Before, "work moved to the layout"
              & Status'Image & Used (Reflows)'Image & Used (Layouts)'Image & Before'Image);
      Assert (Reserve (Full, Reflows, Capacity (Reflows)), "reflow pool taken");
      Books.Layout.Reflow (Long.Doc, Font, 200, 200, Stop, Flow, Status);
      Assert (Status = Too_Large and then Flow.Items.Is_Empty and then Used (Reflows) = Capacity (Reflows),
              "no room to lay out" & Status'Image);
      Release (Full);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
                                            & "<p>one paragraph</p></body></html>"));
      Books.Reader.Open (Long, File, Font, 200, 200);
      Assert (Reserve (Full, Reflows, Capacity (Reflows)), "reflow pool taken again");
      Books.Layout.Reflow (Long.Doc, Font, 200, 200, Stop, Flow, Status);
      Assert (Status = OK, "one paragraph needs no work charged" & Status'Image);
      Release (Full);
   end;
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>office fi fl f<i>i</i></p></body></html>"));
   Open (S, File, Font, 300, 180);
   Assert (S.Status = OK and then S.Flow.Items.Last_Index = 11 and then S.Flow.Items (2).Glyph_Index > 0
           and then S.Flow.Items (2).First = 1 and then S.Flow.Items (2).Limit = 4, "ffi source span");
   declare
      G : constant Books.Layout.Glyph := S.Flow.Items (2);
      X : constant Float := S.Flow.Rows (1).X + G.X;
      Y : constant Float := S.Flow.Rows (1).Y + 1.0;
   begin
      Drag (S, X + 0.1, Y, X + G.Advance - 0.1, Y);
      Assert (Selected_Text (S) = "ffi", "ligature hit and copy");
      Draw (S'Access, V, Font, Batch);
      Assert (Batch.Glyph_Vertex_Count > 0, "ligature rendering");
   end;
   --  DejaVu Sans kerns A V and V A closer, A A slightly apart and V V not at
   --  all: seven tight pairs narrow the first line against the second. A lone
   --  A gives the unkerned advance. Kerning continues across a text node of
   --  the same face, stops at a bold one, and placed glyphs stay contiguous.
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>AVAVAVAV</p><p>AAAAVVVV</p>"
     & "<p>A<b>V</b></p><p>A<span>V</span></p><p>A</p></body></html>"));
   Open (S, File, Font, 600, 400);
   Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 5 and then S.Flow.Items.Last_Index = 21,
           "kerning sample" & S.Flow.Rows.Last_Index'Image);
   Assert (S.Flow.Rows (1).Width < S.Flow.Rows (2).Width - 1.0,
           "kerned width" & S.Flow.Rows (1).Width'Image & S.Flow.Rows (2).Width'Image);
   Assert (S.Flow.Items (1).Advance < S.Flow.Items (21).Advance - 0.5, "A before V is kerned closer");
   Assert (S.Flow.Items (9).Advance > S.Flow.Items (21).Advance + 0.1, "A before A is kerned apart");
   Assert (abs (S.Flow.Items (17).Advance - S.Flow.Items (21).Advance) < 0.01, "no kerning into bold");
   Assert (abs (S.Flow.Items (19).Advance - S.Flow.Items (1).Advance) < 0.01, "kerning across a span");
   for I in 2 .. 8 loop
      Assert (abs (S.Flow.Items (I).X - (S.Flow.Items (I - 1).X + S.Flow.Items (I - 1).Advance)) < 0.01,
              "kerned glyphs stay contiguous");
   end loop;
   --  Mixed sizes and shifts share one baseline per row, and the row makes
   --  room for the tallest and deepest: a 36 px span, a superscript within a
   --  superscript, a raised length. Unsupported vertical-align values keep
   --  the parent's baseline.
   declare
      function Find (C : Character) return Positive is
      begin
         for I in 1 .. S.Flow.Items.Last_Index loop
            if S.Flow.Items (I).Codepoint = Character'Pos (C) then
               return I;
            end if;
         end loop;
         return 1;
      end Find;
      function Shift (C : Character) return Float is (S.Doc.Info (S.Flow.Items (Find (C)).Node).Style.Baseline);
      function Size (C : Character) return Float is (S.Doc.Info (S.Flow.Items (Find (C)).Node).Style.Size);
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>a<span style='font-size:36px'>B</span>c<sup>2<sup>3"
        & "</sup></sup><span style='vertical-align:4px'>d</span><span style='vertical-align:top'>e</span>"
        & "<sub style='vertical-align:baseline'>f</sub></p><p>x</p></body></html>"));
      Open (S, File, Font, 600, 400);
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 2, "baseline sample");
      Assert (Shift ('a') = 0.0 and then abs (Shift ('2') + 0.35 * Size ('a')) < 0.01
              and then abs (Shift ('3') - (Shift ('2') - 0.35 * Size ('2'))) < 0.01, "superscripts accumulate");
      Assert (Shift ('d') = -4.0 and then Shift ('e') = 0.0 and then Shift ('f') = 0.0, "vertical-align");
      declare
         Row : Books.Layout.Line renames S.Flow.Rows (1);
         Next : Books.Layout.Line renames S.Flow.Rows (2);
      begin
         Assert (Row.Baseline - Row.Y >= Font.Ascent * Size ('B') / 32.0 - 0.01
                 and then Row.Baseline - Row.Y >= Font.Ascent * Size ('3') / 32.0 - Shift ('3') - 0.01,
                 "the row has room above for the tallest");
         Assert (Next.Y >= Row.Baseline - Font.Descent * Size ('B') / 32.0 - 0.01, "and below for the deepest");
         for I in Row.Start_Glyph .. Row.End_Glyph loop
            Assert (S.Flow.Items (I).Rise = 0.0, "glyphs of the row share its baseline");
         end loop;
      end;
   end;
   --  Runs of letters are shaped by script: Greek and Cyrillic neighbours
   --  split the run, the Latin ffi between them still ligates, and accented
   --  Latin letters join the Latin run without breaking it.
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#3B1#) & "ffi"
     & Guikit.Utf8.Encode (16#451#) & "</p><p>" & Guikit.Utf8.Encode (16#E9#) & "ffi</p></body></html>"));
   Open (S, File, Font, 600, 400);
   Assert (S.Status = OK and then S.Flow.Items.Last_Index = 5
           and then S.Flow.Items (1).Codepoint = 16#3B1# and then S.Flow.Items (1).Glyph_Index = 0
           and then S.Flow.Items (2).Glyph_Index /= 0 and then S.Flow.Items (2).Limit - S.Flow.Items (2).First = 3
           and then S.Flow.Items (3).Codepoint = 16#451# and then S.Flow.Items (4).Codepoint = 16#E9#
           and then S.Flow.Items (5).Glyph_Index = S.Flow.Items (2).Glyph_Index,
           "script runs" & S.Flow.Items.Last_Index'Image);
   --  A ligature glyph kerns with its neighbours by glyph index, after
   --  substitution: a letter the font kerns against f takes the font's pair
   --  with the ffi ligature instead (none in DejaVu Sans), and with f alone
   --  the f pair.
   declare
      Ligature : Natural;
      Partner : Character := ' ';
      Scale : Float;
      function F_Pair (C : Character) return Float is (Font.Kerning (Character'Pos (C), Character'Pos ('f')));
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>ffi</p></body></html>"));
      Open (S, File, Font, 600, 400);
      Ligature := S.Flow.Items (1).Glyph_Index;
      Scale := S.Doc.Info (S.Flow.Items (1).Node).Style.Size / Float (Books.Layout.Raster_Size);
      for C in Character range '!' .. '~' loop
         if abs F_Pair (C) > 0.2 and then abs (F_Pair (C) - Font.Kerning_By_Index
           (Font.Glyph_Index_For (Character'Pos (C)), Ligature)) > 0.2
         then
            Partner := C;
            exit;
         end if;
      end loop;
      Assert (Ligature /= 0 and then Partner /= ' ', "a letter kerns differently against f and ffi");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Partner & "ffi</p><p>" & Partner & "f</p><p>"
        & Partner & "</p></body></html>"));
      Open (S, File, Font, 600, 400);
      Assert (S.Flow.Items.Last_Index = 5 and then S.Flow.Items (2).Glyph_Index = Ligature, "ligature sample");
      Assert (abs (S.Flow.Items (1).Advance - (S.Flow.Items (5).Advance + Scale * Font.Kerning_By_Index
                (Font.Glyph_Index_For (Character'Pos (Partner)), Ligature))) < 0.01,
              "kerned against the ligature glyph " & Partner);
      Assert (abs (S.Flow.Items (3).Advance - (S.Flow.Items (5).Advance + Scale * F_Pair (Partner))) < 0.01,
              "kerned against f");
      Assert (abs (S.Flow.Items (2).X - S.Flow.Items (1).Advance) < 0.01, "ligature placed after its kerned left");
   end;
   --  Combining marks sit where the font attaches them: an acute on A from
   --  DejaVu Sans' mark-to-base anchors, a second acute on the first by its
   --  mark-to-mark anchors. Marks take no width.
   declare
      Acute : constant String := Guikit.Utf8.Encode (16#301#);
      Found : Boolean;
      DX, DY : Float;
      Scale : Float;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>A" & Acute & Acute & "A</p><p>AA</p></body></html>"));
      Open (S, File, Font, 600, 400);
      Assert (S.Status = OK and then S.Flow.Items.Last_Index = 6, "mark sample" & S.Flow.Items.Last_Index'Image);
      Scale := S.Doc.Info (S.Flow.Items (1).Node).Style.Size / Float (Books.Layout.Raster_Size);
      Font.Mark_Offset (Font.Glyph_Index_For (Character'Pos ('A')), Font.Glyph_Index_For (16#301#),
                        Textrender.Mark_To_Base, Found, DX, DY);
      Assert (Found and then S.Flow.Items (2).Codepoint = 16#301# and then S.Flow.Items (2).Advance = 0.0
              and then abs (S.Flow.Items (2).X - (S.Flow.Items (1).X + DX * Scale)) < 0.01
              and then abs (S.Flow.Items (2).Rise - DY * Scale) < 0.01, "acute on A" & S.Flow.Items (2).Rise'Image);
      Assert (S.Flow.Items (3).Advance = 0.0 and then S.Flow.Items (3).Rise > S.Flow.Items (2).Rise + 1.0,
              "second acute on the first" & S.Flow.Items (3).Rise'Image);
      Assert (abs (S.Flow.Rows (1).Width - S.Flow.Rows (2).Width) < 0.01
              and then abs (S.Flow.Items (4).X - S.Flow.Items (1).Advance) < 0.01, "marks take no width");
   end;
   --  Right-to-left kerning, with a font of empty outlines that maps alef, bet
   --  and gimel (glyphs 1 .. 3, advance 600 of 1000) and kerns alef then bet
   --  by -200. Alef bet gimel draws gimel, bet, alef from the left: bet, the
   --  pair's left glyph, narrows. Bet alef gimel draws gimel alef bet, whose
   --  visual neighbours alef bet stored as bet alef must not kern.
   declare
      function U8 (V : Natural) return String is [1 => Character'Val (V mod 256)];
      function U16 (V : Natural) return String is (U8 (V / 256) & U8 (V));
      function U32 (V : Natural) return String is (U16 (V / 65_536) & U16 (V mod 65_536));
      function Repeat (N : Natural; S : String) return String is (if N = 0 then "" else S & Repeat (N - 1, S));
      Glyphs : constant := 5;  --  .notdef, alef, bet, gimel, U+FFFD
      Head : constant String := U32 (16#1_0000#) & U32 (16#1_0000#) & U32 (0) & U32 (16#5F0F_3CF5#) & U16 (0)
        & U16 (1000) & Repeat (4, U32 (0)) & U16 (0) & U16 (0) & U16 (1000) & U16 (1000) & U16 (0) & U16 (8)
        & U16 (2) & U16 (0) & U16 (0);
      Hhea : constant String := U32 (16#1_0000#) & U16 (800) & U16 (65_536 - 200) & U16 (0) & U16 (600)
        & Repeat (11, U16 (0)) & U16 (Glyphs);
      Cmap : constant String := U16 (0) & U16 (1) & U16 (3) & U16 (1) & U32 (12)
        & U16 (4) & U16 (40) & U16 (0) & U16 (6) & U16 (4) & U16 (1) & U16 (2)
        & U16 (16#5D2#) & U16 (16#FFFD#) & U16 (16#FFFF#) & U16 (0)
        & U16 (16#5D0#) & U16 (16#FFFD#) & U16 (16#FFFF#)
        & U16 (65_536 - 16#5CF#) & U16 (7) & U16 (1) & Repeat (3, U16 (0));
      GPOS : constant String := U16 (1) & U16 (0) & U16 (10) & U16 (30) & U16 (44)
        & U16 (1) & "hebr" & U16 (8) & U16 (4) & U16 (0) & U16 (0) & U16 (16#FFFF#) & U16 (1) & U16 (0)
        & U16 (1) & "kern" & U16 (8) & U16 (0) & U16 (1) & U16 (0)
        & U16 (1) & U16 (4) & U16 (2) & U16 (0) & U16 (1) & U16 (8)
        & U16 (1) & U16 (18) & U16 (4) & U16 (0) & U16 (1) & U16 (12)
        & U16 (1) & U16 (2) & U16 (65_536 - 200) & U16 (1) & U16 (1) & U16 (1);
      type Table is record
         Tag : String (1 .. 4);
         Data : Unbounded_String;
      end record;
      Tables : constant array (1 .. 8) of Table :=
        [("head", To_Unbounded_String (Head)), ("hhea", To_Unbounded_String (Hhea)),
         ("maxp", To_Unbounded_String (U32 (16#5000#) & U16 (Glyphs))),
         ("hmtx", To_Unbounded_String (Repeat (Glyphs, U16 (600) & U16 (0)))),
         ("cmap", To_Unbounded_String (Cmap)), ("loca", To_Unbounded_String (Repeat (Glyphs + 1, U16 (0)))),
         ("glyf", To_Unbounded_String (U32 (0))), ("GPOS", To_Unbounded_String (GPOS))];
      Directory, Data : Unbounded_String;
      Path : constant String := "obj/rtl-kern.ttf";
      Hebrew : Textrender.Renderer;
      Stop : Books.Jobs.Cancellation;
      Flow : Books.Layout.Flow;
      Status : Code;
      Alef : constant String := Guikit.Utf8.Encode (16#5D0#);
      Bet : constant String := Guikit.Utf8.Encode (16#5D1#);
      Gimel : constant String := Guikit.Utf8.Encode (16#5D2#);
      use type Textrender.Status_Code;
   begin
      for T of Tables loop
         Append (Directory, T.Tag & U32 (0) & U32 (12 + 16 * Tables'Length + Length (Data)) & U32 (Length (T.Data)));
         Append (Data, T.Data & Repeat ((4 - Length (T.Data) mod 4) mod 4, U8 (0)));
      end loop;
      Fixtures.Write (Path, U32 (16#1_0000#) & U16 (Tables'Length) & Repeat (3, U16 (0)) & To_String (Directory)
                      & To_String (Data));
      Assert (Hebrew.Load_Font (Path, Books.Layout.Raster_Size, 32, 40, 512, 512) = Textrender.Success,
              "kerned Hebrew font");
      Assert (Hebrew.Kerning (16#5D0#, 16#5D1#) < -1.0 and then Hebrew.Kerning (16#5D1#, 16#5D0#) = 0.0,
              "font kerns alef bet only");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Alef & Bet & Gimel & "</p><p>"
        & Bet & Alef & Gimel & "</p></body></html>"));
      Open (S, File, Font, 600, 400);
      Assert (S.Status = OK, "Hebrew sample");
      Books.Layout.Reflow (S.Doc, Hebrew, 600, 400, Stop, Flow, Status);
      Assert (Status = OK and then Flow.Rows.Last_Index = 2 and then Flow.Items.Last_Index = 6,
              "Hebrew layout" & Status'Image & Flow.Items.Last_Index'Image);
      Assert (Flow.Items (1).Codepoint = 16#5D2# and then Flow.Items (2).Codepoint = 16#5D1#
              and then Flow.Items (3).Codepoint = 16#5D0#, "visual order");
      Assert (Flow.Items (2).Advance < Flow.Items (1).Advance - 1.0
              and then abs (Flow.Items (3).Advance - Flow.Items (1).Advance) < 0.01,
              "right-to-left pair kerned on its left glyph" & Flow.Items (1).Advance'Image
              & Flow.Items (2).Advance'Image);
      for I in 5 .. 6 loop
         Assert (abs (Flow.Items (I).Advance - Flow.Items (4).Advance) < 0.01, "stored bet alef does not kern");
      end loop;
      Assert (abs (Flow.Rows (1).Width - (Flow.Rows (2).Width + Flow.Items (2).Advance - Flow.Items (1).Advance))
              < 0.01, "measured as placed");
      for I in 2 .. 3 loop
         Assert (abs (Flow.Items (I).X - (Flow.Items (I - 1).X + Flow.Items (I - 1).Advance)) < 0.01,
                 "kerned right-to-left glyphs stay contiguous");
      end loop;
   end;
   --  Cursive attachment, with a font of empty outlines that maps beh (glyph
   --  1, advance 600 of 1000) and joins it to itself under arab curs with the
   --  RightToLeft flag: entry anchor (500, 0), exit anchor (0, 100). Three
   --  behs draw from the left as the third, second and first: the second and
   --  third take 500 as their advance, and each earlier letter sits 100 lower.
   declare
      function U8 (V : Natural) return String is [1 => Character'Val (V mod 256)];
      function U16 (V : Natural) return String is (U8 (V / 256) & U8 (V));
      function U32 (V : Natural) return String is (U16 (V / 65_536) & U16 (V mod 65_536));
      function Repeat (N : Natural; S : String) return String is (if N = 0 then "" else S & Repeat (N - 1, S));
      Glyphs : constant := 3;  --  .notdef, beh, U+FFFD
      Head : constant String := U32 (16#1_0000#) & U32 (16#1_0000#) & U32 (0) & U32 (16#5F0F_3CF5#) & U16 (0)
        & U16 (1000) & Repeat (4, U32 (0)) & U16 (0) & U16 (0) & U16 (1000) & U16 (1000) & U16 (0) & U16 (8)
        & U16 (2) & U16 (0) & U16 (0);
      Hhea : constant String := U32 (16#1_0000#) & U16 (800) & U16 (65_536 - 200) & U16 (0) & U16 (600)
        & Repeat (11, U16 (0)) & U16 (Glyphs);
      Cmap : constant String := U16 (0) & U16 (1) & U16 (3) & U16 (1) & U32 (12)
        & U16 (4) & U16 (40) & U16 (0) & U16 (6) & U16 (4) & U16 (1) & U16 (2)
        & U16 (16#628#) & U16 (16#FFFD#) & U16 (16#FFFF#) & U16 (0)
        & U16 (16#628#) & U16 (16#FFFD#) & U16 (16#FFFF#)
        & U16 (65_536 - 16#627#) & U16 (5) & U16 (1) & Repeat (3, U16 (0));
      GPOS : constant String := U16 (1) & U16 (0) & U16 (10) & U16 (30) & U16 (44)
        & U16 (1) & "arab" & U16 (8) & U16 (4) & U16 (0) & U16 (0) & U16 (16#FFFF#) & U16 (1) & U16 (0)
        & U16 (1) & "curs" & U16 (8) & U16 (0) & U16 (1) & U16 (0)
        & U16 (1) & U16 (4) & U16 (3) & U16 (1) & U16 (1) & U16 (8)
        & U16 (1) & U16 (10) & U16 (1) & U16 (16) & U16 (22) & U16 (1) & U16 (1) & U16 (1)
        & U16 (1) & U16 (500) & U16 (0) & U16 (1) & U16 (0) & U16 (100);
      type Table is record
         Tag : String (1 .. 4);
         Data : Unbounded_String;
      end record;
      --  In tag order, with the directory's search fields, as shaping's validation asks.
      Tables : constant array (1 .. 8) of Table :=
        [("GPOS", To_Unbounded_String (GPOS)), ("cmap", To_Unbounded_String (Cmap)),
         ("glyf", To_Unbounded_String (U32 (0))), ("head", To_Unbounded_String (Head)),
         ("hhea", To_Unbounded_String (Hhea)), ("hmtx", To_Unbounded_String (Repeat (Glyphs, U16 (600) & U16 (0)))),
         ("loca", To_Unbounded_String (Repeat (Glyphs + 1, U16 (0)))),
         ("maxp", To_Unbounded_String (U32 (16#5000#) & U16 (Glyphs)))];
      Directory, Data : Unbounded_String;
      Path : constant String := "obj/cursive.ttf";
      --  The table checksum: the sum of its big-endian 32-bit words, zero padded.
      function Checksum (Data : String) return String is
         Padded : constant String := Data & Repeat ((4 - Data'Length mod 4) mod 4, U8 (0));
         Sum : Long_Long_Integer := 0;
      begin
         for I in 0 .. Padded'Length / 4 - 1 loop
            Sum := (Sum + Long_Long_Integer (Character'Pos (Padded (Padded'First + 4 * I))) * 16#100_0000#
                    + Long_Long_Integer (Character'Pos (Padded (Padded'First + 4 * I + 1))) * 16#1_0000#
                    + Long_Long_Integer (Character'Pos (Padded (Padded'First + 4 * I + 2))) * 16#100#
                    + Long_Long_Integer (Character'Pos (Padded (Padded'First + 4 * I + 3)))) mod 2 ** 32;
         end loop;
         return U16 (Natural (Sum / 65_536)) & U16 (Natural (Sum mod 65_536));
      end Checksum;
      Arabic : Textrender.Renderer;
      Stop : Books.Jobs.Cancellation;
      Flow : Books.Layout.Flow;
      Status : Code;
      Beh : constant String := Guikit.Utf8.Encode (16#628#);
      use type Textrender.Status_Code;
   begin
      for T of Tables loop
         Append (Directory, T.Tag & Checksum (To_String (T.Data)) & U32 (12 + 16 * Tables'Length + Length (Data))
                 & U32 (Length (T.Data)));
         Append (Data, T.Data & Repeat ((4 - Length (T.Data) mod 4) mod 4, U8 (0)));
      end loop;
      Fixtures.Write (Path, U32 (16#1_0000#) & U16 (Tables'Length) & U16 (128) & U16 (3) & U16 (0)
                      & To_String (Directory) & To_String (Data));
      Assert (Arabic.Load_Font (Path, Books.Layout.Raster_Size, 32, 40, 512, 512) = Textrender.Success,
              "cursive Arabic font");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Beh & Beh & Beh & "</p></body></html>"));
      Open (S, File, Font, 600, 400);
      Assert (S.Status = OK, "cursive sample");
      Books.Layout.Reflow (S.Doc, Arabic, 600, 400, Stop, Flow, Status);
      Assert (Status = OK and then Flow.Items.Last_Index = 3, "cursive layout" & Flow.Items.Last_Index'Image);
      declare
         Unit : constant Float := S.Doc.Info (Flow.Items (1).Node).Style.Size / 1000.0;
         function Near (A, B : Float) return Boolean is (abs (A - B) < 0.01);
      begin
         Assert (Flow.Items (1).First = 4 and then Flow.Items (3).First = 0, "right to left");
         Assert (Near (Flow.Items (1).Advance, 500.0 * Unit) and then Near (Flow.Items (2).Advance, 500.0 * Unit)
                 and then Near (Flow.Items (3).Advance, 600.0 * Unit),
                 "entry meets exit" & Flow.Items (1).Advance'Image & Flow.Items (3).Advance'Image);
         Assert (Near (Flow.Items (1).Rise, 0.0) and then Near (Flow.Items (2).Rise, -100.0 * Unit)
                 and then Near (Flow.Items (3).Rise, -200.0 * Unit),
                 "earlier letters lower along the chain" & Flow.Items (2).Rise'Image & Flow.Items (3).Rise'Image);
         Assert (Near (Flow.Rows (1).Width, 1600.0 * Unit), "measured as placed" & Flow.Rows (1).Width'Image);
      end;
   end;
   --  A Han character DejaVu Sans lacks is drawn from a host fallback font,
   --  when the host has one that maps it.
   if Font.Can_Draw (16#4E2D#) then
      Assert (Font.Font_Index_For (16#4E2D#) > 0, "Han comes from a fallback font");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#4E2D#)
        & "</p></body></html>"));
      Open (S, File, Font, 300, 180);
      Assert (S.Status = OK and then S.Flow.Items.Last_Index = 1 and then S.Flow.Items (1).Codepoint = 16#4E2D#
              and then S.Flow.Items (1).Advance > 1.0, "fallback glyph laid out");
      Draw (S'Access, V, Font, Batch);
      Assert (Batch.Glyph_Vertex_Count > 0, "fallback glyph drawn");
   end if;
   --  Decomposed Korean, a leading and a vowel jamo as macOS writes them, is
   --  composed into the syllable of the font that draws Hangul: one glyph,
   --  one cluster of both jamo, the glyph of the precomposed syllable;
   --  shaped by the font, or, where Books cannot shape with it (a font
   --  larger than it reads for shaping), as the precomposed codepoint.
   if Font.Can_Draw (16#AC00#) and then Font.Font_Index_For (16#AC00#) > 0
     and then Font.Font_Index_For (16#1100#) = Font.Font_Index_For (16#AC00#)
   then
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#1100#)
        & Guikit.Utf8.Encode (16#1161#) & " " & Guikit.Utf8.Encode (16#AC00#) & "</p></body></html>"));
      Open (S, File, Font, 300, 180);
      Assert (S.Status = OK and then S.Flow.Items.Last_Index >= 2, "Korean laid out" & S.Status'Image);
      declare
         Syllable : Books.Layout.Glyph renames S.Flow.Items (1);
         Precomposed : Books.Layout.Glyph renames S.Flow.Items (S.Flow.Items.Last_Index);
      begin
         Assert (((Syllable.Font_Index = Font.Font_Index_For (16#AC00#)
                   and then Syllable.Glyph_Index = Font.Glyph_Index_For (16#AC00#))
                  or else (Syllable.Glyph_Index = 0 and then Syllable.Codepoint = 16#AC00#))
                 and then Syllable.First = 0 and then Syllable.Limit = 6
                 and then S.Flow.Items (2).First >= 6,
                 "jamo composed into their syllable" & Syllable.Glyph_Index'Image & Syllable.Limit'Image);
         Assert (Precomposed.Glyph_Index = Syllable.Glyph_Index and then Precomposed.Advance > 1.0
                 and then abs (Precomposed.Advance - Syllable.Advance) < 0.01,
                 "the same glyph as the precomposed syllable" & Precomposed.Glyph_Index'Image);
      end;
      Draw (S'Access, V, Font, Batch);
      Assert (Batch.Glyph_Vertex_Count > 0, "Korean drawn");
   end if;
   --  Old Hangul: a chapter with an archaic jamo loads the face of last
   --  resort (Noto Sans CJK's Korean face), which no renderer loads before;
   --  the syllable hon (hieuh, arae-a, nieun) is shaped in it, one cluster of
   --  all three jamo with every glyph from that face. A renderer that draws
   --  loads it at the same place in its chain.
   if Books.Last_Resort.Path /= "" then
      Assert (not Books.Last_Resort.Wanted and then Books.Last_Resort.Index (Font) = 0,
              "the face of last resort not loaded before Old Hangul");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#1112#)
        & Guikit.Utf8.Encode (16#119E#) & Guikit.Utf8.Encode (16#11AB#) & " x</p></body></html>"));
      Open (S, File, Font, 300, 180);
      Assert (S.Status = OK and then Books.Last_Resort.Wanted and then Books.Last_Resort.Index (Font) /= 0,
              "Old Hangul loads the face of last resort" & S.Status'Image);
      declare
         Old : constant Natural := Books.Last_Resort.Index (Font);
         Count : Natural := 0;
         Drawing : Textrender.Renderer;
      begin
         for G of S.Flow.Items loop
            if G.First < 9 then
               Count := Count + 1;
               Assert (G.Font_Index = Old and then G.Glyph_Index /= 0 and then G.First = 0 and then G.Limit = 9,
                       "Old Hangul shaped in it:" & G.Font_Index'Image & G.Glyph_Index'Image & G.Limit'Image);
            end if;
         end loop;
         Assert (Count > 0, "Old Hangul glyphs");
         Assert (Books.Rendering.Initialize (Drawing), "a drawing renderer");
         Draw (S'Access, V, Drawing, Batch);
         Assert (Books.Last_Resort.Index (Drawing) = Old and then Batch.Glyph_Vertex_Count > 0,
                 "drawn from the same face" & Books.Last_Resort.Index (Drawing)'Image);
      end;
   end if;
   --  Devanagari from a host fallback font is shaped in that font: the vowel
   --  sign i is written after ka and drawn before it, one cluster of both.
   if Font.Can_Draw (16#915#) and then Font.Font_Index_For (16#915#) > 0 then
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#915#)
        & Guikit.Utf8.Encode (16#93F#) & " x</p></body></html>"));
      Open (S, File, Font, 300, 180);
      Assert (S.Status = OK and then S.Flow.Items.Last_Index >= 4, "Devanagari laid out" & S.Status'Image);
      declare
         Source : constant Natural := Font.Font_Index_For (16#915#);
         First : Books.Layout.Glyph renames S.Flow.Items (1);
         Second : Books.Layout.Glyph renames S.Flow.Items (2);
      begin
         Assert (First.Font_Index = Source and then Second.Font_Index = Source
                 and then Second.Glyph_Index = Font.Glyph_Index_For (16#915#)
                 and then First.Glyph_Index /= Second.Glyph_Index,
                 "vowel sign i drawn before ka in the fallback font" & First.Glyph_Index'Image
                 & Second.Glyph_Index'Image & Font.Glyph_Index_For (16#915#)'Image);
         Assert (First.First = 0 and then First.Limit = 6 and then Second.First = 0 and then Second.Limit = 6,
                 "one cluster for the syllable");
         Assert (First.X < Second.X, "the vowel sign stands left of ka");
      end;
      Draw (S'Access, V, Font, Batch);
      Assert (Batch.Glyph_Vertex_Count > 0, "Devanagari drawn");
      --  The anusvara over ka sits where the font's abvm anchors put it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#915#)
        & Guikit.Utf8.Encode (16#902#) & "</p></body></html>"));
      Open (S, File, Font, 300, 180);
      Assert (S.Status = OK and then S.Flow.Items.Last_Index = 2,
              "ka anusvara laid out" & S.Flow.Items.Last_Index'Image);
      declare
         Ka : Books.Layout.Glyph renames S.Flow.Items (1);
         Mark : Books.Layout.Glyph renames S.Flow.Items (2);
         Scale : constant Float := S.Doc.Info (Ka.Node).Style.Size / Float (Books.Layout.Raster_Size);
         Found : Boolean;
         DX, DY : Float;
      begin
         Font.Mark_Offset (Ka.Glyph_Index, Mark.Glyph_Index, Textrender.Mark_To_Base, Found, DX, DY, Ka.Font_Index);
         if Found then
            Assert (Mark.Advance = 0.0 and then Mark.X > Ka.X and then Mark.X < Ka.X + Ka.Advance
                    and then abs (Mark.X - Ka.X - DX * Scale) < 0.01,
                    "anusvara on its anchor over ka" & Mark.X'Image & Ka.X'Image & Ka.Advance'Image);
         end if;
      end;
   end if;
   --  Khmer and Myanmar from a host fallback font are shaped by their own
   --  shapers: a pre-base vowel sign written after its consonant is drawn
   --  before it, one cluster of both.
   for Pair of Pre_Base_Pairs loop
      if Font.Can_Draw (Pair (1)) and then Font.Font_Index_For (Pair (1)) > 0 then
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (Pair (1))
           & Guikit.Utf8.Encode (Pair (2)) & " x</p></body></html>"));
         Open (S, File, Font, 300, 180);
         Assert (S.Status = OK and then S.Flow.Items.Last_Index >= 4, "pre-base pair laid out" & Pair (1)'Image);
         declare
            First : Books.Layout.Glyph renames S.Flow.Items (1);
            Second : Books.Layout.Glyph renames S.Flow.Items (2);
         begin
            Assert (First.Font_Index = Font.Font_Index_For (Pair (1))
                    and then Second.Glyph_Index = Font.Glyph_Index_For (Pair (1))
                    and then First.Glyph_Index /= Second.Glyph_Index
                    and then First.First = 0 and then First.Limit = 6 and then Second.Limit = 6
                    and then First.X < Second.X,
                    "the vowel sign drawn before its consonant" & Pair (1)'Image & First.Glyph_Index'Image
                    & Second.Glyph_Index'Image);
         end;
      end if;
   end loop;
   --  The chrome scales with the display: toolbar buttons and the text area's top.
   declare
      Button_Height : Natural := 0;
      Saved : constant View := V;
   begin
      V.Input := Reading;
      V.Focus_Mode := False;
      V.Scale := 2.0;
      Draw (S'Access, V, Font, Batch);
      for N of V.Access_Tree loop
         if N.Role = Guikit.Draw.Role_Button and then N.Y = Toolbar_Top (V) and then Button_Height = 0 then
            Button_Height := N.Height;
         end if;
      end loop;
      Assert (Button_Height = 116 and then Books.Rendering.Top (V) = 168 and then Books.Rendering.Px (V, 28) = 56,
              "chrome at scale 2" & Button_Height'Image);
      V := Saved;
      Draw (S'Access, V, Font, Batch);
   end;
   --  ::first-line restyles a block's first line only: larger, uppercase and
   --  red, where its text inherits those; an em keeps its own color. The
   --  line breaks for the larger text; the chapter's text is unchanged.
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>p::first-line {font-size:2em;"
     & "text-transform:uppercase;color:red} p {font-size:16px}</style></head><body><p>alpha <em style='color:blue'>"
     & "beta</em> gamma delta epsilon zeta eta theta iota kappa lambda mu nu xi omicron pi rho sigma tau upsilon"
     & " phi chi psi omega</p></body></html>"));
   Open (S, File, Font, 300, 600);
   declare
      Items : Books.Layout.Glyphs.Vector renames S.Flow.Items;
      Rows : Books.Layout.Lines.Vector renames S.Flow.Rows;
      First_Row_End : constant Natural := Rows (1).End_Glyph;
      Lowered : Boolean := True;
   begin
      Assert (S.Status = OK and then Rows.Last_Index >= 3 and then Index (S.Doc.Visible, "alpha beta") /= 0,
              "first-line laid out");
      Assert (Items (1).Codepoint = Character'Pos ('A') and then Items (1).Line_Style /= 0
              and then S.Flow.Line_Nodes (Items (1).Line_Style).Style.Size = 32.0
              and then S.Flow.Line_Nodes (Items (1).Line_Style).Style.Foreground = "red", "first line restyled");
      Assert (Items (7).Codepoint = Character'Pos ('B') and then Items (7).Line_Style /= 0
              and then S.Flow.Line_Nodes (Items (7).Line_Style).Style.Foreground = "blue"
              and then S.Flow.Line_Nodes (Items (7).Line_Style).Style.Size = 32.0, "own color kept");
      for K in First_Row_End + 1 .. Items.Last_Index loop
         Lowered := Lowered and then Items (K).Line_Style = 0 and then Items (K).Codepoint not in 65 .. 90;
      end loop;
      --  The first line fits at its own size, and the next fills its row at the normal one.
      Assert (Rows (1).Width <= 300.0 and then Rows (2).Width > 250.0,
              "lines broken for their sizes" & Rows (1).Width'Image & Rows (2).Width'Image);
      Assert (Lowered and then Rows (1).Height > Rows (2).Height + 5.0, "later lines as before"
              & Rows (1).Height'Image & Rows (2).Height'Image);
   end;
   Draw (S'Access, V, Font, Batch);
   Assert (Batch.Glyph_Vertex_Count > 0, "first line drawn");
   --  Arabic is shaped with its font's GSUB, in whichever font of the chain
   --  draws it, and placed right to left: beh beh is an initial and a final
   --  form, lam alef one ligature.
   if Font.Can_Draw (16#628#) and then Font.Glyph_Index_For (16#FE91#) /= 0 then
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#628#)
        & Guikit.Utf8.Encode (16#628#) & " " & Guikit.Utf8.Encode (16#644#) & Guikit.Utf8.Encode (16#627#)
        & "</p></body></html>"));
      Open (S, File, Font, 300, 180);
      Assert (S.Status = OK and then S.Flow.Items.Last_Index = 4, "Arabic laid out" & S.Flow.Items.Last_Index'Image);
      declare
         Items : Books.Layout.Glyphs.Vector renames S.Flow.Items;
      begin
         --  Visual order: lam alef, the space, then the final beh and the initial one.
         Assert (Items (1).Glyph_Index = Font.Glyph_Index_For (16#FEFB#) and then Items (1).First = 5
                 and then Items (1).Limit = 9, "lam alef ligature" & Items (1).Glyph_Index'Image);
         Assert (Items (3).Glyph_Index = Font.Glyph_Index_For (16#FE90#) and then Items (3).First = 2
                 and then Items (4).Glyph_Index = Font.Glyph_Index_For (16#FE91#) and then Items (4).First = 0,
                 "final and initial beh" & Items (3).Glyph_Index'Image & Items (4).Glyph_Index'Image);
         for I in 2 .. 4 loop
            Assert (Items (I).X >= Items (I - 1).X + Items (I - 1).Advance - 0.01, "right to left, side by side");
         end loop;
      end;
      Draw (S'Access, V, Font, Batch);
      Assert (Batch.Glyph_Vertex_Count > 0, "Arabic drawn");
   end if;
   --  Devanagari inside a Hebrew paragraph is shaped too.
   if Font.Can_Draw (16#915#) and then Font.Font_Index_For (16#915#) > 0 and then Font.Can_Draw (16#5D0#) then
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>" & Guikit.Utf8.Encode (16#5D0#) & " "
        & Guikit.Utf8.Encode (16#915#) & Guikit.Utf8.Encode (16#93F#) & "</p></body></html>"));
      Open (S, File, Font, 300, 180);
      Assert (S.Status = OK and then S.Flow.Items.Last_Index = 4, "mixed paragraph" & S.Flow.Items.Last_Index'Image);
      declare
         Ka : constant Positive := (if S.Flow.Items (1).First = 3 then 2 else 4);
      begin
         Assert (S.Flow.Items (Ka).Glyph_Index = Font.Glyph_Index_For (16#915#)
                 and then S.Flow.Items (Ka - 1).First = 3 and then S.Flow.Items (Ka - 1).Glyph_Index /= 0
                 and then S.Flow.Items (Ka - 1).Font_Index = Font.Font_Index_For (16#915#),
                 "vowel sign i before ka in a right-to-left paragraph");
      end;
   end if;
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>top</p>"
     & "<p style='break-inside:avoid'>aaa aaa aaa</p></body></html>"));
   Open (S, File, Font, 46, 90);
   Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 4 and then S.Flow.Rows (1).Page = 1
           and then S.Flow.Rows (2).Page = 2 and then S.Flow.Rows (2).Y = 0.0
           and then S.Flow.Rows (4).Page = 2, "keep a fitting paragraph together");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>aaa aaa aaa aaa</p></body></html>"));
   Open (S, File, Font, 46, 90);
   Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 4 and then S.Flow.Rows (2).Page = 1
           and then S.Flow.Rows (3).Page = 2 and then S.Flow.Rows (4).Page = 2, "avoid lone final line");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body style='widows:3;orphans:2'>"
     & "<p style='widows:inherit;orphans:unset'>aaa aaa aaa aaa aaa</p></body></html>"));
   Open (S, File, Font, 46, 110);
   Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 5 and then S.Flow.Rows (2).Page = 1
           and then S.Flow.Rows (3).Page = 2 and then S.Flow.Rows (3).Y = 0.0
           and then Books.Layout.Page_At (S.Flow, S.Flow.Rows (4).First) = 2, "three inherited widows");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>top</p>"
     & "<p style='orphans:3;widows:1'>aaa aaa aaa aaa aaa</p></body></html>"));
   Open (S, File, Font, 46, 90);
   Assert (S.Status = OK and then S.Flow.Rows (2).Page = 2 and then S.Flow.Rows (4).Page = 2
           and then S.Flow.Rows (5).Page = 3 and then S.Flow.Pages = 3, "orphans on a partial page");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
     & "<p style='widows:2147483647;orphans:initial'>aaa aaa aaa aaa</p></body></html>"));
   Open (S, File, Font, 46, 90);
   Assert (S.Status = OK and then S.Flow.Rows (3).Page = 1 and then S.Flow.Rows (4).Page = 2,
           "impossible line count still makes progress");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p style='text-align:center'>abc<br/><br/>"
     & "def</p><p style='text-align:right'>xyz</p></body></html>"));
   Open (S, File, Font, 250, 32);
   Assert (S.Status = OK and then S.Flow.Rows (1).X > 0.0 and then S.Flow.Rows.Last_Element.X > 150.0,
           "aligned lines");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><ol><li style='border:1px solid red;"
     & "color:#800;background:#ff0000'>red</li><li style='list-style-type:disc'>disc</li></ol>"
     & "<table><tr><th>A</th><th>B</th></tr><tr><td>wide</td><td>D</td></tr></table></body></html>"));
   Open (S, File, Font, 250, 320);
   Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 4 and then S.Flow.Rows (1).X > 32.0, "list inset");
   Assert (S.Flow.Items (S.Flow.Rows (3).End_Glyph).X = S.Flow.Items (S.Flow.Rows (4).End_Glyph).X
           and then S.Flow.Items (S.Flow.Rows (4).End_Glyph).X > 125.0, "aligned table cells, the wider first");
   Draw (S'Access, V, Font, Batch);
   Assert (Batch.Glyph_Vertex_Count > 0, "decorated table and list");
   --  Nested boxes: a box's top margin collapses with the margin before it,
   --  its padding keeps its first child's margin from collapsing through,
   --  and its bottom padding and margin follow its last child. The box's
   --  background is recorded once, reaching over its padding.
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>x</p><div style='margin:20px 0;padding:10px;"
     & "background:#ff0'><p style='margin-top:30px'>a</p><p>b</p></div><p>y</p></body></html>"));
   Open (S, File, Font, 300, 600);
   declare
      Paragraph : constant Float := S.Doc.Info (S.Doc.Tree (S.Flow.Items (1).Node).Parent).Style.Margin.Bottom;
      Gap : constant Float := Float'Max (20.0, Paragraph);
      function Bottom (R : Positive) return Float is (S.Flow.Rows (R).Y + S.Flow.Rows (R).Height);
   begin
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 4 and then S.Flow.Decorations.Last_Index = 1,
              "nested box sample");
      Assert (abs (S.Flow.Rows (2).Y - (Bottom (1) + Gap + 10.0 + 30.0)) < 0.01, "collapsed margin, padding");
      Assert (abs (S.Flow.Rows (3).Y - (Bottom (2) + Paragraph)) < 0.01, "siblings inside the box");
      Assert (abs (S.Flow.Rows (4).Y - (Bottom (3) + Paragraph + 10.0 + 20.0)) < 0.01, "after the box");
      declare
         D : constant Books.Layout.Box := S.Flow.Decorations (1);
      begin
         Assert (D.First_Row = 2 and then D.Last_Row = 3 and then abs (D.Above - 40.0) < 0.01
                 and then abs (D.Below - (Paragraph + 10.0)) < 0.01 and then D.X = 0.0 and then D.Width = 300.0,
                 "the box spans its padding");
      end;
      Draw (S'Access, V, Font, Batch);
      --  Scrolled so the first rows are cut off at the top, the selection and
      --  the box's background stay inside the text area, not over the bars.
      S.Selection_Start := 0;
      S.Selection_End := Length (S.Doc.Visible);
      V.Display := Continuous;
      V.Scroll := Integer (S.Flow.Rows (2).Y) + 3;
      --  The toolbar, shown while a search is typed, lights its own buttons
      --  and search box: what is drawn there is passed over. A selection
      --  past the clip would show between it and the text area's top.
      Draw (S'Access, V, Font, Batch);
      declare
         Pixel_Top : constant Float := Float (Top (V)) / Float (Batch.Height) * 2.0 - 1.0 - 0.001;
         Selected : Natural := 0;
         function In_Toolbar (Corner : Guikit.Vulkan.Vertex) return Boolean is
           ((1.0 - Corner.Y) / 2.0 * Float (Batch.Height) <= Float (Toolbar_Top (V) + Books.Rendering.Px (V, 58)));
      begin
         Assert (Top (V) >= Toolbar_Top (V) + Books.Rendering.Px (V, 58), "the text area below the toolbar");
         for I in 1 .. Batch.Rectangle_Vertex_Count loop
            declare
               Corner : Guikit.Vulkan.Vertex renames Batch.Vertices (I);
               use type Guikit.Draw.Render_Color;
            begin
               if Corner.Color in Guikit.Draw.Selection_Color | Guikit.Draw.Alternate_Row_Color
                 and then not In_Toolbar (Corner)
               then
                  Selected := Selected + 1;
                  Assert (-Corner.Y >= Pixel_Top, "rectangles clipped to the text area");
               end if;
            end;
         end loop;
         Assert (Selected > 0, "selection drawn");
      end;
      V.Display := Single;
      V.Scroll := 0;
      --  A background reflow hands the boxes back with the rows.
      declare
         Worker : Books.Reader.Session;
      begin
         S.Pending := Books.Reader.Paginate;
         S.Target_Width := 200;
         S.Target_Height := 600;
         Books.Reader.Start_Work (S, Worker);
         Books.Reader.Process (Worker, Font);
         Books.Reader.Collect (S, Worker);
         Assert (S.Flow.Decorations.Last_Index = 1 and then S.Flow.Decorations (1).Width = 200.0
                 and then S.Flow.Decorations (1).Last_Row <= S.Flow.Rows.Last_Index, "reflowed boxes");
      end;
   end;
   --  Borders are drawn side by side: one rectangle for a bottom border alone,
   --  four for a box bordered all round, whose top border moves its first row
   --  down by its width.
   declare
      Dark : Natural := 0;  --  Rectangles in the muted tone of the last call.
      function Edges_Drawn (Style : String; First_Y : out Float) return Natural is
         Count : Natural := 0;
      begin
         Dark := 0;
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body><div style='" & Style & "'><p>a</p></div>"
           & "</body></html>"));
         Open (S, File, Font, 300, 600);
         Draw (S'Access, V, Font, Batch);
         First_Y := S.Flow.Rows (1).Y;
         for I in 1 .. Batch.Rectangle_Vertex_Count loop
            declare
               use type Guikit.Draw.Render_Color;
            begin
               if Batch.Vertices (I).Color = Guikit.Draw.Border_Color then
                  Count := Count + 1;
               elsif Batch.Vertices (I).Color = Guikit.Draw.Muted_Text_Color then
                  Dark := Dark + 1;
               end if;
            end;
         end loop;
         return Count;
      end Edges_Drawn;
      None_Y, Bottom_Y, All_Y : Float;
      None : constant Natural := Edges_Drawn ("margin:0", None_Y);
      Bottom : constant Natural := Edges_Drawn ("border-bottom:4px solid", Bottom_Y) - None;
      Around : constant Natural := Edges_Drawn ("border:4px solid", All_Y) - None;
   begin
      Assert (Bottom > 0 and then Around = 4 * Bottom, "border sides drawn" & Bottom'Image & Around'Image);
      Assert (Bottom_Y = None_Y and then abs (All_Y - (None_Y + 4.0)) < 0.01, "a top border moves the first row");
      declare
         Unused : Float;
         Double : constant Natural := Edges_Drawn ("border-bottom:4px double", Unused) - None;
         Dashed : constant Natural := Edges_Drawn ("border-bottom:4px dashed", Unused) - None;
         Tinted : constant Natural := Edges_Drawn ("border:4px solid;border-top-color:red", Unused) - None;
         --  Shaded borders: the light tone is the border color, the dark a muted one.
         Inset : constant Natural := Edges_Drawn ("border:4px inset", Unused) - None;
         Inset_Dark : constant Natural := Dark;
         Groove : constant Natural := Edges_Drawn ("border:4px groove", Unused) - None;
         Groove_Dark : constant Natural := Dark;
      begin
         Assert (Inset = 2 * Bottom and then Inset_Dark = 2 * Bottom and then Groove = 4 * Bottom
                 and then Groove_Dark = 4 * Bottom,
                 "shaded borders" & Inset'Image & Inset_Dark'Image & Groove'Image & Groove_Dark'Image);
         Assert (Double = 2 * Bottom and then Dashed > 10 * Bottom and then Tinted = 3 * Bottom,
                 "double, dashed and a side's own color" & Double'Image & Dashed'Image & Tinted'Image);
      end;
   end;
   --  Fragmentation: a box with break-inside: avoid starts the next page
   --  rather than split, if it fits there; a cloned box repeats its padding
   --  and border on each page, a sliced one keeps them at its ends, and the
   --  part continued onto a page reaches that page's top.
   declare
      function Chapter (Box_Style : String) return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body><p style='margin:0'>x</p><div style='" & Box_Style
         & "'><p style='margin:0'>a</p><p style='margin:0'>b</p><p style='margin:0'>c</p></div></body></html>");
      Row_Height, Page_Height : Float;
      Plain_Page_2, Plain_Second_Y : Float;
      function Edges_On (Page : Positive) return Natural is
         Count : Natural := 0;
      begin
         S.Page := Page;
         --  Without the window's chrome, whose bars have border lines too.
         V.Focus_Mode := True;
         Draw (S'Access, V, Font, Batch);
         V.Focus_Mode := False;
         for I in 1 .. Batch.Rectangle_Vertex_Count loop
            declare
               use type Guikit.Draw.Render_Color;
            begin
               if Batch.Vertices (I).Color = Guikit.Draw.Border_Color then
                  Count := Count + 1;
               end if;
            end;
         end loop;
         return Count;
      end Edges_On;
      --  How far the box's border reaches down the page, in pixels, from its top.
      function Border_Span (Page : Positive) return Float is
         Low, High : Float := 0.0;
         Seen : Boolean := False;
      begin
         S.Page := Page;
         --  Without the window's chrome, whose toolbar and bottom bar have
         --  border lines too.
         V.Focus_Mode := True;
         Draw (S'Access, V, Font, Batch);
         V.Focus_Mode := False;
         for I in 1 .. Batch.Rectangle_Vertex_Count loop
            declare
               use type Guikit.Draw.Render_Color;
               Y : constant Float := Batch.Vertices (I).Y;
            begin
               if Batch.Vertices (I).Color = Guikit.Draw.Border_Color then
                  Low := (if Seen then Float'Min (Low, Y) else Y);
                  High := (if Seen then Float'Max (High, Y) else Y);
                  Seen := True;
               end if;
            end;
         end loop;
         return (High - Low) * Float (Batch.Height) / 2.0;
      end Border_Span;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("margin:0")));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 4 and then S.Flow.Pages = 1, "fragment sample");
      Row_Height := S.Flow.Rows (1).Height;
      --  Room for three rows and a half: the box's last row goes over.
      Page_Height := 3.5 * Row_Height;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("margin:0")));
      Open (S, File, Font, 300, Positive (Page_Height));
      Assert (S.Flow.Rows (3).Page = 1 and then S.Flow.Rows (4).Page = 2, "the box splits");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("margin:0;break-inside:avoid")));
      Open (S, File, Font, 300, Positive (Page_Height));
      Assert (S.Flow.Rows (1).Page = 1 and then (for all R in 2 .. 4 => S.Flow.Rows (R).Page = 2)
              and then S.Flow.Rows (2).Y = 0.0 and then S.Flow.Pages = 2, "break-inside: avoid on a box");
      --  Sliced: the box's padding and border stay at its ends.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("margin:0;padding:6px;border:2px solid")));
      Open (S, File, Font, 300, Positive (Page_Height + 16.0));
      Plain_Page_2 := Float (S.Flow.Rows (4).Page);
      Plain_Second_Y := S.Flow.Rows (4).Y;
      Assert (Plain_Page_2 = 2.0 and then Plain_Second_Y = 0.0, "sliced box continues at the page top");
      --  On its first page the box reaches the page's bottom (the view's: the
      --  layout here is shorter), not its last row there.
      Assert (abs (Border_Span (1) - (Float (Height (V)) - (S.Flow.Rows (2).Y - 8.0))) < 2.0,
              "sliced box reaches the page bottom" & Border_Span (1)'Image & Height (V)'Image);
      declare
         Sliced_First : constant Natural := Edges_On (1);
         Sliced_Second : constant Natural := Edges_On (2);
      begin
         --  Cloned: each page's part has its padding and border.
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
           ("margin:0;padding:6px;border:2px solid;box-decoration-break:clone")));
         Open (S, File, Font, 300, Positive (Page_Height + 16.0));
         Assert (S.Flow.Rows (4).Page = 2 and then abs (S.Flow.Rows (4).Y - 8.0) < 0.01,
                 "cloned box repeats its padding and border" & S.Flow.Rows (4).Y'Image);
         Assert (S.Flow.Rows (3).Page = 1 and then S.Flow.Rows (3).Y + S.Flow.Rows (3).Height
                   <= Page_Height + 16.0 - 8.0 + 0.01, "cloned box reserves its bottom edge");
         declare
            Cloned_First : constant Natural := Edges_On (1);
            Cloned_Second : constant Natural := Edges_On (2);
         begin
            Assert (Sliced_First = 3 * (Sliced_First / 3) and then Cloned_First = 4 * (Sliced_First / 3)
                    and then Sliced_Second = 3 * (Sliced_First / 3) and then Cloned_Second = Cloned_First,
                    "edges per page" & Sliced_First'Image & Sliced_Second'Image & Cloned_First'Image
                    & Cloned_Second'Image);
         end;
      end;
      S.Page := 1;
   end;
   --  Floats: a floated box is laid out at the page's left or right and the
   --  text after it wraps beside it; one without a width shrinks to its
   --  content; clear moves a block below it; a float that runs past the page
   --  continues on the next, and the text after it follows there.
   declare
      Words : constant String := "aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa";
      function Chapter (Float_Style, Float_Text, After : String) return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body><p style='margin:0'>x</p><div style='margin:0;"
         & Float_Style & "'><p style='margin:0'>" & Float_Text & "</p></div><p style='margin:0'>" & Words
         & "</p>" & After & "</body></html>");
      function Bottom (R : Positive) return Float is (S.Flow.Rows (R).Y + S.Flow.Rows (R).Height);
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("float:left;width:60px", "f", "")));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then S.Flow.Rows (2).X = 0.0 and then S.Flow.Rows (2).Y = Bottom (1),
              "left float placed");
      Assert (S.Flow.Rows (3).Y = S.Flow.Rows (2).Y and then S.Flow.Rows (3).X >= 60.0
              and then S.Flow.Rows (3).X + S.Flow.Rows (3).Width <= 300.0, "text beside a left float");
      Assert (S.Flow.Rows.Last_Element.X = 0.0 and then S.Flow.Rows.Last_Element.Y >= Bottom (2),
              "text below a float takes the whole width");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("float:right;width:60px", "f", "")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows (2).X >= 240.0 and then S.Flow.Rows (3).Y = S.Flow.Rows (2).Y
              and then S.Flow.Rows (3).X = 0.0 and then S.Flow.Rows (3).Width <= 240.0, "text beside a right float");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("float:left", "f", "")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows (3).Y = S.Flow.Rows (2).Y and then S.Flow.Rows (3).X > 0.0
              and then S.Flow.Rows (3).X <= S.Flow.Rows (2).Width + 0.01, "a float shrinks to its content");
      --  A right float that shrinks keeps to the right, its background too.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter ("float:right;background:red;border:1px solid",
                                                                    "f", "")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows (2).X > 200.0 and then S.Flow.Rows (3).X = 0.0
              and then (for some D of S.Flow.Decorations => D.X > 200.0 and then D.Width < 100.0),
              "a right float shrinks, keeping right" & S.Flow.Rows (2).X'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("float:left;width:60px", "f f f f f f f f f f f f f f f f f f f f f f f f",
         "<p style='margin:0;clear:left'>c</p>")));
      Open (S, File, Font, 300, 600);
      declare
         Float_Bottom : Float := 0.0;
      begin
         --  The float's rows come first after the opening paragraph.
         for R in 2 .. S.Flow.Rows.Last_Index loop
            exit when S.Flow.Rows (R).X /= 0.0 or else S.Flow.Rows (R).Width > 60.0;
            Float_Bottom := Bottom (R);
         end loop;
         Assert (S.Flow.Rows.Last_Element.Y >= Float_Bottom and then Float_Bottom > Bottom (2)
                 and then S.Flow.Rows (S.Flow.Rows.Last_Index - 1).Y < Float_Bottom,
                 "clear moves a block below the float" & Float_Bottom'Image & S.Flow.Rows.Last_Element.Y'Image);
      end;
      --  A drop cap: a large floated first letter, the text beside it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p style='margin:0'><span style='float:left;"
        & "font-size:60px'>T</span>" & Words & "</p></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index >= 3 and then S.Flow.Rows (2).Y = S.Flow.Rows (1).Y
              and then S.Flow.Rows (2).X >= S.Flow.Rows (1).Width and then S.Flow.Rows (3).X > 0.0,
              "drop cap");
      --  A float longer than the page continues on the next; the text after
      --  it wraps beside its last part there.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("float:left;width:60px", "f<br/>f<br/>f<br/>f<br/>f<br/>f", "")));
      Open (S, File, Font, 300, 120);
      declare
         Float_Last : Positive := 2;
      begin
         while Float_Last < S.Flow.Rows.Last_Index and then S.Flow.Rows (Float_Last + 1).Width <= 60.0 loop
            Float_Last := Float_Last + 1;
         end loop;
         Assert (S.Flow.Rows (2).Page = 1 and then S.Flow.Rows (Float_Last).Page = 2,
                 "float split across pages");
         Assert (S.Flow.Rows (Float_Last + 1).Page = 2 and then S.Flow.Rows (Float_Last + 1).X >= 60.0
                 and then S.Flow.Rows (Float_Last + 1).Y = 0.0,
                 "text after a split float follows it beside its last part");
      end;
   end;
   --  Positioned boxes: absolute ones out of the flow at their offsets in
   --  their containing block (the page, or the nearest positioned box),
   --  shrunk to their content from the right, never broken across pages;
   --  relative ones moved by their offsets.
   declare
      function Chapter (Inside : String) return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>" & Inside & "</body></html>");
      function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.01);
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<p style='margin:0'>a</p><p style='margin:0;position:absolute;top:100px;left:50px;width:80px'>abs</p>"
         & "<p style='margin:0'>b</p>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 3 and then Near (Row (2).X, 50.0)
              and then Near (Row (2).Y, 100.0) and then Near (Row (3).Y, Row (1).Y + Row (1).Height)
              and then Row (3).X = 0.0, "absolute: placed, out of the flow" & Row (2).X'Image & Row (2).Y'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<p style='margin:0;position:absolute;right:10px;bottom:20px;height:30px'>r</p>"
         & "<p style='margin:0;position:absolute;top:50%;left:0'>half</p>"
         & "<p style='margin:0;position:absolute;top:0;right:10px;width:50px'>w</p>")));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (1).X + Row (1).Width, 290.0) and then Near (Row (1).Y, 550.0) and then Near (Row (2).Y, 300.0)
              and then Near (Row (3).X, 240.0),
              "absolute: right, bottom and a percentage" & Row (1).X'Image & Row (1).Y'Image & Row (2).Y'Image);
      --  One placed from the right that shrinks to its text, its background
      --  shrinking with it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<div style='margin:0;position:absolute;top:0;right:10px;background:red'><p style='margin:0'>r</p></div>")));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (1).X + Row (1).Width, 290.0)
              and then (for some D of S.Flow.Decorations => D.X > 200.0 and then D.X + D.Width <= 290.5),
              "absolute from the right, shrunk with its box" & Row (1).X'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<p style='margin:0'>a</p><div style='position:relative;margin:200px 0 0 40px'><p style='margin:0'>x</p>"
         & "<p style='margin:0;position:absolute;top:10px;left:5px'>in</p></div>")));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (3).X, 45.0) and then Near (Row (3).Y, Row (1).Height + 210.0),
              "absolute in a positioned box" & Row (3).X'Image & Row (3).Y'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<p style='margin:0;position:relative;top:7px;left:9px'>rel</p><p style='margin:0'>next</p>")));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (1).X, 9.0) and then Near (Row (1).Y, 7.0)
              and then Near (Row (2).Y, Row (1).Height) and then Row (2).X = 0.0, "relative: moved, its space kept");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<p style='margin:0'>a</p><p style='margin:0;position:absolute;top:60px;left:0;width:40px'>"
         & "ab cd ef gh ij kl mn op</p>")));
      Open (S, File, Font, 300, 100);
      Assert (S.Flow.Rows.Last_Index > 3 and then S.Flow.Pages = 1
              and then (for all R of S.Flow.Rows => R.Page = 1), "absolute: never broken across pages");
      --  The margins around an absolutely positioned box still collapse.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<p style='margin:0 0 20px'>a</p><p style='margin:0;position:absolute;top:100px'>abs</p>"
         & "<p style='margin:10px 0 0'>b</p>")));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (3).Y, Row (1).Y + Row (1).Height + 20.0), "margins collapse past it" & Row (3).Y'Image);
      --  A float in an absolutely positioned box: placed in it, its lines
      --  beside it, and left with it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<p style='margin:0'>a</p><div style='margin:0;position:absolute;top:0;left:50px;width:200px'>"
         & "<p style='margin:0;float:left;width:60px'>F<br/>G</p><p style='margin:0'>beside</p>"
         & "<p style='margin:0;clear:left'>under</p></div><p style='margin:0'>after</p>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 6 and then Near (Row (2).X, 50.0) and then Near (Row (2).Y, 0.0)
              and then Near (Row (4).X, 110.0) and then Near (Row (4).Y, 0.0)
              and then Near (Row (5).X, 50.0) and then Near (Row (5).Y, Row (3).Y + Row (3).Height)
              and then Row (6).X = 0.0 and then Near (Row (6).Y, Row (1).Height),
              "a float in an absolute box" & Row (2).X'Image & Row (4).X'Image & Row (4).Y'Image & Row (5).X'Image
              & Row (5).Y'Image & Row (6).X'Image);
      --  An absolutely positioned box in columns: placed, not spread over them.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<div style='margin:0;columns:2;column-gap:0'><p style='margin:0'>l1</p><p style='margin:0'>l2</p>"
         & "<p style='margin:0;position:absolute;top:200px;left:10px'>abs</p><p style='margin:0;background:red'>l3</p>"
         & "<p style='margin:0'>l4</p></div>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Near (Row (3).X, 10.0) and then Near (Row (3).Y, 200.0)
              and then Row (1).X = 0.0 and then Near (Row (2).Y, Row (1).Height)
              and then Near (Row (4).X, 150.0) and then Near (Row (4).Y, 0.0)
              and then Near (Row (5).X, 150.0) and then Near (Row (5).Y, Row (4).Height),
              "an absolute box in columns" & Row (3).X'Image & Row (3).Y'Image & Row (4).X'Image & Row (4).Y'Image);
      Assert (S.Flow.Decorations.Last_Index = 1 and then Near (S.Flow.Decorations (1).X, 150.0),
              "its boxes moved with their rows" & S.Flow.Decorations (1).X'Image);
      --  Columns in an absolutely positioned box: balanced, never broken across pages.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<div style='margin:0;position:absolute;top:50px;left:0;width:200px;columns:2;column-gap:0;"
         & "column-fill:auto'>"
         & "<p style='margin:0'>a</p><p style='margin:0'>b</p><p style='margin:0'>c</p><p style='margin:0'>d</p>"
         & "</div>")));
      Open (S, File, Font, 300, 100);
      Assert (S.Flow.Rows.Last_Index = 4 and then (for all R of S.Flow.Rows => R.Page = 1)
              and then Row (1).X = 0.0 and then Near (Row (1).Y, 50.0) and then Near (Row (2).Y, 50.0 + Row (1).Height)
              and then Near (Row (3).X, 100.0) and then Near (Row (3).Y, 50.0) and then Near (Row (4).X, 100.0),
              "columns in an absolute box" & Row (2).X'Image & Row (3).X'Image & Row (3).Y'Image & S.Flow.Pages'Image);
      --  An absolutely positioned box in a float: placed from the float, out of its flow.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Chapter
        ("<div style='margin:0;float:left;width:100px;position:relative'><p style='margin:0'>in</p>"
         & "<p style='margin:0;position:absolute;top:5px;left:200px'>abs</p><p style='margin:0'>on</p></div>"
         & "<p style='margin:0'>beside</p>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 4 and then Near (Row (2).X, 200.0) and then Near (Row (2).Y, 5.0)
              and then Near (Row (3).Y, Row (1).Height) and then Row (4).X >= 100.0 - 0.01
              and then Near (Row (4).Y, 0.0),
              "an absolute box in a float" & Row (2).X'Image & Row (2).Y'Image & Row (3).Y'Image & Row (4).X'Image);
   end;
   --  An absolutely positioned box in another: placed in it, and the outer
   --  one goes on after it.
   declare
      function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.01);
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>a</p>"
        & "<div style='margin:0;position:absolute;top:100px;left:50px;width:200px'><p style='margin:0'>outer</p>"
        & "<p style='margin:0;position:absolute;top:10px;right:20px;width:50px'>inner</p>"
        & "<p style='margin:0'>more</p></div><p style='margin:0'>after</p></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Near (Row (2).X, 50.0) and then Near (Row (2).Y, 100.0)
              and then Near (Row (3).X, 180.0) and then Near (Row (3).Y, 110.0)
              and then Near (Row (4).X, 50.0) and then Near (Row (4).Y, 100.0 + Row (2).Height)
              and then Row (5).X = 0.0 and then Near (Row (5).Y, Row (1).Height),
              "an absolute box in an absolute box" & Row (3).X'Image & Row (3).Y'Image & Row (4).X'Image
              & Row (4).Y'Image & Row (5).Y'Image);
   end;
   --  Floats and columns inside a region.
   declare
      function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.05);
      Head : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>"
        & "<p style='margin:0'>before</p>";
      function Dump_Rows return String is
         Out_Text : Unbounded_String;
      begin
         for R of S.Flow.Rows loop
            Append (Out_Text, " [" & Integer (R.X)'Image & Integer (R.Y)'Image & Integer (R.Height)'Image
                    & R.Page'Image & "]");
         end loop;
         return To_String (Out_Text);
      end Dump_Rows;
      L, H1, Top_2 : Float;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Head & "</body></html>"));
      Open (S, File, Font, 300, 600);
      L := Row (1).Height;
      --  A float in a region: in its content box, the flow's text beside
      --  it; the region holds it, and what follows does not wrap beside it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Head
        & "<div style='margin:0;flow-from:a;padding-left:10px'></div><p style='margin:0'>after</p>"
        & "<div style='flow-into:a'><p style='margin:0;float:left;width:40px'>F<br/>G</p>"
        & "<p style='margin:0'>x</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 5 and then Near (Row (2).X, 10.0)
              and then Near (Row (2).Y, L) and then Near (Row (3).Y, 2.0 * L) and then Near (Row (4).X, 50.0)
              and then Near (Row (4).Y, L) and then Row (5).X = 0.0 and then Near (Row (5).Y, 3.0 * L),
              "a float in a region" & Dump_Rows);
      --  Columns in two regions: filled in the first, as tall as it, and
      --  laid out again in the second, as wide as it, balanced there.
      H1 := Float (Integer (2.0 * L) + 1);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Head
        & "<div style='margin:0;flow-from:a;height:" & Integer'Image (Integer (H1)) & "px'></div>"
        & "<p style='margin:0'>between</p><div style='margin:0;flow-from:a;padding-left:10px'></div>"
        & "<p style='margin:0'>after</p><div style='flow-into:a'><div style='column-count:2;column-gap:20px'>"
        & "<p style='margin:0'>a</p><p style='margin:0'>b</p><p style='margin:0'>c</p><p style='margin:0'>d</p>"
        & "<p style='margin:0'>e</p><p style='margin:0'>f</p></div><p style='margin:0'>g</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      Top_2 := L + H1 + L;
      Assert (S.Status = OK and then Row (2).X = 0.0 and then Near (Row (2).Y, L)
              and then Row (3).X = 0.0 and then Near (Row (3).Y, 2.0 * L)
              and then Near (Row (4).X, 160.0) and then Near (Row (4).Y, L)
              and then Near (Row (5).X, 160.0) and then Near (Row (5).Y, 2.0 * L)
              and then Near (Row (6).X, 10.0) and then Near (Row (6).Y, Top_2)
              and then Near (Row (7).X, 165.0) and then Near (Row (7).Y, Top_2)
              and then Near (Row (8).X, 10.0) and then Near (Row (8).Y, Top_2 + L),
              "columns in two regions" & Dump_Rows);
      --  After columns in a region, a block is in the region's content box.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Head
        & "<div style='margin:0;flow-from:a;padding-left:10px'></div><div style='flow-into:a'>"
        & "<div style='margin:0;column-count:2;column-gap:20px'><p style='margin:0'>a</p><p style='margin:0'>b</p>"
        & "</div><p style='margin:0'>c</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 4 and then Near (Row (2).X, 10.0) and then Near (Row (3).X, 165.0)
              and then Near (Row (4).X, 10.0) and then Near (Row (4).Y, 2.0 * L),
              "after columns in a region" & Dump_Rows);
      --  A float going on in a region placed higher on the page: the text
      --  of the flow beside it there, and none of the page's beside it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Head
        & "<div style='margin:0;flow-from:a;height:" & Integer'Image (Integer (L) + 1) & "px'></div>"
        & "<p style='margin:0'>between</p><div style='margin:0;flow-from:a;position:absolute;top:0;left:200px;"
        & "width:100px'></div><p style='margin:0'>after</p><div style='flow-into:a'><p style='margin:0'>x</p>"
        & "<p style='margin:0;float:left;width:40px'>F<br/>G<br/>H<br/>I</p><p style='margin:0'>y</p></div>"
        & "</body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then Near (Row (2).Y, L) and then Near (Row (3).X, 200.0) and then Near (Row (3).Y, 0.0)
              and then Near (Row (6).X, 200.0) and then Near (Row (7).X, 240.0) and then Near (Row (7).Y, 0.0)
              and then Row (8).X = 0.0 and then Near (Row (8).Y, L + Float (Integer (L) + 1)),
              "a float on in another region, kept in it" & Dump_Rows);
   end;
   --  CSS Regions: a named flow's content laid out in its first region, on
   --  in the next where it is, a region break, the last region growing, a
   --  region on a later page, a flow without a region and a region's own
   --  content.
   declare
      function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.05);
      function Page_Of (Region_Style, After_First, Flow_Style, Tail : String) return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>before</p>"
         & "<div style='margin:0;flow-from:a;" & Region_Style & "'><p>own</p></div>" & After_First
         & "<div style='margin:0;flow-from:a;padding-left:10px'></div><p style='margin:0'>after</p>"
         & "<div style='flow-into:a'><p style='margin:0'>one</p><p style='margin:0'>two</p>"
         & "<p style='margin:0" & Flow_Style & "'>three</p><p style='margin:0'>four</p></div>" & Tail
         & "</body></html>");
      Region_Breaks : constant array (1 .. 2) of Unbounded_String :=
        [To_Unbounded_String (";break-before:region"), To_Unbounded_String (";-webkit-region-break-before:always")];
      L : Float;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Page_Of ("", "", "", "")));
      Open (S, File, Font, 300, 600);
      L := Row (1).Height;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Page_Of
        ("height:" & Integer'Image (Integer (2.5 * L)) & "px", "<p style='margin:0'>between</p>", "", "")));
      Open (S, File, Font, 300, 600);
      declare
         Top_2 : constant Float := 1.0 * L + Float (Integer (2.5 * L)) + L;
      begin
         Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 8 and then Near (Row (2).Y, L)
                 and then Near (Row (3).Y, 2.0 * L) and then Near (Row (4).X, 10.0) and then Near (Row (4).Y, Top_2)
                 and then Near (Row (5).Y, Top_2 + L) and then Near (Row (6).Y, Top_2 - L) and then Row (6).X = 0.0
                 and then Near (Row (7).Y, Top_2) and then Near (Row (7).Height, 2.0 * L)
                 and then Near (Row (8).Y, Top_2 + 2.0 * L),
                 "a flow over two regions" & Row (4).Y'Image & Row (6).Y'Image & Row (8).Y'Image);
         Assert (Ada.Strings.Fixed.Index (To_String (S.Doc.Visible), "own") = 0,
                 "a region's own content is not shown");
      end;
      --  max-height: a region holds no more; as tall as it where the flow
      --  goes on past it, as its content where the flow ends in it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Page_Of
        ("max-height:" & Integer'Image (Integer (2.5 * L)) & "px", "<p style='margin:0'>between</p>", "", "")));
      Open (S, File, Font, 300, 600);
      declare
         Top_2 : constant Float := 1.0 * L + Float (Integer (2.5 * L)) + L;
      begin
         Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 8 and then Near (Row (3).Y, 2.0 * L)
                 and then Near (Row (4).X, 10.0) and then Near (Row (4).Y, Top_2) and then Near (Row (6).Y, Top_2 - L),
                 "max-height, the flow going on past it" & Row (4).Y'Image & Row (6).Y'Image);
      end;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Page_Of
        ("max-height:" & Integer'Image (Integer (10.0 * L)) & "px", "<p style='margin:0'>between</p>", "", "")));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then Near (Row (5).Y, 4.0 * L) and then Near (Row (6).Y, 5.0 * L)
              and then Near (Row (8).Y, 6.0 * L),
              "max-height, the flow ending in it" & Row (5).Y'Image & Row (6).Y'Image & Row (8).Y'Image);
      --  With a height too, no taller than its max-height.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Page_Of
        ("height:" & Integer'Image (Integer (10.0 * L)) & "px;max-height:" & Integer'Image (Integer (2.5 * L)) & "px",
         "<p style='margin:0'>between</p>", "", "")));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then Near (Row (6).Y, L + Float (Integer (2.5 * L))),
              "height and max-height, the smaller" & Row (6).Y'Image);
      --  One the flow does not reach, with only a max-height: no height.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>before</p>"
        & "<div style='margin:0;flow-from:a;height:" & Integer'Image (Integer (10.0 * L)) & "px'></div>"
        & "<div style='margin:0;flow-from:a;max-height:" & Integer'Image (Integer (5.0 * L)) & "px'></div>"
        & "<p style='margin:0'>after</p><div style='flow-into:a'><p style='margin:0'>one</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      declare
         After : constant Natural := Index (S.Doc.Visible, "after") - 1;
         Y : Float := -1.0;
      begin
         for R of S.Flow.Rows loop
            if After in R.First .. R.Limit - 1 then
               Y := R.Y;
            end if;
         end loop;
         Assert (S.Status = OK and then Near (Y, L + Float (Integer (10.0 * L))),
                 "a region the flow does not reach, with a max-height, has no height" & Y'Image);
      end;
      --  A later region with only a max-height: as tall as the flow in it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>before</p>"
        & "<div style='margin:0;flow-from:a;height:" & Integer'Image (Integer (1.5 * L)) & "px'></div>"
        & "<div style='margin:0;flow-from:a;max-height:" & Integer'Image (Integer (10.0 * L)) & "px'></div>"
        & "<p style='margin:0'>after</p><div style='flow-into:a'><p style='margin:0'>one</p>"
        & "<p style='margin:0'>two</p><p style='margin:0'>three</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      declare
         After : constant Natural := Index (S.Doc.Visible, "after") - 1;
         Y : Float := -1.0;
      begin
         for R of S.Flow.Rows loop
            if After in R.First .. R.Limit - 1 then
               Y := R.Y;
            end if;
         end loop;
         Assert (S.Status = OK and then Near (Y, L + Float (Integer (1.5 * L)) + 2.0 * L),
                 "a later region with a max-height, as tall as its flow" & Y'Image);
      end;
      --  A region taller than a page runs on over the pages its height
      --  takes, the flow in it on each, and goes on in the next after it.
      declare
         Lines_Text : Unbounded_String;
         Tall : constant Positive := 900;
         function Row_Of (Text : String) return Books.Layout.Line is
            At_Byte : constant Natural := Index (S.Doc.Visible, Text) - 1;
         begin
            for R of S.Flow.Rows loop
               if At_Byte in R.First .. R.Limit - 1 then
                  return R;
               end if;
            end loop;
            return S.Flow.Rows (1);
         end Row_Of;
         First_On_2 : Natural := 0;
         Home_Bottom_2 : Float := 0.0;
      begin
         for K in 1 .. 120 loop
            Append (Lines_Text, "<p style='margin:0'>line" & K'Image & "</p>");
         end loop;
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>before</p>"
           & "<div style='margin:0;flow-from:a;height:" & Tall'Image & "px'></div><p style='margin:0'>between</p>"
           & "<div style='margin:0;flow-from:a;padding-left:10px'></div>"
           & "<div style='flow-into:a'>" & To_String (Lines_Text) & "</div></body></html>"));
         Open (S, File, Font, 300, 600);
         Assert (S.Status = OK, "a tall region");
         for R of S.Flow.Rows loop
            if R.Page = 2 and then R.X = 0.0 and then R.Height > 0.0
              and then R.First < Index (S.Doc.Visible, "between") - 1
            then
               First_On_2 := (if First_On_2 = 0 then 1 else First_On_2);
               Home_Bottom_2 := Float'Max (Home_Bottom_2, R.Y + R.Height);
            end if;
         end loop;
         Assert (Row_Of ("line 1").Page = 1 and then First_On_2 /= 0
                 and then Home_Bottom_2 <= L + Float (Tall) - 600.0 + 0.05,
                 "its flow on its first two pages" & Home_Bottom_2'Image);
         Assert (Row_Of ("between").Page = 2 and then Near (Row_Of ("between").Y, L + Float (Tall) - 600.0),
                 "the box after it below where its height ends" & Row_Of ("between").Y'Image);
         Assert (Row_Of ("line 120").X = 10.0
                 and then (Row_Of ("line 120").Page > 2 or else Row_Of ("line 120").Y > Row_Of ("between").Y),
                 "the rest in the next region");
         --  A later region as tall: the flow runs on in it over its pages,
         --  then in the region after it.
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>before</p>"
           & "<div style='margin:0;flow-from:a;height:" & Integer'Image (Integer (2.0 * L)) & "px'></div>"
           & "<div style='margin:0;flow-from:a;padding-left:10px;height:" & Tall'Image & "px'></div>"
           & "<p style='margin:0'>between</p><div style='margin:0;flow-from:a;padding-left:20px'></div>"
           & "<div style='flow-into:a'>" & To_String (Lines_Text) & "</div></body></html>"));
         Open (S, File, Font, 300, 600);
         declare
            Second_On : array (1 .. 3) of Boolean := [others => False];
            Second_Bottom : Float := 0.0;
         begin
            for R of S.Flow.Rows loop
               if R.X = 10.0 and then R.Height > 0.0 and then R.Height < 2.0 * L and then R.Page <= 3 then
                  Second_On (R.Page) := True;
                  if R.Page = 2 then
                     Second_Bottom := Float'Max (Second_Bottom, R.Y + R.Height);
                  end if;
               end if;
            end loop;
            Assert (S.Status = OK and then Second_On (1) and then Second_On (2) and then not Second_On (3)
                    and then Second_Bottom <= L + Float (Integer (2.0 * L)) + Float (Tall) - 600.0 + 0.05
                    and then Second_Bottom > Float (Integer (2.0 * L)) + Float (Tall) - 600.0,
                    "a later tall region, over two pages" & Second_Bottom'Image);
            Assert (Row_Of ("line 120").X = 20.0 and then Row_Of ("between").Page = 2
                    and then Near (Row_Of ("between").Y, L + Float (Integer (2.0 * L)) + Float (Tall) - 600.0),
                    "then the one after it" & Row_Of ("between").Y'Image);
         end;
      end;
      --  A box in the flow is drawn in each region it goes on in; a
      --  holding region's own box not over the regions after it.
      declare
         function Rectangles (Region_Style, Inner_Style, Second : String) return Natural is
         begin
            Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
              "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>"
              & "<div style='margin:0;flow-from:a;" & Region_Style & "'></div><p style='margin:0'>between</p>"
              & Second & "<div style='flow-into:a'><div style='margin:0" & Inner_Style & "'>"
              & "<p style='margin:0'>one</p><p style='margin:0'>two</p><p style='margin:0'>three</p>"
              & "<p style='margin:0'>four</p></div></div></body></html>"));
            Open (S, File, Font, 300, 600);
            --  The page alone: the bars' fields vary with the book.
            V.Focus_Mode := True;
            Draw (S'Access, V, Font, Batch);
            V.Focus_Mode := False;
            return Batch.Rectangle_Vertex_Count;
         end Rectangles;
         Bounded : constant String := "height:" & Integer'Image (Integer (2.5 * L)) & "px";
         Other : constant String := "<div style='margin:0;flow-from:a'></div>";
         One : constant Integer := Rectangles ("", ";background:#0f0", "") - Rectangles ("", "", "");
         Two : constant Integer := Rectangles (Bounded, ";background:#0f0", Other) - Rectangles (Bounded, "", Other);
         Holder : constant Integer :=
           Rectangles (Bounded & ";background:#0f0", "", Other) - Rectangles (Bounded, "", Other);
      begin
         Assert (One > 0 and then Two = 2 * One and then Holder = One,
                 "a box in a flow in each region" & One'Image & Two'Image & Holder'Image);
         --  In a narrower region further right: the slice there is as wide and
         --  as far in as that region.
         declare
            Dummy : constant Natural := Rectangles
              (Bounded, ";background:lime", "<div style='margin:0 100px 0 50px;flow-from:a'></div>");
            G : constant Extents := Greens;
         begin
            Assert (G'Length = 2 and then abs (G (2).Left - G (1).Left - 50.0) < 0.5
                    and then abs (G (2).Right - G (2).Left - 150.0) < 0.5
                    and then abs (G (1).Right - G (1).Left - 300.0) < 0.5,
                    "its slice in a narrower region" & G'Length'Image & Dummy'Image & G (1).Left'Image
                    & G (1).Right'Image & G (2).Left'Image & G (2).Right'Image & Batch.Width'Image);
         end;
         --  A box around the holding region alone: not over the next region.
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><div style='margin:0;background:lime'>"
           & "<div style='margin:0;flow-from:a;" & Bounded & "'></div></div><p style='margin:0'>between</p>"
           & Other & "<div style='flow-into:a'><p style='margin:0'>one</p><p style='margin:0'>two</p>"
           & "<p style='margin:0'>three</p></div></body></html>"));
         Open (S, File, Font, 300, 600);
         Draw (S'Access, V, Font, Batch);
         Assert (Greens'Length = 1 and then Greens (1).Bottom - Greens (1).Top < 2.5 * L + 1.0,
                 "a box around the holding region" & Greens'Length'Image);
      end;
      --  A flow going on in a region on the next page: the page's text after
      --  the holding region, after those rows in the flow, is still drawn.
      declare
         function Glyphs (Between : String) return Natural is
         begin
            Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
              "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>"
              & "<div style='margin:0;flow-from:a;height:" & Integer'Image (Integer (1.5 * L)) & "px'></div>"
              & "<p style='margin:0'>" & Between & "</p><p style='margin:0'>x</p><p style='margin:0'>x</p>"
              & "<p style='margin:0'>x</p><div style='margin:0;flow-from:a'></div>"
              & "<div style='flow-into:a'><p style='margin:0'>one</p><p style='margin:0'>two</p>"
              & "<p style='margin:0'>three</p></div></body></html>"));
            Open (S, File, Font, 300, Positive (Float'Floor (4.5 * L)));
            S.Page := 1;
            Draw (S'Access, V, Font, Batch);
            return Batch.Glyph_Vertex_Count;
         end Glyphs;
         Short : constant Natural := Glyphs ("b");
      begin
         Assert (Row (1).Page = 1 and then Row (2).Page = 2 and then Row (4).Page = 1,
                 "a flow on the next page" & Row (2).Page'Image & Row (4).Page'Image);
         Assert (Glyphs ("bbbb") > Short, "the page's text after it drawn" & Short'Image);
      end;
      for Break_Style of Region_Breaks loop
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Page_Of
           ("height:" & Integer'Image (Integer (10.0 * L)) & "px", "", To_String (Break_Style), "")));
         Open (S, File, Font, 300, 600);
         Assert (S.Flow.Rows.Last_Index = 7 and then Near (Row (4).X, 10.0)
                 and then Near (Row (4).Y, L + Float (Integer (10.0 * L))) and then Near (Row (3).Y, 2.0 * L),
                 "a region break" & Row (4).X'Image & Row (4).Y'Image);
      end loop;
      --  One region, taller than its content: as tall as its height; a flow
      --  with no region beside it stays.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><div style='margin:0;flow-from:d;height:"
        & Integer'Image (Integer (3.0 * L)) & "px'></div><p style='margin:0'>after</p>"
        & "<div style='flow-into:d'><p style='margin:0'>in</p></div>"
        & "<div style='flow-into:e'><p style='margin:0'>kept</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 3 and then Near (Row (1).Y, 0.0)
              and then Near (Row (2).Y, Float (Integer (3.0 * L))) and then Near (Row (3).Y, Row (2).Y + L),
              "one region taller than its content" & Row (2).Y'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Page_Of
        ("height:" & Integer'Image (Integer (1.5 * L)) & "px", "", "", "")));
      Open (S, File, Font, 300, Positive (Float'Floor (4.5 * L)));
      --  The second region starts at 2.5 lines, the page ends at 4.5: a line
      --  there, the rest at the next page's top, and the region reaching
      --  both pages' ends.
      Assert (S.Flow.Rows.Last_Index = 8 and then Row (3).Page = 1 and then Near (Row (3).X, 10.0)
              and then Near (Row (3).Y, L + Float (Integer (1.5 * L))) and then Row (4).Page = 2
              and then Near (Row (4).X, 10.0)
              and then Near (Row (4).Y, 0.0) and then Near (Row (5).Y, L) and then Row (6).Page = 1
              and then Near (Row (6).Y + Row (6).Height, Float'Floor (4.5 * L)) and then Row (7).Page = 2
              and then Near (Row (7).Height, 2.0 * L) and then Row (8).Page = 2 and then Near (Row (8).Y, 2.0 * L),
              "the last region onto the next page" & Row (5).Page'Image & Row (5).Y'Image);
      --  Prefixed, in relatively positioned boxes: the first region's moves
      --  it but not what goes on in the second, the second's moves that,
      --  as the first pass found; the first region's
      --  border round its own rows only; the placeholder is not the book's.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>"
        & "<div style='margin:0;position:relative;left:30px'><div style='margin:0;-webkit-flow-from:c;height:"
        & Integer'Image (Integer (1.5 * L)) & "px;border:1px solid black'></div></div>"
        & "<div style='margin:0;position:relative;left:40px'><div style='margin:0;-webkit-flow-from:c'></div></div>"
        & "<div style='-webkit-flow-into:c'><p style='margin:0'>one</p><p style='margin:0'>two</p>"
        & "<p style='margin:0;-webkit-region-break-before:always'>three</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      declare
         Box_Row : Natural := 0;
      begin
         for D of S.Flow.Decorations loop
            Box_Row := D.Last_Row;
         end loop;
         Assert (S.Flow.Rows.Last_Index = 4 and then Near (Row (1).X, 31.0) and then Near (Row (2).X, 40.0)
                 and then Near (Row (2).Y, 2.0 + Float (Integer (1.5 * L))) and then Near (Row (3).X, 40.0)
                 and then Near (Row (3).Y, Row (2).Y + L) and then Box_Row = 1,
                 "prefixed, in a relatively positioned box" & Row (1).X'Image & Row (2).X'Image & Row (2).Y'Image
                 & Box_Row'Image);
         Assert (Ada.Strings.Fixed.Index (To_String (Books.Documents.Own_Text
                   (S.Doc, 0, Length (S.Doc.Visible))), Character'Val (16#E2#) & Character'Val (16#80#)
                   & Character'Val (16#8B#)) = 0
                 and then Ada.Strings.Fixed.Index (To_String (S.Doc.Visible), Character'Val (16#E2#)
                   & Character'Val (16#80#) & Character'Val (16#8B#)) /= 0,
                 "a region's placeholder is not the book's text");
      end;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>one</p>"
        & "<div style='flow-into:b'><p style='margin:0'>kept</p></div></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 2 and then Near (Row (2).Y, L), "a flow without a region stays");
   end;
   --  An in-flow block's width, min-width and max-width, in lengths or
   --  percentages of its containing block, box-sizing, and the room left
   --  beside it on the side of its auto margins.
   declare
      function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.05);
      procedure Lay (Inside : String; Width : Positive := 300) is
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>" & Inside & "</body></html>"));
         Open (S, File, Font, Width, 600);
      end Lay;
      function Box (Style : String; Inside : String := "<p style='margin:0'>a</p>") return String is
        ("<div style='margin:0;" & Style & "'>" & Inside & "</div>");
      function Box_X (D : Positive := 1) return Float is (S.Flow.Decorations (D).X);
      function Box_Width (D : Positive := 1) return Float is (S.Flow.Decorations (D).Width);
   begin
      Lay (Box ("width:100px;margin:0 auto;background:lime"));
      Assert (S.Status = OK and then Near (Row (1).X, 100.0) and then Near (Box_X, 100.0)
              and then Near (Box_Width, 100.0), "a width centered by auto margins" & Row (1).X'Image & Box_X'Image);
      Lay ("<p style='margin:0 auto;width:100px'>a</p>");
      Assert (Near (Row (1).X, 100.0), "a paragraph's own width" & Row (1).X'Image);
      Lay (Box ("width:50%;margin-left:auto;background:lime"));
      Assert (Near (Row (1).X, 150.0) and then Near (Box_Width, 150.0), "a percentage, at the right" & Row (1).X'Image);
      Lay (Box ("max-width:120px;background:lime", "<p style='margin:0'>" & [1 .. 40 => 'w'] & " w w w w</p>"));
      Assert (Row (1).X = 0.0 and then Near (Box_Width, 120.0) and then Row (1).Width <= 120.01,
              "max-width" & Box_Width'Image & Row (1).Width'Image);
      Lay (Box ("width:50px;min-width:80px;background:lime"));
      Assert (Near (Box_Width, 80.0), "min-width over width" & Box_Width'Image);
      Lay (Box ("width:100px;max-width:200px;background:lime"));
      Assert (Near (Box_Width, 100.0), "max-width above width" & Box_Width'Image);
      Lay (Box ("width:100px;padding:0 10px;box-sizing:border-box;background:lime"));
      Assert (Near (Box_Width, 100.0) and then Near (Row (1).X, 10.0), "box-sizing: border-box" & Box_Width'Image);
      Lay (Box ("width:100px;padding:0 10px;background:lime"));
      Assert (Near (Box_Width, 120.0) and then Near (Row (1).X, 10.0), "content-box" & Box_Width'Image);
      Lay (Box ("width:200px;margin:0 auto;background:lime", Box ("width:50%;margin-left:auto;background:lime")));
      Assert (Near (Box_X (1), 50.0) and then Near (Box_X (2), 150.0) and then Near (Box_Width (2), 100.0)
              and then Near (Row (1).X, 150.0), "a percentage of the block around it" & Box_X (2)'Image);
      Lay ("<div style='margin:0;columns:2;column-gap:20px'>"
           & Box ("width:50%;background:lime", "<p style='margin:0'>a</p><p style='margin:0'>b</p>") & "</div>");
      Assert (Near (Box_Width (1), 70.0), "a percentage of the column" & Box_Width (1)'Image);
      Lay ("<div style='margin:0;width:100px;width:auto;background:lime'><p style='margin:0'>a</p></div>");
      Assert (Near (Box_Width, 300.0), "width: auto" & Box_Width'Image);
      Lay (Box ("width:100px;margin:0 auto;margin-left:20px;background:lime"));
      Assert (Near (Box_X, 20.0), "a length after auto" & Box_X'Image);
      Lay (Box ("width:500px;margin:0 auto;background:lime"));
      Assert (Box_X = 0.0 and then Near (Box_Width, 300.0), "wider than its block: no room beside" & Box_X'Image);
      Lay (Box ("width:100px;margin:0 auto;float:left;background:lime"));
      Assert (Box_X = 0.0, "a float placed as a float" & Box_X'Image);
   end;
   --  Multi-column layout: a box's content in columns of its content box,
   --  balanced on its last page, a full column going on in the next and
   --  the last on the next page; column-span: all, column-fill: auto,
   --  column breaks and column rules.
   declare
      function Paragraphs (Count : Positive; Style : String := "") return String is
        ((if Count > 1 then Paragraphs (Count - 1) else "") & "<p style='margin:0" & Style & "'>p</p>");
      function Columns (Box_Style, Inside : String) return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><div style='margin:0;" & Box_Style
         & "'>" & Inside & "</div></body></html>");
      function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.01);
      function Dump_Rows return String is
         Out_Text : Unbounded_String;
      begin
         for R of S.Flow.Rows loop
            Append (Out_Text, " [" & Integer (R.X)'Image & Integer (R.Y)'Image & Integer (R.Height)'Image
                    & R.Page'Image & "]");
         end loop;
         return To_String (Out_Text);
      end Dump_Rows;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px", Paragraphs (6))));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 6 and then (for all R in 1 .. 3 => Row (R).X = 0.0)
              and then (for all R in 4 .. 6 => Near (Row (R).X, 160.0)) and then Row (4).Y = Row (1).Y
              and then Row (6).Y = Row (3).Y, "two balanced columns" & Row (4).X'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-width:80px;column-gap:10px",
                                                                     Paragraphs (6))));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (3).X, 310.0 / 3.0) and then Near (Row (5).X, 620.0 / 3.0) and then Row (5).Y = Row (1).Y,
              "as many columns as column-width allows" & Row (3).X'Image & Row (5).X'Image);
      --  Three rows to a page: two full columns, then four rows balanced.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
                                                                     Paragraphs (10))));
      Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
      Assert (Row (3).Page = 1 and then Near (Row (4).X, 160.0) and then Row (4).Y = Row (1).Y
              and then Row (6).Page = 1 and then Row (7).Page = 2 and then Row (7).X = 0.0
              and then Row (8).X = 0.0 and then Near (Row (9).X, 160.0) and then Row (9).Y = Row (7).Y,
              "columns over two pages");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        Paragraphs (2) & "<h2 style='margin:0;column-span:all'>head</h2>" & Paragraphs (2))));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Near (Row (2).X, 160.0) and then Row (2).Y = Row (1).Y
              and then Row (3).X = 0.0 and then Row (3).Y >= Row (1).Y + Row (1).Height
              and then Row (4).Y >= Row (3).Y + Row (3).Height and then Row (4).X = 0.0
              and then Near (Row (5).X, 160.0) and then Row (5).Y = Row (4).Y, "column-span: all");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-fill:auto",
                                                                     Paragraphs (4))));
      Open (S, File, Font, 300, 600);
      Assert ((for all R in 1 .. 4 => Row (R).X = 0.0), "column-fill: auto fills the first column");
      --  A box with a background going on in the next column is drawn in
      --  each, as two slices; the columns' own box once, across them.
      declare
         function Rectangles (Box_Style, Inner_Style : String; Count : Positive) return Natural is
         begin
            Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns
              ("column-count:" & Ada.Strings.Fixed.Trim (Count'Image, Ada.Strings.Both) & ";column-gap:20px"
               & Box_Style, "<div style='margin:0" & Inner_Style & "'>" & Paragraphs (6) & "</div>")));
            Open (S, File, Font, 300, 600);
            --  The page alone: the bars' fields vary with the book.
            V.Focus_Mode := True;
            Draw (S'Access, V, Font, Batch);
            V.Focus_Mode := False;
            return Batch.Rectangle_Vertex_Count;
         end Rectangles;
         One : constant Integer := Rectangles ("", ";background:#0f0", 1) - Rectangles ("", "", 1);
         Two : constant Integer := Rectangles ("", ";background:#0f0", 2) - Rectangles ("", "", 2);
         Around : constant Integer := Rectangles (";background:#0f0", "", 2) - Rectangles ("", "", 2);
         Bordered : constant Integer :=
           Rectangles ("", ";border:2px solid", 2) - Rectangles ("", "", 2);
         Bordered_One : constant Integer :=
           Rectangles ("", ";border:2px solid", 1) - Rectangles ("", "", 1);
      begin
         Assert (One > 0 and then Two = 2 * One and then Around = One,
                 "a box's background in each column" & One'Image & Two'Image & Around'Image);
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns
           ("column-count:2;column-gap:20px", "<div style='margin:0;background:lime'>" & Paragraphs (6) & "</div>")));
         Open (S, File, Font, 300, 600);
         Draw (S'Access, V, Font, Batch);
         declare
            G : constant Extents := Greens;
         begin
            Assert (G'Length = 2 and then abs (G (2).Left - G (1).Left - 160.0) < 0.5
                    and then abs ((G (2).Right - G (2).Left) - (G (1).Right - G (1).Left)) < 0.5
                    and then abs (G (2).Top - G (1).Top) < 0.5,
                    "its slices side by side" & G'Length'Image);
         end;
         --  Filled, not balanced, over two pages: two slices on the first.
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns
           ("column-count:2;column-gap:20px;column-fill:auto",
            "<div style='margin:0;background:lime'>" & Paragraphs (10) & "</div>")));
         Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
         S.Page := 1;
         Draw (S'Access, V, Font, Batch);
         Assert (Greens'Length = 2, "in each filled column" & Greens'Length'Image);
         --  Its top in the first, its bottom in the last, its sides in both.
         Assert (Bordered_One > 0 and then Bordered = Bordered_One * 6 / 4,
                 "its borders over two columns" & Bordered_One'Image & Bordered'Image);
      end;
      --  Floats in columns: placed in their column, beside its text only;
      --  cleared there; the box's content ends below them.
      --  Filled (column-fill: auto), all in the first column; balanced, what
      --  is below the float in the second.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns
        ("column-count:2;column-gap:20px;padding-left:10px;column-fill:auto",
         "<p style='margin:0;float:left;width:40px'>F<br/>G</p><p style='margin:0'>beside</p>"
         & "<p style='margin:0;clear:left'>under</p>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 4 and then Near (Row (1).X, 10.0) and then Near (Row (3).X, 50.0)
              and then Near (Row (3).Y, 0.0) and then Row (3).Width <= 95.0 + 0.01
              and then Near (Row (4).X, 10.0) and then Near (Row (4).Y, Row (2).Y + Row (2).Height),
              "a float in the first column" & Dump_Rows);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px;padding-left:10px",
        "<p style='margin:0;float:left;width:40px'>F<br/>G</p><p style='margin:0'>beside</p>"
        & "<p style='margin:0;clear:left'>under</p>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 4 and then Near (Row (1).X, 10.0) and then Near (Row (3).X, 50.0)
              and then Near (Row (3).Y, 0.0) and then Near (Row (4).X, 165.0) and then Near (Row (4).Y, 0.0),
              "columns with a float balanced" & Dump_Rows);
      --  Six lines beside a two-line float: balanced at four a column, the
      --  float kept whole in the first.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        "<p style='margin:0;float:left;width:40px'>F<br/>G</p>" & Paragraphs (6))));
      Open (S, File, Font, 300, 600);
      declare
         Bottom_1, Bottom_2 : Float := 0.0;
      begin
         for R of S.Flow.Rows loop
            if R.X < 160.0 then
               Bottom_1 := Float'Max (Bottom_1, R.Y + R.Height);
            else
               Bottom_2 := Float'Max (Bottom_2, R.Y + R.Height);
            end if;
         end loop;
         Assert (Bottom_2 > 0.0 and then abs (Bottom_1 - Bottom_2) <= Row (1).Height + 0.01
                 and then (for all R of S.Flow.Rows => R.Page = 1),
                 "six lines and a float balanced" & Dump_Rows);
      end;
      --  Over two pages, a float on the second: the first filled, the
      --  second balanced.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        Paragraphs (7) & "<p style='margin:0;float:left;width:40px'>F</p>" & Paragraphs (2))));
      Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
      declare
         Bottoms : array (1 .. 2, 1 .. 2) of Float := [others => [others => 0.0]];
      begin
         for R of S.Flow.Rows loop
            if R.Page <= 2 then
               Bottoms (R.Page, (if R.X < 160.0 then 1 else 2)) :=
                 Float'Max (Bottoms (R.Page, (if R.X < 160.0 then 1 else 2)), R.Y + R.Height);
            end if;
         end loop;
         Assert ((for all R of S.Flow.Rows => R.Page <= 2) and then Near (Bottoms (1, 1), 3.0 * Row (1).Height)
                 and then Near (Bottoms (1, 2), 3.0 * Row (1).Height) and then Bottoms (2, 2) > 0.0
                 and then abs (Bottoms (2, 1) - Bottoms (2, 2)) <= Row (1).Height + 0.01,
                 "a float balanced on the columns' second page" & Dump_Rows);
      end;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px;column-fill:auto",
        Paragraphs (3) & "<p style='margin:0;float:right;width:40px'>R</p><p style='margin:0'>beside</p>")));
      Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
      Assert (S.Flow.Rows.Last_Index = 5 and then (for all R in 1 .. 3 => Row (R).X = 0.0)
              and then Near (Row (4).X, 260.0) and then Near (Row (4).Y, Row (1).Y)
              and then Near (Row (5).X, 160.0) and then Near (Row (5).Y, Row (1).Y)
              and then Row (5).X + Row (5).Width <= 260.01 and then Row (4).Page = 1,
              "a float in the second column, at its right" & Row (4).X'Image & Row (5).X'Image & Row (5).Width'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px;column-fill:auto",
        "<p style='margin:0;float:left;width:40px'>F<br/>G<br/>H<br/>I</p>" & Paragraphs (5))));
      Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
      --  Four lines to three a column: its last in the second; the text
      --  after it starts beside its start in the first column, and goes on
      --  in the second beside its last line, then below it.
      Assert ((for all R in 1 .. 3 => Row (R).X = 0.0) and then Near (Row (4).X, 160.0) and then Row (4).Page = 1
              and then Near (Row (4).Y, Row (1).Y)
              and then (for all R in 5 .. 7 => Near (Row (R).X, 40.0) and then Near (Row (R).Y, Row (R - 4).Y)
                        and then Row (R).Page = 1)
              and then Near (Row (8).X, 200.0) and then Near (Row (8).Y, Row (1).Y)
              and then Near (Row (9).X, 160.0) and then Near (Row (9).Y, Row (2).Y),
              "a float going on in the next column" & Dump_Rows);
      --  One in the last column going on to the next page: in its first
      --  column there, at its right.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px;column-fill:auto",
        Paragraphs (3) & "<p style='margin:0;float:right;width:40px'>F<br/>G<br/>H<br/>I</p>"
        & "<p style='margin:0'>one two three four five six</p>")));
      Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
      Assert (S.Flow.Rows.Last_Index >= 9 and then Near (Row (4).X, 260.0) and then Row (6).Page = 1
              and then Row (7).Page = 2 and then Near (Row (7).X, 100.0) and then Row (8).Page = 2
              and then Row (8).X = 0.0 and then Row (8).X + Row (8).Width <= 100.01,
              "a float going on to the next page, the line beside it narrowed" & Row (7).X'Image
              & Row (7).Page'Image & Row (8).X'Image & Row (8).Width'Image);

      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        "<p style='margin:0;float:right;width:40px'>F<br/>G<br/>H</p>"
        & "<p style='margin:0'>a</p><p style='margin:0'>b</p><p style='margin:0'>c</p>"
        & "<p style='margin:0'>one two</p><p style='margin:0'>one two</p>")));
      Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
      Assert ((for some R in 1 .. S.Flow.Rows.Last_Index =>
                 Near (Row (R).X, 160.0) and then Row (R).Page = 1 and then Near (Row (R).Y, Row (1).Y))
              and then (for all R in 1 .. S.Flow.Rows.Last_Index =>
                          (if Near (Row (R).X, 160.0) then Row (R).Limit - Row (R).First >= 7)),
              "the next column's text beside nothing");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><div style='margin:0;column-count:2'>"
        & "<p style='margin:0;float:left;width:40px;padding-bottom:30px'>F<br/>G<br/>H</p><p style='margin:0'>x</p>"
        & "</div><p style='margin:0'>after</p></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Row (5).X = 0.0
              and then Row (5).Y >= Row (3).Y + Row (3).Height + 30.0 - 0.01,
              "after the columns, below their floats" & Row (5).Y'Image & Row (3).Y'Image);
      --  Columns inside a float: in the float's width, and the text after it
      --  beside it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><div style='margin:0;float:left;"
        & "width:200px;column-count:2;column-gap:20px'><p style='margin:0'>a</p><p style='margin:0'>b</p></div>"
        & "<p style='margin:0'>beside</p></body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 3 and then Row (1).X = 0.0 and then Near (Row (2).X, 110.0)
              and then Near (Row (2).Y, Row (1).Y) and then Near (Row (3).X, 200.0) and then Near (Row (3).Y, 0.0),
              "columns in a float" & Dump_Rows);
      --  Over two pages: the float, and its columns, keep their place.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><div style='margin:0;float:left;"
        & "width:200px;column-count:2;column-gap:20px;column-fill:auto'>" & Paragraphs (6) & "</div>"
        & "<p style='margin:0'>beside</p></body></html>"));
      Open (S, File, Font, 300, Positive (2.5 * Row (1).Height));
      Assert (S.Flow.Rows.Last_Index = 7 and then Row (5).Page = 2 and then Row (5).X = 0.0
              and then Near (Row (7).X, 200.0) and then Row (7).Page = 2,
              "columns in a float over two pages" & Dump_Rows);
      --  Column rules between the columns used: one for two, none for
      --  inner columns inside the first of two.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns
        ("column-count:2;column-gap:20px;column-rule:2px solid", Paragraphs (4))));
      Open (S, File, Font, 300, 600);
      Assert (Natural (S.Flow.Rules.Length) = 1, "a rule between two columns" & S.Flow.Rules.Length'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns
        ("column-count:2;column-gap:20px;column-rule:2px solid;column-fill:auto",
         "<div style='margin:0;column-count:2;column-gap:20px'>" & Paragraphs (4) & "</div>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rules.Is_Empty, "no rule beside one outer column" & S.Flow.Rules.Length'Image);
      --  Columns inside columns: in their column; the outer ones balanced
      --  by height, what follows the inner ones in their next column.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        "<div style='margin:0;column-count:2;column-gap:20px'>" & Paragraphs (4) & "</div>"
        & "<p style='margin:0'>e</p>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Row (1).X = 0.0 and then Row (2).X = 0.0
              and then Near (Row (3).X, 80.0) and then Near (Row (3).Y, Row (1).Y) and then Near (Row (4).X, 80.0)
              and then Near (Row (5).X, 160.0) and then Near (Row (5).Y, Row (1).Y),
              "columns in columns" & Dump_Rows);
      --  Full inner columns go on in the outer columns' next column, where
      --  they start again.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px;column-fill:auto",
        "<div style='margin:0;column-count:2;column-gap:20px;column-fill:auto'>" & Paragraphs (6) & "</div>")));
      Open (S, File, Font, 300, Positive (2.5 * Row (1).Height));
      Assert (S.Flow.Rows.Last_Index = 6 and then Row (1).X = 0.0 and then Row (2).X = 0.0
              and then Near (Row (3).X, 80.0) and then Near (Row (4).X, 80.0) and then Near (Row (3).Y, Row (1).Y)
              and then Near (Row (5).X, 160.0) and then Near (Row (5).Y, Row (1).Y)
              and then Near (Row (6).X, 160.0) and then Near (Row (6).Y, Row (2).Y)
              and then (for all R of S.Flow.Rows => R.Page = 1),
              "inner columns on in the outer next column" & Dump_Rows);
      --  column-span: all in inner columns spans them, in its outer column,
      --  and they start again below it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px;column-fill:auto",
        "<div style='margin:0;column-count:2;column-gap:20px'>" & Paragraphs (2)
        & "<h2 style='margin:0;column-span:all'>head</h2>" & Paragraphs (2) & "</div>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Row (1).X = 0.0 and then Near (Row (2).X, 80.0)
              and then Near (Row (2).Y, Row (1).Y) and then Row (3).X = 0.0
              and then Row (3).Y >= Row (1).Y + Row (1).Height - 0.01
              and then Row (4).X = 0.0 and then Row (4).Y >= Row (3).Y + Row (3).Height - 0.01
              and then Near (Row (5).X, 80.0) and then Near (Row (5).Y, Row (4).Y),
              "column-span: all in inner columns" & Dump_Rows);
      --  It breaks as the outer columns do, the inner ones again after it
      --  in the outer next column.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px;column-fill:auto",
        "<div style='margin:0;column-count:2;column-gap:20px'>" & Paragraphs (2)
        & "<div style='margin:0;column-span:all'>" & Paragraphs (3) & "</div>" & Paragraphs (2) & "</div>"
        & Paragraphs (1))));
      Open (S, File, Font, 300, Positive (3.5 * Row (1).Height));
      Assert (S.Flow.Rows.Last_Index = 8 and then Row (1).X = 0.0 and then Near (Row (2).X, 80.0)
              and then Row (3).X = 0.0 and then Near (Row (3).Y, Row (1).Y + Row (1).Height)
              and then Row (4).X = 0.0 and then Near (Row (5).X, 160.0) and then Near (Row (5).Y, Row (1).Y)
              and then Near (Row (6).X, 160.0) and then Near (Row (7).X, 240.0) and then Near (Row (7).Y, Row (6).Y)
              and then Row (6).Y >= Row (5).Y + Row (5).Height - 0.01
              and then Near (Row (8).X, 160.0) and then Row (8).Y >= Row (6).Y + Row (6).Height - 0.01
              and then S.Flow.Fragments (Row (6).Fragment).Parent = Row (5).Fragment
              and then S.Flow.Fragments (Row (7).Fragment).Parent = Row (5).Fragment
              and then (for all R of S.Flow.Rows => R.Page = 1),
              "column-span: all in inner columns, over an outer column break" & Dump_Rows);
      --  The outer columns are balanced by height around it.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        "<div style='margin:0;column-count:2;column-gap:20px'>" & Paragraphs (2)
        & "<h2 style='margin:0;column-span:all'>head</h2>" & Paragraphs (2) & "</div>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Near (Row (3).X, 160.0) and then Near (Row (3).Y, Row (1).Y)
              and then Near (Row (4).X, 160.0) and then Near (Row (5).X, 240.0),
              "column-span: all in inner columns, the outer ones balanced" & Dump_Rows);
      --  Not in a float, nor an absolutely positioned box, in the columns.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        Paragraphs (2) & "<div style='margin:0;float:left;width:50px'><p style='margin:0;column-span:all'>s</p>"
        & "</div>" & Paragraphs (2))));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then (for all R of S.Flow.Rows => R.Fragment /= 0),
              "column-span: all in a float in columns" & Dump_Rows);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        Paragraphs (2) & "<div style='margin:0;position:absolute;top:0;left:0'><p style='margin:0;column-span:all'>"
        & "s</p></div>" & Paragraphs (2))));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Row (2).X = 0.0 and then Near (Row (4).X, 160.0),
              "column-span: all in an absolutely positioned box in columns" & Dump_Rows);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns ("column-count:2;column-gap:20px",
        Paragraphs (1) & Paragraphs (1, ";break-before:column") & Paragraphs (1))));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Pages = 1 and then Row (1).X = 0.0 and then Near (Row (2).X, 160.0)
              and then Near (Row (3).X, 160.0),
              "break-before: column, kept by balancing" & Row (2).X'Image & Row (3).X'Image);
      --  One paragraph's lines run on in the next column.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0;column-count:2;"
        & "column-gap:20px'>aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa aa</p>"
        & "</body></html>"));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index >= 2 and then Row (1).X = 0.0 and then Near (S.Flow.Rows.Last_Element.X, 160.0)
              and then (for all R of S.Flow.Rows => R.Width <= 140.0 + 0.01), "a paragraph in columns");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Columns
        ("column-count:2;column-gap:20px;column-rule:2px solid", Paragraphs (4))));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rules.Last_Index = 1 and then Near (S.Flow.Rules (1).X, 150.0)
              and then Near (S.Flow.Rules (1).Width, 2.0) and then S.Flow.Rules (1).Top = Row (1).Y
              and then Near (S.Flow.Rules (1).Bottom, Row (2).Y + Row (2).Height), "column rule");
      S.Page := 1;
      Draw (S'Access, V, Font, Batch);
      declare
         Ruled : Natural := 0;
         use type Guikit.Draw.Render_Color;
      begin
         for I in 1 .. Batch.Rectangle_Vertex_Count loop
            if Batch.Vertices (I).Color = Guikit.Draw.Border_Color then
               Ruled := Ruled + 1;
            end if;
         end loop;
         Assert (Ruled > 0, "column rule drawn");
      end;
   end;
   --  text-transform, small caps and spacing change what is drawn, never
   --  the chapter's text.
   declare
      procedure Lay (Style, Words : String) is
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body><p style='" & Style & "'>" & Words
           & "</p></body></html>"));
         Open (S, File, Font, 400, 320);
      end Lay;
      function Drawn return String is
         Result : String (1 .. S.Flow.Items.Last_Index);
      begin
         for I in Result'Range loop
            Result (I) := (if S.Flow.Items (I).Codepoint < 128 then Character'Val (S.Flow.Items (I).Codepoint)
                           else '?');
         end loop;
         return Result;
      end Drawn;
      Plain_Width, Spaced_Width : Float;
   begin
      Lay ("text-transform:uppercase", "abc d'ef");
      Assert (Drawn = "ABC D'EF" and then S.Doc.Visible = "abc d'ef", "uppercase drawn, text kept " & Drawn);
      Lay ("text-transform:capitalize", "abc d'ef-gh");
      Assert (Drawn = "Abc D'ef-Gh", "capitalize " & Drawn);
      --  Full case mapping: ß to SS, the fi ligature titlecased to Fi, and
      --  capital sigma lowercased to its final form at a word's end.
      Lay ("text-transform:uppercase", "stra" & Guikit.Utf8.Encode (16#DF#) & "e");
      Assert (Drawn = "STRASSE" and then S.Flow.Items (5).First = S.Flow.Items (6).First
              and then S.Flow.Items (6).X > S.Flow.Items (5).X, "uppercase expands " & Drawn);
      Lay ("text-transform:capitalize", Guikit.Utf8.Encode (16#FB01#) & "ne");
      Assert (Drawn = "Fine", "titlecase ligature " & Drawn);
      Lay ("text-transform:lowercase", Guikit.Utf8.Encode (16#3A3#) & Guikit.Utf8.Encode (16#391#)
           & Guikit.Utf8.Encode (16#3A3#) & " x");
      Assert (S.Flow.Items (1).Codepoint = 16#3C3# and then S.Flow.Items (2).Codepoint = 16#3B1#
              and then S.Flow.Items (3).Codepoint = 16#3C2#, "final sigma");
      Lay ("font-variant:small-caps", Guikit.Utf8.Encode (16#DF#));
      Assert (Drawn = "SS" and then S.Flow.Items (2).Scale < 1.0, "a small capital expands");
      Lay ("font-variant:small-caps", "Ab");
      Assert (Drawn = "AB" and then S.Flow.Items (1).Scale = 1.0 and then S.Flow.Items (2).Scale < 1.0
              and then S.Flow.Items (2).Advance < S.Flow.Items (1).Advance, "small caps");
      Lay ("font:small-caps 16px serif;font-variant-caps:all-small-caps", "Ab");
      Assert (Drawn = "AB" and then S.Flow.Items (1).Scale < 1.0, "all small caps");
      Lay ("", "ab cd");
      Plain_Width := S.Flow.Rows (1).Width;
      Lay ("letter-spacing:5px", "ab cd");
      Spaced_Width := S.Flow.Rows (1).Width;
      Assert (abs (Spaced_Width - Plain_Width - 25.0) < 0.5,
              "letter-spacing" & Plain_Width'Image & Spaced_Width'Image);
      Lay ("word-spacing:10px", "ab cd");
      Assert (abs (S.Flow.Rows (1).Width - Plain_Width - 10.0) < 0.5, "word-spacing");
   end;
   --  Positioning in tables: an absolutely positioned element in a cell is
   --  taken out of its row (the row stays one line) and placed from the
   --  table where that is positioned; a row and a table move relatively.
   declare
      function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.05);
      function Dump_Rows return String is
         Out_Text : Unbounded_String;
      begin
         for R of S.Flow.Rows loop
            Append (Out_Text, " [" & Integer (R.X)'Image & Integer (R.Y)'Image & Integer (R.Height)'Image
                    & R.First'Image & R.Limit'Image & "]");
         end loop;
         return To_String (Out_Text);
      end Dump_Rows;
      function Table (Table_Style, Row_Style, Inside : String) return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>top</p>"
         & "<table style='margin:0;" & Table_Style & "'><tr style='" & Row_Style & "'><td>a</td><td>b" & Inside
         & "</td></tr><tr><td>c</td><td>d</td></tr></table><p style='margin:0'>after</p></body></html>");
      L, Plain_X, Plain_Y : Float;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table ("", "", "")));
      Open (S, File, Font, 300, 600);
      L := Row (1).Height;
      Plain_X := Row (2).X;
      Plain_Y := Row (2).Y;
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 4, "a table of two rows" & Dump_Rows);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table
        ("position:relative", "", "<span style='position:absolute;top:100px;left:50px'>x</span>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 5 and then Near (Row (2).Y, Plain_Y)
              and then Near (Row (3).Y, Plain_Y + Row (2).Height) and then Near (Row (4).X, 50.0)
              and then Near (Row (4).Y, Plain_Y + 100.0) and then Near (Row (5).Y, Row (3).Y + Row (3).Height)
              and then Ada.Strings.Fixed.Index (To_String (S.Doc.Visible), "x") /= 0,
              "an absolute box in a cell, out of its row" & Dump_Rows);
      --  Where it stands in the book, for a CFI: as when it is in its cell.
      declare
         Lifted : constant String := Books.CFI.Local
           (S.Doc, Ada.Strings.Fixed.Index (To_String (S.Doc.Visible), "x") - 1);
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table ("position:relative", "", "<span>x</span>")));
         Open (S, File, Font, 300, 600);
         Assert (Lifted'Length > 0 and then Lifted = Books.CFI.Local
                   (S.Doc, Ada.Strings.Fixed.Index (To_String (S.Doc.Visible), "x") - 1),
                 "named where it stands: " & Lifted);
      end;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table
        ("position:relative", "", "<span style='position:absolute;top:100px;left:50px'>x</span>")));
      Open (S, File, Font, 300, 600);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table
        ("", "", "<span style='position:absolute;top:100px;left:50px'>x</span>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 5 and then Near (Row (4).X, 50.0) and then Near (Row (4).Y, 100.0),
              "placed from the page where the table is not positioned" & Dump_Rows);
      --  One inside it is placed in it, and a float in it floats.
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table
        ("position:relative", "", "<span style='position:absolute;top:100px;left:50px;width:100px'>x"
         & "<span style='position:absolute;top:10px;left:20px'>y</span></span>")));
      Open (S, File, Font, 300, 600);
      Assert (S.Flow.Rows.Last_Index = 6 and then Near (Row (4).X, 50.0) and then Near (Row (5).X, 70.0)
              and then Near (Row (5).Y, Plain_Y + 110.0),
              "an absolute box in one taken out of a row" & Dump_Rows);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table ("", "position:relative;left:20px;top:5px", "")));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (2).X, Plain_X + 20.0) and then Near (Row (2).Y, Plain_Y + 5.0)
              and then Near (Row (3).Y, Plain_Y + L) and then Near (Row (4).Y, Row (3).Y + Row (3).Height),
              "a row moved relatively" & Dump_Rows);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Table ("position:relative;left:30px", "", "")));
      Open (S, File, Font, 300, 600);
      Assert (Near (Row (2).X, Plain_X + 30.0) and then Row (4).X = 0.0, "a table moved relatively" & Dump_Rows);
      --  A cell, and inline content, moved relatively: their glyphs drawn
      --  moved, the row laid out as before.
      declare
         function Glyph_Of (Code : Character) return Books.Layout.Glyph is
         begin
            for G of S.Flow.Items loop
               if G.Codepoint = Character'Pos (Code) then
                  return G;
               end if;
            end loop;
            return (Codepoint => 0, Node => 0, First => 0, Limit => 0, X => -1.0E6, Advance => 0.0,
                    Glyph_Index => 0, others => <>);
         end Glyph_Of;
         function Cells (Cell_Style, Inside : String) return String is
           ("<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><table style='margin:0'><tr><td>a</td>"
            & "<td style='" & Cell_Style & "'>b" & Inside & "</td><td>c</td></tr></table></body></html>");
         Plain_B, Plain_C, Plain_K : Books.Layout.Glyph;
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Cells ("", "<span>k</span>")));
         Open (S, File, Font, 300, 600);
         Plain_B := Glyph_Of ('b');
         Plain_C := Glyph_Of ('c');
         Plain_K := Glyph_Of ('k');
         Assert (S.Flow.Rows.Last_Index = 1 and then Plain_B.Node /= 0, "a row of three cells" & Dump_Rows);
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Cells ("position:relative;left:6px;top:4px",
                                                                      "<span>k</span>")));
         Open (S, File, Font, 300, 600);
         Assert (S.Flow.Rows.Last_Index = 1 and then Near (Glyph_Of ('b').X, Plain_B.X + 6.0)
                 and then Near (Glyph_Of ('b').Rise, Plain_B.Rise - 4.0)
                 and then Near (Glyph_Of ('k').X, Plain_K.X + 6.0) and then Near (Glyph_Of ('c').X, Plain_C.X)
                 and then Near (Glyph_Of ('c').Rise, Plain_C.Rise) and then Near (Glyph_Of ('a').Rise, 0.0),
                 "a cell moved relatively" & Glyph_Of ('b').X'Image & Plain_B.X'Image);
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => Cells
           ("position:relative;right:3px;bottom:2px", "<span style='position:relative;left:5px'>k</span>")));
         Open (S, File, Font, 300, 600);
         Assert (Near (Glyph_Of ('b').X, Plain_B.X - 3.0) and then Near (Glyph_Of ('b').Rise, Plain_B.Rise + 2.0)
                 and then Near (Glyph_Of ('k').X, Plain_K.X + 2.0)
                 and then Near (Glyph_Of ('k').Rise, Plain_K.Rise + 2.0),
                 "right and bottom, and a span in the cell" & Glyph_Of ('k').X'Image & Plain_K.X'Image);
         --  Outside tables too, and a block box is moved as a box.
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0'>a<span>b</span>c"
           & "</p></body></html>"));
         Open (S, File, Font, 300, 600);
         Plain_B := Glyph_Of ('b');
         Plain_C := Glyph_Of ('c');
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p style='margin:0;position:relative;"
           & "left:9px'>a<span style='position:relative;left:5px;top:1px'>b</span>c</p></body></html>"));
         Open (S, File, Font, 300, 600);
         Assert (Near (Glyph_Of ('b').X, Plain_B.X + 5.0) and then Near (Glyph_Of ('b').Rise, Plain_B.Rise - 1.0)
                 and then Near (Glyph_Of ('c').X, Plain_C.X) and then Near (Row (1).X, 9.0),
                 "an inline box moved relatively" & Glyph_Of ('b').X'Image & Plain_B.X'Image);
      end;
   end;
   --  A heading avoids a page break after it: at a page height where it
   --  would end a page with break-after:auto, it moves to the next page
   --  with its paragraph; break-before:avoid keeps a paragraph with the one
   --  before it, and a heading that would not fit with its paragraph on one
   --  page stays where it is.
   declare
      function Pages_Of (Heading_Style, Next_Style : String; Height : Positive; Head, Next : out Positive)
                         return Boolean is
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>one</p><p>two</p><p>three</p>"
           & "<h2 style='" & Heading_Style & "'>Head</h2><p style='" & Next_Style & "'>body text</p></body></html>"));
         Open (S, File, Font, 250, Height);
         if S.Status /= OK or else S.Flow.Rows.Last_Index /= 5 then
            return False;
         end if;
         Head := S.Flow.Rows (4).Page;
         Next := S.Flow.Rows (5).Page;
         return True;
      end Pages_Of;
      Head, Next : Positive;
      Found : Natural := 0;
   begin
      --  Tall enough for the heading and its paragraph together.
      for Height in 100 .. 400 loop
         if Pages_Of ("break-after:auto", "", Height, Head, Next) and then Head < Next
           and then S.Flow.Rows (4).Y > 0.0
         then
            Found := Height;
            exit;
         end if;
      end loop;
      Assert (Found > 0, "a height where the heading ends a page");
      Assert (Pages_Of ("", "", Found, Head, Next) and then Head = Next and then S.Flow.Rows (4).Y = 0.0
              and then S.Flow.Rows (3).Page < Head, "heading kept with its paragraph");
      Assert (Pages_Of ("break-after:auto", "break-before:avoid", Found, Head, Next) and then Head = Next,
              "break-before:avoid");
      Assert (Pages_Of ("", "", 80, Head, Next) and then Head < Next, "a heading too tall to keep stays");
   end;
   --  Columns sized by content: a short column stays narrow beside a long
   --  one, a cell's CSS width widens its column, and a row whose words
   --  cannot fit the columns falls back to wrapping as text.
   declare
      function Second_Column (Cells : String) return Float is
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body><table><tr>" & Cells & "</tr></table></body></html>"));
         Open (S, File, Font, 300, 320);
         for G of S.Flow.Items loop
            if G.Codepoint = Character'Pos ('Q') then
               return G.X;
            end if;
         end loop;
         return -1.0;
      end Second_Column;
      Narrow : constant Float := Second_Column ("<td>a</td><td>Qbc def ghi jkl</td>");
      Wide : constant Float := Second_Column ("<td style='width:200px'>a</td><td>Qb</td>");
      Equal : constant Float := Second_Column ("<td>abc</td><td>Qbc</td>");
   begin
      Assert (Narrow > 0.0 and then Narrow < 100.0 and then Wide >= 200.0 and then abs (Equal - 150.0) < 20.0,
              "content-sized columns" & Narrow'Image & Wide'Image & Equal'Image);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><table><tr><td>a</td><td>"
        & "Qqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqqq</td></tr></table></body></html>"));
      Open (S, File, Font, 120, 320);
      Assert (S.Flow.Rows.Last_Index > 1, "an unfitting row wraps as text");
   end;
   --  Spanning cells: a rowspan covers its column in the next row, whose
   --  cells move past it, and a cell spanning every column fits text wider
   --  than one column.
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><body><table><tr><td rowspan='2'>a</td><td colspan='2'>b</td>"
     & "</tr><tr><td>d</td><td>e</td></tr><tr><td colspan='3'>wide wide wide wide</td></tr></table></body></html>"));
   Open (S, File, Font, 300, 320);
   declare
      function Glyph_Of (C : Character) return Books.Layout.Glyph is
      begin
         for G of S.Flow.Items loop
            if G.Codepoint = Character'Pos (C) then
               return G;
            end if;
         end loop;
         return S.Flow.Items (1);
      end Glyph_Of;
      Column : constant Float := Glyph_Of ('b').X;
   begin
      Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 3 and then Column > 50.0, "spanning table rows");
      Assert (S.Doc.Info (Glyph_Of ('d').Node).Column = 2 and then S.Doc.Info (Glyph_Of ('e').Node).Column = 3
              and then S.Doc.Info (Glyph_Of ('b').Node).Span = 2
              and then S.Doc.Info (S.Flow.Items.Last_Element.Node).Span = 3, "cells placed past the rowspan");
      Assert (Glyph_Of ('a').X = 0.0 and then Glyph_Of ('d').X = Column
              and then Glyph_Of ('e').X > Column + 20.0, "spanned columns aligned");
      Assert (S.Flow.Items (S.Flow.Rows (3).Start_Glyph).X = 0.0
              and then S.Flow.Rows (3).Width > Column * 1.2, "a cell spanning every column fits wide text");
   end;
   declare
      use Guikit.Draw;
      function Color (Value : String; Paper : Boolean := False) return Render_Color is
        (Books.Colors.Resolve (To_Unbounded_String (Value), Theme_Light, Text_Color, Paper));
   begin
      Assert (Color ("red", True) = Diff_Removed_Color and then Color ("green", True) = Diff_Added_Color
              and then Color ("blue", True) = Alternate_Row_Color and then Color ("invalid") = Text_Color,
              "publisher tints");
      Assert (Color ("purple") = Color ("fuchsia") and then Color ("orange", True) = Diff_Removed_Color
              and then Color ("yellow") = Color ("gold") and then Color ("grey") = Color ("gray"), "palette roles");
      Assert (Color ("rgb(255, 0, 0)", True) = Diff_Removed_Color
              and then Color ("rgb(100% 0% 0% / 0.5)", True) = Diff_Removed_Color
              and then Color ("rgb(300,0,0)", True) = Diff_Removed_Color
              and then Color ("hsl(0, 100%, 50%)", True) = Diff_Removed_Color
              and then Color ("hsl(120deg 100% 25%)", True) = Diff_Added_Color
              and then Color ("#f00f", True) = Diff_Removed_Color
              and then Color ("#ff000080", True) = Diff_Removed_Color
              and then Color ("forestgreen", True) = Diff_Added_Color, "functional, alpha hex and named colors");
      Assert (Color ("#ff000010", True) = Text_Color and then Color ("rgba(255,0,0,0)", True) = Text_Color
              and then Color ("rgb(1, 2)", True) = Text_Color and then Color ("hsl(x, 1%, 1%)", True) = Text_Color,
              "transparent and malformed colors");
   end;
   Books.Reader.Resize (S, Font, 42, 320);
   Assert (S.Flow.Rows.Last_Element.Width <= 42.0, "table reflow");
   --  Changed while it is open, the book reflows from its snapshot.
   Open (S, File, Font, 250, 32);
   Fixtures.Write (File, Fixtures.Build);
   Resize (S, Font, 210, 45);
   Assert (S.Notice = OK and then S.Options.Width = 210, "reflow from the snapshot");
   --  A book past the snapshots' budget is read from its file: changed, it
   --  is stale, and the reflow kept as it was.
   declare
      use type Books.Limits.Size;
      Full : Books.Budgets.Lease;
   begin
      Open (S, "obj/no-such-book.epub", Font, 250, 32);
      Assert (Books.Budgets.Reserve
                (Full, Books.Budgets.Snapshots,
                 Books.Limits.Snapshot_Cache - Books.Budgets.Used (Books.Budgets.Snapshots)), "budget taken");
      --  A folder under a regular file, which no host can make.
      Fixtures.Write ("obj/not-a-folder", "x");
      Books.Containers.Set_Snapshot_Folder
        (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj/not-a-folder"), "snapshots"));
      Open (S, File, Font, 250, 32);
      Books.Containers.Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "snapshots"));
      Assert (not Books.Containers.Held (S.Book), "read from its file");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Fixtures.Chapter & " "));
      Resize (S, Font, 210, 45);
      Assert (S.Notice = Source_Changed and then S.Options.Width = 250, "stale reflow");
   end;
   Ada.Directories.Delete_File (File);
   Open (S, File, Font, 600, 500);
   Assert (S.Status /= OK, "failed tab");
   Draw (S'Access, V, Font, Batch);
   declare
      Target : Unbounded_String;
      URI : constant String := "https://example.org/page";
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
         "<html xmlns='http://www.w3.org/1999/xhtml'><body><p><a href='" & URI & "'>web</a></p></body></html>"));
      Open (S, File, Font, 600, 500);
      Activate (S, Font, S.Flow.Rows (1).X + 1.0, S.Flow.Rows (1).Y + 1.0, 1, Target);
      Assert (Target = URI and then S.Past.Is_Empty, "web hit only returns a candidate");
      V.Input := Confirm_Web;
      V.Buffer := Target;
      Draw (S'Access, V, Font, Batch);
      Assert (V.Web_Shown, "visible confirmation");
      V.Buffer := To_Unbounded_String ([1 .. 256 => 'x']);
      V.Width := 360;
      V.Height := 240;
      Draw (S'Access, V, Font, Batch);
      Assert (not V.Web_Shown, "clipped address cannot be confirmed");
   end;
   --  Generated content is drawn but neither selected nor highlighted, and
   --  a drop cap's letter stays part of its word.
   declare
      function Filled (Color : Guikit.Draw.Render_Color) return Natural is
         use type Guikit.Draw.Render_Color;
         Count : Natural := 0;
      begin
         for I in 1 .. Batch.Rectangle_Vertex_Count loop
            if Batch.Vertices (I).Color = Color then
               Count := Count + 1;
            end if;
         end loop;
         return Count;
      end Filled;
      Own_First, Unselected : Natural;
      All_Selected, Own_Selected, All_Marked, Own_Marked : Natural;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
         "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>p::before {content:'XYZ '}</style></head>"
         & "<body><p>ab</p></body></html>"));
      Open (S, File, Font, 600, 500);
      V.Input := Reading;
      Own_First := Index (S.Doc.Visible, "ab") - 1;
      Clear_Selection (S);
      Draw (S'Access, V, Font, Batch);
      Unselected := Filled (Guikit.Draw.Selection_Color);
      S.Selection_Start := 0;
      S.Selection_End := Own_First;
      Draw (S'Access, V, Font, Batch);
      Assert (Filled (Guikit.Draw.Selection_Color) = Unselected, "generated content is not selected");
      S.Selection_End := Length (S.Doc.Visible);
      Draw (S'Access, V, Font, Batch);
      All_Selected := Filled (Guikit.Draw.Selection_Color);
      S.Selection_Start := Own_First;
      Draw (S'Access, V, Font, Batch);
      Own_Selected := Filled (Guikit.Draw.Selection_Color);
      Assert (Own_Selected > Unselected and then All_Selected = Own_Selected,
              "only the book's text is" & All_Selected'Image & Own_Selected'Image);
      S.Selection_Start := 0;
      Annotate (S, "", Gold);
      Clear_Selection (S);
      Draw (S'Access, V, Font, Batch);
      All_Marked := Filled (Guikit.Draw.Accent_Gold_Color);
      Remove (S, S.Marks.Last_Index);
      S.Selection_Start := Own_First;
      S.Selection_End := Length (S.Doc.Visible);
      Annotate (S, "", Gold);
      Clear_Selection (S);
      Draw (S'Access, V, Font, Batch);
      Own_Marked := Filled (Guikit.Draw.Accent_Gold_Color);
      Assert (Own_Marked > 0 and then All_Marked = Own_Marked,
              "nor highlighted" & All_Marked'Image & Own_Marked'Image);
      Remove (S, S.Marks.Last_Index);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
         "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>p::first-letter {float:left;font-size:40px}"
         & "</style></head><body><p>Lorem ipsum</p></body></html>"));
      Open (S, File, Font, 600, 500);
      Assert (Find (S, Font, "Lorem") and then S.Match = 0, "a drop cap's word is found");
      Assert (Books.Documents.Own_Text (S.Doc, 0, Length (S.Doc.Visible)) = "Lorem ipsum",
              "and copied whole: " & To_String (Books.Documents.Own_Text (S.Doc, 0, Length (S.Doc.Visible))));
      Assert (S.Flow.Rows.Last_Index = 2 and then S.Flow.Rows (2).X > S.Flow.Rows (1).X + 10.0
              and then S.Flow.Rows (2).Y = S.Flow.Rows (1).Y, "the drop cap still floats beside its word");
   end;
   --  Open chooses among a book's renditions with the session's language.
   declare
      File : constant String := "obj/renditions.epub";
      Fixture_OPF : constant String := Fixtures.OPF;
      Title_At : constant Positive := Ada.Strings.Fixed.Index (Fixture_OPF, ">Fixture<");
      Second : constant String :=
        Ada.Strings.Fixed.Replace_Slice (Fixture_OPF, Title_At, Title_At + 8, ">Zweite<");
      S : Session;
   begin
      Fixtures.Write (File, Fixtures.Build
        (Container_XML => "<container version='1.0' xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
           & "xmlns:rendition='http://www.idpf.org/2013/rendition'><rootfiles>"
           & "<rootfile full-path='book.opf' media-type='application/oebps-package+xml'/>"
           & "<rootfile full-path='two.opf' media-type='application/oebps-package+xml' rendition:language='de'/>"
           & "</rootfiles></container>",
         Second_Package => Second));
      S.Language := To_Unbounded_String ("de");
      Open (S, File, Font, 600, 500);
      Assert (S.Status = Books.Errors.OK and then To_String (S.Pub.Title) = "Zweite" and then S.Pub.Rendition = 2,
              "the reader's language chooses the rendition " & S.Status'Image);
      S.Language := To_Unbounded_String ("en");
      Open (S, File, Font, 600, 500);
      Assert (To_String (S.Pub.Title) = "Fixture" and then S.Pub.Rendition = 1, "another language: the first");
      Ada.Directories.Delete_File (File);
   end;
   --  Switching renditions as the window or the language changes, to the
   --  place the rendition mapping document gives.
   declare
      File : constant String := "obj/switch.epub";
      S : Session;
      --  The page showing Text, and whether the page shown does.
      function Page_Of (Text : String) return Natural is
         At_Text : constant Natural := Index (S.Doc.Visible, Text) - 1;
         Result : Natural := 0;
      begin
         for R of S.Flow.Rows loop
            if R.First <= At_Text and then R.Height > 0.0 then
               Result := R.Page;
            end if;
         end loop;
         return Result;
      end Page_Of;
      function Shown (Text : String) return Boolean is
        (Index (S.Doc.Visible, Text) > 0 and then Page_Of (Text) = S.Page);
      Switched : Boolean;
   begin
      Fixtures.Write (File, Fixtures.Renditions);
      Open (S, File, Font, 600, 100);
      Assert (S.Status = OK and then S.Pub.Rendition = 1 and then S.Pub.Mapping.Last_Index = 2,
              "narrow: the first" & S.Pub.Mapping.Last_Index'Image);
      Assert (Page_Of ("Third") > 1 and then Page_Of ("Fifth") > Page_Of ("Third"), "points on their own pages");
      --  An element starting a page is shown on that page, not the one
      --  before, where the line break ahead of its text ends.
      Follow (S, Font, (Occurrence => S.Doc.Occurrence, Fragment => To_Unbounded_String ("p5"),
                         Accessible => True, others => <>));
      Assert (S.Notice = OK and then Shown ("Fifth"), "a link to a paragraph starting a page" & S.Page'Image);
      Go_To_CFI (S, Font, "epubcfi(/6/2!/4/6)");
      Assert (S.Notice = OK and then Shown ("Third"), "a CFI to one" & S.Page'Image);
      Assert (not S.Past.Is_Empty, "some history");
      Resize (S, Font, 1200, 100);
      Assert (S.Pub.Rendition = 2 and then To_String (S.Pub.Title) = "Zweite"
              and then To_String (S.Doc.Path) = "de.xhtml", "wide: the second" & S.Pub.Rendition'Image);
      Assert (Shown ("Dritte"), "at the point mapped by epub:rendition" & S.Page'Image & Page_Of ("Dritte")'Image);
      Assert (S.Past.Is_Empty and then S.Future.Is_Empty, "the history of the other rendition is gone");
      Resize (S, Font, 600, 100);
      Assert (S.Pub.Rendition = 1 and then Shown ("Third"), "and back" & S.Page'Image);
      S.Page := Page_Of ("Fifth");
      Resize (S, Font, 1200, 100);
      Assert (S.Pub.Rendition = 2 and then Shown ("Sechste"), "at the point mapped by CFIs" & S.Page'Image);
      Resize (S, Font, 600, 100);
      --  Only the points' locations in the rendition left are looked for:
      --  q6's CFI, read in this rendition, names p6.
      S.Page := Page_Of ("Sixth");
      Assert (Page_Of ("Sixth") /= Page_Of ("Fifth"), "the sixth on a page of its own");
      Resize (S, Font, 1200, 100);
      Assert (S.Pub.Rendition = 2 and then S.Page = 1, "no point of the first rendition there" & S.Page'Image);
      Resize (S, Font, 600, 100);
      --  The same place in the reading order: the second chapter.
      Execute (S, Font, Next_Chapter);
      Assert (To_String (S.Doc.Path) = "end.xhtml", "the second chapter");
      Resize (S, Font, 1200, 100);
      Assert (S.Pub.Rendition = 2 and then To_String (S.Doc.Path) = "ende.xhtml", "its second chapter");
      Execute (S, Font, Previous_Chapter);
      Resize (S, Font, 600, 100);
      S.Page := 1;
      Assert (not Shown ("Third") and then not Shown ("Fifth"), "no point on the first page");
      Resize (S, Font, 1200, 100);
      Assert (S.Pub.Rendition = 2 and then S.Page = 1 and then To_String (S.Doc.Path) = "de.xhtml",
              "no point shown: the same chapter's start" & S.Page'Image);
      Resize (S, Font, 1100, 100);
      Assert (S.Pub.Rendition = 2, "still wide: no switch");
      --  The marks follow their renditions.
      Resize (S, Font, 600, 100);
      Annotate (S, "", Gold, Is_Bookmark => True);
      Assert (S.Marks.Last_Index = 1 and then S.Aside.Is_Empty, "a bookmark");
      Resize (S, Font, 1200, 100);
      Assert (S.Marks.Is_Empty and then S.Aside.Last_Index = 1
              and then To_String (S.Aside (1).Rendition) = "book.opf", "set aside");
      Resize (S, Font, 600, 100);
      Assert (S.Marks.Last_Index = 1 and then S.Aside.Is_Empty and then Length (S.Marks (1).Rendition) = 0,
              "and back");
      S.Reading_Speed := 300;
      Start_Over (S, Font);
      Assert (S.Reading_Speed = 0, "starting over forgets the book's speed");
      Resize (S, Font, 1200, 100);
      Annotate (S, "", Gold, Is_Bookmark => True);
      Resize (S, Font, 600, 100);
      Assert (S.Aside.Last_Index = 1, "aside again");
      for I in 1 .. 300 loop
         Annotate (S, "", Gold, Is_Bookmark => True);
         exit when S.Notice /= OK;
      end loop;
      Assert (S.Notice = Too_Large and then S.Marks.Last_Index = 255, "256 marks, those set aside counted"
              & S.Marks.Last_Index'Image);
      Start_Over (S, Font);
      Assert (S.Marks.Is_Empty and then S.Aside.Is_Empty, "a reset forgets marks set aside too");
      --  Without a mapping document: the same chapter's start.
      Fixtures.Write (File, Fixtures.Renditions (Mapping => False));
      Open (S, File, Font, 600, 100);
      Assert (S.Pub.Mapping.Is_Empty, "no mapping");
      S.Page := Page_Of ("Third");
      S.Notes_Path := To_Unbounded_String ("one.xhtml");
      Set_Caret (S, 1);
      Resize (S, Font, 1200, 100);
      Assert (S.Pub.Rendition = 2 and then S.Page = 1, "without a mapping, the start" & S.Page'Image);
      Assert (Length (S.Notes_Path) = 0 and then Caret_At (S) = -1,
              "another rendition forgets the notes and caret of the last");
      --  The language.
      Fixtures.Write (File, Fixtures.Renditions (Selection => "rendition:language=""de"""));
      S.Language := To_Unbounded_String ("en");
      Open (S, File, Font, 600, 100);
      Assert (S.Pub.Rendition = 1, "English: the first");
      S.Page := Page_Of ("Third");
      Set_Language (S, Font, "de");
      Assert (S.Pub.Rendition = 2 and then Shown ("Dritte"), "German: the second, at its point");
      Set_Language (S, Font, "en");
      Assert (S.Pub.Rendition = 1 and then Shown ("Third"), "English again");
      --  A rendition that does not load is not switched to.
      Fixtures.Write (File, Fixtures.Build
        (Container_XML => "<container version='1.0' xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
           & "xmlns:rendition='http://www.idpf.org/2013/rendition'><rootfiles>"
           & "<rootfile full-path='book.opf' media-type='application/oebps-package+xml'/>"
           & "<rootfile full-path='absent.opf' media-type='application/oebps-package+xml' "
           & "rendition:media='(min-width: 1000px)'/></rootfiles></container>"));
      Open (S, File, Font, 600, 100);
      Reselect (S, Font, Switched);
      Assert (S.Status = OK and then S.Pub.Rendition = 1 and then not Switched, "opened in the first");
      Resize (S, Font, 1200, 100);
      Assert (S.Pub.Rendition = 1 and then S.Notice = OK and then S.Options.Width = 1200,
              "a missing rendition: the first stays, laid out anew");
      Ada.Directories.Delete_File (File);
   end;
   --  A note shown in place: where a note reference, or a link to a
   --  footnote or endnote, leads to a note in this chapter, or in another
   --  chapter once Prepare_Note has loaded it.
   declare
      Long : constant String := [1 .. 2_500 => 'x'];
      Accented : Unbounded_String;
      Notes_OPF : constant String :=
        "<package xmlns='http://www.idpf.org/2007/opf' version='3.0' unique-identifier='id'>"
        & "<metadata xmlns:dc='http://purl.org/dc/elements/1.1/'><dc:title>Fixture</dc:title>"
        & "<dc:identifier id='id'>urn:example:books</dc:identifier><dc:language>en</dc:language>"
        & "<meta property='dcterms:modified'>2026-01-01T00:00:00Z</meta></metadata><manifest>"
        & "<item id='n' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        & "<item id='c' href='one.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='o' href='other.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='x' href='outside.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='y' href='pic.xhtml' media-type='image/svg+xml'/>"
        & "</manifest><spine><itemref idref='c'/><itemref idref='o' linear='no'/></spine></package>";
      Other : constant String :=
        "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:e='http://www.idpf.org/2007/ops'><body>"
        & "<aside id='n1' e:type='footnote'><p>Far away.</p></aside>"
        & "<aside id='n2' e:type='endnote'>Far endnote</aside><p id='p3'>Far text</p></body></html>";
      --  The same, but for its endnote, "Out endnote".
      Outside : constant String :=
        Ada.Strings.Fixed.Replace_Slice (Other, Ada.Strings.Fixed.Index (Other, "Far endnote"),
                                         Ada.Strings.Fixed.Index (Other, "Far endnote") + 2, "Out");
      --  Where the glyph at Text's first byte is, on its page.
      procedure Point_On (Text : String; X, Y : out Float; Page : out Natural) is
         Offset : constant Natural := Ada.Strings.Fixed.Index (To_String (S.Doc.Visible), Text) - 1;
      begin
         Go_To_Page (S, Font, Books.Layout.Page_At (S.Flow, Offset));
         for R of S.Flow.Rows loop
            for G in R.Start_Glyph .. R.End_Glyph loop
               if S.Flow.Items (G).First = Offset then
                  X := R.X + S.Flow.Items (G).X + 1.0;
                  Y := R.Y + 1.0;
                  Page := R.Page;
                  return;
               end if;
            end loop;
         end loop;
         X := -1.0;
         Y := -1.0;
         Page := 0;
      end Point_On;
      function Note_On (Text : String) return String is
         X, Y : Float;
         Page : Natural;
      begin
         Point_On (Text, X, Y, Page);
         return (if Page = 0 then "(no glyph)" else Note_At (S, X, Y, Page));
      end Note_On;
      procedure Prepare_On (Text : String) is
         X, Y : Float;
         Page : Natural;
      begin
         Point_On (Text, X, Y, Page);
         Prepare_Note (S, X, Y, Page);
      end Prepare_On;
   begin
      for I in 1 .. 2_500 loop
         Append (Accented, Character'Val (16#C3#) & Character'Val (16#A9#));
      end loop;
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:e='http://www.idpf.org/2007/ops'><body>"
        & "<p>Text<a href='#n1' e:type='noteref'>A</a> plain<a href='#n2'>B</a> other<a href='#p3'>C</a>"
        & " far<a href='other.xhtml#n1' e:type='noteref'>D</a> long<a href='#n5' e:type='noteref'>E</a>"
        & " self<a id='n6' href='#n6' e:type='noteref'>F</a> end<a href='other.xhtml#n2'>G</a>"
        & " text<a href='other.xhtml#p3'>H</a> out<a href='outside.xhtml#n2'>I</a>"
        & " gone<a href='missing.xhtml#n1' e:type='noteref'>J</a> pic<a href='pic.xhtml#n1' e:type='noteref'>K</a></p>"
        & "<aside id='n1' e:type='footnote'><p>  The first note. </p></aside>"
        & "<aside id='n2' e:type='endnote'>Second note</aside><p id='p3'>Not a note</p>"
        & "<aside id='n5' e:type='footnote'>x" & To_String (Accented) & Long & "</aside></body></html>",
        Package_XML => Notes_OPF,
        Extra => Fixtures.File ("other.xhtml", Other)
                 & Fixtures.File ("outside.xhtml", Outside)
                 & Fixtures.File ("pic.xhtml", Other)));
      Open (S, File, Font, 600, 2_000);
      Assert (S.Status = OK, "the notes book opens");
      Assert (Note_On ("A plain") = "The first note.", "a note reference shows its note, trimmed");
      Assert (Note_On ("B other") = "Second note", "a link to an endnote shows it");
      Assert (Note_On ("C far") = "" and then Note_On ("Text") = "", "other links and text show none");
      Assert (Note_On ("D long") = "", "nor a note in another chapter, before it is loaded");
      S.Loading := True;
      Prepare_On ("D long");
      S.Loading := False;
      Assert (Note_On ("D long") = "", "a chapter is not loaded for a note while another loads");
      Prepare_On ("A plain");
      Assert (Length (S.Notes_Path) = 0, "a note in this chapter loads none");
      Prepare_On ("D long");
      Assert (Note_On ("D long") = "Far away.", "a note in another chapter shows once that is loaded");
      Assert (Note_On ("G text") = "Far endnote", "and a link to an endnote there");
      Assert (Note_On ("H out") = "", "but not a link to its text");
      Prepare_On ("J");
      Prepare_On ("K");
      Assert (Note_On ("J") = "" and then Note_On ("K") = "" and then Note_On ("D long") = "Far away.",
              "a file the manifest does not list, or not as XHTML, is not loaded, and the loaded chapter stays");
      Prepare_On ("I");
      Assert (Note_On ("I") = "Out endnote" and then Note_On ("D long") = "",
              "a file outside the reading order is loaded for its note, in place of the last");
      Prepare_On ("C far");
      Assert (Note_On ("I") = "Out endnote", "a link inside this chapter keeps it too");
      Assert (Note_On ("F") = "", "nor a link to itself");
      declare
         Shown : constant String := Note_On ("E");
      begin
         --  Byte Max_Note starts a two-byte character, which is left out whole.
         Assert (Shown'Length = Max_Note + 2 and then Shown (Shown'Last - 2 .. Shown'Last)
                   = Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#),
                 "a long note is cut, with an ellipsis" & Shown'Length'Image);
         Assert (Character'Pos (Shown (Shown'Last - 3)) = 16#A9#, "at a character's end");
      end;
      Set_Caret (S, 1);
      Open (S, File, Font, 600, 2_000);
      Assert (Length (S.Notes_Path) = 0 and then Note_On ("D long") = "" and then Caret_At (S) = -1,
              "opening a book forgets the other chapter's notes, and the caret");
      --  In the background: Look_Note loads the notes, which Collect keeps.
      declare
         Worker : Session;
         function Ask (Text : String) return Boolean is
            X, Y : Float;
            Page : Natural;
         begin
            Point_On (Text, X, Y, Page);
            return Ask_Note (S, X, Y, Page);
         end Ask;
      begin
         Assert (not Ask ("A plain") and then not Ask ("J") and then S.Pending = Idle,
                 "no background load for a note here, or in no chapter");
         S.Pending := Count_Pages;
         Assert (not Ask ("D long") and then S.Pending = Count_Pages, "nor while another operation is pending");
         S.Pending := Idle;
         S.Loading := True;
         Assert (not Ask ("D long") and then S.Pending = Idle, "nor while a chapter loads");
         S.Loading := False;
         Assert (Ask ("D long") and then S.Pending = Look_Note, "a note in another chapter: Look_Note");
         Start_Work (S, Worker);
         Process (Worker, Font);
         Collect (S, Worker);
         Assert (S.Pending = Idle and then Note_On ("D long") = "Far away." and then not Ask ("G text"),
                 "collected, its notes show, and are not asked for again");
         Assert (Ask ("I"), "a notes file outside the reading order");
         declare
            Late : Session;
         begin
            Start_Work (S, Late);
            Process (Late, Font);
            S.Pending := Leap;
            Collect (S, Late);
            Assert (S.Pending = Leap and then Note_On ("I") = "" and then Note_On ("D long") = "Far away.",
                    "notes another operation replaced are not kept");
            S.Pending := Idle;
         end;
         Assert (Ask ("I"), "asked again");
         Start_Work (S, Worker);
         Process (Worker, Font);
         Collect (S, Worker);
         Assert (Note_On ("I") = "Out endnote", "and kept in place of the last");
      end;
      Ada.Directories.Delete_File (File);
   end;
   --  The appearance: sepia draws the light theme in its own colors until
   --  another is chosen; the host's is light or dark.
   declare
      use type Guikit.Draw.Theme_Kind, Guikit.Draw.Palette_Color;
      Own : constant Guikit.Draw.Palette_Color :=
        Guikit.Draw.Color_For (Guikit.Draw.Main_Color, Guikit.Draw.Theme_Light);
   begin
      Assert (Books.Looks.Apply (Books.Settings.Sepia_Look) = Guikit.Draw.Theme_Light
              and then Guikit.Draw.Color_For (Guikit.Draw.Main_Color, Guikit.Draw.Theme_Light)
                       = Books.Looks.Sepia (Guikit.Draw.Main_Color)
              and then Books.Looks.Sepia (Guikit.Draw.Main_Color) /= Own
              and then Books.Looks.Sepia (Guikit.Draw.Accent_Blue_Color)
                       = Guikit.Draw.Color_For (Guikit.Draw.Accent_Blue_Color, Guikit.Draw.Theme_Light),
              "sepia: the light theme, warmed");
      Assert (Guikit.Draw.Color_For (Guikit.Draw.Main_Color, Guikit.Draw.Theme_Light)
                = Books.Looks.Sepia (Guikit.Draw.Main_Color), "and asking for the sepia colors keeps them");
      Assert (Books.Looks.Apply (Books.Settings.Dark_Look) = Guikit.Draw.Theme_Dark
              and then Guikit.Draw.Color_For (Guikit.Draw.Main_Color, Guikit.Draw.Theme_Light) = Own,
              "another appearance gives light its own colors back");
      Assert (Books.Looks.Apply (Books.Settings.Contrast_Look) = Guikit.Draw.Theme_High_Contrast
              and then Books.Looks.Apply (Books.Settings.Light_Look) = Guikit.Draw.Theme_Light
              and then Books.Looks.Apply (Books.Settings.System_Look) in Guikit.Draw.Theme_Light
                                                                        | Guikit.Draw.Theme_Dark,
              "the other appearances");
   end;
   --  What the text settings panel shows for each row.
   declare
      Shown : View;
   begin
      Fixtures.Write (File, Fixtures.Build);
      Open (S, File, Font, 600, 400);
      Assert (Typeset_Value (Shown, S, Font_Row) = Books.Localization.Text ("typeset.book")
              and then Typeset_Value (Shown, S, Spacing_Row) = Books.Localization.Text ("typeset.book")
              and then Typeset_Value (Shown, S, Size_Row) = "18 px"
              and then Typeset_Value (Shown, S, Hyphenation_Row) = Books.Localization.Text ("typeset.book"),
              "as the book has it");
      Shown.Preferences.Font.Name := To_Unbounded_String ("Reading Sans");
      Shown.Preferences.Font.Regular := To_Unbounded_String ("/fonts/r.ttf");
      Shown.Preferences.Spacing := 150;
      Shown.Preferences.Paragraphs := 5;
      Shown.Preferences.Look := Books.Settings.Sepia_Look;
      Shown.Preferences.Hyphenate := Books.Styles.Hyphenation_On;
      Assert (Typeset_Value (Shown, S, Font_Row) = "Reading Sans" and then Typeset_Value (Shown, S, Spacing_Row) = "1.5"
              and then Typeset_Value (Shown, S, Paragraph_Row) = "0.5 em"
              and then Typeset_Value (Shown, S, Look_Row) = Books.Localization.Text ("typeset.SEPIA_LOOK")
              and then Typeset_Value (Shown, S, Hyphenation_Row) = Books.Localization.Text ("typeset.HYPHENATION_ON"),
              "as chosen");
      Ada.Directories.Delete_File (File);
   end;
   --  Hyphenation: Liang's patterns and exceptions by language, the
   --  fewest characters each language keeps on either side.
   declare
      package H renames Books.Hyphenation;
      --  Six of them: 66 characters, past the longest word hyphenated.
      Long : constant Wide_Wide_String := "hyphenation" & "hyphenation" & "hyphenation" & "hyphenation"
        & "hyphenation" & "hyphenation";
      function Shown (Language : String; Word : Wide_Wide_String) return String is
         Marks : constant H.Breaks := H.Hyphenate (Language, Word);
         Out_Text : Unbounded_String;
      begin
         for K in Marks'Range loop
            Append (Out_Text, Character'Val (Wide_Wide_Character'Pos (Word (Word'First + K - 1)) mod 256));
            if Marks (K) then
               Append (Out_Text, '-');
            end if;
         end loop;
         return To_String (Out_Text);
      end Shown;
   begin
      Assert (H.Patterns_For ("en") = "en-us" and then H.Patterns_For ("en-GB") = "en-gb"
              and then H.Patterns_For ("en-AU") = "en-gb" and then H.Patterns_For ("de-DE") = "de-1996"
              and then H.Patterns_For ("de-CH") = "de-ch-1901" and then H.Patterns_For ("de-1901") = "de-1901"
              and then H.Patterns_For ("no") = "nb" and then H.Patterns_For ("nn-NO") = "nn"
              and then H.Patterns_For ("mn") = "mn-cyrl" and then H.Patterns_For ("pt-BR") = "pt"
              and then H.Patterns_For ("FR") = "fr" and then H.Patterns_For ("xx") = ""
              and then H.Patterns_For ("") = "" and then H.Patterns_For ("ja") = "", "a language's patterns");
      Assert (Shown ("en", "hyphenation") = "hy-phen-ation", Shown ("en", "hyphenation"));
      Assert (Shown ("en-US", "Hyphenation") = "Hy-phen-ation", "capitals " & Shown ("en-US", "Hyphenation"));
      Assert (Shown ("en", "associate") = "as-so-ciate" and then Shown ("en", "table") = "ta-ble"
              and then Shown ("en", "project") = "project", "exceptions " & Shown ("en", "associate"));
      Assert (Shown ("de", "Silbentrennung") = "Sil-ben-tren-nung", Shown ("de", "Silbentrennung"));
      Assert (Shown ("en", "cat") = "cat" and then Shown ("en", "a") = "a" and then Shown ("xx", "hyphenation")
              = "hyphenation", "too short, or no patterns");
      Assert (Shown ("en", Long) = Ada.Strings.Fixed."*" (5, "hy-phen-ation-") & "hy-phen-ation",
              "a word longer than 64 characters " & Shown ("en", Long));
      --  English keeps three characters after a hyphen, German two.
      Assert (Shown ("en", "hyphenated") = "hy-phen-ated" and then Shown ("en", "dancer") = "dancer"
              and then Shown ("de", "Ofen") = "Ofen"
              and then Shown ("de", "Ameise") = "Amei-se", "the fewest at either end " & Shown ("de", "Ameise"));
      --  Languages added under the LPPL and with the Indic scripts, by
      --  their codepoints: Russian "perenos", Hindi "hindibhasha" between
      --  its syllables.
      declare
         type Codes is array (Positive range <>) of Natural;
         function Of_Codes (C : Codes) return Wide_Wide_String is
           (Wide_Wide_String'[for K of C => Wide_Wide_Character'Val (K)]);
         function Marked (Language : String; C : Codes) return String is
            Marks : constant H.Breaks := H.Hyphenate (Language, Of_Codes (C));
            Out_Text : Unbounded_String;
         begin
            for K in Marks'Range loop
               if Marks (K) then
                  Append (Out_Text, K'Image);
               end if;
            end loop;
            return To_String (Out_Text);
         end Marked;
         Left, Right : Positive;
      begin
         Assert (Shown ("nl", "lettergreep") = "let-ter-greep" and then Shown ("sv", "avstavning") = "av-stav-ning"
                 and then Shown ("sr-Latn", "rastavljanje") = "ra-sta-vlja-nje", "Dutch, Swedish, Serbian");
         Assert (Marked ("ru", [16#43F#, 16#435#, 16#440#, 16#435#, 16#43D#, 16#43E#, 16#441#]) = " 2 4",
                 "Russian " & Marked ("ru", [16#43F#, 16#435#, 16#440#, 16#435#, 16#43D#, 16#43E#, 16#441#]));
         Assert (Marked ("hi", [16#939#, 16#93F#, 16#928#, 16#94D#, 16#926#, 16#940#, 16#92D#, 16#93E#, 16#937#,
                                16#93E#]) = " 2 6 8", "Hindi, between syllables");
         --  Thai "phasa thai pen phasa ratchakan", its words run together:
         --  its patterns mark the breaks between its words and syllables.
         Assert (Marked ("th", [16#E20#, 16#E32#, 16#E29#, 16#E32#, 16#E44#, 16#E17#, 16#E22#, 16#E40#, 16#E1B#,
                                16#E47#, 16#E19#, 16#E20#, 16#E32#, 16#E29#, 16#E32#, 16#E23#, 16#E32#, 16#E0A#,
                                16#E01#, 16#E32#, 16#E23#]) = " 2 4 7 11 13 15 18", "Thai");
         --  Romanian, from LibreOffice's file in the hyphen library's format:
         --  its character set line and comments are not patterns.
         Assert (Shown ("ro", "calculator") = "cal-cu-la-tor" and then Shown ("ro-RO", "silabisire") = "si-la-bi-si-re"
                 and then Shown ("ro", "carte") = "car-te", "Romanian " & Shown ("ro", "calculator"));
         Assert (H.Breaks_Words ("th") and then H.Breaks_Words ("th-TH") and then not H.Breaks_Words ("en")
                 and then not H.Breaks_Words ("lo"), "Thai breaks words");
         Assert (H.Patterns_For ("ru-RU") = "ru" and then H.Patterns_For ("hi-IN") = "hi"
                 and then H.Patterns_For ("sr") = "sr-cyrl" and then H.Patterns_For ("sr-Latn") = "sh-latn"
                 and then H.Patterns_For ("bs-Cyrl") = "sh-cyrl" and then H.Patterns_For ("cs-CZ") = "cs"
                 and then H.Patterns_For ("bs") = "sh-latn" and then H.Patterns_For ("el") = "el-monoton"
                 and then H.Patterns_For ("el-polyton") = "el-polyton" and then H.Patterns_For ("am") = "mul-ethi"
                 and then H.Patterns_For ("la-x-classic") = "la-x-classic" and then H.Patterns_For ("zh") = ""
                 and then H.Patterns_For ("zh-Latn-pinyin") = "zh-latn-pinyin" and then H.Patterns_For ("ku") = "kmr"
                 and then H.Patterns_For ("fi-x-school") = "fi-x-school" and then H.Patterns_For ("th") = "th"
                 and then H.Patterns_For ("ro") = "ro",
                 "the languages added, and those left out");
         H.Minima ("hi", Left, Right);
         Assert (Left = 1 and then Right = 1, "Hindi's minima");
         H.Minima ("en", Left, Right);
         Assert (Left = 2 and then Right = 3, "English's minima");
         H.Minima ("sk", Left, Right);
         Assert (Left = 2 and then Right = 3, "Slovak's minima");
         H.Minima ("hy", Left, Right);
         Assert (Left = 1 and then Right = 2, "Armenian's minima");
         --  The languages under the GPL or LGPL.
         Assert (Shown ("cs", "republika") = "re-pub-lika" and then Shown ("cs", "informace") = "in-for-mace"
                 and then Shown ("sk", "republika") = "re-pub-lika"
                 and then Shown ("hu", "magyarorszag") = "ma-gyar-or-szag"
                 and then Shown ("id", "pembangunan") = "pem-ba-ngun-an"
                 and then Shown ("lv", "programmatura") = "prog-ram-ma-tu-ra"
                 and then Shown ("ga", "eagarthoir") = "eag-ar-thoir",
                 "Czech, Slovak, Hungarian, Indonesian, Latvian, Irish");
         Assert (Marked ("mk", [16#43C#, 16#430#, 16#43A#, 16#435#, 16#434#, 16#43E#, 16#43D#, 16#438#, 16#458#,
                                16#430#]) = " 2 4 6 8", "Macedonian");
         Assert (Marked ("sr", [16#440#, 16#430#, 16#441#, 16#442#, 16#430#, 16#432#, 16#459#, 16#430#, 16#45A#,
                                16#435#]) = " 2 5 8", "Serbian in Cyrillic");
         H.Minima ("xx", Left, Right);
         Assert (Left = 2 and then Right = 2, "no patterns");
      end;
      --  A word past several windows: each repeat marked as alone.
      declare
         Huge : Unbounded_String;
         Expected : Unbounded_String;
      begin
         for K in 1 .. 60 loop
            Append (Huge, "hyphenation");
            Append (Expected, (if K = 1 then "" else "-") & "hy-phen-ation");
         end loop;
         Assert (Shown ("en", Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (To_String (Huge)))
                 = To_String (Expected), "a word of 660 characters");
      end;
      H.Set_Directory ("obj/no-patterns");
      Assert (Shown ("en", "hyphenation") = "hyphenation", "patterns that cannot be read");
      --  Blank lines, CR LF line ends, trailing blanks and lines that are not
      --  UTF-8 in a pattern file; an exception's own hyphens, in any case.
      Ada.Directories.Create_Path ("obj/patterns");
      Fixtures.Write ("obj/patterns/fr.pat", ASCII.LF & "a1b " & ASCII.CR & ASCII.LF
                      & Character'Val (16#FF#) & "1c" & ASCII.LF & "c1d");
      Fixtures.Write ("obj/patterns/fr.hyp", "ef-gh" & ASCII.CR & ASCII.LF & "-" & ASCII.LF & "IJ-kl");
      H.Set_Directory ("obj/patterns");
      Assert (Shown ("fr", "aabb") = "aa-bb" and then Shown ("fr", "xxccxx") = "xxccxx"
              and then Shown ("fr", "ccdd") = "cc-dd" and then Shown ("fr", "efgh") = "ef-gh"
              and then Shown ("fr", "ijkl") = "ij-kl",
              "a pattern file's lines " & Shown ("fr", "aabb") & Shown ("fr", "ccdd"));
      H.Set_Directory ("../share/hyphenation");
      Assert (Shown ("en", "hyphenation") = "hy-phen-ation", "read again from another folder");
   end;
   --  Lines broken inside words: under hyphens: auto where the language's
   --  patterns allow, with a hyphen drawn that is not the book's text; soft
   --  hyphens taking no space, broken at with a hyphen unless hyphens: none.
   declare
      Words : constant String := "hyphenation hyphenation hyphenation hyphenation hyphenation hyphenation";
      Soft : constant String := Character'Val (16#C2#) & Character'Val (16#AD#);
      procedure Lay (Paragraph : String; Width : Positive := 150) is
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>" & Paragraph & "</body></html>"));
         Open (S, File, Font, Width, 600);
         Assert (S.Status = OK, "laid out");
      end Lay;
      --  The rows' glyphs, with | between rows; a hyphen not the book's text is "~".
      function Drawn return String is
         Out_Text : Unbounded_String;
      begin
         for R of S.Flow.Rows loop
            for G in R.Start_Glyph .. R.End_Glyph loop
               declare
                  Item : constant Books.Layout.Glyph := S.Flow.Items (G);
               begin
                  if Item.First = Item.Limit then
                     Append (Out_Text, '~');
                  elsif Item.Codepoint < 128 then
                     Append (Out_Text, Character'Val (Item.Codepoint));
                  else
                     Append (Out_Text, '?');
                  end if;
               end;
            end loop;
            Append (Out_Text, '|');
         end loop;
         return To_String (Out_Text);
      end Drawn;
      function Count (Pattern : String) return Natural is (Ada.Strings.Fixed.Count (Drawn, Pattern));
   begin
      Lay ("<p lang='en' style='margin:0;hyphens:auto'>" & Words & "</p>");
      Assert (Count ("~|") > 0 and then (for all R of S.Flow.Rows => R.Width <= 150.01)
              and then Ada.Strings.Fixed.Index (Drawn, "hy~|phen") + Ada.Strings.Fixed.Index (Drawn, "hyphen~|ation")
                       > 0,
              "hyphens: auto " & Drawn);
      Assert (Books.Documents.Own_Text (S.Doc, 0, Length (S.Doc.Visible)) = Words, "the hyphens are not the text");
      Lay ("<p lang='en' style='margin:0'>" & Words & "</p>");
      Assert (Count ("~") = 0, "hyphens: manual, the initial value " & Drawn);
      Lay ("<div lang='en' style='-webkit-hyphens:auto'><p style='margin:0'>" & Words & "</p></div>");
      Assert (Count ("~|") > 0, "inherited, prefixed " & Drawn);
      Lay ("<p lang='xx' style='margin:0;hyphens:auto'>" & Words & "</p>");
      Assert (Count ("~") = 0, "a language without patterns " & Drawn);
      --  Its letters before or after another element's: part of one word.
      --  The page holds one word and most of the next, which on its own
      --  would be hyphenated.
      Lay ("<p style='margin:0'>xhyphenation</p>", 600);
      declare
         Room : constant Positive := Positive (S.Flow.Rows (1).Width * 1.7);
      begin
         Lay ("<p lang='en' style='margin:0;hyphens:auto'>" & Ada.Strings.Fixed."*" (6, "xhyphenation ")
              & "</p>", Room);
         Assert (Count ("~|") > 0, "hyphenated as one word " & Drawn);
         declare
            Whole : constant String := Drawn;
         begin
            Lay ("<p lang='en' style='margin:0;hyphens:auto'>" & Ada.Strings.Fixed."*" (6, "<i>x</i>hyphenation ")
                 & "</p>", Room);
            Assert (Drawn = Whole, "a word that starts in another element " & Drawn);
            Lay ("<p lang='en' style='margin:0;hyphens:auto'>"
                 & Ada.Strings.Fixed."*" (6, "x<i>hyphen</i>ation ") & "</p>", Room);
            Assert (Drawn = Whole, "a word across three elements " & Drawn);
         end;
         Lay ("<p lang='en' style='margin:0;hyphens:auto'>"
              & Ada.Strings.Fixed."*" (6, "xhyphen<span lang='xx'>ation</span> ") & "</p>", Room);
         Assert (Count ("~") = 0, "a word of two languages is not hyphenated " & Drawn);
         Lay ("<p lang='en' style='margin:0;hyphens:auto'>"
              & Ada.Strings.Fixed."*" (6, "xhyphen<span style='hyphens:none'>ation</span> ") & "</p>", Room);
         Assert (Count ("~|") > 0 and then Ada.Strings.Fixed.Index (Drawn, "phen~|") = 0,
                 "hyphens: none inside a word holds where it applies " & Drawn);
      end;
      --  In a paragraph laid out in both directions, the hyphen stands beside
      --  the broken word: at the end of a left-to-right word's line, at the
      --  left of a right-to-left one.
      declare
         Alef : constant String := Character'Val (16#D7#) & Character'Val (16#90#);
         Bet : constant String := Character'Val (16#D7#) & Character'Val (16#91#);
         Hebrew : constant String := Alef & Alef & Alef & Alef & Soft & Bet & Bet & Bet & Bet;
      begin
         Lay ("<p lang='en' style='margin:0;hyphens:auto'>" & Alef & Bet & " " & Words & "</p>");
         Assert (Count ("~|") > 0 and then (for all R of S.Flow.Rows => R.Width <= 150.01),
                 "a left-to-right word in a paragraph of both directions " & Drawn);
         Lay ("<p dir='rtl' style='margin:0'>" & Hebrew & " " & Hebrew & " " & Hebrew & " " & Hebrew & "</p>", 70);
         Assert (Count ("~") > 0, "a right-to-left word's soft hyphen draws one " & Drawn);
         for R of S.Flow.Rows loop
            for G in R.Start_Glyph .. R.End_Glyph loop
               if S.Flow.Items (G).First = S.Flow.Items (G).Limit then
                  for Other in R.Start_Glyph .. R.End_Glyph loop
                     Assert (Other = G or else S.Flow.Items (Other).X > S.Flow.Items (G).X,
                             "the hyphen at the left of its right-to-left word");
                  end loop;
               end if;
            end loop;
         end loop;
         --  A line that starts left to right and ends inside a Hebrew word:
         --  the hyphen between the x and the Hebrew letters.
         Lay ("<p style='margin:0'>x " & Alef & Alef & Alef & Alef & "-</p>", 600);
         declare
            Room : constant Positive := Positive (Float'Ceiling (S.Flow.Rows (1).Width)) + 1;
            Row : Books.Layout.Line;
            Hyphen_X, X_X : Float := -1.0;
         begin
            Lay ("<p style='margin:0'>x " & Hebrew & "</p>", Room);
            Row := S.Flow.Rows (1);
            Assert (S.Flow.Rows.Last_Index = 2, "broken at the soft hyphen " & Drawn);
            for G in Row.Start_Glyph .. Row.End_Glyph loop
               if S.Flow.Items (G).First = S.Flow.Items (G).Limit then
                  Hyphen_X := S.Flow.Items (G).X;
               elsif S.Flow.Items (G).Codepoint = Character'Pos ('x') then
                  X_X := S.Flow.Items (G).X;
               end if;
            end loop;
            Assert (Hyphen_X > X_X and then X_X >= 0.0, "the hyphen after the x " & Drawn);
            for G in Row.Start_Glyph .. Row.End_Glyph loop
               Assert (S.Flow.Items (G).Codepoint < 16#590# or else S.Flow.Items (G).X > Hyphen_X,
                       "and before the Hebrew letters " & Drawn);
            end loop;
         end;
      end;
      --  A book that names no language is not hyphenated, unless a chapter
      --  names its own.
      declare
         No_Language : constant String := Ada.Strings.Fixed.Replace_Slice
           (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "<dc:language>"),
            Ada.Strings.Fixed.Index (Fixtures.OPF, "</dc:language>") + 13, "");
         procedure Lay_Unnamed (Inside : String) is
         begin
            Fixtures.Write (File, Fixtures.Build
              (Package_XML => No_Language,
               Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>" & Inside
                 & "</body></html>"));
            Open (S, File, Font, 150, 600);
            Assert (S.Status = OK and then S.Pub.Language = "", "a book of no language");
         end Lay_Unnamed;
      begin
         Lay_Unnamed ("<p style='margin:0;hyphens:auto'>" & Words & "</p>");
         Assert (Count ("~|") = 0, "not hyphenated " & Drawn);
         Lay_Unnamed ("<p lang='en' style='margin:0;hyphens:auto'>" & Words & "</p>");
         Assert (Count ("~|") > 0, "hyphenated in the chapter's language " & Drawn);
      end;
      --  hyphenate-limit-lines: no more consecutive lines end with a hyphen,
      --  unless a line cannot break otherwise.
      declare
         function Most_In_A_Row return Natural is
            Run, Most : Natural := 0;
            D : constant String := Drawn;
         begin
            for K in D'Range loop
               if D (K) = '|' then
                  Run := (if K > D'First and then D (K - 1) = '~' then Run + 1 else 0);
                  Most := Natural'Max (Most, Run);
               end if;
            end loop;
            return Most;
         end Most_In_A_Row;
         Many : constant String := Ada.Strings.Fixed."*" (8, "hyphenation characterization ");
      begin
         --  At 200 pixels each word fits a line: a hyphen is a choice.
         Lay ("<p lang='en' style='margin:0;hyphens:auto'>" & Many & "</p>", 200);
         Assert (Most_In_A_Row >= 2, "consecutive hyphenated lines " & Drawn);
         Lay ("<p lang='en' style='margin:0;hyphens:auto;hyphenate-limit-lines:1'>" & Many & "</p>", 200);
         Assert (Most_In_A_Row = 1 and then Count ("~|") >= 2, "at most one in a row " & Drawn);
         --  One long word, with no other place to break: still hyphenated.
         Lay ("<p lang='en' style='margin:0;hyphens:auto;hyphenate-limit-lines:1'>"
              & Ada.Strings.Fixed."*" (4, "hyphenation") & "</p>", 60);
         Assert (Most_In_A_Row >= 2, "where a line cannot break otherwise " & Drawn);
         Lay ("<div style='-webkit-hyphenate-limit-lines:1'><p lang='en' style='margin:0;hyphens:auto'>" & Many
              & "</p></div>", 200);
         Assert (Most_In_A_Row = 1, "prefixed, inherited " & Drawn);
         Lay ("<p lang='en' style='margin:0;hyphens:auto;hyphenate-limit-lines:1;hyphenate-limit-lines:0'>"
              & Many & "</p>", 200);
         Assert (Most_In_A_Row = 1, "zero is invalid: the count before it holds " & Drawn);
         Lay ("<p lang='en' style='margin:0;hyphens:auto;hyphenate-limit-lines:1;hyphenate-limit-lines:no-limit'>"
              & Many & "</p>", 200);
         Assert (Most_In_A_Row >= 2, "no-limit " & Drawn);
         Lay ("<div style='hyphenate-limit-lines:1'><p lang='en' style='margin:0;hyphens:auto;"
              & "hyphenate-limit-lines:no-limit'>" & Many & "</p></div>", 200);
         Assert (Most_In_A_Row >= 2, "no-limit over an inherited limit " & Drawn);
      end;
      --  A table's columns are sized by the pieces hyphenation leaves of its
      --  words, each with its hyphen: however narrow the page, the table
      --  fits it and its first column breaks only where a hyphen goes,
      --  where without hyphenation the word is cut anywhere. The widest
      --  piece of "straightforward" is not its last, so it takes its hyphen.
      for Long_Word in Boolean loop
         declare
            Table : constant String :=
              "<table style='margin:0'><tr><td>" & (if Long_Word then "straightforward" else "characterization")
              & "</td><td>Z</td></tr></table>";
            --  Whether a row of the drawing but the last ends in a letter: the
            --  word cut where no hyphen goes.
            function Cut return Boolean is
            begin
               for K in Drawn'First + 1 .. Drawn'Last - 1 loop
                  if Drawn (K) = '|' and then Drawn (K - 1) not in '~' | ' ' | '|' then
                     return True;
                  end if;
               end loop;
               return False;
            end Cut;
            function Right return Float is
               Edge : Float := 0.0;
            begin
               for G of S.Flow.Items loop
                  Edge := Float'Max (Edge, G.X + G.Advance);
               end loop;
               return Edge;
            end Right;
            Cuts : Natural := 0;
         begin
            for I in 18 .. 40 loop
               Lay ("<div lang='en'>" & Table & "</div>", 4 * I);
               if Cut then
                  Cuts := Cuts + 1;
               end if;
               Lay ("<div lang='en' style='hyphens:auto'>" & Table & "</div>", 4 * I);
               --  Below 88 pixels "straight-" and the Z beside it are wider
               --  than the page.
               Assert (not Cut and then (I < 22 or else Right <= Float (4 * I) + 0.5),
                       "on the page, broken only where a hyphen goes " & Drawn & Right'Image & I'Image);
            end loop;
            Assert (Cuts > 0, "the word cut without hyphenation");
         end;
      end loop;
      --  Thai runs its words together: a line breaks between them where its
      --  patterns allow, drawn without a hyphen and whatever hyphens says.
      --  Each row ends on the last letter of one of the phrase's words.
      declare
         type Codes is array (Positive range <>) of Natural;
         Phrase : constant Wide_Wide_String :=
           [for C of Codes'[16#E20#, 16#E32#, 16#E29#, 16#E32#, 16#E44#, 16#E17#, 16#E22#, 16#E40#,
                                    16#E1B#, 16#E47#, 16#E19#, 16#E20#, 16#E32#, 16#E29#, 16#E32#, 16#E23#,
                                    16#E32#, 16#E0A#, 16#E01#, 16#E32#, 16#E23#] => Wide_Wide_Character'Val (C)];
         Thai : constant String := Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode (Phrase & Phrase & Phrase);
         Rows_Seen : Natural := 0;
      begin
         for Style in 1 .. 2 loop
            for Width in 60 .. 160 loop
               Lay ("<p lang='th' style='margin:0" & (if Style = 2 then ";hyphens:none" else "") & "'>" & Thai
                    & "</p>", Width);
               Assert (Ada.Strings.Fixed.Index (Drawn, "~") = 0, "no hyphen drawn in Thai " & Drawn);
               for R of S.Flow.Rows loop
                  declare
                     Last : constant Natural := S.Flow.Items (R.End_Glyph).Codepoint;
                  begin
                     Assert (Last in 16#E32# | 16#E22# | 16#E19# | 16#E0A# | 16#E23#,
                             "Thai row ends a word" & Width'Image & Last'Image);
                  end;
               end loop;
               Rows_Seen := Natural'Max (Rows_Seen, S.Flow.Rows.Last_Index);
            end loop;
         end loop;
         Assert (Rows_Seen > 3, "Thai broken over rows");
      end;
      --  A word split across elements, "<b>un</b>breakable", sizes its
      --  column as the whole word does. The longer row above gives both
      --  columns room to share; the word's row is drawn as a grid only where
      --  its column holds the word, at the same widths as with the plain word.
      declare
         function Table (Word : String) return String is
           ("<table style='margin:0'><tr><td>" & Ada.Strings.Fixed."*" (20, "a ") & "</td><td>"
            & Ada.Strings.Fixed."*" (30, "a ") & "</td></tr><tr><td>" & Word & "</td><td>Z</td></tr></table>");
         --  Where the Z starts.
         function Z return Float is
         begin
            for G of S.Flow.Items loop
               if G.Codepoint = Character'Pos ('Z') then
                  return G.X;
               end if;
            end loop;
            return -1.0;
         end Z;
         Plain : Unbounded_String;
         Plain_Z : Float;
         Grid : Natural := 0;
      begin
         for Width in 100 .. 300 loop
            Lay ("<div lang='en'>" & Table ("unbreakable") & "</div>", Width);
            Plain := To_Unbounded_String (Drawn);
            Plain_Z := Z;
            Lay ("<div lang='en'>" & Table ("<b>un</b>breakable") & "</div>", Width);
            Assert (Drawn = To_String (Plain) and then abs (Z - Plain_Z) < 0.5,
                    "split word sized as the whole " & Drawn & Width'Image & Z'Image & Plain_Z'Image);
            if Plain_Z > 125.0 then
               Grid := Grid + 1;
            end if;
         end loop;
         Assert (Grid > 10, "the word's row drawn as a grid");
      end;
      --  A break the patterns allow inside a cluster, between a letter and
      --  its accent, is not taken: "characteriza" with a combining acute on
      --  its last a.
      declare
         Acute : constant String := Character'Val (16#CC#) & Character'Val (16#81#);
         Taken : Boolean := False;
      begin
         for I in 20 .. 45 loop
            Lay ("<p lang='en' style='margin:0;hyphens:auto'>"
                 & Ada.Strings.Fixed."*" (6, "characteriza" & Acute & "tion ") & "</p>", 4 * I);
            Assert (Ada.Strings.Fixed.Index (Drawn, "|?") = 0 and then Ada.Strings.Fixed.Index (Drawn, "a~|") = 0,
                    "no hyphen inside a cluster " & Drawn);
            Taken := Taken or else Ada.Strings.Fixed.Index (Drawn, "a?~|") > 0;
         end loop;
         Assert (Taken, "the break after the cluster taken");
         --  "separate" with an acute on its second a: the patterns break
         --  before and inside "a" with its accent, not after it.
         for I in 15 .. 40 loop
            Lay ("<p lang='en' style='margin:0;hyphens:auto'>"
                 & Ada.Strings.Fixed."*" (8, "sepa" & Acute & "rate ") & "</p>", 4 * I);
            Assert (Ada.Strings.Fixed.Index (Drawn, "|?") = 0 and then Ada.Strings.Fixed.Index (Drawn, "?~|") = 0
                    and then Ada.Strings.Fixed.Index (Drawn, "a~|") = 0,
                    "only before the cluster " & Drawn);
         end loop;
      end;
      Lay ("<p style='margin:0'>" & "aaaa" & Soft & "bbbb aaaa" & Soft & "bbbb aaaa" & Soft & "bbbb aaaa" & Soft
           & "bbbb</p>", 70);
      Assert (Count ("~|") > 0 and then Count ("?") = 0, "soft hyphens " & Drawn);
      Lay ("<p style='margin:0'>aaaabbbb</p>", 300);
      declare
         Plain : constant Float := S.Flow.Rows (1).Width;
      begin
         Lay ("<p style='margin:0'>aaaa" & Soft & "bbbb</p>", 300);
         Assert (Drawn = "aaaa bbbb|" and then abs (S.Flow.Rows (1).Width - Plain) < 0.01,
                 "a soft hyphen takes no space " & Drawn & S.Flow.Rows (1).Width'Image & Plain'Image);
      end;
      --  A break with a hyphen is taken only where the hyphen fits too.
      Lay ("<p style='margin:0'>x aaaa</p>", 300);
      declare
         Room : constant Float := S.Flow.Rows (1).Width;
      begin
         Lay ("<p style='margin:0'>x aaaa-</p>", 300);
         Assert (S.Flow.Rows (1).Width > Float'Ceiling (Room), "the hyphen takes room");
         Lay ("<p style='margin:0'>x aaaa" & Soft & "bbbb</p>", Positive (Float'Ceiling (Room)));
         Assert (Ada.Strings.Fixed.Head (Drawn, 3) = "x |"
                 and then (for all R of S.Flow.Rows => R.Width <= Float'Ceiling (Room) + 0.01),
                 "no room for the hyphen " & Drawn);
      end;
      Lay ("<p style='margin:0;hyphens:none'>" & "aaaa" & Soft & "bbbb aaaa" & Soft & "bbbb aaaa" & Soft
           & "bbbb</p>", 70);
      Assert (Count ("~") = 0 and then Count ("aaaa|") + Count ("aaaa |") = 0,
              "hyphens: none breaks at no soft hyphen " & Drawn);
      Ada.Directories.Delete_File (File);
   end;
   --  Reading time: words counted, a speed learned from page turns, and the
   --  time left in the chapter and the book, counted in the background.
   declare
      Mark : constant String := Character'Val (16#EF#) & Character'Val (16#BF#) & Character'Val (16#BC#);
      Words_100 : constant String := Ada.Strings.Fixed."*" (100, "word ");
      --  Three Han characters, and three Thai letters.
      Japanese : constant String :=
        Character'Val (16#E6#) & Character'Val (16#97#) & Character'Val (16#A5#) & Character'Val (16#E6#) &
        Character'Val (16#9C#) & Character'Val (16#AC#) & Character'Val (16#E8#) & Character'Val (16#AA#) &
        Character'Val (16#9E#);
      Thai : constant String :=
        Character'Val (16#E0#) & Character'Val (16#B9#) & Character'Val (16#84#) & Character'Val (16#E0#) &
        Character'Val (16#B8#) & Character'Val (16#97#) & Character'Val (16#E0#) & Character'Val (16#B8#) &
        Character'Val (16#A2#);
      Pace_OPF : constant String :=
        "<package xmlns='http://www.idpf.org/2007/opf' version='3.0' unique-identifier='id'>"
        & "<metadata xmlns:dc='http://purl.org/dc/elements/1.1/'><dc:title>Fixture</dc:title>"
        & "<dc:identifier id='id'>urn:example:books</dc:identifier><dc:language>en</dc:language>"
        & "<meta property='dcterms:modified'>2026-01-01T00:00:00Z</meta></metadata><manifest>"
        & "<item id='n' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        & "<item id='c' href='one.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='t' href='two.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='a' href='aside.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='h' href='three.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='b' href='bad.xhtml' media-type='application/xhtml+xml'/>"
        & "</manifest><spine><itemref idref='c'/><itemref idref='t'/><itemref idref='a' linear='no'/>"
        & "<itemref idref='h'/><itemref idref='b'/></spine></package>";
      function Page (Body_Text : String) return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body>" & Body_Text & "</body></html>");
      Worker : Session;
   begin
      Assert (Books.Pace.Words ("") = 0 and then Books.Pace.Words ("  one two" & ASCII.LF & "three ") = 3,
              "words are runs between white space");
      Assert (Books.Pace.Words ("Hello " & Japanese) = 4 and then Books.Pace.Words (Thai) = 3,
              "each character of a script without spaces is a word");
      Assert (Books.Pace.Words ("a" & Character'Val (16#C2#) & Character'Val (16#A0#) & "b " & Mark & " c") = 3,
              "a no-break space parts words; the mark for a picture is none");
      Assert (Books.Pace.Learn (250, 300, 60.0) = 263, "a page read at 300 words a minute moves the speed a quarter");
      Assert (Books.Pace.Learn (250, 19, 5.0) = 250 and then Books.Pace.Learn (250, 30, 1.9) = 250
              and then Books.Pace.Learn (250, 3_000, 601.0) = 250,
              "but not a page too short, skimmed or put down");
      Assert (Books.Pace.Learn (250, 20, 2.0) = 338, "the shortest page, read fast, still counts");
      Assert (Books.Pace.Learn (250, 2_000, 59.0) = 250 and then Books.Pace.Learn (250, 40, 60.0) = 250,
              "but not one read faster or slower than any reader");
      Assert (Books.Pace.Minutes (0, 250) = 0 and then Books.Pace.Minutes (250, 250) = 1
              and then Books.Pace.Minutes (251, 250) = 2, "minutes are rounded up");
      Books.Localization.Select_Language (Books.Localization.English);
      Assert (Duration_Text (0) = "Under a minute" and then Duration_Text (12) = "12 min"
              and then Duration_Text (60) = "1 h" and then Duration_Text (200) = "3 h 20 min",
              "durations " & Duration_Text (200));
      Books.Localization.Select_Language (Books.Localization.German);
      Assert (Duration_Text (200) = "3 Std. 20 Min.", "in German " & Duration_Text (200));
      Books.Localization.Select_Language (Books.Localization.English);
      --  Chapters of 300, 100 (outside the reading order: not counted) and
      --  200 words after the first one's 500.
      Fixtures.Write (File, Fixtures.Build
        (Package_XML => Pace_OPF, Chapter_XML => Page ("<p>" & Ada.Strings.Fixed."*" (5, Words_100) & "</p>"),
         Extra => Fixtures.File ("two.xhtml", Page ("<p>" & Ada.Strings.Fixed."*" (3, Words_100) & "</p>"))
           & Fixtures.File ("aside.xhtml", Page ("<p>" & Words_100 & "</p>"))
           & Fixtures.File ("three.xhtml", Page ("<p>" & Words_100 & "</p><p>" & Words_100 & "</p>"))
           --  One that cannot be read counts as none.
           & Fixtures.File ("bad.xhtml", "<html><p>" & Words_100)));
      Open (S, File, Font, 400, 300);
      Assert (S.Status = OK and then S.Flow.Pages > 1, "a chapter of several pages");
      Update_Pace (S);
      Assert (S.Chapter_Left = 500 and then S.Page_Words in 1 .. 499, "the words left in the chapter and on the page");
      Assert (Wants_Words (S) and then not Words_Known (S), "the book's words are not yet counted");
      S.Pending := Look_Up;
      Assert (not Wants_Words (S), "nor counted while another operation is pending");
      S.Pending := Idle;
      Draw (S'Access, V, Font, Batch);
      Assert (Time_Left (V, S) = "2 min left in this chapter",
              "the chapter's time at the default speed: " & Time_Left (V, S));
      S.Pending := Count_Words;
      Start_Work (S, Worker);
      Process (Worker, Font);
      Collect (S, Worker);
      Assert (S.Pending = Idle and then Words_Known (S) and then S.Word_Counts (2) = 300
              and then S.Word_Counts (3) = -1 and then S.Word_Counts (4) = 200 and then S.Word_Counts (5) = 0
              and then not Wants_Words (S),
              "counted in the background; a chapter outside the reading order is not, one unread counts none");
      Assert (Book_Words_Left (S) = 1_000, "the words left in the book");
      V.Preferences.Reading_Speed := 500;
      Draw (S'Access, V, Font, Batch);
      Assert (Time_Left (V, S) = "1 min left in this chapter    2 min left in the book",
              "at the reader's speed, the chapter's and the book's: " & Time_Left (V, S));
      S.Reading_Speed := 2_000;
      Assert (Time_Left (V, S) = "Under a minute left in this chapter    1 min left in the book",
              "at the book's own speed: " & Time_Left (V, S));
      S.Reading_Speed := 0;
      Assert ((for some N of V.Access_Tree => Ada.Strings.Fixed.Index (To_String (N.Name), "left in the book") > 0),
              "a screen reader hears it with the page");
      --  Under half a minute's reading is under a minute; nothing left, nothing shown.
      V.Preferences.Reading_Speed := 2_000;
      Assert (Ada.Strings.Fixed.Index (Time_Left (V, S), "Under a minute left in this chapter") = 1,
              "a little left: " & Time_Left (V, S));
      S.Chapter_Left := 0;
      Assert (Time_Left (V, S) = "", "no words left: no time shown");
      S.Pace_Page := 0;
      V.Preferences.Reading_Speed := 500;
      S.Page := S.Flow.Pages;
      Update_Pace (S);
      Assert (S.Chapter_Left < 500 and then S.Chapter_Left = S.Page_Words, "on the last page, only its words are left");
      --  A count stopped keeps the chapters counted, those already known
      --  here staying as they are; one for another book is dropped.
      S.Word_Counts (2) := -1;
      S.Word_Counts (4) := 7;
      S.Pending := Count_Words;
      Start_Work (S, Worker);
      Worker.Stop.Cancel;
      Process (Worker, Font);
      Collect (S, Worker);
      Assert (S.Pending = Idle and then S.Word_Counts (2) = -1 and then S.Word_Counts (4) = 7,
              "stopped before a chapter: nothing more counted, and nothing pending");
      --  Each run in a worker of its own, as the desktop's.
      declare
         Later, Other : Session;
      begin
         S.Pending := Count_Words;
         Start_Work (S, Later);
         Process (Later, Font);
         Collect (S, Later);
         Assert (S.Word_Counts (2) = 300 and then S.Word_Counts (4) = 7, "the rest counted later");
         S.Word_Counts (2) := -1;
         S.Pending := Count_Words;
         Start_Work (S, Other);
         Process (Other, Font);
         S.Words_Generation := S.Words_Generation + 1;
         Collect (S, Other);
         Assert (S.Word_Counts (2) = -1 and then S.Pending = Idle, "a count for another book is not kept");
         S.Pending := Turn;
         Collect (S, Other);
         Assert (S.Pending = Turn, "nor does it clear another operation");
      end;
      S.Pending := Idle;
      --  A count still running when the book is opened again is not kept.
      declare
         Earlier : Session;
      begin
         S.Pending := Count_Words;
         Start_Work (S, Earlier);
         Process (Earlier, Font);
         Collect (S, Earlier);
         S.Pending := Count_Words;
         Start_Work (S, Earlier);
         Process (Earlier, Font);
         Books.Containers.Move (Earlier.Book, S.Book);
         Open (S, File, Font, 400, 300);
         Assert (S.Word_Counts.Is_Empty and then Wants_Words (S), "opening a book forgets the counts");
         S.Pending := Count_Words;
         Collect (S, Earlier);
         Assert (S.Word_Counts.Is_Empty, "and a count for it before is dropped");
      end;
      Ada.Directories.Delete_File (File);
   end;
   --  Copying formatted, a word and a paragraph selected by clicks, and
   --  the text's right-click menu.
   declare
      HTML_Book : constant String :=
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><h1>Title</h1>"
        & "<p>Plain <b>bold</b> <i>slanted</i> <u>under</u> <s>gone</s> a&lt;b "
        & "<a href='https://example.org/?a=1&amp;b=2'>out</a></p><p>Second words here</p></body></html>";
      Row : Natural;
      MX, MY, MW, MH : Natural;
      function Html return String is (To_String (Books.Documents.Own_HTML (S.Doc, 0, Length (S.Doc.Visible))));
      function Has (Part : String) return Boolean is (Ada.Strings.Fixed.Index (Html, Part) > 0);
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => HTML_Book));
      Open (S, File, Font, 600, 500);
      Assert (Has ("<h2>Title</h2>") and then Has ("<p>Plain <b>bold</b> <i>slanted</i> <u>under</u> <s>gone</s>"),
              "blocks and their inline styles: " & Html);
      Assert (Has ("a&lt;b") and then Has ("<a href=""https://example.org/?a=1&amp;b=2"">out</a>")
              and then Has ("</p><p>Second words here</p>"), "escaped, a link kept, a paragraph a block: " & Html);
      Assert (To_String (Books.Documents.Own_HTML (S.Doc, 0, 0)) = "", "nothing selected, no HTML");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>x &gt; &quot;y&quot;</p><ul><li>one</li>"
        & "<li>  two  </li></ul></body></html>"));
      Open (S, File, Font, 600, 500);
      Assert (Has ("x &gt; &quot;y&quot;") and then Has ("one") and then Has ("two"),
              "quotes and greater-than escaped, list items kept: " & Html);
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => HTML_Book));
      Open (S, File, Font, 600, 500);
      S.Selection_Start := Ada.Strings.Unbounded.Index (S.Doc.Visible, "bold") - 1;
      S.Selection_End := S.Selection_Start + 4;
      Assert (Selected_HTML (S) = "<p><b>bold</b></p>", "a selection's own fragment: " & Selected_HTML (S));
      --  Text selected in other chapters: plain, a paragraph a line, before
      --  this chapter's when they come first, after it when they follow.
      declare
         Other : Segment;
         use type Books.Types.Occurrence_ID;
      begin
         Other.Content := To_Unbounded_String ("a<b & c>d" & ASCII.HT & ASCII.LF & ASCII.LF & "next");
         Other.First.Spine := S.Doc.Occurrence + 1;
         S.Completed.Append (Other);
         Assert (Selected_HTML (S) = "<p><b>bold</b></p><p>a&lt;b &amp; c&gt;d</p><p>next</p>",
                 "a later chapter's text after: " & Selected_HTML (S));
         S.Completed (1).First.Spine := S.Doc.Occurrence;
         Assert (Selected_HTML (S) = "<p>a&lt;b &amp; c&gt;d</p><p>next</p><p><b>bold</b></p>",
                 "an earlier one's before: " & Selected_HTML (S));
         S.Completed.Clear;
      end;
      Clear_Selection (S);
      --  A word, then its paragraph, at a glyph of "words".
      declare
         Target : constant Natural := Ada.Strings.Unbounded.Index (S.Doc.Visible, "words") - 1;
         GX, GY : Float := -1.0;
         Glyph : Natural;
      begin
         --  A point on the word's second glyph, found as a click finds it.
         for Y in 0 .. 500 loop
            for X in 0 .. 600 loop
               Glyph := Books.Layout.Hit (S.Flow, S.Page, Float (X), Float (Y));
               if GX < 0.0 and then Glyph > 0 and then S.Flow.Items (Glyph).First = Target + 1 then
                  GX := Float (X);
                  GY := Float (Y);
               end if;
            end loop;
         end loop;
         Assert (GX >= 0.0, "the word's second glyph laid out");
         Select_Around (S, GX, GY);
         Assert (Selected_Text (S) = "words", "a double click's word: " & Selected_Text (S));
         Select_Around (S, GX, GY, Paragraph => True);
         Assert (Selected_Text (S) = "Second words here", "a triple click's paragraph: " & Selected_Text (S));
         Select_Around (S, -500.0, -500.0);
         Assert (Selected_Text (S) = "Second words here", "off the text, the selection stays");
      end;
      --  The menu: its rows, which can run, and where it opens.
      V.Width := 800;
      V.Height := 600;
      V.Menu_X := 790;
      V.Menu_Y := 590;
      V.Input := Context_Menu;
      Context_Region (V, MX, MY, MW, MH);
      Assert (MX + MW <= V.Width and then MY + MH <= V.Height and then MY < 590, "kept inside the window");
      Row := Context_Row_At (V, MX + 10, MY + Books.Rendering.Px (V, 4) + 2);
      Assert (Row = 1, "the first row at the top:" & Row'Image);
      Assert (Context_Row_At (V, MX + 10, MY + Books.Rendering.Px (V, 4) + 2 * Books.Rendering.Px (V, 28) + 3) = 0,
              "a divider runs nothing");
      Assert (Context_Row_At (V, MX - 5, MY + 10) = 0, "beside the menu");
      Assert (Context_Enabled (S'Access, 1) and then Context_Enabled (S'Access, 4)
              and then not Context_Enabled (S'Access, 3), "a selection's rows run, dividers do not");
      Clear_Selection (S);
      Assert (not Context_Enabled (S'Access, 1) and then not Context_Enabled (S'Access, 6)
              and then Context_Enabled (S'Access, 4) and then Context_Enabled (S'Access, 9),
              "with nothing selected only Select all and Read aloud");
      V.Menu_Row := 2;
      Draw (S'Access, V, Font, Batch);
      declare
         Found_List, Found_Copy : Boolean := False;
      begin
         for N of V.Access_Tree loop
            Found_List := Found_List or else N.Role = Guikit.Draw.Role_List;
            Found_Copy := Found_Copy or else (N.Role = Guikit.Draw.Role_Button
              and then Ada.Strings.Unbounded.Index (N.Name, "Copy") = 1 and then not N.Enabled);
         end loop;
         Assert (Found_List and then Found_Copy, "drawn for a screen reader, Copy shown as unable to run");
      end;
      V.Input := Reading;
      --  A search chip's tooltip, the pointer resting on it.
      declare
         FX, FW, CX, CW : Natural;
      begin
         Search_Field (V, FX, FW);
         Search_Chip (V, 2, CX, CW);
         V.Hover_X := CX + CW / 2;
         V.Hover_Y := Toolbar_Top (V) + Books.Rendering.Px (V, 29);
         V.Rested := True;
         V.Pointer_Down := False;
         Assert (FW > 0 and then Search_Chip_At (V, V.Hover_X, V.Hover_Y) = 2, "the pointer on the second chip");
         Draw (S'Access, V, Font, Batch);
         Assert (Batch.Overlay_Vertex_Count > 0, "its tooltip drawn over the frame");
         V.Rested := False;
         V.Hover_X := -1;
      end;
      Assert (Chip_Tip (1)'Length > 5 and then Ada.Strings.Fixed.Index (Chip_Tip (4), "(F7)") > 0, "a chip's key told");
      Ada.Directories.Delete_File (File);
   end;
   Test_Endurance (Font);
end Test_Reader;
