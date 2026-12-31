with Ada.Calendar.Formatting;
with Ada.Calendar.Time_Zones;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Files; use Books.Files;
with Books.Localization;
with Books.Reader; use Books.Reader;
with Books.Rendering; use Books.Rendering;
with Books.Statistics; use Books.Statistics;
with Books.Storage;
with Guikit.Draw;
with Guikit.Vulkan;
with Hostkit.Fs;
with Textrender;
with Fixtures;

procedure Test_Statistics is
   use type Guikit.Draw.Accessibility_Role;
   Root : constant String := "obj/stats-" & Random_ID;
   Path : constant String := Root & "/statistics.json";
   Store : Owner;
   L, Back : Log;
   A : constant String := [1 .. 64 => 'a'];
   B : constant String := [1 .. 64 => 'b'];
   function Noon (Y : Ada.Calendar.Year_Number; M : Ada.Calendar.Month_Number; D : Ada.Calendar.Day_Number)
                  return Ada.Calendar.Time is
     (Ada.Calendar.Formatting.Time_Of (Y, M, D, 12.0 * 3600.0,
                                       Time_Zone => Ada.Calendar.Time_Zones.UTC_Time_Offset
                                         (Ada.Calendar.Formatting.Time_Of (Y, M, D, 12.0 * 3600.0))));
   D0 : constant Day := Day_Of (Noon (2026, 12, 26));
   function Same (X, Y : Log) return Boolean is
     (Day_Maps."=" (X.Days, Y.Days) and then Book_Maps."=" (X.Books, Y.Books));
   function Reject (Data : String) return Boolean is
      Into : Log;
   begin
      Into.Dirty := True;
      return not Decode (Data, Into) and then Into.Days.Is_Empty and then Into.Books.Is_Empty;
   end Reject;
begin
   --  Days: local calendar days, written as ISO 8601.
   Assert (Image (D0) = "2026-12-26" and then Image (Year_Start (D0)) = "2026-01-01" and then Image (0) = "1970-01-01",
           "days " & Image (D0));
   Assert (Day_Of (Noon (2024, 3, 1)) - Day_Of (Noon (2024, 2, 28)) = 2, "a leap year's February");
   --  What a gap between two reading actions counts.
   Assert (Counted (0.0) = 0 and then Counted (-5.0) = 0 and then Counted (59.9) = 59 and then Counted (600.0) = 600
           and then Counted (600.5) = 0, "gaps");
   --  Time by day and by book.
   Add (L, A, D0 - 1, 120);
   Add (L, A, D0, 300);
   Add (L, B, D0, 60);
   Add (L, B, D0 - 3, 30);
   Add (L, B, D0 - 3, 0);
   Assert (L.Dirty, "dirty");
   Assert (Between (L, D0, D0) = 360 and then Between (L, D0 - 6, D0) = 510 and then Total (L) = 510
           and then Between (L, D0 + 1, D0 + 9) = 0, "between" & Between (L, D0 - 6, D0)'Image);
   Assert (Book (L, A).Seconds = 420 and then Book (L, A).Last = D0 and then Book (L, B).Last = D0
           and then Book (L, [1 .. 64 => 'c']).Seconds = 0 and then Book (L, A).Finished = No_Day, "books");
   Assert (Streak (L, D0) = 2 and then Streak (L, D0 + 1) = 2 and then Streak (L, D0 + 2) = 0
           and then Streak (L, D0 - 2) = 1 and then Streak (L, D0 - 3) = 1 and then Streak (L, D0 - 5) = 0, "streak");
   --  A day holds no more than a day.
   Add (L, A, D0 - 10, 80_000);
   Add (L, A, D0 - 10, 80_000);
   Assert (Between (L, D0 - 10, D0 - 10) = Max_Seconds, "a day's cap");
   --  Finished once, on the first day.
   Finish (L, A, D0 - 1);
   L.Dirty := False;
   Finish (L, A, D0);
   Assert (Book (L, A).Finished = D0 - 1 and then not L.Dirty, "finished once");
   Finish (L, B, Year_Start (D0) - 1);
   Assert (Finished_Between (L, Year_Start (D0), D0) = 1 and then Finished_Between (L, 0, D0) = 2, "finished");
   --  Kept as JSON, and read back the same.
   Assert (Decode (Encode (L), Back) and then Same (L, Back) and then not Back.Dirty, "round trip");
   Assert (Reject ("") and then Reject ("[]") and then Reject ("{""schema"":2,""days"":[],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""2026-13-01"",""seconds"":1}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""2300-01-01"",""seconds"":1}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""2026-02-30"",""seconds"":1}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""26-1-1"",""seconds"":1}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""2026-01-01"",""seconds"":86401}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""2026-01-01"",""seconds"":-1}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""2026-01-01"",""seconds"":1},"
                            & "{""day"":""2026-01-01"",""seconds"":2}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[1],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[],""books"":[{""sha256"":""xyz"",""seconds"":1}]}")
           and then Reject ("{""schema"":1,""days"":[],""books"":[{""sha256"":""abc"",""seconds"":1}]}")
           and then Reject ("{""schema"":1,""days"":[{""day"":""2250-01-01"",""seconds"":1}],""books"":[]}")
           and then Reject ("{""schema"":1,""days"":[],""books"":[{""sha256"":""" & A & """,""seconds"":1},"
                            & "{""sha256"":""" & A & """,""seconds"":1}]}")
           and then Reject ("{""schema"":1,""days"":[],""books"":[{""sha256"":""" & A & """,""seconds"":1,"
                            & """finished"":""soon""}]}"), "rejected files");
   --  Only the latest days and the books read last are kept.
   declare
      Many : Log;
   begin
      for K in 0 .. Keep_Days + 9 loop
         Add (Many, A, K, 1);
      end loop;
      Assert (Natural (Many.Days.Length) = Keep_Days and then Many.Days.First_Key = 10, "days kept");
      for K in 1 .. Max_Books + 1 loop
         declare
            Key : String := [1 .. 64 => '0'];
            Image : constant String := Ada.Strings.Fixed.Trim (K'Image, Ada.Strings.Left);
         begin
            Key (65 - Image'Length .. 64) := Image;
            Add (Many, Key, 1_000 + K, 1);
         end;
      end loop;
      Assert (Natural (Many.Books.Length) = Max_Books and then not Many.Books.Contains (A), "books kept");
   end;
   --  Reading actions: time counts between two of them in one book.
   declare
      use type Ada.Calendar.Time;
      T : Tracker := (Since => Noon (2026, 12, 26), others => <>);
      R : Log;
      Start : constant Ada.Calendar.Time := Noon (2026, 12, 26);
   begin
      Note (T, R, A, 1, 1, 0, Start, False);
      Assert (R.Days.Is_Empty, "opening counts nothing");
      Note (T, R, A, 1, 1, 0, Start + 30.0, False);
      Assert (R.Days.Is_Empty and then T.Since = Start, "no move, no action");
      Note (T, R, A, 1, 2, 0, Start + 45.0, False);
      Assert (Between (R, D0, D0) = 45 and then T.Since = Start + 45.0, "a page turn");
      Note (T, R, A, 1, 2, 40, Start + 50.0, False);
      Assert (Book (R, A).Seconds = 50 and then T.Since = Start + 50.0, "a scroll");
      Note (T, R, A, 2, 1, 0, Start + 60.0, False);
      Assert (Book (R, A).Seconds = 60, "a scroll and a chapter");
      Note (T, R, A, 2, 2, 0, Start + 60.0 + 700.0, False);
      Assert (Book (R, A).Seconds = 60, "a long pause counts nothing");
      Note (T, R, B, 1, 1, 0, Start + 800.0, False);
      Assert (Book (R, A).Seconds = 100 and then Book (R, B).Seconds = 0,
              "another book: the time on the last page counts for the book left");
      Note (T, R, B, 1, 9, 0, Start + 830.0, True);
      Assert (Book (R, B).Finished = No_Day, "its end, under a minute in: not finished");
      Note (T, R, B, 1, 9, 0, Start + 900.0, True);
      Assert (Book (R, B).Finished = No_Day and then Book (R, B).Seconds = 30, "still not");
      Note (T, R, B, 1, 8, 0, Start + 940.0, False);
      Note (T, R, B, 1, 9, 0, Start + 950.0, True);
      Assert (Book (R, B).Seconds = 150 and then Book (R, B).Finished = D0, "finished");
      Stop (T, R, Start + 980.0);
      Assert (Book (R, B).Seconds = 180, "closing: the time on the last page counts");
      Stop (T, R, Start + 990.0);
      Note (T, R, A, 2, 2, 0, Start + 995.0, False);
      Assert (Book (R, B).Seconds = 180 and then Book (R, A).Seconds = 100, "and once only");
      --  Closing another book leaves the reading of A going; closing A
      --  stops it, and the time until the next book counts for none.
      Note (T, R, A, 2, 3, 0, Start + 1_000.0, False);
      Close (T, R, B, Start + 1_010.0);
      Assert (Book (R, A).Seconds = 105 and then Book (R, B).Seconds = 180, "another book closed");
      Close (T, R, A, Start + 1_020.0);
      Assert (Book (R, A).Seconds = 125, "A closed: its last page counts");
      Note (T, R, B, 1, 1, 0, Start + 1_300.0, False);
      Assert (Book (R, A).Seconds = 125 and then Book (R, B).Seconds = 180, "the time after counts for none");
   end;
   --  On disk: absent, written, kept as .bak, recovered from it.
   Assert (Acquire (Store, Root), "lock");
   Assert (Load (Store, Back) and then Back.Days.Is_Empty, "none yet");
   Assert (Save (Store, L) and then not L.Dirty and then Hostkit.Fs.Entry_Is_Absent (Path & ".bak"), "first save");
   Assert (Load (Store, Back) and then Same (L, Back), "load");
   Assert (Save (Store, L) and then Hostkit.Fs.Entry_Is_Absent (Path & ".bak"), "unchanged: not written");
   Add (L, B, D0, 5);
   Assert (Save (Store, L) and then not Hostkit.Fs.Entry_Is_Absent (Path & ".bak"), "the file before kept");
   Assert (Write (Path, "{broken", True), "damage");
   Assert (Load (Store, Back) and then Back.Dirty and then Between (Back, D0, D0) = 360, "recovered from .bak");
   declare
      Found : Ada.Directories.Search_Type;
   begin
      Ada.Directories.Start_Search (Found, Root, "statistics.json.broken-*");
      Assert (Ada.Directories.More_Entries (Found), "the damaged file set aside");
      Ada.Directories.End_Search (Found);
   end;
   Assert (Write (Path & ".bak", "{broken", True) and then Write (Path, "{broken", True), "damage both");
   Assert (not Load (Store, Back) and then Back.Days.Is_Empty, "unreadable");
   Ada.Directories.Delete_File (Path & ".bak");
   Ada.Directories.Delete_File (Path);
   Assert (Load (Store, Back) and then Back.Days.Is_Empty, "absent again");
   Assert (not Acquire (Store, ""), "release");
   L.Dirty := True;
   Assert (not Save (Store, L) and then not Load (Store, Back), "no folder");
   --  Shown in the information panel.
   declare
      File : constant String := "obj/stats.epub";
      Font : Textrender.Renderer;
      S : aliased Session;
      V : View;
      Frame : Guikit.Vulkan.Submission_Batch;
      Today : constant Day := Day_Of (Ada.Calendar.Clock);
      function Shown (Name : String) return Boolean is
        (for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Static_Text and then N.Name = Name);
   begin
      Assert (Initialize (Font), "font");
      Fixtures.Write (File, Fixtures.Build);
      Open (S, File, Font, 600, 800);
      Assert (S.Status = OK, "open");
      V.Width := 1000;
      V.Height := 900;
      V.Panel := True;
      V.Info := True;
      Add (V.Stats, Books.Storage.Key (S.Pub.ID), Today, 125 * 60);
      Add (V.Stats, A, Today - 1, 600);
      Finish (V.Stats, Books.Storage.Key (S.Pub.ID), Today);
      Books.Localization.Select_Language (Books.Localization.English);
      Draw (S'Access, V, Font, Frame);
      Assert (Shown ("This book: 2 h 5 min") and then Shown ("Finished on " & Image (Today))
              and then Shown ("Today: 2 h 5 min") and then Shown ("Last 7 days: 2 h 15 min")
              and then Shown ("In all: 2 h 15 min") and then Shown ("2 days in a row")
              and then Shown ("1 book finished this year, 1 in all"), "statistics shown");
      --  The last 30 days and the months, given room.
      V.Height := 1400;
      Draw (S'Access, V, Font, Frame);
      Assert (Shown ("The last 30 days")
              and then Shown ("2 days read, the most 2 h 5 min on " & Image (Today)) and then Shown ("By month"),
              "the history");
      Assert ((if Image (Today - 1) (1 .. 7) = Image (Today) (1 .. 7)
               then Shown (Image (Today) (1 .. 7) & ": 2 h 15 min")
               else Shown (Image (Today) (1 .. 7) & ": 2 h 5 min")
                 and then Shown (Image (Today - 1) (1 .. 7) & ": 10 min")), "by month");
      declare
         Old : constant Log := V.Stats;
      begin
         V.Stats := (others => <>);
         Add (V.Stats, A, Today - 40, 600);
         Draw (S'Access, V, Font, Frame);
         Assert (Shown ("Nothing read in the last 30 days.") and then Shown ("By month"), "an older month only");
         V.Stats := (others => <>);
         Draw (S'Access, V, Font, Frame);
         Assert (not Shown ("By month"), "no months");
         V.Stats := Old;
      end;
      V.Height := 900;
      V.Stats := (others => <>);
      Add (V.Stats, A, Today, 30);
      Books.Localization.Select_Language (Books.Localization.German);
      Draw (S'Access, V, Font, Frame);
      Books.Localization.Select_Language (Books.Localization.English);
      Assert (not (for some N of V.Access_Tree => Ada.Strings.Fixed.Index (To_String (N.Name), "Beendet") > 0),
              "not finished: no date");
      Assert (Shown ("Dieses Buch: 0 Min.") and then Shown ("Heute: 0 Min.") and then Shown ("1 Tag in Folge")
              and then Shown ("0 B" & Character'Val (16#C3#) & Character'Val (16#BC#)
                              & "cher dieses Jahr beendet, 0 insgesamt"), "in German, singular");
      --  The book's metadata: its main title, subtitle, series, people
      --  with their roles in the reader's language, publisher, day, ISBN,
      --  subjects and its description in words over several lines.
      declare
         Rich : constant String := Ada.Strings.Fixed.Replace_Slice
           (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "<dc:title>"),
            Ada.Strings.Fixed.Index (Fixtures.OPF, "</dc:title>") + 10,
            "<dc:title id='m'>Main Title</dc:title><meta refines='#m' property='title-type'>main</meta>"
            & "<dc:title id='u'>The Subtitle</dc:title><meta refines='#u' property='title-type'>subtitle</meta>"
            & "<meta property='belongs-to-collection' id='s'>The Series</meta>"
            & "<meta refines='#s' property='group-position'>3</meta>"
            & "<dc:creator>The Writer</dc:creator><dc:contributor id='e'>An Editor</dc:contributor>"
            & "<meta refines='#e' property='role'>edt</meta><dc:publisher>Pub</dc:publisher>"
            & "<dc:date>2020-05-17T10:00:00Z</dc:date><dc:identifier>urn:isbn:9780000000002</dc:identifier>"
            & "<dc:subject>One</dc:subject><dc:subject>Two</dc:subject>"
            & "<dc:description>" & Ada.Strings.Fixed."*" (30, "word ") & "end</dc:description>");
         Description : constant String := Ada.Strings.Fixed."*" (30, "word ") & "end";
      begin
         Fixtures.Write (File, Fixtures.Build (Package_XML => Rich));
         Open (S, File, Font, 600, 800);
         Assert (S.Status = OK, "a book with metadata");
         V.Height := 1400;
         Draw (S'Access, V, Font, Frame);
         Assert (Shown ("Main Title") and then Shown ("The Subtitle") and then Shown ("The Series, book 3")
                 and then Shown ("The Writer") and then Shown ("An Editor (editor)") and then Shown ("Pub")
                 and then Shown ("2020-05-17") and then Shown ("ISBN 9780000000002") and then Shown ("One, Two")
                 and then Shown (Description), "the metadata shown");
         Books.Localization.Select_Language (Books.Localization.German);
         Draw (S'Access, V, Font, Frame);
         Books.Localization.Select_Language (Books.Localization.English);
         Assert (Shown ("An Editor (Herausgabe)") and then Shown ("The Series, Band 3"), "in German");
         --  The long description takes lines of its own: what follows it is
         --  drawn lower than after a one-word one.
         declare
            function Top (Name : String) return Integer is
            begin
               for N of V.Access_Tree loop
                  if N.Name = Name then
                     return N.Y;
                  end if;
               end loop;
               return -1;
            end Top;
            Long_Top : constant Integer := Top ("EPUB 3.0");
            Short : constant String := Ada.Strings.Fixed.Replace_Slice
              (Rich, Ada.Strings.Fixed.Index (Rich, "<dc:description>"),
               Ada.Strings.Fixed.Index (Rich, "</dc:description>") + 16, "<dc:description>end</dc:description>");
         begin
            Fixtures.Write (File, Fixtures.Build (Package_XML => Short));
            Open (S, File, Font, 600, 800);
            Draw (S'Access, V, Font, Frame);
            Assert (Long_Top > 0 and then Top ("EPUB 3.0") > 0 and then Long_Top - Top ("EPUB 3.0") >= 40,
                    "the description on several lines" & Long_Top'Image & Integer'Image (Top ("EPUB 3.0")));
         end;
         Fixtures.Write (File, Fixtures.Build);
         Open (S, File, Font, 600, 800);
         V.Height := 900;
      end;
      --  Rows that do not fit are left out.
      V.Height := 420;
      Draw (S'Access, V, Font, Frame);
      Assert (Shown ("Today: 0 min") and then not Shown ("In all: 0 min"), "cut off at the bottom");
      V.Height := 900;
      --  The book's end: the last page of its last linear chapter.
      declare
         Long : Unbounded_String := To_Unbounded_String ("<html xmlns='http://www.w3.org/1999/xhtml'><body>");
      begin
         for K in 1 .. 120 loop
            Append (Long, "<p>Some words to fill the pages of this chapter.</p>");
         end loop;
         Fixtures.Write (File, Fixtures.Build (Chapter_XML => To_String (Long) & "</body></html>"));
         Open (S, File, Font, 300, 300);
         Assert (S.Status = OK and then S.Flow.Pages > 2, "pages" & S.Flow.Pages'Image);
         Assert (not At_Book_End (S) and then not At_Book_End (S, 2), "not at the start");
         Execute (S, Font, Last);
         Assert (At_Book_End (S), "at the end");
         Execute (S, Font, Previous);
         Assert (S.Page = S.Flow.Pages - 1 and then not At_Book_End (S) and then At_Book_End (S, 2),
                 "a spread ending at the end" & S.Page'Image & S.Flow.Pages'Image);
         --  The same chapter before a second one: not the book's end.
         Fixtures.Write (File, Fixtures.Build
           (Package_XML => Ada.Strings.Fixed.Replace_Slice
              (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>"),
               Ada.Strings.Fixed.Index (Fixtures.OPF, "</spine>") + 7,
               "<item id='t' href='two.xhtml' media-type='application/xhtml+xml'/></manifest>"
               & "<spine><itemref idref='c'/><itemref idref='t'/></spine>"),
            Chapter_XML => To_String (Long) & "</body></html>",
            Extra => Fixtures.File ("two.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>End.</p>"
                                    & "</body></html>")));
         Open (S, File, Font, 300, 300);
         Assert (S.Status = OK, "two chapters");
         Execute (S, Font, Last);
         Assert (Natural (S.Doc.Occurrence) = 1 and then S.Page = S.Flow.Pages and then not At_Book_End (S),
                 "a chapter's end before another");
      end;
   end;
end Test_Statistics;
