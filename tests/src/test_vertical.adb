with Ada.Directories;
with Ada.Strings;
with Ada.Streams;
with Ada.Strings.Fixed; use Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Layout;
with Books.Print_Jobs;
with Books.Printing;
with Books.Quote_Cards;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Books.Vertical;
with Guikit.Utf8;
with Imagelib;
with Textrender;
with Fixtures;

--  Vertical text (writing-mode) and ruby: how characters stand, the
--  cells of the columns, runs set across, vertical forms, and readings
--  set over their base, across and down the page.
procedure Test_Vertical is
   File : constant String := "obj/vertical.epub";
   Font : Textrender.Renderer;
   S : Session;
   function U (C : Natural) return String renames Guikit.Utf8.Encode;
   Ni : constant String := U (16#65E5#);      --  Ideographs: day, book, word, kan, ji.
   Hon : constant String := U (16#672C#);
   Go : constant String := U (16#8A9E#);
   Kan : constant String := U (16#6F22#);
   Ji : constant String := U (16#5B57#);
   Ka : constant String := U (16#304B#);      --  Hiragana ka, n, ji, no, to.
   N_Kana : constant String := U (16#3093#);
   Ji_Kana : constant String := U (16#3058#);
   No : constant String := U (16#306E#);
   To : constant String := U (16#3068#);
   Full_Stop : constant String := U (16#3002#);

   procedure Lay (Body_Style, Inside : String; Width : Positive := 300; Height : Positive := 200) is
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0;" & Body_Style & "'>"
        & "<p style='margin:0'>" & Inside & "</p></body></html>"));
      Open (S, File, Font, Width, Height);
      Assert (S.Status = OK, "the book opens: " & S.Status'Image);
   end Lay;

   procedure Lay_Body (Body_Style, Inside : String; Width : Positive := 300; Height : Positive := 200) is
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0;" & Body_Style & "'>" & Inside
        & "</body></html>"));
      Open (S, File, Font, Width, Height);
      Assert (S.Status = OK, "the book opens: " & S.Status'Image);
   end Lay_Body;

   function Row (R : Positive) return Books.Layout.Line is (S.Flow.Rows (R));
   function Item (I : Positive) return Books.Layout.Glyph is (S.Flow.Items (I));
   --  The cell holding byte Offset's character.
   function Cell_At (Offset : Natural) return Positive is
   begin
      for R in 1 .. S.Flow.Rows.Last_Index loop
         if Row (R).Start_Glyph <= Row (R).End_Glyph and then Item (Row (R).Start_Glyph).First <= Offset
           and then Offset < Item (Row (R).Start_Glyph).Limit
         then
            return R;
         end if;
      end loop;
      raise Program_Error with "no cell at" & Offset'Image;
   end Cell_At;
   function Near (A, B : Float; By : Float := 0.5) return Boolean is (abs (A - B) < By);
   function Visible return String is (To_String (S.Doc.Visible));
   function Offset_Of (Part : String; From : Natural := 0) return Natural is
      Text : constant String := Visible;
   begin
      for I in Text'First + From .. Text'Last - Part'Length + 1 loop
         if Text (I .. I + Part'Length - 1) = Part then
            return I - Text'First;
         end if;
      end loop;
      raise Program_Error with "not in the text";
   end Offset_Of;
begin
   --  How characters stand, and the forms drawn for them.
   Assert (Books.Vertical.Upright (16#65E5#) and then Books.Vertical.Upright (16#304B#)
           and then Books.Vertical.Upright (16#AC00#) and then Books.Vertical.Upright (16#FF21#)
           and then Books.Vertical.Upright (16#3002#) and then Books.Vertical.Upright (16#20000#)
           and then Books.Vertical.Upright (16#A9#), "ideographs, kana, Hangul, fullwidth and symbols upright");
   Assert (not Books.Vertical.Upright (Character'Pos ('A')) and then not Books.Vertical.Upright (Character'Pos ('1'))
           and then not Books.Vertical.Upright (16#3C0#) and then not Books.Vertical.Upright (16#30FC#)
           and then not Books.Vertical.Upright (16#300C#) and then not Books.Vertical.Upright (16#FF08#)
           and then not Books.Vertical.Upright (16#2026#), "letters, digits, brackets and the long vowel mark turned");
   Assert (Books.Vertical.Form (16#3002#) = 16#FE12# and then Books.Vertical.Form (16#3001#) = 16#FE11#
           and then Books.Vertical.Form (16#300C#) = 16#FE41# and then Books.Vertical.Form (16#FF5D#) = 16#FE38#
           and then Books.Vertical.Form (16#2026#) = 16#FE19# and then Books.Vertical.Form (16#65E5#) = 0
           and then Books.Vertical.Form (16#FF5E#) = 0, "vertical presentation forms");

   Assert (Books.Rendering.Initialize (Font), "font");

   --  Lines across the page stay so.
   Lay ("", Ni & Hon);
   Assert (not S.Flow.Vertical, "horizontal text is not turned");

   --  vertical-rl: the first column at the right, its cells down it, an em
   --  each; the next column to its left.
   Lay ("writing-mode:vertical-rl;font-size:20px;line-height:1.5",
        Ni & Hon & Go & No & "AB" & To & Full_Stop);
   Assert (S.Flow.Vertical, "turned");
   declare
      First : constant Books.Layout.Line := Row (Cell_At (0));
      Second : constant Books.Layout.Line := Row (Cell_At (3));
      Latin : constant Positive := Cell_At (Offset_Of ("A"));
      Stop_Cell : constant Positive := Cell_At (Offset_Of (Full_Stop));
   begin
      Assert (Near (First.X + First.Width, 300.0, 1.0) and then Near (First.Y, 0.0) and then Near (First.Width, 30.0),
              "the first column at the right, its line as wide as high:" & First.X'Image & First.Width'Image);
      Assert (Near (First.Height, 20.0) and then Near (Second.Y, 20.0) and then Second.X = First.X,
              "an upright character an em down the column:" & First.Height'Image & Second.Y'Image);
      Assert (not Item (First.Start_Glyph).Turned and then Item (First.Start_Glyph).X > 0.0
              and then Item (First.Start_Glyph).X < First.Width,
              "an ideograph upright, across the cell:" & Item (First.Start_Glyph).X'Image);
      Assert (Item (Row (Latin).Start_Glyph).Turned and then Row (Latin).Height < 20.0
              and then Row (Latin).X = First.X, "a Latin letter on its side, its width down the column"
              & Row (Latin).Height'Image);
      --  Its top faces right: its baseline left of the middle, below which
      --  the line's top is by its ascent.
      Assert (Item (Row (Latin).Start_Glyph).X > 0.0 and then Item (Row (Latin).Start_Glyph).X < First.Width / 2.0,
              "its baseline left of the middle:" & Item (Row (Latin).Start_Glyph).X'Image);
      --  The font's vertical form (vert), else the presentation form.
      if Font.Can_Draw (16#FE12#) then
         Assert ((Item (Row (Stop_Cell).Start_Glyph).Codepoint = 16#FE12#
                  or else (Item (Row (Stop_Cell).Start_Glyph).Codepoint = 16#3002#
                           and then Item (Row (Stop_Cell).Start_Glyph).Glyph_Index /= 0))
                 and then not Item (Row (Stop_Cell).Start_Glyph).Turned, "the full stop in its vertical form");
      end if;
      --  Picked where it is drawn: the cell's character, across its width.
      Assert (Books.Layout.Hit (S.Flow, 1, First.X + 1.0, First.Y + 1.0) = First.Start_Glyph
              and then Books.Layout.Hit (S.Flow, 1, First.X + First.Width - 1.0, Second.Y + 1.0) = Second.Start_Glyph
              and then Books.Layout.Hit (S.Flow, 1, 1.0, 199.0) = 0, "cells hit across their width");
      Assert (S.Flow.Decorations.Is_Empty and then S.Flow.Rules.Is_Empty, "no boxes in vertical text");
   end;

   --  A long line runs on into the next column, to the left.
   Lay ("writing-mode:vertical-rl;font-size:20px;line-height:1", 14 * Ni);
   Assert (Row (Cell_At (0)).X > Row (Cell_At (3 * 10)).X and then Near (Row (Cell_At (3 * 10)).Y, 0.0),
           "the eleventh character heads the next column, left of the first"
           & Row (Cell_At (0)).X'Image & Row (Cell_At (30)).X'Image);

   --  vertical-lr: the first column at the left.
   Lay ("writing-mode:vertical-lr;font-size:20px", Ni & Hon);
   Assert (S.Flow.Vertical and then Near (Row (Cell_At (0)).X, 0.0), "vertical-lr from the left");

   --  The old EPUB name, with text set upright and on its side throughout.
   Lay ("-epub-writing-mode:vertical-rl;text-orientation:upright;font-size:20px", "AB");
   Assert (S.Flow.Vertical and then not Item (1).Turned and then Near (Row (Cell_At (0)).Height, 20.0),
           "upright Latin, an em down the column");
   Lay ("writing-mode:vertical-rl;-webkit-text-orientation:sideways;font-size:20px", Ni);
   Assert (Item (1).Turned, "sideways ideographs");

   --  text-combine-upright: two digits set across in one upright cell.
   Lay ("writing-mode:vertical-rl;font-size:20px",
        Ni & "<span style='text-combine-upright:all'>12</span>" & Hon);
   declare
      Digits_Cell : constant Books.Layout.Line := Row (Cell_At (3));
   begin
      Assert (Digits_Cell.End_Glyph = Digits_Cell.Start_Glyph + 1 and then not Item (Digits_Cell.Start_Glyph).Turned
              and then Item (Digits_Cell.Start_Glyph + 1).X > Item (Digits_Cell.Start_Glyph).X
              and then Row (Cell_At (5)).Y >= Digits_Cell.Y + Digits_Cell.Height - 0.01,
              "the digits across one cell, the next character below it");
   end;

   --  Ruby across the page: the reading over its base, centred on it, at
   --  half its size; what follows moved up to the base's end, the line
   --  taller; the parentheses for readers without ruby not shown.
   Lay ("font-size:20px;line-height:1",
        No & "<ruby>" & Kan & Ji & "<rp>(</rp><rt>" & Ka & N_Kana & Ji_Kana & "</rt><rp>)</rp></ruby>" & To);
   declare
      Base : constant Positive := 2;  --  The glyphs: no, kan, ji, ka, n, ji, to.
      Reading : constant Positive := 4;
   begin
      Assert (S.Flow.Items.Last_Index = 7 and then Visible = No & Kan & Ji & Ka & N_Kana & Ji_Kana & To,
              "the parentheses hidden" & S.Flow.Items.Last_Index'Image);
      Assert (Item (Reading).Rise > 15.0 and then Item (Base).Rise = 0.0,
              "the reading raised over the base:" & Item (Reading).Rise'Image);
      --  ruby-align: space-around, CSS's initial value.
      Assert (Near (Item (Reading).X, Item (Base).X + 10.0 / 6.0, 1.0)
              and then Near (Item (Reading + 1).X, Item (Base).X + 15.0)
              and then Near (Item (Reading + 2).X, Item (Base).X + 30.0 - 10.0 / 6.0, 1.0)
              and then Near (Item (7).X, Item (Base).X + 40.0, 1.0),
              "three half-size kana over two ideographs, spaced around, the next character after the base:"
              & Item (Reading).X'Image & Item (Base).X'Image & Item (7).X'Image);
      Assert (Row (1).Height > 25.0, "the line grown to hold it:" & Row (1).Height'Image);
      Assert (Near (Row (1).Width, 80.0, 1.0), "as wide as its characters, the reading taking none:"
              & Row (1).Width'Image);
   end;
   --  ruby-align start, center and space-between.
   declare
      type Case_Of is record
         Align : String (1 .. 13);
         First, Second, Third : Float;
      end record;
      Cases : constant array (1 .. 3) of Case_Of :=
        [("start        ", 0.0, 10.0, 20.0), ("center       ", 5.0, 15.0, 25.0),
         ("space-between", 0.0, 15.0, 30.0)];
   begin
      for C of Cases loop
         Lay ("font-size:20px;line-height:1", "<ruby style='ruby-align:" & Trim (C.Align, Ada.Strings.Both)
              & "'>" & Kan & Ji & "<rt>" & Ka & N_Kana & Ji_Kana & "</rt></ruby>");
         Assert (Near (Item (3).X, Item (1).X + C.First, 0.5) and then Near (Item (4).X, Item (1).X + C.Second, 0.5)
                 and then Near (Item (5).X, Item (1).X + C.Third, 0.5),
                 "ruby-align " & C.Align & ":" & Item (3).X'Image & Item (4).X'Image & Item (5).X'Image);
      end loop;
   end;
   --  ruby-position: under, the line deeper for it.
   Lay ("font-size:20px;line-height:1", "<ruby style='ruby-position:under'>" & Kan & "<rt>" & Ka & N_Kana
        & "</rt></ruby>");
   Assert (Item (2).Rise < -10.0 and then Item (1).Rise = 0.0 and then Row (1).Height > 25.0,
           "a reading under its base:" & Item (2).Rise'Image & Row (1).Height'Image);
   --  Tabular ruby: each rb with its rt of the first rtc, over it; the second
   --  rtc under all of them.
   Lay ("font-size:20px;line-height:1", "<ruby><rb>" & Kan & "</rb><rb>" & Ji & "</rb><rtc><rt>" & Ka & N_Kana
        & "</rt><rt>" & Ji_Kana & "</rt></rtc><rtc>ab</rtc></ruby>");
   Assert (Near (Item (3).X, Item (1).X, 0.5) and then Near (Item (5).X, Item (2).X + 5.0, 0.5)
           and then Item (3).Rise > 15.0 and then Item (5).Rise > 15.0,
           "each reading over its own base:" & Item (3).X'Image & Item (5).X'Image);
   Assert (Item (6).Rise < -10.0 and then Item (7).Rise < -10.0 and then Item (6).X > Item (1).X
           and then Item (7).X + Item (7).Advance < Item (2).X + 20.0,
           "the second annotation under both:" & Item (6).Rise'Image & Item (6).X'Image);
   --  ruby-merge: separate pairs each base with its reading; collapse sets
   --  the bases as one and the readings as one.
   Lay ("font-size:20px;line-height:1", "<ruby>" & Kan & "<rt>" & Ka & N_Kana & "</rt>" & Ji & "<rt>" & Ji_Kana
        & "</rt></ruby>");
   Assert (Near (Item (2).X, Item (1).X, 0.5) and then Near (Item (5).X, Item (4).X + 5.0, 0.5),
           "separate:" & Item (2).X'Image & Item (5).X'Image);
   Lay ("font-size:20px;line-height:1", "<ruby style='ruby-merge:collapse'>" & Kan & "<rt>" & Ka & N_Kana & "</rt>"
        & Ji & "<rt>" & Ji_Kana & "</rt></ruby>");
   Assert (Near (Item (4).X, Item (1).X + 20.0, 0.5) and then Near (Item (2).X, Item (1).X + 10.0 / 6.0, 0.5)
           and then Near (Item (5).X, Item (1).X + 30.0 - 10.0 / 6.0, 0.5),
           "collapse:" & Item (2).X'Image & Item (4).X'Image & Item (5).X'Image);
   --  inter-character: the reading down the base's right side, what follows
   --  after it.
   Lay ("font-size:20px;line-height:1", "<ruby style='ruby-position:inter-character'>" & Kan & "<rt>" & Ka
        & N_Kana & "</rt></ruby>" & To);
   Assert (Near (Item (2).X, Item (1).X + 20.0, 0.5) and then Near (Item (3).X, Item (2).X, 0.5)
           and then Item (2).Rise > Item (3).Rise + 5.0 and then Near (Item (4).X, Item (1).X + 30.0, 0.5),
           "beside its base, down it:" & Item (2).X'Image & Item (2).Rise'Image & Item (3).Rise'Image
           & Item (4).X'Image);
   --  A reading wider than its base: the base centred under it.
   Lay ("font-size:20px;line-height:1", "<ruby>" & Kan & "<rt>" & Ka & N_Kana & Ka & N_Kana & Ka & N_Kana
        & "</rt></ruby>" & To);
   Assert (Near (Item (1).X, 20.0, 1.0) and then Near (Item (8).X, 60.0, 1.0),
           "the base in the middle of the reading's width, the next character after it:"
           & Item (1).X'Image & Item (8).X'Image);
   --  A base and its reading kept on one line.
   Lay ("font-size:20px;line-height:1", 9 * Ni & "<ruby>" & Kan & Ji & "<rt>" & Ka & N_Kana & "</rt></ruby>",
        Width => 200);
   Assert (Item (10).Rise = 0.0 and then Row (S.Flow.Rows.Last_Index).Start_Glyph <= 10
           and then Item (12).Rise > 15.0, "the base moved to the next line with its reading");

   --  Ruby down the page: the reading right of its base, down along it.
   Lay ("writing-mode:vertical-rl;font-size:20px;line-height:2",
        "<ruby>" & Kan & Ji & "<rt>" & Ka & N_Kana & Ji_Kana & "</rt></ruby>");
   declare
      Base : constant Books.Layout.Line := Row (Cell_At (0));
      Reading : constant Books.Layout.Line := Row (Cell_At (6));
   begin
      Assert (Reading.X = Base.X and then Item (Reading.Start_Glyph).X > Item (Base.Start_Glyph).X + 10.0
              and then Reading.Height < 15.0 and then Reading.Y > Base.Y,
              "the reading right of its base, half-size kana down it:" & Item (Reading.Start_Glyph).X'Image
              & Item (Base.Start_Glyph).X'Image);
   end;

   --  A small kana takes the font's vertical form (vert), set up and right
   --  in its em; across the page it is the plain glyph. Set in Noto Sans
   --  CJK where it is installed, whose kana have vertical forms.
   declare
      CJK : Textrender.Renderer;
      Noto : constant String := "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc";
      Form : constant Natural := Books.Layout.Vertical_Form_Of (Noto, 16#3041#);
      use type Textrender.Status_Code;
      procedure Lay_CJK (Body_Style : String) is
      begin
         Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0;" & Body_Style & "'><p style='margin:0'>"
           & U (16#3041#) & "</p></body></html>"));
         Open (S, File, CJK, 300, 200);
         Assert (S.Status = OK, "the book opens: " & S.Status'Image);
      end Lay_CJK;
   begin
      if Ada.Directories.Exists (Noto) then
         Assert (Form /= 0, "Noto Sans CJK has a vertical form of the small kana");
         Assert (CJK.Load_Font (Noto, Books.Layout.Raster_Size, 32, 40, 512, 512) = Textrender.Success, "CJK loads");
         Lay_CJK ("font-size:20px");
         Assert (Item (1).Glyph_Index = 0, "a small kana across the page: its own glyph");
         Lay_CJK ("writing-mode:vertical-rl;font-size:20px");
         Assert (Item (1).Glyph_Index = Form and then Item (1).Font_Index = 0 and then not Item (1).Turned
                 and then Near (Row (1).Height, 20.0),
                 "a small kana down the page: the font's vertical form, an em:" & Item (1).Glyph_Index'Image);
      end if;
   end;

   --  A block's box down the page: its margin-right and border-right at its
   --  block start (the right), padding-top at its inline start (the top),
   --  its background and border a panel.
   Lay_Body ("writing-mode:vertical-rl;font-size:20px;line-height:1",
             "<p style='margin:0'>" & Go & "</p>"
             & "<div style='margin:0 20px 0 0;border-right:4px solid #f00;padding-top:10px;background:#ff0'>"
             & Ni & Hon & "</div>");
   Assert (S.Flow.Decorations.Is_Empty and then Natural (S.Flow.Panels.Length) = 1,
           "one panel:" & S.Flow.Panels.Length'Image);
   declare
      P : constant Books.Layout.Panel := S.Flow.Panels (1);
   begin
      Assert (Near (P.X + P.Width, Row (1).X - 20.0, 1.0) and then Near (P.Y, 0.0)
              and then Near (P.Height, 200.0, 1.0) and then P.Starts and then P.Ends,
              "the box its margin left of the paragraph before, down the page:" & P.X'Image & P.Width'Image
              & P.Y'Image & P.Height'Image);
      Assert (Near (Row (2).X + Row (2).Width, P.X + P.Width - 4.0, 1.0) and then Near (Row (2).Y, 10.0, 1.0)
              and then Near (Row (2).X, P.X, 1.0),
              "its first column inside its border, below its padding:" & Row (2).X'Image & Row (2).Y'Image);
   end;
   --  Columns down the page: stacked, their rule across it.
   Lay_Body ("writing-mode:vertical-rl;font-size:20px;line-height:1",
             "<div style='column-count:2;column-gap:20px;column-rule:2px solid #000'>" & 40 * Ni & "</div>");
   Assert (not S.Flow.Rules.Is_Empty and then S.Flow.Rules (1).Turned
           and then Near (S.Flow.Rules (1).X, 100.0, 2.0),
           "the column rule across the page, between the columns:"
           & (if S.Flow.Rules.Is_Empty then "" else S.Flow.Rules (1).X'Image));

   --  A block across the page in vertical text: laid out in lines of its
   --  own, as wide as they need, right of what follows and left of what
   --  came before; its background a panel around them.
   Lay_Body ("writing-mode:vertical-rl;font-size:20px;line-height:1",
             "<p style='margin:0'>" & Ni & Hon & "</p>"
             & "<div style='writing-mode:horizontal-tb;background:#ff0;border:2px solid;padding:0 6px'>AB CD</div>"
             & "<p style='margin:0'>" & Go & "</p>");
   declare
      First : constant Books.Layout.Line := Row (Cell_At (0));
      Across : constant Books.Layout.Line := Row (Cell_At (Offset_Of ("A")));
      After : constant Books.Layout.Line := Row (Cell_At (Offset_Of (Go)));
   begin
      Assert (First.Vertical and then not Across.Vertical and then not Item (Across.Start_Glyph).Turned
              and then Item (Across.Start_Glyph + 1).X > Item (Across.Start_Glyph).X,
              "its line across the page, its letters upright side by side");
      Assert (Across.X + Across.Width <= First.X + 1.0 and then Near (Across.Y, 2.0, 1.0)
              and then Across.Width < 100.0,
              "at the top inside its border, left of the column before it, as wide as its line:"
              & Across.X'Image & Across.Width'Image);
      Assert (Item (Across.End_Glyph).Codepoint = Character'Pos ('D'),
              "narrowed to its line with its border and padding, not broken");
      Assert (After.Vertical and then After.X + After.Width <= Across.X + 1.0,
              "what follows in the column left of it:" & After.X'Image & Across.X'Image);
      Assert (Books.Layout.Hit (S.Flow, 1, Across.X + Item (Across.Start_Glyph).X + 1.0, Across.Y + 2.0)
              = Across.Start_Glyph, "picked where it is drawn");
      Assert ((for some P of S.Flow.Panels =>
                 P.X <= Across.X + 1.0 and then P.X + P.Width >= Across.X + Across.Width - 1.0),
              "its background a panel around its line");
   end;
   --  A block down the page in text across it: a column of its own, as
   --  wide as a line, below what came before and above what follows.
   Lay_Body ("font-size:20px;line-height:1",
             "<p style='margin:0'>AB</p><div style='writing-mode:vertical-rl'>" & Ni & Hon & Go & "</div>"
             & "<p style='margin:0'>CD</p>");
   declare
      Above : constant Books.Layout.Line := Row (Cell_At (0));
      First : constant Books.Layout.Line := Row (Cell_At (Offset_Of (Ni)));
      Third : constant Books.Layout.Line := Row (Cell_At (Offset_Of (Go)));
      Below : constant Books.Layout.Line := Row (Cell_At (Offset_Of ("CD")));
   begin
      Assert (not Above.Vertical and then First.Vertical and then Third.Vertical and then not Below.Vertical,
              "its characters cells, the paragraphs around it lines");
      Assert (Third.X = First.X and then Near (Third.Y, First.Y + 40.0, 1.0) and then First.Y >= Above.Y + 19.0
              and then First.X < 40.0, "one column down the page at its left, below the line before:"
              & First.X'Image & First.Y'Image & Third.Y'Image);
      Assert (Below.Y >= Third.Y + 19.0, "the next line below it:" & Below.Y'Image & Third.Y'Image);
   end;

   --  Drawn, on the CPU as a page is printed: one column at the right of
   --  the page, down from its top; the left and the foot bare. The page is
   --  kept in obj/vertical-page.png to be looked at.
   Lay ("writing-mode:vertical-rl;font-size:40px;line-height:1.6",
        Ni & Hon & Go & No & "<ruby>" & Kan & Ji & "<rt>" & Ka & N_Kana & Ji_Kana & "</rt></ruby>" & To
        & "EPUB" & "<span style='text-combine-upright:all'>12</span>" & Full_Stop, Width => 400, Height => 600);
   declare
      Work : Books.Print_Jobs.Job;
      Result : Books.Print_Jobs.Outcome;
      Look : Books.Rendering.View;
      Page : Imagelib.Image;
      Right, Left, Foot : Natural := 0;
      use type Books.Print_Jobs.Outcome, Ada.Streams.Stream_Element;
   begin
      Books.Print_Jobs.Open (Work, S, Look, (Pages => Books.Printing.This_Page, others => <>), Result,
                             Books.Print_Jobs.CPU_Only);
      Assert (Result = Books.Print_Jobs.Ready and then Books.Print_Jobs.Next (Work, Page), "the page painted");
      Books.Print_Jobs.Close (Work);
      Fixtures.Write ("obj/vertical-page.png", Books.Quote_Cards.PNG (Page));
      for Y in 0 .. Page.Height - 1 loop
         for X in 0 .. Page.Width - 1 loop
            if Page.Pixels (4 * (Y * Page.Width + X)) < 128 then
               if X > Page.Width * 3 / 4 then
                  Right := Right + 1;
               elsif X < Page.Width / 2 then
                  Left := Left + 1;
               end if;
               if Y > Page.Height * 9 / 10 then
                  Foot := Foot + 1;
               end if;
            end if;
         end loop;
      end loop;
      Assert (Right > 2_000 and then Left = 0 and then Foot = 0,
              "ink in one column at the right:" & Right'Image & Left'Image & Foot'Image);
   end;
   --  Mixed: ruby over and under, a small kana, a bordered box, a block
   --  across the page; kept in obj/vertical-mixed.png to be looked at.
   Lay_Body ("writing-mode:vertical-rl;font-size:32px;line-height:1.8",
             "<p style='margin:0'>" & Ni & "<ruby>" & Kan & Ji & "<rt>" & Ka & N_Kana & Ji_Kana & "</rt></ruby>"
             & U (16#3041#) & U (16#3063#) & To & "<ruby style='ruby-position:under'>" & Hon & "<rt>" & Ka
             & "</rt></ruby>" & Full_Stop & "</p>"
             & "<div style='margin-right:16px;border:3px solid #c00;padding:6px;background:#ffd'>" & Go & No & "</div>"
             & "<div style='writing-mode:horizontal-tb;border:2px solid #00c;margin:8px'>Across the page</div>"
             & "<p style='margin:0'>" & Ni & Hon & "</p>", Width => 500, Height => 400);
   declare
      Work : Books.Print_Jobs.Job;
      Result : Books.Print_Jobs.Outcome;
      Look : Books.Rendering.View;
      Page : Imagelib.Image;
      use type Books.Print_Jobs.Outcome;
   begin
      Books.Print_Jobs.Open (Work, S, Look, (Pages => Books.Printing.This_Page, others => <>), Result,
                             Books.Print_Jobs.CPU_Only);
      Assert (Result = Books.Print_Jobs.Ready and then Books.Print_Jobs.Next (Work, Page), "the mixed page painted");
      Books.Print_Jobs.Close (Work);
      Fixtures.Write ("obj/vertical-mixed.png", Books.Quote_Cards.PNG (Page));
      declare
         Red : Natural := 0;
         use type Ada.Streams.Stream_Element;
      begin
         for I in 0 .. Page.Width * Page.Height - 1 loop
            if Page.Pixels (4 * I) > 150 and then Page.Pixels (4 * I + 1) < 90 and then Page.Pixels (4 * I + 2) < 90
            then
               Red := Red + 1;
            end if;
         end loop;
         Assert (Red > 500, "the box's red border drawn down the page:" & Red'Image);
      end;
   end;
end Test_Vertical;
