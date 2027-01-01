with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Strings.Wide_Wide_Hash;
with Ada.Wide_Wide_Characters.Handling;
with Books.Files;
with Hostkit.Resources;

package body Books.Hyphenation is
   use Ada.Strings.Unbounded;

   --  A pattern's letters, and the digit before each letter and after the
   --  last ('0' where the pattern has none).
   package Pattern_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Wide_Wide_String, String, Ada.Strings.Wide_Wide_Hash, "=");
   --  An exception's letters, and where it takes a hyphen.
   package Exception_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (Wide_Wide_String, Breaks, Ada.Strings.Wide_Wide_Hash, "=");

   type Table is record
      Patterns : Pattern_Maps.Map;
      Exceptions : Exception_Maps.Map;
      Longest : Natural := 0;  --  The most letters in a pattern.
      Longest_Exception : Natural := 0;  --  The most letters in an exception.
      Left, Right : Positive := 2;  --  The fewest characters before and after a hyphen.
   end record;
   type Table_Access is access constant Table;
   type Writable is access all Table;

   package Table_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (String, Table_Access, Ada.Strings.Hash, "=");

   --  The tables read so far, each kept for the rest of the run. A file that
   --  cannot be read is kept as an empty table, so it is not read again.
   protected Cache is
      function Find (File : String) return Table_Access;
      procedure Store (File : String; Item : in out Table_Access);
      procedure Set (Path : String);
      function Directory return String;
   private
      Tables : Table_Maps.Map;
      Folder : Unbounded_String;
      Chosen : Boolean := False;
   end Cache;

   protected body Cache is
      function Find (File : String) return Table_Access is
        (if Tables.Contains (File) then Tables (File) else null);

      --  Another task may have stored the file meanwhile: Item becomes its.
      procedure Store (File : String; Item : in out Table_Access) is
      begin
         if Tables.Contains (File) then
            Item := Tables (File);
         else
            Tables.Insert (File, Item);
         end if;
      end Store;

      procedure Set (Path : String) is
      begin
         Folder := To_Unbounded_String (Path);
         Chosen := True;
         Tables.Clear;
      end Set;

      function Directory return String is
        (if Chosen then To_String (Folder) else "");
   end Cache;

   Installed : constant String := Hostkit.Resources.Beside_Executable ("share/hyphenation");

   procedure Set_Directory (Path : String) is
   begin
      Cache.Set (Path);
   end Set_Directory;

   function Patterns_For (Language : String) return String is
      Tag : constant String := Ada.Characters.Handling.To_Lower (Language);
      Dash : constant Natural := Ada.Strings.Fixed.Index (Tag, "-");
      Primary : constant String := (if Dash = 0 then Tag else Tag (Tag'First .. Dash - 1));
      function Has (Part : String) return Boolean is (Ada.Strings.Fixed.Index (Tag, Part) /= 0);
   begin
      if Has ("-ethi") or else Primary in "am" | "ti" | "gez" | "tig" | "byn" | "wal" | "sgw" | "har" then
         return "mul-ethi";
      elsif Primary = "en" then
         return (if Has ("-gb") or else Has ("-au") or else Has ("-nz") or else Has ("-ie") or else Has ("-za")
                   or else Has ("-in")
                 then "en-gb" else "en-us");
      elsif Primary = "de" or else Primary = "gsw" then
         return (if Has ("-ch") or else Primary = "gsw" then "de-ch-1901" elsif Has ("1901") then "de-1901"
                 else "de-1996");
      elsif Primary in "nb" | "no" then
         return "nb";
      elsif Primary = "mn" then
         return "mn-cyrl";
      elsif Primary = "la" then
         return (if Has ("-x-classic") then "la-x-classic" elsif Has ("-x-liturgic") then "la-x-liturgic"
                 else "la");
      elsif Primary = "fi" then
         return (if Has ("-x-school") then "fi-x-school" else "fi");
      elsif Primary = "el" then
         return (if Has ("-polyton") then "el-polyton" else "el-monoton");
      elsif Primary = "zh" then
         return (if Has ("-latn") then "zh-latn-pinyin" else "");
      elsif Primary in "sr" | "sh" | "bs" | "cnr" then
         --  Serbo-Croatian in either script; Serbian is written in Cyrillic
         --  unless its tag says Latin.
         return (if Has ("-latn") or else (Primary /= "sr" and then not Has ("-cyrl")) then "sh-latn"
                 elsif Primary = "sr" then "sr-cyrl" else "sh-cyrl");
      elsif Primary in "ku" | "kmr" then
         return "kmr";
      elsif Primary in "nn" | "fr" | "es" | "pt" | "pl" | "it" | "da" | "cy" | "sl" | "lt" | "et" | "eu" | "bg"
                     | "be" | "oc" | "rm" | "tk" | "fur" | "pms"
                     | "as" | "bn" | "gu" | "hi" | "kn" | "ml" | "mr" | "or" | "pa" | "ta" | "te" | "sa"
                     | "cop" | "cu" | "pi" | "af" | "ca" | "eo" | "gl" | "grc" | "hr" | "hsb" | "ia" | "is"
                     | "ka" | "nl" | "ru" | "sv" | "tr" | "uk"
                     | "cs" | "sk" | "hu" | "lv" | "hy" | "id" | "mk" | "ga" | "th" | "ro"
      then
         return Primary;
      else
         return "";
      end if;
   end Patterns_For;

   --  The minima of a pattern file, from its header in hyph-utf8.
   procedure File_Minima (File : String; Left, Right : out Positive) is
   begin
      if File in "as" | "bn" | "gu" | "hi" | "kn" | "ml" | "mr" | "or" | "pa" | "ta" | "te" | "mul-ethi"
               | "cop" | "el-monoton" | "el-polyton" | "grc" | "fi-x-school"
      then
         Left := 1;
         Right := 1;
      elsif File in "cu" | "pi" | "zh-latn-pinyin" | "af" | "ka" | "hy" then
         Left := 1;
         Right := 2;
      elsif File = "sa" then
         Left := 1;
         Right := 3;
      elsif File in "en-us" | "en-gb" | "pt" | "cy" | "et" | "cs" | "sk" | "ga" | "th" then
         Left := 2;
         Right := 3;
      else
         Left := 2;
         Right := 2;
      end if;
   end File_Minima;

   procedure Minima (Language : String; Left, Right : out Positive) is
   begin
      File_Minima (Patterns_For (Language), Left, Right);
   end Minima;

   function Breaks_Words (Language : String) return Boolean is (Patterns_For (Language) = "th");

   --  A file's bytes; "" when it cannot be read.
   function Contents (Path : String) return String is
   begin
      return To_String (Books.Files.Read (Path, Maximum => 4 * 1_048_576));
   exception
      when others =>
         return "";
   end Contents;

   function Load (File : String) return Table_Access is
      Folder : constant String := (if Cache.Directory /= "" then Cache.Directory else Installed);
      Result : constant Writable := new Table;

      procedure Each_Line (Data : String; Take : not null access procedure (Line : Wide_Wide_String)) is
         Start : Positive := Data'First;
      begin
         for I in Data'Range loop
            if Data (I) = ASCII.LF or else I = Data'Last then
               declare
                  Last : Natural := (if Data (I) = ASCII.LF then I - 1 else I);
               begin
                  while Last >= Start and then Data (Last) in ASCII.CR | ' ' | ASCII.HT loop
                     Last := Last - 1;
                  end loop;
                  if Last >= Start then
                     Take (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Data (Start .. Last)));
                  end if;
               exception
                  when others =>
                     null;  --  A line that is not UTF-8 is skipped.
               end;
               Start := I + 1;
            end if;
         end loop;
      end Each_Line;

      --  A line of patterns. A file in the hyphen library's format, as
      --  LibreOffice's are, opens with its character set ("UTF-8") and
      --  has comments after "%": neither is a pattern.
      procedure Pattern (Line : Wide_Wide_String) is
         Letters : Wide_Wide_String (1 .. Line'Length);
         Values : String (1 .. Line'Length + 1) := [others => '0'];
         Count : Natural := 0;
      begin
         if Line (Line'First) = '%' or else Line = "UTF-8" then
            return;
         end if;
         for C of Line loop
            if C in '0' .. '9' then
               Values (Count + 1) := Character'Val (Wide_Wide_Character'Pos (C));
            else
               Count := Count + 1;
               Letters (Count) := C;
            end if;
         end loop;
         if Count > 0 then
            Result.Patterns.Include (Letters (1 .. Count), Values (1 .. Count + 1));
            Result.Longest := Natural'Max (Result.Longest, Count);
         end if;
      end Pattern;

      procedure Hyphenated (Line : Wide_Wide_String) is
         Letters : Wide_Wide_String (1 .. Line'Length);
         Marks : Breaks (1 .. Line'Length) := [others => False];
         Count : Natural := 0;
      begin
         for C of Line loop
            if C = '-' then
               if Count > 0 then
                  Marks (Count) := True;
               end if;
            else
               Count := Count + 1;
               Letters (Count) := Ada.Wide_Wide_Characters.Handling.To_Lower (C);
            end if;
         end loop;
         if Count > 0 then
            Marks (Count) := False;
            Result.Exceptions.Include (Letters (1 .. Count), Marks (1 .. Count));
            Result.Longest_Exception := Natural'Max (Result.Longest_Exception, Count);
         end if;
      end Hyphenated;

      Stored : Table_Access;
   begin
      if Folder /= "" then
         Each_Line (Contents (Folder & "/" & File & ".pat"), Pattern'Access);
         Each_Line (Contents (Folder & "/" & File & ".hyp"), Hyphenated'Access);
      end if;
      File_Minima (File, Result.Left, Result.Right);
      Stored := Table_Access (Result);
      Cache.Store (File, Stored);
      return Stored;
   end Load;

   procedure Hyphenate
     (Language : String;
      Length   : Natural;
      Letter   : not null access function (K : Positive) return Wide_Wide_Character;
      Mark     : not null access procedure (K : Positive))
   is
      File : constant String := Patterns_For (Language);
      --  The gaps whose weights one window settles: those after its first
      --  Core characters, the patterns that reach them read from Reach
      --  characters on either side.
      Core : constant := 256;
      T : Table_Access;

      function Lower (K : Positive) return Wide_Wide_Character is
        (Ada.Wide_Wide_Characters.Handling.To_Lower (Letter (K)));

      --  Whether a hyphen may follow character K, by its minima.
      function Kept (K : Positive) return Boolean is (K >= T.Left and then Length - K >= T.Right);
   begin
      if File = "" or else Length < 2 then
         return;
      end if;
      T := Cache.Find (File);
      if T = null then
         T := Load (File);
      end if;
      if Length < T.Left + T.Right or else T.Patterns.Is_Empty then
         return;
      end if;
      if Length <= T.Longest_Exception then
         declare
            Word : Wide_Wide_String (1 .. Length);
         begin
            for K in Word'Range loop
               Word (K) := Lower (K);
            end loop;
            if T.Exceptions.Contains (Word) then
               declare
                  Marks : constant Breaks := T.Exceptions (Word);
               begin
                  for K in Marks'Range loop
                     if Marks (K) and then Kept (K) then
                        Mark (K);
                     end if;
                  end loop;
                  return;
               end;
            end if;
         end;
      end if;
      declare
         Reach : constant Positive := T.Longest + 1;
         Start : Positive := 1;
      begin
         while Start < Length loop
            declare
               Stop : constant Positive := Natural'Min (Length - 1, Start + Core - 1);
               Lo : constant Positive := (if Start > Reach then Start - Reach else 1);
               Hi : constant Positive := Natural'Min (Length, Stop + Reach);
               --  Characters Lo .. Hi between dots where they are the word's ends,
               --  as patterns mark them; Values (P) is the most any pattern puts
               --  between Marked (P) and the next.
               Before : constant Natural := Boolean'Pos (Lo = 1);
               Marked : Wide_Wide_String (1 .. Hi - Lo + 1 + Before + Boolean'Pos (Hi = Length));
               Values : array (Marked'Range) of Character := [others => '0'];
            begin
               if Lo = 1 then
                  Marked (1) := '.';
               end if;
               for K in Lo .. Hi loop
                  Marked (K - Lo + 1 + Before) := Lower (K);
               end loop;
               if Hi = Length then
                  Marked (Marked'Last) := '.';
               end if;
               for I in Marked'Range loop
                  for Size in 1 .. Natural'Min (T.Longest, Marked'Last - I + 1) loop
                     declare
                        Found : constant Pattern_Maps.Cursor := T.Patterns.Find (Marked (I .. I + Size - 1));
                     begin
                        if Pattern_Maps.Has_Element (Found) then
                           declare
                              Weights : constant String := Pattern_Maps.Element (Found);
                           begin
                              --  Weights (W) stands before the pattern's Wth letter.
                              for W in 1 .. Size + 1 loop
                                 if I + W - 2 in Values'Range and then Weights (W) > Values (I + W - 2) then
                                    Values (I + W - 2) := Weights (W);
                                 end if;
                              end loop;
                           end;
                        end if;
                     end;
                  end loop;
               end loop;
               --  Character K is Marked (K - Lo + 1 + Before): an odd value
               --  between it and the next allows a hyphen.
               for K in Start .. Stop loop
                  if Character'Pos (Values (K - Lo + 1 + Before)) mod 2 = 1 and then Kept (K) then
                     Mark (K);
                  end if;
               end loop;
               Start := Stop + 1;
            end;
         end loop;
      end;
   end Hyphenate;

   function Hyphenate (Language : String; Word : Wide_Wide_String) return Breaks is
      Result : Breaks (1 .. Word'Length) := [others => False];
      function Letter (K : Positive) return Wide_Wide_Character is (Word (Word'First + K - 1));
      procedure Mark (K : Positive) is
      begin
         Result (K) := True;
      end Mark;
   begin
      Hyphenate (Language, Word'Length, Letter'Access, Mark'Access);
      return Result;
   end Hyphenate;
end Books.Hyphenation;
