with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Localization;
with Books.Regexp_Forms;
with Books.Rendering;
with Guikit.Regexp_Builder;
with Guikit.Row_Form;

--  Guikit's regexp helper as Books has it (its blocks and its form are
--  Guikit's to test): Books' words in it, the dialog opened on the search
--  box, and its words in every language.
procedure Test_Regexp is
   use type Books.Regexp_Forms.Outcome;
   package RF renames Guikit.Row_Form;
   Draft : Guikit.Regexp_Builder.Draft := Books.Regexp_Forms.Draft_For ("Kapitel", Is_Expression => False);
   Focus : Unbounded_String;
   Answer : Books.Regexp_Forms.Outcome;
   Lines : Guikit.Regexp_Builder.Samples := (Are_Lines => True, others => <>);
   Rows : RF.Row_Vectors.Vector;
   Worded : Boolean := False;
begin
   --  The rows in Books' words: the counts of lines that match filled in.
   Lines.Texts.Append (To_Unbounded_String ("Kapitel 1"));
   Lines.Texts.Append (To_Unbounded_String ("Vorwort"));
   Rows := Books.Regexp_Forms.Rows_Of (Draft, Lines);
   for R of Rows loop
      for C of R.Cells loop
         Worded := Worded or else To_String (C.Value) = Books.Localization.Text ("regexp.lines", "count", "1",
                                                                                  "total", "2");
      end loop;
   end loop;
   Assert (Worded, "one of two lines matches, in Books' words");
   Books.Regexp_Forms.Follow (Draft, (Kind => RF.Pressed, Key => To_Unbounded_String ("apply"), others => <>),
                              Focus, Answer);
   Assert (Answer = Books.Regexp_Forms.Accepted, "a right draft applies");

   --  The dialog over the search box, opened on what it holds, without a
   --  book: no lines to try it on, its region within the window.
   declare
      V : Books.Rendering.View;
      X, Y, W, H : Natural;
   begin
      V.Width := 1200;
      V.Height := 900;
      V.Buffer := To_Unbounded_String ("Kapitel");
      Books.Rendering.Open_Regexp (V, null);
      Assert (V.Regexp_Draft.As_Blocks and then V.Regexp_Samples.Texts.Is_Empty, "opened on the search's words");
      Assert (RF.Focused_Key (V.Regexp_Form) = "text1", "the block's text has the keyboard");
      Books.Rendering.Regexp_Region (V, X, Y, W, H);
      Assert (W > 0 and then H > 0 and then X + W <= V.Width and then Y + H <= V.Height, "within the window");
      Assert (Books.Rendering.Regexp_Close_At (V, 0, 0)
              and then not Books.Rendering.Regexp_Close_At (V, X + W / 2, Y + H / 2), "a press outside closes it");
      V.Height := 40;
      Books.Rendering.Regexp_Region (V, X, Y, W, H);
      Assert (H <= V.Height, "a window too short for it");
   end;

   --  Its words, in every language Books speaks.
   for Speaking in Books.Localization.Language range Books.Localization.English .. Books.Localization.Language'Last
   loop
      Books.Localization.Select_Language (Speaking);
      declare
         procedure Said (Key : String) is
         begin
            Assert (Books.Localization.Text (Key) /= Key, Key & " in " & Speaking'Image);
         end Said;
      begin
         Said ("regexp.title");
         Said ("regexp.open");
         Said ("regexp.apply");
      end;
      Assert (Books.Localization.Text ("regexp.lines", "count", "1", "total", "2") /= "regexp.lines",
              "with its counts, in " & Speaking'Image);
   end loop;
   Books.Localization.Select_Language (Books.Localization.English);
end Test_Regexp;
