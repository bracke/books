with Ada.Calendar;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Dictionaries; use Books.Dictionaries;
with Books.Errors; use Books.Errors;
with Books.Localization;
with Books.Lookups;
with Books.Online;
with Books.Reader;
with Books.Rendering;
with Guikit.Draw;
with Guikit.Vulkan;
with Textrender;
with Zlib;
with Fixtures;

--  Looking a word up: StarDict dictionaries (plain, dictzip and gzip
--  bodies), the text taken from markup and selections, the answers from
--  Wiktionary and Wikipedia, the worker, and the box over the page.
procedure Test_Lookups is
   use type Books.Lookups.State, Books.Online.Outcome, Books.Online.Site, Guikit.Draw.Accessibility_Role;
   Root : constant String := "obj/dicts";
   LF : constant Character := ASCII.LF;
   NUL : constant Character := ASCII.NUL;

   function Bytes (S : String) return Zlib.Byte_Array is
   begin
      return R : Zlib.Byte_Array (0 .. S'Length - 1) do
         for I in R'Range loop
            R (I) := Character'Pos (S (S'First + I));
         end loop;
      end return;
   end Bytes;
   function Text (B : Zlib.Byte_Array) return String is
   begin
      return R : String (1 .. B'Length) do
         for I in R'Range loop
            R (I) := Character'Val (B (B'First + I - 1));
         end loop;
      end return;
   end Text;
   procedure Put (Path, Data : String) is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Path));
      Create (F, Out_File, Path);
      String'Write (Stream (F), Data);
      Close (F);
   end Put;
   function BE (Value, Width : Natural) return String is
      R : String (1 .. Width);
      V : Natural := Value;
   begin
      for I in reverse R'Range loop
         R (I) := Character'Val (V mod 256);
         V := V / 256;
      end loop;
      return R;
   end BE;
   function LE (Value : Natural) return String is (Character'Val (Value mod 256) & Character'Val (Value / 256));
   function U (Code : Natural) return String is [1 => Character'Val (Code)];
   Ueber : constant String := U (16#C3#) & U (16#BC#) & "ber";
   Ueber_Capital : constant String := U (16#C3#) & U (16#9C#) & "ber";

   --  A dictionary's word list and body from its entries, in order.
   type Entry_Item is record
      Word, Data : Unbounded_String;
   end record;
   type Entry_List is array (Positive range <>) of Entry_Item;
   function E (Word, Data : String) return Entry_Item is (To_Unbounded_String (Word), To_Unbounded_String (Data));
   procedure Build (Items : Entry_List; Width : Positive; Index, Dict : out Unbounded_String) is
   begin
      Index := Null_Unbounded_String;
      Dict := Null_Unbounded_String;
      for It of Items loop
         Append (Index, It.Word & NUL & BE (Length (Dict), Width) & BE (Length (It.Data), 4));
         Append (Dict, It.Data);
      end loop;
   end Build;
   function Ifo (Name, Extra : String) return String is
     ("StarDict's dict ifo file" & LF & "version=2.4.2" & LF & "wordcount=3" & LF & "idxfilesize=1" & LF
      & "bookname=" & Name & ASCII.CR & LF & Extra);
   function Raw (Data : String) return String is
      Status : Zlib.Status_Code;
      Z : constant String := Text (Zlib.Deflate (Bytes (Data), Zlib.Stored, Status));
   begin
      return Z (Z'First + 2 .. Z'Last - 4);
   end Raw;

   Shelf : Books.Dictionaries.Shelf;
   Folders : Folder_Lists.Vector;
   Held_1, Held_2 : Long_Long_Integer;

   --  A fake web: answers by address, and what was asked.
   Asked : Unbounded_String;
   Wiki_Status, Pedia_Status : Books.Online.Outcome := Books.Online.Missing;
   Wiki_Body, Pedia_Body : Unbounded_String;
   Raise_It, Slow : Boolean := False;
   procedure Fake (Address : String; Body_Text : out Unbounded_String; Result : out Books.Online.Outcome) is
   begin
      Append (Asked, Address & LF);
      if Slow then
         delay 0.3;
      end if;
      if Raise_It then
         raise Program_Error;
      elsif Ada.Strings.Fixed.Index (Address, "wiktionary") > 0 then
         Result := Wiki_Status;
         Body_Text := Wiki_Body;
      else
         Result := Pedia_Status;
         Body_Text := Pedia_Body;
      end if;
   end Fake;

   function Wait return Books.Lookups.Answer is
      use type Ada.Calendar.Time;
      Until_Time : constant Ada.Calendar.Time := Ada.Calendar.Clock + 20.0;
      Got : Books.Lookups.Answer;
   begin
      while Ada.Calendar.Clock < Until_Time loop
         if Books.Lookups.Take (Got) then
            return Got;
         end if;
         delay 0.01;
      end loop;
      raise Program_Error with "no answer";
   end Wait;

   Wiktionary_JSON : constant String :=
     "{""de"":[{""partOfSpeech"":""Noun"",""language"":""German"",""definitions"":[{""definition"":""house""}," &
     "{""definition"":""home""}]},{""partOfSpeech"":""Verb"",""definitions"":[{""definition"":""to dwell""}]}]," &
     """en"":[{""partOfSpeech"":""Noun"",""language"":""English"",""definitions"":[{""definition"":" &
     """<a href='x'>A surname</a>""},{""definition"":""""}]}]}";
begin
   --  Words from markup and selections, and StarDict's word order.
   Assert (Plain_Text ("<p>One</p><p>Two&#33; &#x41;&lt;</p>  a   b") = "One" & LF & "Two! A<" & LF & "a b",
           "markup: " & Plain_Text ("<p>One</p><p>Two&#33; &#x41;&lt;</p>  a   b"));
   Assert (Plain_Text ("x &foo; &amp &gt;&quot;&apos;&nbsp;y<br/>z<i>w") = "x &foo; &amp >""' y" & LF & "zw",
           "entities: " & Plain_Text ("x &foo; &amp &gt;&quot;&apos;&nbsp;y<br/>z<i>w"));
   Assert (Plain_Text ("&#xZZ; &#; &#9999999; &#x10FFFF;" & "<li>a</li><b") = "&#xZZ; &#; &#9999999; "
           & U (16#F4#) & U (16#8F#) & U (16#BF#) & U (16#BF#) & LF & "a",
           "bad entities: " & Plain_Text ("&#xZZ; &#; &#9999999; &#x10FFFF;" & "<li>a</li><b"));
   Assert (Plain_Text ("&#0;") = "?" and then Plain_Text ("") = "" and then Plain_Text ("  a") = "a",
           "no character, no space first");
   Assert (Word_Of ("  " & U (16#E2#) & U (16#80#) & U (16#9C#) & "Haus," & U (16#E2#) & U (16#80#) & U (16#9D#)
                    & " ") = "Haus", "quotation marks");
   Assert (Word_Of ("(foo" & LF & "bar.)") = "foo bar" and then Word_Of ("...!") = "" and then Word_Of ("") = "",
           "a phrase, nothing");
   Assert (Word_Of (U (16#C2#) & U (16#AB#) & "Wort" & U (16#C2#) & U (16#BB#)) = "Wort", "guillemets");
   Assert (Word_Of ([1 .. 150 => 'a']) = [1 .. 100 => 'a'], "cut at 100 bytes");
   --  A letter whose last byte is A0, as a in citta with a grave accent,
   --  is kept whole; a no-break space around a word is taken off.
   Assert (Word_Of ("citt" & U (16#C3#) & U (16#A0#)) = "citt" & U (16#C3#) & U (16#A0#), "a letter ending in A0");
   Assert (Word_Of (U (16#C2#) & U (16#A0#) & "Wort" & U (16#C2#) & U (16#A0#)) = "Wort", "no-break spaces");
   Assert (Word_Of ([1 .. 99 => 'a'] & Ueber) = [1 .. 99 => 'a'], "cut at a whole character");
   Assert (Compare ("Haus", "haus") < 0 and then Compare ("apple", "Banana") < 0 and then Compare ("b", "B") > 0
           and then Compare ("ab", "a") > 0 and then Compare ("B", "a") > 0 and then Compare ("a", "a") = 0
           and then Compare ("z", Ueber) < 0,
           "order");

   --  Three dictionaries and three that are not.
   if Ada.Directories.Exists (Root) then
      Ada.Directories.Delete_Tree (Root);
   end if;
   declare
      Index, Dict : Unbounded_String;
   begin
      --  Plain text, a type sequence, 32-bit offsets.
      Build ([E ("apple", "A fruit."), E ("Haus", "A surname"), E ("haus", "house"), E ("ZEBRA", "1"),
              E ("ZEbra", "2"), E ("Zebra", "3"), E ("zebra", "Striped."), E (Ueber, "over"),
              E (Ueber & U (16#C3#) & U (16#84#), "over A")], 4, Index, Dict);
      Put (Root & "/a_plain/plain.ifo", Ifo ("Plain", "sametypesequence=m" & LF));
      Put (Root & "/a_plain/plain.idx", To_String (Index));
      Put (Root & "/a_plain/plain.dict", To_String (Dict));
      Put (Root & "/a_plain/plain.txt", Ifo ("Copy", ""));
      --  Synonyms: dwelling and home stand for haus, the third word; one
      --  points past the list.
      --  zz8 the number just past the last word, then haus; after an empty word the
      --  list is broken, the rest unread.
      Put (Root & "/a_plain/plain.syn", "dwelling" & NUL & BE (2, 4) & "home" & NUL & BE (2, 4) & "zz8" & NUL
           & BE (9, 4) & "zz8" & NUL & BE (2, 4) & "zz9" & NUL & BE (99, 4) & NUL & BE (2, 4) & "zzz" & NUL
           & BE (2, 4));
      --  Dictzip, fields with their own types, 64-bit offsets; the entry
      --  crosses chunks, the second chunk ends without a final block.
      declare
         Field : constant String := "h<b>Apfel</b><br>fruit &amp; tree" & NUL & "tapl" & NUL & "W" & BE (3, 4)
           & "abc" & "mmore" & NUL;
         Data : constant String := [1 .. 20 => 'X'] & Field;
         Chunk : constant := 16;
         Packed : Unbounded_String;
         Sizes : Unbounded_String;
         Count : Natural := 0;
         I : Positive := 1;
      begin
         Build ([E ("apple", Field)], 8, Index, Dict);
         --  The entry starts after twenty other bytes, in the second chunk.
         Index := To_Unbounded_String ("apple" & NUL & BE (20, 8) & BE (Field'Length, 4));
         while I <= Data'Last loop
            declare
               Part : constant String := Data (I .. Natural'Min (Data'Last, I + Chunk - 1));
               Z : constant String :=
                 (if Count = 1 then U (0) & LE (Part'Length) & LE (65_535 - Part'Length) & Part else Raw (Part));
            begin
               Append (Packed, Z);
               Append (Sizes, LE (Z'Length));
               Count := Count + 1;
               I := I + Chunk;
            end;
         end loop;
         declare
            Sub : constant String := "RA" & LE (6 + 2 * Count) & LE (1) & LE (Chunk) & LE (Count) & To_String (Sizes);
         begin
            Put (Root & "/b_zip/zip.ifo", Ifo ("Zipped", "idxoffsetbits=64" & LF));
            Put (Root & "/b_zip/zip.idx", To_String (Index));
            Put (Root & "/b_zip/zip.dict.dz", U (16#1F#) & U (16#8B#) & U (8) & U (4 + 8 + 16 + 2) & BE (0, 4)
                 & U (0) & U (3) & LE (Sub'Length) & Sub & "name" & NUL & "comment" & NUL & "cr"
                 & To_String (Packed));
         end;
      end;
      --  A gzip body and word list without chunks, Pango markup.
      Build ([E ("apple", "<span foreground='red'>Pomme</span>")], 4, Index, Dict);
      declare
         Status : Zlib.Status_Code;
      begin
         Put (Root & "/c_gz/gz.ifo", Ifo ("", "sametypesequence=g" & LF));
         Put (Root & "/c_gz/gz.idx.gz", Text (Zlib.GZip (Bytes (To_String (Index)), Zlib.Stored, Status)));
         Put (Root & "/c_gz/gz.dict.dz", Text (Zlib.GZip (Bytes (To_String (Dict)), Zlib.Stored, Status)));
      end;
      Put (Root & "/d_bad/bad.ifo", "Not a dictionary");
      Put (Root & "/d_bad/empty.ifo", "StarDict's dict ifo file" & LF & "wordcount=0" & LF);
      Put (Root & "/d_bad/lost.ifo", Ifo ("Lost", ""));
      Put (Root & "/d_bad/lost.idx", "x");
      --  A broken dictzip, and a word list that is not one.
      Put (Root & "/e_broken/dz.ifo", Ifo ("Broken zip", ""));
      Put (Root & "/e_broken/dz.idx", "apple" & NUL & BE (0, 4) & BE (4, 4));
      Put (Root & "/e_broken/dz.dict.dz", "not gzip at all");
      Put (Root & "/e_broken/list.ifo", Ifo ("Broken list", ""));
      Put (Root & "/e_broken/list.idx", NUL & "abc");
      Put (Root & "/e_broken/list.dict", "abcd");
   end;
   Folders.Append (Root);
   Folders.Append (Root & "/missing");
   Scan (Shelf, Folders);
   Assert (Count (Shelf) = 5 and then Name (Shelf, 1) = "Plain" and then Name (Shelf, 2) = "Zipped"
           and then Name (Shelf, 3) = "gz", "dictionaries found:" & Count (Shelf)'Image);
   Assert (Look_Up (Shelf, "Haus") = "Plain" & LF & "A surname" & LF & "haus" & LF & "house",
           "exactly first: " & Look_Up (Shelf, "Haus"));
   Assert (Look_Up (Shelf, Ueber_Capital) = "Plain" & LF & "over", "the first letter in lower case");
   Assert (Look_Up (Shelf, "apple") = "Plain" & LF & "A fruit." & LF & LF & "Zipped" & LF & "Apfel" & LF
           & "fruit & tree" & LF & "[apl]" & LF & "more" & LF & LF & "gz" & LF & "Pomme",
           "three dictionaries: " & Look_Up (Shelf, "apple"));
   Assert (Look_Up (Shelf, "zEbRa") = "Plain" & LF & "ZEBRA" & LF & "1" & LF & "ZEbra" & LF & "2" & LF & "Zebra"
           & LF & "3", "other cases, at most three: " & Look_Up (Shelf, "zEbRa"));
   Assert (Look_Up (Shelf, Ueber_Capital & U (16#C3#) & U (16#84#)) = "Plain" & LF & "over A",
           "only the first letter in lower case");
   Assert (Look_Up (Shelf, "Dwelling") = "Plain" & LF & "haus" & LF & "house",
           "a synonym: " & Look_Up (Shelf, "Dwelling"));
   Assert (Look_Up (Shelf, "zz9") = "", "a synonym of nothing");
   Assert (Look_Up (Shelf, "zz8") = "Plain" & LF & "haus" & LF & "house", "one past the list skipped: "
           & Look_Up (Shelf, "zz8"));
   Assert (Look_Up (Shelf, "zzz") = "", "a synonym after an empty word");
   Assert (Look_Up (Shelf, "none") = "" and then Look_Up (Shelf, "") = "", "nothing");
   Assert (Look_Up (Shelf, "a") = "" and then Look_Up (Shelf, "zz") = "", "beyond the ends");
   Assert (Default_Folders.First_Element = Books.Dictionaries.Folder and then Folder /= "", "where to look");
   --  Dictionaries that would keep more than is left are not used; a new
   --  scan starts counting again.
   Assert (Held (Shelf, 1) > 0 and then Held (Shelf, 3) >= 30, "kept:" & Held (Shelf, 1)'Image & Held (Shelf, 3)'Image);
   Held_1 := Long_Long_Integer (Held (Shelf, 1));
   Held_2 := Long_Long_Integer (Held (Shelf, 2));
   Max_Loaded := Held_1 + Held_2 / 2;
   Scan (Shelf, Folders);
   Assert (Held (Shelf, 1) = 0, "nothing kept before a lookup");
   Assert (Look_Up (Shelf, "apple") = "Plain" & LF & "A fruit.", "the first alone: " & Look_Up (Shelf, "apple"));
   Assert (Held (Shelf, 2) = 0, "a dictionary left unused keeps nothing");
   Scan (Shelf, Folders);
   Assert (Look_Up (Shelf, "apple") = "Plain" & LF & "A fruit.", "scanned again: " & Look_Up (Shelf, "apple"));
   --  A compressed word list inflating to more than is left.
   Max_Loaded := Held_1 + Held_2 + 10;
   Scan (Shelf, Folders);
   Assert (Look_Up (Shelf, "apple") = "Plain" & LF & "A fruit." & LF & LF & "Zipped" & LF & "Apfel" & LF
           & "fruit & tree" & LF & "[apl]" & LF & "more", "no room for the inflated list: " & Look_Up (Shelf, "apple"));
   Max_Loaded := Default_Loaded;
   Scan (Shelf, Folder_Lists.Empty_Vector);
   Assert (Count (Shelf) = 0, "forgotten");

   --  A large dictionary, read from disk: more than a block of word list,
   --  equal words across samples, synonyms far down the list, a word too
   --  long, and a gzip body inflated far into it.
   declare
      Big : constant String := Root & "/big";
      Index, Dict, Syn : Unbounded_String;
      Count_Words : constant := 40_000;
      function Key (N : Natural) return String is
         Image : constant String := Natural'Image (100_000 + N);
      begin
         --  23 bytes: with its offset and size an entry is 32 bytes, so an
         --  entry ends just where the first block does.
         return "w" & Image (Image'First + 1 .. Image'Last) & [1 .. 16 => 'p'];
      end Key;
      Padding : constant String := [1 .. 2_000_000 => 'x'];
      Status : Zlib.Status_Code;
      Signed : Unbounded_String;
      Saved : constant Folder_Lists.Vector := Folders;
   begin
      Append (Dict, Padding);
      for N in 0 .. Count_Words - 1 loop
         --  Entries 30 to 35 (from 0) have one word, across the second
         --  sample.
         declare
            W : constant String := Key (if N in 30 .. 35 then 30 else N);
            Data : constant String := "d" & N'Image;
         begin
            Append (Index, W & NUL & BE (Length (Dict), 4) & BE (Data'Length, 4));
            Append (Dict, Data);
         end;
      end loop;
      --  After the last, one whose entry runs past the body's end; then
      --  a word longer than any allowed: it and those after it are not read.
      Append (Index, Key (Count_Words) & NUL & BE (Length (Dict) - 2, 4) & BE (10, 4));
      Append (Index, [1 .. Max_Word + 10 => 'z'] & NUL & BE (0, 4) & BE (1, 4) & "zzzzz" & NUL & BE (0, 4)
              & BE (1, 4));
      Syn := To_Unbounded_String ("alias" & NUL & BE (Count_Words - 2, 4) & "alias2" & NUL & BE (63, 4));
      Put (Big & "/big.ifo", Ifo ("Big", "sametypesequence=m" & LF));
      Put (Big & "/big.idx", To_String (Index));
      Put (Big & "/big.syn", To_String (Syn));
      Put (Big & "/big.dict.dz", Text (Zlib.GZip (Bytes (To_String (Dict)), Zlib.Stored, Status)));
      Folders.Clear;
      Folders.Append (Big);
      Signed := To_Unbounded_String (Signature (Folders));
      Scan (Shelf, Folders);
      Assert (Count (Shelf) = 1, "one big");
      Assert (Look_Up (Shelf, Key (0)) = "Big" & LF & "d 0", "the first: " & Look_Up (Shelf, Key (0)));
      Assert (Look_Up (Shelf, Key (Count_Words - 1)) = "Big" & LF & "d" & Natural'Image (Count_Words - 1),
              "the last, past a block: " & Look_Up (Shelf, Key (Count_Words - 1)));
      Assert (Look_Up (Shelf, Key (32_767)) = "Big" & LF & "d 32767" and then Look_Up (Shelf, Key (32_768)) = "Big"
              & LF & "d 32768", "the entries either side of the block's end");
      Assert (Look_Up (Shelf, "alias2") = "Big" & LF & Key (63) & LF & "d 63", "a synonym for a sampled entry: "
              & Look_Up (Shelf, "alias2"));
      Assert (Look_Up (Shelf, Key (Count_Words)) = "", "an entry past the body's end");
      Assert (Look_Up (Shelf, Key (64)) = "Big" & LF & "d 64" and then Look_Up (Shelf, Key (63)) = "Big" & LF & "d 63",
              "a sample, and the one before it");
      declare
         Before : constant Natural := Gzip_Passes;
         Found : constant String := Look_Up (Shelf, Key (30));
      begin
         Assert (Found = "Big" & LF & "d 30" & LF & "d 31" & LF & "d 32",
                 "equal words across samples, three: " & Found);
         Assert (Gzip_Passes = Before + 1, "the body inflated once for all three:" & Gzip_Passes'Image);
         Assert (Look_Up (Shelf, Key (30)) = Found and then Gzip_Passes = Before + 2,
                 "and once again for the next lookup, nothing kept between");
      end;
      Assert (Look_Up (Shelf, "alias") = "Big" & LF & Key (Count_Words - 2) & LF & "d"
              & Natural'Image (Count_Words - 2),
              "a synonym far down: " & Look_Up (Shelf, "alias"));
      Assert (Look_Up (Shelf, "zzzzz") = "", "after a word too long");
      Assert (Held (Shelf, 1) < Natural (Ada.Directories.Size (Big & "/big.idx")) / 10,
              "a little kept:" & Held (Shelf, 1)'Image);
      --  What the folders hold, changed by a new dictionary.
      Assert (Signature (Folders) = To_String (Signed), "unchanged");
      delay 0.01;
      Put (Big & "/more/more.ifo", Ifo ("More", ""));
      Assert (Signature (Folders) /= To_String (Signed), "a new dictionary changes it");
      Signed := To_Unbounded_String (Signature (Folders));
      Ada.Directories.Rename (Big & "/more/more.ifo", Big & "/more/most.ifo");
      Assert (Signature (Folders) /= To_String (Signed), "and one renamed");
      --  A word list, synonyms or body replaced, the .ifo as it was.
      for Part of Folder_Lists.Vector'["big.idx", "big.syn", "big.dict.dz"] loop
         Signed := To_Unbounded_String (Signature (Folders));
         Put (Big & "/" & Part, "replaced " & Part);
         Assert (Signature (Folders) /= To_String (Signed), "its " & Part & " replaced");
      end loop;
      Assert (Signature (Folder_Lists.Empty_Vector) = "", "no folders");
      Ada.Directories.Delete_Tree (Big);
      Folders := Saved;
   end;

   --  The web, offline.
   Assert (Books.Online.Language_Of ("de-AT") = "de" and then Books.Online.Language_Of ("") = "en"
           and then Books.Online.Language_Of ("x") = "en" and then Books.Online.Language_Of ("d1") = "en"
           and then Books.Online.Language_Of ("FR") = "fr", "languages");
   Assert (Books.Online.Title ("Haus am See") = "Haus_am_See" and then Books.Online.Title (Ueber) = "%C3%BCber",
           "titles");
   Assert (Books.Online.Wikipedia_Address ("Haus", "de-DE") = "https://de.wikipedia.org/api/rest_v1/page/summary/Haus"
           and then Books.Online.Wiktionary_Address ("a b")
             = "https://en.wiktionary.org/api/rest_v1/page/definition/a_b", "addresses");
   Assert (Books.Online.Definitions (Wiktionary_JSON, "de") = "Noun (German)" & LF & "1. house" & LF & "2. home"
           & LF & LF & "Verb" & LF & "1. to dwell", "German: " & Books.Online.Definitions (Wiktionary_JSON, "de"));
   Assert (Books.Online.Definitions (Wiktionary_JSON, "fr") = "Noun (English)" & LF & "1. A surname",
           "else English: " & Books.Online.Definitions (Wiktionary_JSON, "fr"));
   Assert (Books.Online.Definitions ("{""other"":[{""definitions"":[{""definition"":""x""}]}]}", "fr") = LF & "1. x",
           "else the first");
   declare
      Many : Unbounded_String := To_Unbounded_String ("{""en"":[{""definitions"":[");
   begin
      for I in 1 .. 9 loop
         Append (Many, (if I > 1 then "," else "") & "{""definition"":""d" & I'Image (2 .. 2) & """}");
      end loop;
      Append (Many, "]},3,{""definitions"":5}]}");
      Assert (Ada.Strings.Fixed.Index (Books.Online.Definitions (To_String (Many), "en"), "8. d8") > 0
              and then Ada.Strings.Fixed.Index (Books.Online.Definitions (To_String (Many), "en"), "d9") = 0,
              "at most eight");
   end;
   Assert (Books.Online.Definitions ("[1]", "en") = "" and then Books.Online.Definitions ("{""en"":3}", "en") = ""
           and then Books.Online.Definitions ("{}", "en") = "" and then Books.Online.Definitions ("{", "en") = "",
           "no definitions");
   Assert (Books.Online.Summary ("{""type"":""standard"",""title"":""Haus"",""extract"":""Ein <b>Haus</b>.""}")
           = "Haus" & LF & "Ein Haus.", "a summary");
   Assert (Books.Online.Summary ("{""type"":""disambiguation"",""title"":""X"",""extract"":""y""}") = ""
           and then Books.Online.Summary ("nope") = "", "no summary");
   declare
      Text : Unbounded_String;
      From : Books.Online.Site;
      Result : Books.Online.Outcome;
   begin
      --  Nothing to reach: an address that is not one, a closed port.
      Books.Online.Fetch ("not an address", Text, Result);
      Assert (Result = Books.Online.Failed and then Length (Text) = 0, "not an address");
      Books.Online.Fetch ("http://127.0.0.1:1/", Text, Result);
      Assert (Result = Books.Online.Failed, "a closed port");
      Books.Online.Fetcher := Fake'Unrestricted_Access;
      Wiki_Status := Books.Online.Found;
      Wiki_Body := To_Unbounded_String (Wiktionary_JSON);
      Books.Online.Look_Up ("Haus", "de", Text, From, Result);
      Assert (Result = Books.Online.Found and then From = Books.Online.Wiktionary
              and then Ada.Strings.Fixed.Index (To_String (Text), "house") > 0
              and then Ada.Strings.Fixed.Index (To_String (Asked), "wikipedia") = 0, "Wiktionary");
      Wiki_Body := To_Unbounded_String ("{}");
      Pedia_Status := Books.Online.Found;
      Pedia_Body := To_Unbounded_String ("{""title"":""Haus"",""extract"":""Ein Haus""}");
      Books.Online.Look_Up ("Haus", "de", Text, From, Result);
      Assert (Result = Books.Online.Found and then From = Books.Online.Wikipedia
              and then To_String (Text) = "Haus" & LF & "Ein Haus", "no definitions there: Wikipedia");
      Wiki_Status := Books.Online.Missing;
      Pedia_Status := Books.Online.Missing;
      Books.Online.Look_Up ("Haus", "de", Text, From, Result);
      Assert (Result = Books.Online.Missing and then Length (Text) = 0, "neither");
      Pedia_Status := Books.Online.Failed;
      Books.Online.Look_Up ("Haus", "de", Text, From, Result);
      Assert (Result = Books.Online.Failed, "Wikipedia unreachable");
      Asked := Null_Unbounded_String;
      Wiki_Status := Books.Online.Failed;
      Books.Online.Look_Up ("Haus", "de", Text, From, Result);
      Assert (Result = Books.Online.Failed and then Ada.Strings.Fixed.Index (To_String (Asked), "wikipedia") = 0,
              "Wiktionary unreachable: nothing more is asked");
   end;

   --  The worker.
   Books.Lookups.Use_Folders (Folders);
   Books.Lookups.Ask ("Haus", "de", Books.Lookups.Local);
   declare
      Got : constant Books.Lookups.Answer := Wait;
   begin
      Assert (Got.Status = Books.Lookups.Found_Local and then Got.Dictionaries = 5 and then Got.Word = "Haus"
              and then Ada.Strings.Fixed.Index (To_String (Got.Text), "house") > 0,
              "found here: " & Got.Status'Image & Got.Dictionaries'Image & " " & To_String (Got.Word & "|" & Got.Text));
   end;
   Books.Lookups.Ask ("zebra", "de", Books.Lookups.Local);
   Books.Lookups.Ask ("nothing", "de", Books.Lookups.Local);
   declare
      Got : constant Books.Lookups.Answer := Wait;
      Again : Books.Lookups.Answer;
   begin
      Assert (Got.Status = Books.Lookups.Missing_Local and then Got.Word = "nothing", "only the last asked");
      delay 0.2;
      Assert (not Books.Lookups.Take (Again) and then Again.Status /= Books.Lookups.Looking, "answered once");
   end;
   --  A dictionary put in a folder while Books runs is found at the next
   --  lookup, and one taken away is no longer used.
   Put (Root & "/f_new/new.ifo", Ifo ("New", "sametypesequence=m" & LF));
   Put (Root & "/f_new/new.idx", "kite" & NUL & BE (0, 4) & BE (4, 4));
   Put (Root & "/f_new/new.dict", "Bird");
   Books.Lookups.Ask ("kite", "de", Books.Lookups.Local);
   declare
      Got : constant Books.Lookups.Answer := Wait;
   begin
      Assert (Got.Status = Books.Lookups.Found_Local and then Got.Dictionaries = 6
              and then To_String (Got.Text) = "New" & LF & "Bird", "a new dictionary: " & To_String (Got.Text));
   end;
   Ada.Directories.Delete_Tree (Root & "/f_new");
   Books.Lookups.Ask ("kite", "de", Books.Lookups.Local);
   declare
      Got : constant Books.Lookups.Answer := Wait;
   begin
      Assert (Got.Status = Books.Lookups.Missing_Local and then Got.Dictionaries = 5, "taken away");
   end;
   Wiki_Status := Books.Online.Found;
   Wiki_Body := To_Unbounded_String (Wiktionary_JSON);
   Books.Lookups.Ask ("Haus", "de", Books.Lookups.Web);
   Assert (Wait.Status = Books.Lookups.Found_Web, "found on the web");
   Slow := True;
   Books.Lookups.Ask ("Haus", "de", Books.Lookups.Web);
   delay 0.1;
   Books.Lookups.Ask ("Zug", "de", Books.Lookups.Web);
   Assert (Wait.Word = "Zug", "a lookup overtaken is never answered");
   Slow := False;
   Wiki_Status := Books.Online.Missing;
   Pedia_Status := Books.Online.Missing;
   Books.Lookups.Ask ("Haus", "de", Books.Lookups.Web);
   Assert (Wait.Status = Books.Lookups.Missing_Web, "not on the web");
   Wiki_Status := Books.Online.Failed;
   Books.Lookups.Ask ("Haus", "de", Books.Lookups.Web);
   Assert (Wait.Status = Books.Lookups.Failed_Web, "the web unreachable");
   Raise_It := True;
   Books.Lookups.Ask ("Haus", "de", Books.Lookups.Web);
   Assert (Wait.Status = Books.Lookups.Failed_Web, "a failure on the way");
   Books.Lookups.Use_Folders (Folder_Lists.Empty_Vector);
   Books.Lookups.Ask ("Haus", "de", Books.Lookups.Local);
   declare
      Got : constant Books.Lookups.Answer := Wait;
   begin
      Assert (Got.Status = Books.Lookups.Missing_Local and then Got.Dictionaries = 0, "no dictionaries");
   end;
   Raise_It := False;
   Books.Online.Fetcher := Books.Online.Fetch'Access;
   for Tries in 1 .. 200 loop
      exit when not Books.Lookups.Busy;
      delay 0.01;
   end loop;
   Assert (not Books.Lookups.Busy, "the worker ends");

   --  The box over the page.
   declare
      use Books.Rendering;
      Font : Textrender.Renderer;
      S : aliased Books.Reader.Session;
      V : View;
      Frame : Guikit.Vulkan.Submission_Batch;
      function Shown return String is
         Result : Unbounded_String;
      begin
         Draw (S'Access, V, Font, Frame);
         for N of V.Access_Tree loop
            if N.Role = Guikit.Draw.Role_Static_Text then
               Append (Result, N.Name & "|");
            end if;
         end loop;
         return To_String (Result);
      end Shown;
      function Has (Part : String) return Boolean is (Ada.Strings.Fixed.Index (Shown, Part) > 0);
   begin
      Assert (Initialize (Font), "font");
      Fixtures.Write ("obj/lookups.epub", Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Ein Haus am See.</p></body></html>"));
      Books.Reader.Open (S, "obj/lookups.epub", Font, 400, 300);
      Assert (S.Status = OK, "opened");
      V.Width := 800;
      V.Height := 600;
      Books.Localization.Select_Language (Books.Localization.English);
      Assert (not Has ("Haus" & LF), "no box");
      V.Lookup := (Word => To_Unbounded_String ("Haus"), Status => Books.Lookups.Found_Local,
                   Text => To_Unbounded_String ("Plain" & LF & "house"), others => <>);
      Assert (Has ("Haus" & LF & "Plain" & LF & "house"), "the box: " & Shown);
      V.Lookup.Status := Books.Lookups.Found_Web;
      V.Lookup.Site := Books.Online.Wikipedia;
      Assert (Has ("Haus" & LF), "from the web");
      V.Lookup.Word := Null_Unbounded_String;
      V.Lookup.Status := Books.Lookups.Missing_Local;
      V.Lookup.Text := Null_Unbounded_String;
      for I in 1 .. 600 loop
         Append (V.Lookup.Text, "xxxx ");
      end loop;
      Assert (Has ("xxxx") and then V.Box_More, "a long text, cut");
      V.Box_Scroll := 10_000;
      Assert (Has ("xxxx") and then not V.Box_More, "scrolled to its end");
      --  Lines, one per row: where each starts is kept as far as laid
      --  out, and a box scrolled back uses what it kept.
      V.Box_Scroll := 0;
      V.Lookup.Text := Null_Unbounded_String;
      for I in 0 .. 2_999 loop
         Append (V.Lookup.Text, (if I = 0 then "" else "" & LF) & "r"
                 & Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Both));
      end loop;
      declare
         Note : constant String := To_String (V.Lookup.Text);
         function Row_Text (K : Positive) return String is
           (Note (V.Box_Rows (K) .. Ada.Strings.Fixed.Index (Note (V.Box_Rows (K) .. Note'Last) & LF, [LF]) - 1));
      begin
         Assert (Has ("r2999") and then V.Box_More and then Natural (V.Box_Rows.Length) < 100,
                 "the first rows laid out:" & V.Box_Rows.Length'Image);
         V.Box_Scroll := 1_000;
         Assert (Has ("r0") and then V.Box_More and then Natural (V.Box_Rows.Length) > 1_000,
                 "laid out down to row 1000:" & V.Box_Rows.Length'Image);
         Assert (Row_Text (1_000) = "r1000" and then Row_Text (1) = "r1", "where: " & Row_Text (1_000));
         V.Box_Scroll := 2_999;
         Assert (Has ("r0") and then not V.Box_More and then Natural (V.Box_Rows.Length) = 2_999
                 and then Row_Text (2_999) = "r2999", "to the end");
         --  Row 1000 said to start where 2999 does: the last line drawn
         --  first, so nothing more below.
         V.Box_Rows (1_000) := V.Box_Rows (2_999);
         V.Box_Scroll := 1_000;
         Assert (Has ("r0") and then not V.Box_More, "the rows kept are used");
         V.Lookup.Text := To_Unbounded_String ("x" & Note);
         V.Box_Scroll := 1;
         Assert (Has ("xr0") and then Natural (V.Box_Rows.Length) < 100, "another text forgets them");
      end;
      V.Box_Scroll := 0;
      V.Lookup.Text := To_Unbounded_String ("short");
      Assert (Has ("short") and then not V.Box_More, "all of it shown");
      declare
         Arrows : constant String := Character'Val (16#E2#) & Character'Val (16#86#) & Character'Val (16#91#)
           & Character'Val (16#E2#) & Character'Val (16#86#) & Character'Val (16#93#) & "   ";
         Ellipsis : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#)
           & "   ";
      begin
         Assert (Box_Hint (False, False, "h") = "h" and then Box_Hint (True, False, "h") = Ellipsis & Arrows & "h"
                 and then Box_Hint (False, True, "h") = Arrows & "h", "the hint: more, and arrows where it scrolls");
      end;
      V.Lookup.Status := Books.Lookups.Idle;
      Assert (not Has ("xxxx"), "closed");
   end;
end Test_Lookups;
