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
      if Primary = "en" then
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
      elsif Primary in "nn" | "fr" | "es" | "pt" | "pl" | "it" | "da" | "cy" | "sl" | "la" | "lt" | "et" | "fi"
                     | "eu" | "bg" | "be" | "oc" | "rm" | "tk" | "fur" | "pms"
      then
         return Primary;
      else
         return "";
      end if;
   end Patterns_For;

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

      procedure Pattern (Line : Wide_Wide_String) is
         Letters : Wide_Wide_String (1 .. Line'Length);
         Values : String (1 .. Line'Length + 1) := [others => '0'];
         Count : Natural := 0;
      begin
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
         end if;
      end Hyphenated;

      Stored : Table_Access;
   begin
      if Folder /= "" then
         Each_Line (Contents (Folder & "/" & File & ".pat"), Pattern'Access);
         Each_Line (Contents (Folder & "/" & File & ".hyp"), Hyphenated'Access);
      end if;
      if File in "en-us" | "en-gb" | "pt" | "cy" | "et" then
         Result.Right := 3;
      end if;
      Stored := Table_Access (Result);
      Cache.Store (File, Stored);
      return Stored;
   end Load;

   function Hyphenate (Language : String; Word : Wide_Wide_String) return Breaks is
      File : constant String := Patterns_For (Language);
      None : constant Breaks (1 .. Word'Length) := [others => False];
      T : Table_Access;
   begin
      if File = "" or else Word'Length < 2 or else Word'Length > Max_Word then
         return None;
      end if;
      T := Cache.Find (File);
      if T = null then
         T := Load (File);
      end if;
      if Word'Length < T.Left + T.Right then
         return None;
      end if;
      declare
         Lower : Wide_Wide_String (1 .. Word'Length);
         Result : Breaks (1 .. Word'Length) := None;
      begin
         for K in Word'Range loop
            Lower (K - Word'First + 1) := Ada.Wide_Wide_Characters.Handling.To_Lower (Word (K));
         end loop;
         if T.Exceptions.Contains (Lower) then
            Result := T.Exceptions (Lower);
         else
            declare
               --  The word between dots, as patterns mark its ends; Values (P)
               --  is the most any pattern puts between Marked (P) and the next.
               Marked : constant Wide_Wide_String := "." & Lower & ".";
               Values : array (Marked'Range) of Character := [others => '0'];
            begin
               for I in Marked'Range loop
                  for Length in 1 .. Natural'Min (T.Longest, Marked'Last - I + 1) loop
                     declare
                        Found : constant Pattern_Maps.Cursor := T.Patterns.Find (Marked (I .. I + Length - 1));
                     begin
                        if Pattern_Maps.Has_Element (Found) then
                           declare
                              Weights : constant String := Pattern_Maps.Element (Found);
                           begin
                              --  Weights (K) stands before the pattern's Kth letter.
                              for K in 1 .. Length + 1 loop
                                 if I + K - 2 in Values'Range and then Weights (K) > Values (I + K - 2) then
                                    Values (I + K - 2) := Weights (K);
                                 end if;
                              end loop;
                           end;
                        end if;
                     end;
                  end loop;
               end loop;
               --  The word's Kth character is Marked (K + 1): an odd value
               --  between it and the next allows a hyphen.
               for K in Result'Range loop
                  Result (K) := Character'Pos (Values (K + 1)) mod 2 = 1;
               end loop;
            end;
         end if;
         for K in Result'Range loop
            if K < T.Left or else Word'Length - K < T.Right then
               Result (K) := False;
            end if;
         end loop;
         return Result;
      end;
   end Hyphenate;
end Books.Hyphenation;
