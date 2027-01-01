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
      if Font.Can_Draw (16#FE12#) then
         Assert (Item (Row (Stop_Cell).Start_Glyph).Codepoint = 16#FE12#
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
      Assert (Near (Item (Reading).X, Item (Base).X + 5.0, 1.0)
              and then Near (Item (Reading + 1).X, Item (Base).X + 15.0)
              and then Near (Item (7).X, Item (Base).X + 40.0, 1.0),
              "three half-size kana over two ideographs, centred, the next character after the base:"
              & Item (Reading).X'Image & Item (Base).X'Image & Item (7).X'Image);
      Assert (Row (1).Height > 25.0, "the line grown to hold it:" & Row (1).Height'Image);
      Assert (Near (Row (1).Width, 80.0, 1.0), "as wide as its characters, the reading taking none:"
              & Row (1).Width'Image);
   end;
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
end Test_Vertical;
