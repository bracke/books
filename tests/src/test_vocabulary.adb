with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Files;
with Books.Quote_Cards;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Books.Vocabulary; use Books.Vocabulary;
with Fixtures;
with Imagelib;
with Textrender;

--  The words looked up (Books.Vocabulary) and passages drawn as cards
--  (Books.Quote_Cards).
procedure Test_Vocabulary is
   use type Entries.Vector;
   Root : constant String := "obj/vocabulary-" & Books.Files.Random_ID;
   function Contains (Text, Part : String) return Boolean is (Ada.Strings.Fixed.Index (Text, Part) > 0);
   E_Acute : constant String := Character'Val (16#C3#) & Character'Val (16#A9#);
begin
   Ada.Directories.Create_Path (Root);

   --  Noting words: a word again moves to the end, counted; case aside.
   declare
      L : Log;
   begin
      Add (L, "  Serendipity ", "en", "A bit of" & ASCII.LF & "serendipity.", "A Book", "/b.epub", "epubcfi(/6/2!/4)",
           Now => "2026-01-01 10:00:00.00");
      Add (L, "ennui", "fr", "L'ennui.", "Livre", "/l.epub", "", Now => "2026-01-01 11:00:00.00");
      Add (L, "serendipity", "EN", "Pure serendipity!", "Other", "/o.epub", "x", Now => "2026-01-02 09:00:00.00");
      Add (L, "   ", "en", "", "", "", "");
      Add (L, "ennui", "en", "", "", "", "");
      Assert (L.Words.Last_Index = 3 and then L.Dirty, "three words" & L.Words.Last_Index'Image);
      Assert (L.Words (2).Word = "Serendipity" and then L.Words (2).Looks = 2
              and then L.Words (2).Context = "Pure serendipity!" and then L.Words (2).Book = "Other"
              and then L.Words (2).Added = "2026-01-02 09:00:00.00" and then L.Words (1).Word = "ennui"
              and then L.Words (1).Language = "fr" and then L.Words (3).Language = "en"
              and then L.Words (3).Looks = 1, "a word again, moved and counted; another language, another word");
      Assert (Find (L, To_String (L.Words (1).ID)) = 1 and then Find (L, "none") = 0, "found by ID");
      declare
         First : constant String := To_String (L.Words (1).ID);
      begin
         Remove (L, First);
      end;
      Remove (L, "none");
      Assert (L.Words.Last_Index = 2, "removed");
      --  Kept and read back.
      declare
         Back : Log;
      begin
         Assert (Decode (Encode (L), Back) and then Back.Words = L.Words and then not Back.Dirty, "round trip");
         Assert (not Decode ("{""schema"": 2, ""words"": []}", Back) and then Back.Words.Is_Empty
                 and then not Decode ("{""schema"": 1, ""words"": [{""id"": ""a""}]}", Back)
                 and then not Decode ("[]", Back) and then not Decode ("", Back)
                 and then Decode ("{""schema"": 1, ""words"": []}", Back), "only schema 1");
         declare
            Twice : constant String := Encode (L);
            First : constant Natural := Ada.Strings.Fixed.Index (Twice, """id""");
            Second : constant Natural := Ada.Strings.Fixed.Index (Twice, """id""", First + 1);
            Same : constant String := Ada.Strings.Fixed.Replace_Slice
              (Twice, Second + 6, Second + 6 + Length (L.Words (2).ID) + 1,
               """" & To_String (L.Words (1).ID) & """");
         begin
            Assert (not Decode (Same, Back) and then Back.Words.Is_Empty,
                    "an ID twice " & Same (Second .. Second + 40));
         end;
      end;
      --  At most Most_Words: the oldest go.
      declare
         Many : Log;
      begin
         for I in 1 .. Most_Words + 5 loop
            Add (Many, "w" & I'Image, "en", "", "", "", "");
         end loop;
         Assert (Many.Words.Last_Index = Most_Words and then Many.Words (1).Word = "w 6", "the oldest gone");
      end;
      --  Long words and sentences cut at a character.
      declare
         Long : Log;
      begin
         Add (Long, [1 .. 127 => 'a'] & E_Acute, "en", [1 .. 599 => 'b'] & E_Acute, "", "", "");
         Assert (Length (Long.Words (1).Word) = 127 and then Length (Long.Words (1).Context) = 599, "cut");
      end;
   end;

   --  Merging what another Books noted meanwhile.
   declare
      Base, Mine, Theirs : Log;
      Result : Log;
   begin
      Add (Base, "kept", "en", "k", "", "", "", Now => "2026-01-01 00:00:00.00");
      Add (Base, "gone", "en", "g", "", "", "", Now => "2026-01-01 00:00:01.00");
      Add (Base, "theirs gone", "en", "t", "", "", "", Now => "2026-01-01 00:00:02.00");
      Mine := Base;
      Theirs := Base;
      Remove (Mine, To_String (Base.Words (2).ID));
      Add (Mine, "kept", "en", "mine", "", "", "", Now => "2026-01-03 00:00:00.00");
      Add (Mine, "new", "en", "n", "", "", "", Now => "2026-01-03 00:00:01.00");
      Add (Mine, "both", "en", "mine both", "", "", "", Now => "2026-01-03 00:00:02.00");
      Remove (Theirs, To_String (Base.Words (3).ID));
      Add (Theirs, "both", "en", "their both", "", "", "", Now => "2026-01-04 00:00:00.00");
      Add (Theirs, "kept", "en", "theirs", "", "", "", Now => "2026-01-02 00:00:00.00");
      Result := Merge (Base, Mine, Theirs);
      Assert (Find (Result, To_String (Base.Words (2).ID)) = 0
              and then Find (Result, To_String (Base.Words (3).ID)) = 0,
              "removed on either side");
      declare
         Kept : constant Natural := Find (Result, To_String (Base.Words (1).ID));
         Count_Both : Natural := 0;
      begin
         Assert (Kept > 0 and then Result.Words (Kept).Looks = 3 and then Result.Words (Kept).Context = "mine",
                 "looks from both, the newest sentence" & Result.Words (Kept).Looks'Image);
         for E of Result.Words loop
            if E.Word = "both" then
               Count_Both := Count_Both + 1;
               Assert (E.Looks = 2 and then E.Context = "their both", "a word both noted, once");
            end if;
         end loop;
         Assert (Count_Both = 1 and then (for some E of Result.Words => E.Word = "new"), "the new word");
      end;
   end;

   --  The sentence around a word.
   declare
      Text : constant String := "First one. The second sentence holds the word here. Third.";
      At_Word : constant Natural := Ada.Strings.Fixed.Index (Text, "word") - 1;
   begin
      Assert (Context_Of (Text, At_Word, At_Word + 4) = "The second sentence holds the word here.",
              "its sentence: " & Context_Of (Text, At_Word, At_Word + 4));
      Assert (Context_Of (Text, 0, 5) = "First one.", "the first");
      Assert (Context_Of ("", 0, 0) = "" and then Context_Of ("abc", 9, 10) = "", "nothing");
      declare
         Long : constant String := [1 .. 900 => 'x'] & " word " & [1 .. 900 => 'y'];
         Got : constant String := Context_Of (Long, 901, 905);
      begin
         Assert (Got'Length <= Most_Context and then Contains (Got, "word"), "a long sentence: the word kept");
      end;
   end;

   --  Files to study with, and the state folder.
   declare
      L : Log;
      Store : Books.Files.Owner;
   begin
      Add (L, "naive", "en", "A naive ""plan"" & more" & ASCII.HT & "tab", "A <Book>", "", "",
           Now => "2026-01-01 10:00:00.00");
      Add (L, "zest", "en", "Zest!", "", "", "", Now => "2026-01-01 11:00:00.00");
      Assert (Format_Of ("w.TSV") = Anki and then Format_Of ("w.txt") = Anki and then Format_Of ("w.csv") = CSV
              and then Format_Of ("w.md") = Markdown and then Format_Of ("w") = Markdown, "formats");
      Assert (Export_Text (L, Anki) = "#separator:tab" & ASCII.LF & "#html:true" & ASCII.LF
              & "zest" & ASCII.HT & "<b>Zest</b>!" & ASCII.HT & ASCII.LF
              & "naive" & ASCII.HT & "A <b>naive</b> ""plan"" &amp; more tab" & ASCII.HT & "A &lt;Book&gt;" & ASCII.LF,
              "Anki's" & ASCII.LF & Export_Text (L, Anki));
      Assert (Contains (Export_Text (L, CSV), """naive"",""A naive """"plan"""" & more tab"",""A <Book>"","
                        & """en"",""2026-01-01 10:00:00.00"",""1""")
              and then Contains (Export_Text (L, Markdown),
                                 "## naive" & ASCII.LF & ASCII.LF & "> A **naive** ""plan"""),
              "CSV and Markdown" & ASCII.LF & Export_Text (L, CSV));
      Assert (Export (L, Root & "/words.tsv") and then not Export (L, Root & "/words.tsv")
              and then Export (L, Root & "/words.tsv", Replace => True)
              and then not Export (L, Root & "/x.epub") and then not Export (L, ""), "written");
      Ada.Directories.Create_Path (Root & "/state");
      Assert (Books.Files.Acquire (Store, Root & "/state"), "the state folder");
      declare
         Back, Other : Log;
      begin
         Assert (Load (Store, Back) and then Back.Words.Is_Empty, "none yet");
         Assert (Save (Store, L) and then not L.Dirty and then Save (Store, L), "saved");
         Assert (Load (Store, Back) and then Back.Words = L.Words, "read back");
         --  Another Books adds a word; this one saves after, both kept.
         Add (Back, "other", "en", "", "", "", "");
         Assert (Save (Store, Back), "the other's");
         Add (L, "mine", "en", "", "", "", "");
         Assert (Save (Store, L) and then Load (Store, Other) and then Other.Words.Last_Index = 4, "merged on save");
         Assert (Books.Files.Write (Books.Files.Folder (Store) & "vocabulary.json", "broken", True),
                 "damaged " & Books.Files.Folder (Store));
         Assert (Load (Store, Other) and then Other.Words.Last_Index = 3 and then Other.Dirty,
                 "the backup where the file is damaged" & Other.Words.Last_Index'Image);
      end;
   end;

   --  A card.
   declare
      Font : Textrender.Renderer;
      S : Session;
      File : constant String := Root & "/book.epub";
      Card : Imagelib.Image;
      Status : Code;
      Markup : constant String := Books.Quote_Cards.Markup ("One <two>" & ASCII.LF & "three", "Ann", "T & U", "de");
   begin
      Assert (Contains (Markup, "lang=""de""") and then Contains (Markup, "<p>" & Character'Val (16#E2#)
                & Character'Val (16#80#) & Character'Val (16#9E#) & "One &lt;two&gt;</p><p>three")
              and then Contains (Markup, "Ann, <cite>T &amp; U</cite></p>"), "the card's document " & Markup);
      Assert (Contains (Books.Quote_Cards.Markup ("x", "", "", "ar"), "dir=""rtl""")
              and then not Contains (Books.Quote_Cards.Markup ("x", "", "", "en"), "class=""by""")
              and then Contains (Books.Quote_Cards.Markup ([1 .. 2000 => 'a'] & " b", "", "", ""),
                                 Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#)),
              "right to left, no line, a long one cut");
      Assert (Books.Rendering.Initialize (Font), "font");
      Fixtures.Write (File, Fixtures.Build);
      Open (S, File, Font, 400, 600);
      Books.Quote_Cards.Draw (S, Font, "  ", "A", "B", "en", Card, Status);
      Assert (Status = No_Selection and then Card.Width = 0, "no passage");
      Books.Quote_Cards.Draw (S, Font, "It was the best of times, it was the worst of times, it was the age of wisdom."
                              & ASCII.LF & "Second paragraph.", "Ann Author", "A Tale", "en", Card, Status);
      Assert (Status = OK and then Card.Width = Books.Quote_Cards.Card_Width and then Card.Height in 300 .. 999
              and then Card.Height <= Books.Quote_Cards.Most_Height
              and then Natural (Card.Pixels.Length) = Card.Width * Card.Height * 4, "a card" & Card.Height'Image);
      declare
         Dark, Muted : Natural := 0;
      begin
         for I in 0 .. Card.Width * Card.Height - 1 loop
            declare
               Spot : constant Natural := Card.Pixels.First_Index + I * 4;
               R : constant Natural := Natural (Card.Pixels.Element (Spot));
            begin
               if R < 80 then
                  Dark := Dark + 1;
               elsif R = 112 and then Natural (Card.Pixels.Element (Spot + 1)) = 104
                 and then Natural (Card.Pixels.Element (Spot + 2)) = 96
               then
                  --  Fully inside a glyph of the author's line.
                  Muted := Muted + 1;
               end if;
            end;
         end loop;
         Assert (Dark > 2_000 and then Muted > 100, "text drawn, its line muted" & Dark'Image & Muted'Image);
      end;
      declare
         Data : constant String := Books.Quote_Cards.PNG (Card);
         Back : Imagelib.Image;
         Result : Imagelib.Outcome;
      begin
         Assert (Books.Files.Write (Root & "/card.png", Data, True) and then Data (2 .. 4) = "PNG", "a PNG");
         Imagelib.Decode_File (Root & "/card.png", Back, Result);
         Assert (Imagelib."=" (Result, Imagelib.Decoded) and then Back.Width = Card.Width
                 and then Back.Height = Card.Height, "read back");
      end;
      --  A long passage: the card at most Most_Height tall.
      declare
         Many : Unbounded_String;
      begin
         for I in 1 .. 300 loop
            Append (Many, "word ");
         end loop;
         Books.Quote_Cards.Draw (S, Font, To_String (Many), "", "", "en", Card, Status);
      end;
      Assert (Status = OK and then Card.Height <= Books.Quote_Cards.Most_Height, "a long card");
      S.Loading := True;
      Books.Quote_Cards.Draw (S, Font, "x", "", "", "en", Card, Status);
      Assert (Status = Read_Error, "not while loading");
   end;
   Ada.Directories.Delete_Tree (Root);
end Test_Vocabulary;
