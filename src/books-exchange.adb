with Ada.Calendar.Formatting;
with Ada.Calendar.Time_Zones;
with Ada.Characters.Handling;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Books.CFI;
with Books.Documents;
with Books.Files;
with Books.Locations;
with Books.Publications;
with Books.Storage;
with Books.Types;
with Guikit.Utf8;
with Jsonlib.Documents; use Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Jsonlib.Serializers;

package body Books.Exchange is
   use type Errors.Code;
   use type Types.Occurrence_ID;
   use type Reader.Tint;
   use type Ada.Directories.File_Kind;
   use type Ada.Directories.File_Size;

   Most_Bytes : constant := 16 * 1024 * 1024;
   Most_Marks : constant := 256;
   Most_Quote : constant := 512;
   Most_Note : constant := 4096;

   function Image (N : Integer) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   function Lower (Value : String) return String renames Ada.Characters.Handling.To_Lower;

   function Format_Of (Path : String; Markdown : Boolean) return Format is
      Extension : constant String := Lower (Ada.Directories.Extension (Path));
   begin
      if Extension = "calibre_highlights" then
         return Calibre;
      elsif Extension = "lua" then
         return KOReader;
      elsif Extension = "csv" then
         return Readwise;
      elsif Extension in "md" | "markdown" then
         return Exchange.Markdown;
      elsif Extension = "json" then
         return Books_JSON;
      end if;
      return (if Markdown then Exchange.Markdown else Books_JSON);
   end Format_Of;

   --  At most Limit bytes of Value, cut at a character's start.
   function Cut (Value : String; Limit : Natural) return String is
      Last : Natural := Natural'Min (Value'Last, Value'First + Limit - 1);
   begin
      if Last < Value'Last then
         while Last >= Value'First and then Character'Pos (Value (Last + 1)) in 128 .. 191 loop
            Last := Last - 1;
         end loop;
      end if;
      return Value (Value'First .. Last);
   end Cut;

   --  Times: Books keeps "YYYY-MM-DD HH:MM:SS.ss" in UTC (Reader.Timestamp).

   function Now return Unbounded_String is
     (To_Unbounded_String (Ada.Calendar.Formatting.Image (Ada.Calendar.Clock, Include_Time_Fraction => True)));

   --  A time "YYYY-MM-DD?HH:MM:SS..." as Books keeps it, from local time
   --  where Local; Now where it is not one.
   function Kept_Time (Value : String; Local : Boolean) return Unbounded_String is
   begin
      if Value'Length < 19 then
         return Now;
      end if;
      declare
         Plain : constant String := Value (Value'First .. Value'First + 9) & " "
           & Value (Value'First + 11 .. Value'First + 18);
         Guess : constant Ada.Calendar.Time := Ada.Calendar.Formatting.Value (Plain);
         Offset : constant Ada.Calendar.Time_Zones.Time_Offset :=
           (if Local then Ada.Calendar.Time_Zones.UTC_Time_Offset (Guess) else 0);
      begin
         return To_Unbounded_String
           (Ada.Calendar.Formatting.Image (Ada.Calendar.Formatting.Value (Plain, Offset),
                                           Include_Time_Fraction => True));
      end;
   exception
      when Constraint_Error => return Now;
   end Kept_Time;

   --  A time Books keeps, as Calibre writes one ("2026-01-01T00:00:00.000Z")
   --  or, where Local, as KOReader does (local "2026-01-01 00:00:00").
   function Written_Time (Kept : Unbounded_String; Local : Boolean) return String is
      Value : constant String := To_String (Kept);
   begin
      if Value'Length < 19 then
         return Written_Time (Now, Local);
      end if;
      declare
         T : constant Ada.Calendar.Time :=
           Ada.Calendar.Formatting.Value (Value (Value'First .. Value'First + 18));
      begin
         if Local then
            return Ada.Calendar.Formatting.Image (T, Time_Zone => Ada.Calendar.Time_Zones.UTC_Time_Offset (T));
         end if;
         declare
            Whole : constant String := Ada.Calendar.Formatting.Image (T);
         begin
            return Whole (Whole'First .. Whole'First + 9) & "T" & Whole (Whole'First + 11 .. Whole'Last) & ".000Z";
         end;
      end;
   exception
      when Constraint_Error => return Written_Time (Now, Local);
   end Written_Time;

   function Color_Name (Color : Reader.Tint) return String is
     (case Color is
         when Reader.Gold => "yellow", when Reader.Green => "green", when Reader.Blue => "blue",
         when Reader.Purple => "purple");

   function Color_Of (Name : String) return Reader.Tint is
      N : constant String := Lower (Name);
   begin
      if N in "green" | "olive" then
         return Reader.Green;
      elsif N in "blue" | "cyan" then
         return Reader.Blue;
      elsif N in "purple" | "red" | "pink" then
         return Reader.Purple;
      end if;
      return Reader.Gold;
   end Color_Of;

   --  Chapters, loaded as the reader loads them, the last one kept.

   type Chapter_Cache is record
      Doc : Documents.Chapter;
      Loaded : Natural := 0;
   end record;

   function Load (S : in out Reader.Session; Cache : in out Chapter_Cache; Spine : Positive) return Boolean is
      Status : Errors.Code;
   begin
      if Cache.Loaded = Spine then
         return True;
      elsif Spine > S.Pub.Spine.Last_Index then
         return False;
      elsif S.Doc.Occurrence = Types.Occurrence_ID (Spine) and then not S.Doc.Tree.Is_Empty then
         Cache.Doc := S.Doc;
      else
         Documents.Load (S.Book, S.Pub, Types.Occurrence_ID (Spine), S.Stop, Cache.Doc, Status, S.Options, True,
                         Locked_Text => To_String (S.Locked_Text));
         if Status /= Errors.OK then
            Cache.Loaded := 0;
            return False;
         end if;
      end if;
      Cache.Loaded := Spine;
      return True;
   end Load;

   --  Where an end of a mark is in its chapter, loaded: -1 where it does
   --  not resolve.
   function Place (S : in out Reader.Session; Cache : in out Chapter_Cache; A : Locations.Anchor) return Integer is
     (if Load (S, Cache, Positive (A.Spine)) then Locations.Resolve (Cache.Doc, A) else -1);

   --  The marks to write: those of the rendition read, in reading order.
   function In_Order (S : Reader.Session) return Reader.Annotations.Vector is
      function Before (L, R : Reader.Annotation) return Boolean is
        (L.First.Spine < R.First.Spine
         or else (L.First.Spine = R.First.Spine and then L.First.Offset < R.First.Offset));
      package Sorting is new Reader.Annotations.Generic_Sorting (Before);
      Result : Reader.Annotations.Vector;
   begin
      for M of S.Marks loop
         if Length (M.Rendition) = 0 then
            Result.Append (M);
         end if;
      end loop;
      Sorting.Sort (Result);
      return Result;
   end In_Order;

   --  Calibre.

   --  A CFI without the side its place is on ("[;s=b]"), which calibre's
   --  ranges do not take.
   function Without_Side (Value : String) return String is
     (if Value'Length > 6 and then Value (Value'Last - 5 .. Value'Last - 2) = "[;s="
        and then Value (Value'Last) = ']'
      then Value (Value'First .. Value'Last - 6) else Value);

   function Calibre_Text (S : in out Reader.Session) return String is
      D : Document;
      Root : constant Node := D.New_Object;
      List : constant Node := D.New_Array;
      Cache : Chapter_Cache;
      procedure Text (Obj : Node; Name, Value : String) is
      begin
         D.Set_Member (Obj, Name, D.New_String (Value));
      end Text;
   begin
      D.Set_Member (Root, "version", D.New_Integer (1));
      Text (Root, "type", "calibre_highlights");
      for M of In_Order (S) loop
         if not M.Is_Bookmark and then M.First.Spine = M.Limit.Spine then
            declare
               A : constant Integer := Place (S, Cache, M.First);
               B : constant Integer := (if A < 0 then -1 else Locations.Resolve (Cache.Doc, M.Limit));
            begin
               if A >= 0 and then B > A then
                  declare
                     Obj : constant Node := D.New_Object;
                     Style : constant Node := D.New_Object;
                     Spine : constant Positive := Positive (M.First.Spine);
                  begin
                     Text (Obj, "type", "highlight");
                     Text (Obj, "uuid", To_String (M.ID));
                     Text (Obj, "timestamp", Written_Time (M.Modified, Local => False));
                     Text (Obj, "start_cfi", "/2" & CFI.Local (Cache.Doc, A));
                     Text (Obj, "end_cfi", "/2" & Without_Side (CFI.Local (Cache.Doc, B, Types.Before)));
                     Text (Obj, "highlighted_text", To_String (M.Quote));
                     if Length (M.Note) > 0 then
                        Text (Obj, "notes", To_String (M.Note));
                     end if;
                     D.Set_Member (Obj, "spine_index", D.New_Integer (Long_Long_Integer (Spine - 1)));
                     Text (Obj, "spine_name",
                           To_String (S.Pub.Manifest (S.Pub.Spine (Spine).Reference).Path));
                     Text (Style, "kind", "color");
                     Text (Style, "type", "builtin");
                     Text (Style, "which", Color_Name (M.Color));
                     D.Set_Member (Obj, "style", Style);
                     D.Append (List, Obj);
                  end;
               end if;
            end;
         end if;
      end loop;
      D.Set_Member (Root, "highlights", List);
      D.Set_Root (Root);
      return Jsonlib.Serializers.To_String (D, (Form => Jsonlib.Serializers.Pretty, Indent => 2, others => <>));
   end Calibre_Text;

   --  KOReader.

   --  A Lua string, as KOReader's dump writes one.
   function Lua_String (Value : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("""");
   begin
      for C of Value loop
         case C is
            when '\' => Append (Result, "\\");
            when '"' => Append (Result, "\""");
            when ASCII.LF => Append (Result, "\n");
            when ASCII.CR => Append (Result, "\r");
            when ASCII.NUL .. ASCII.BEL | ASCII.BS .. ASCII.HT | ASCII.VT .. ASCII.FF | ASCII.SO .. ASCII.US
               | ASCII.DEL =>
               Append (Result, "\" & Image (Character'Pos (C)));
            when others => Append (Result, C);
         end case;
      end loop;
      return To_String (Result) & """";
   end Lua_String;

   function KOReader_Text (S : in out Reader.Session) return String is
      Result : Unbounded_String;
      Cache, Other : Chapter_Cache;
      Count : Natural := 0;
      Indent : constant String := "            ";
      procedure Field (Name, Value : String) is
      begin
         Append (Result, Indent & "[""" & Name & """] = " & Lua_String (Value) & "," & ASCII.LF);
      end Field;
   begin
      Append (Result, "-- KOReader's annotations of a book, written by Books" & ASCII.LF & "return {" & ASCII.LF
              & "    [""annotations""] = {" & ASCII.LF);
      for M of In_Order (S) loop
         declare
            A : constant Integer := Place (S, Cache, M.First);
            Start : constant String :=
              (if A < 0 then "" else CFI.XPointer (Cache.Doc, A, Positive (M.First.Spine)));
            B : constant Integer := (if A < 0 or else M.Is_Bookmark then -1 else Place (S, Other, M.Limit));
            Finish : constant String :=
              (if B < 0 then "" else CFI.XPointer (Other.Doc, B, Positive (M.Limit.Spine), Types.Before));
         begin
            if Start /= "" and then (M.Is_Bookmark or else Finish /= "") then
               Count := Count + 1;
               Append (Result, "        [" & Image (Count) & "] = {" & ASCII.LF);
               if not M.Is_Bookmark then
                  Field ("color", Color_Name (M.Color));
               end if;
               Field ("datetime", Written_Time (M.Created, Local => True));
               if M.Modified /= M.Created then
                  Field ("datetime_updated", Written_Time (M.Modified, Local => True));
               end if;
               if not M.Is_Bookmark then
                  Field ("drawer", "lighten");
               end if;
               if Length (M.Note) > 0 then
                  Field ("note", To_String (M.Note));
               end if;
               Field ("page", Start);
               if not M.Is_Bookmark then
                  Field ("pos0", Start);
                  Field ("pos1", Finish);
                  Field ("text", To_String (M.Quote));
               end if;
               Append (Result, "        }," & ASCII.LF);
            end if;
         end;
      end loop;
      Append (Result, "    }," & ASCII.LF & "}" & ASCII.LF);
      return To_String (Result);
   end KOReader_Text;

   --  Readwise.

   function CSV_Field (Value : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("""");
   begin
      for C of Value loop
         if C = '"' then
            Append (Result, """""");
         elsif C /= ASCII.CR then
            Append (Result, C);
         end if;
      end loop;
      return To_String (Result) & """";
   end CSV_Field;

   function Readwise_Text (S : Reader.Session) return String is
      CRLF : constant String := ASCII.CR & ASCII.LF;
      Result : Unbounded_String := To_Unbounded_String ("Highlight,Title,Author,Note" & CRLF);
   begin
      for M of In_Order (S) loop
         if not M.Is_Bookmark and then Length (M.Quote) > 0 then
            Append (Result, CSV_Field (To_String (M.Quote)) & "," & CSV_Field (To_String (S.Pub.Title)) & ","
                    & CSV_Field (To_String (S.Pub.Creator)) & "," & CSV_Field (To_String (M.Note)) & CRLF);
         end if;
      end loop;
      return To_String (Result);
   end Readwise_Text;

   function Export (S : in out Reader.Session; Path : String; Kind : Format; Replace : Boolean := False)
                    return Boolean is
   begin
      if Kind in Books_JSON | Exchange.Markdown then
         return Storage.Export (S, Path, Kind = Exchange.Markdown, Replace);
      elsif Path = "" or else S.Status /= Errors.OK or else S.Loading
        or else Lower (Ada.Directories.Extension (Path)) in "epub" | "cbz"
        or else Ada.Directories.Full_Name (Path) = Ada.Directories.Full_Name (To_String (S.Path))
      then
         return False;
      end if;
      if Kind = KOReader then
         declare
            Folder : constant String := Ada.Directories.Containing_Directory (Ada.Directories.Full_Name (Path));
         begin
            if Lower (Ada.Directories.Extension (Folder)) = "sdr" and then not Ada.Directories.Exists (Folder) then
               Ada.Directories.Create_Directory (Folder);
            end if;
         end;
      end if;
      return Files.Write (Path, (case Kind is
                                   when Calibre => Calibre_Text (S),
                                   when KOReader => KOReader_Text (S),
                                   when others => Readwise_Text (S)), Replace);
   exception
      when others => return False;
   end Export;

   --  Lua tables, as KOReader writes them: a "return" of a table of keyed
   --  and listed fields, strings, numbers and booleans.

   type Lua_Kind is (Lua_Nil, Lua_Boolean, Lua_Number, Lua_String, Lua_Table);
   type Lua_Field is record
      Key : Unbounded_String;  --  A string key, or a number key's digits.
      Value : Positive;
   end record;
   package Field_Vectors is new Ada.Containers.Vectors (Positive, Lua_Field);
   type Lua_Value is record
      Kind : Lua_Kind := Lua_Nil;
      Text : Unbounded_String;  --  A string, a number's digits, "true" or "false".
      Fields : Field_Vectors.Vector;
   end record;
   package Lua_Values is new Ada.Containers.Vectors (Positive, Lua_Value);
   Not_Lua : exception;

   procedure Parse_Lua (Data : String; Values : out Lua_Values.Vector; Root : out Positive) is
      I : Positive := Data'First;
      function At_End return Boolean is (I > Data'Last);
      function Peek (Offset : Natural := 0) return Character is
        (if I + Offset <= Data'Last then Data (I + Offset) else ASCII.NUL);

      --  The level of a long bracket "[==[" at I, or -1.
      function Long_Level return Integer is
         J : Natural := I + 1;
      begin
         if Peek /= '[' then
            return -1;
         end if;
         while J <= Data'Last and then Data (J) = '=' loop
            J := J + 1;
         end loop;
         return (if J <= Data'Last and then Data (J) = '[' then J - I - 1 else -1);
      end Long_Level;

      function Long_Text (Level : Natural) return String is
         Close : constant String := "]" & (1 .. Level => '=') & "]";
         Start : Positive;
         Found : Natural;
      begin
         I := I + Level + 2;
         if Peek = ASCII.LF then
            I := I + 1;
         end if;
         Start := I;
         Found := Ada.Strings.Fixed.Index (Data (I .. Data'Last), Close);
         if Found = 0 then
            raise Not_Lua;
         end if;
         I := Found + Close'Length;
         return Data (Start .. Found - 1);
      end Long_Text;

      procedure Skip is
      begin
         loop
            while not At_End and then Peek in ' ' | ASCII.LF | ASCII.CR | ASCII.HT | ASCII.FF | ASCII.VT loop
               I := I + 1;
            end loop;
            exit when not (Peek = '-' and then Peek (1) = '-');
            I := I + 2;
            if Long_Level >= 0 then
               declare
                  Ignored : constant String := Long_Text (Long_Level) with Unreferenced;
               begin
                  null;
               end;
            else
               while not At_End and then Peek /= ASCII.LF loop
                  I := I + 1;
               end loop;
            end if;
         end loop;
      end Skip;

      function Quoted return String is
         Quote : constant Character := Peek;
         Result : Unbounded_String;
      begin
         I := I + 1;
         loop
            if At_End or else Peek = ASCII.LF then
               raise Not_Lua;
            elsif Peek = Quote then
               I := I + 1;
               return To_String (Result);
            elsif Peek = '\' then
               I := I + 1;
               case Peek is
                  when 'n' => Append (Result, ASCII.LF);
                  when 'r' => Append (Result, ASCII.CR);
                  when 't' => Append (Result, ASCII.HT);
                  when 'a' => Append (Result, ASCII.BEL);
                  when 'b' => Append (Result, ASCII.BS);
                  when 'f' => Append (Result, ASCII.FF);
                  when 'v' => Append (Result, ASCII.VT);
                  when '\' | '"' | ''' => Append (Result, Peek);
                  when ASCII.LF => Append (Result, ASCII.LF);
                  when 'z' =>
                     --  The white space after it left out.
                     while Peek (1) in ' ' | ASCII.LF | ASCII.CR | ASCII.HT | ASCII.FF | ASCII.VT loop
                        I := I + 1;
                     end loop;
                  when 'x' =>
                     declare
                        function Hex (C : Character) return Natural is
                          (case C is
                              when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
                              when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
                              when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
                              when others => raise Not_Lua);
                     begin
                        Append (Result, Character'Val (Hex (Peek (1)) * 16 + Hex (Peek (2))));
                        I := I + 2;
                     end;
                  when '0' .. '9' =>
                     declare
                        Value : Natural := 0;
                        Digits_Seen : Natural := 0;
                     begin
                        while Digits_Seen < 3 and then Peek in '0' .. '9' loop
                           Value := Value * 10 + Character'Pos (Peek) - Character'Pos ('0');
                           Digits_Seen := Digits_Seen + 1;
                           I := I + 1;
                        end loop;
                        if Value > 255 then
                           raise Not_Lua;
                        end if;
                        Append (Result, Character'Val (Value));
                        I := I - 1;
                     end;
                  when others => raise Not_Lua;
               end case;
               I := I + 1;
            else
               Append (Result, Peek);
               I := I + 1;
            end if;
         end loop;
      end Quoted;

      function Value (Depth : Natural) return Positive;

      function Table (Depth : Natural) return Positive is
         Item : Lua_Value := (Kind => Lua_Table, others => <>);
         Count : Natural := 0;
      begin
         I := I + 1;
         loop
            Skip;
            exit when Peek = '}';
            declare
               Key : Unbounded_String;
               Inner : Positive;
            begin
               if Peek = '[' and then Long_Level < 0 then
                  I := I + 1;
                  Skip;
                  Inner := Value (Depth + 1);
                  if Values (Inner).Kind not in Lua_String | Lua_Number then
                     raise Not_Lua;
                  end if;
                  Key := Values (Inner).Text;
                  Skip;
                  if Peek /= ']' then
                     raise Not_Lua;
                  end if;
                  I := I + 1;
                  Skip;
                  if Peek /= '=' then
                     raise Not_Lua;
                  end if;
                  I := I + 1;
                  Skip;
                  Item.Fields.Append (Lua_Field'(Key, Value (Depth + 1)));
               elsif Peek in 'a' .. 'z' | 'A' .. 'Z' | '_' then
                  declare
                     Start : constant Positive := I;
                     Save : Positive;
                  begin
                     while Peek in 'a' .. 'z' | 'A' .. 'Z' | '_' | '0' .. '9' loop
                        I := I + 1;
                     end loop;
                     Save := I;
                     Skip;
                     if Peek = '=' and then Peek (1) /= '=' then
                        Key := To_Unbounded_String (Data (Start .. Save - 1));
                        I := I + 1;
                        Skip;
                        Item.Fields.Append (Lua_Field'(Key, Value (Depth + 1)));
                     else
                        I := Start;
                        Count := Count + 1;
                        Item.Fields.Append (Lua_Field'(To_Unbounded_String (Image (Count)), Value (Depth + 1)));
                     end if;
                  end;
               else
                  Count := Count + 1;
                  Item.Fields.Append (Lua_Field'(To_Unbounded_String (Image (Count)), Value (Depth + 1)));
               end if;
            end;
            Skip;
            if Peek in ',' | ';' then
               I := I + 1;
            elsif Peek /= '}' then
               raise Not_Lua;
            end if;
         end loop;
         I := I + 1;
         Values.Append (Item);
         return Values.Last_Index;
      end Table;

      function Value (Depth : Natural) return Positive is
         Item : Lua_Value;
      begin
         if Depth > 32 or else Values.Last_Index > 2_000_000 then
            raise Not_Lua;
         end if;
         Skip;
         if Peek = '{' then
            return Table (Depth);
         elsif Peek in '"' | ''' then
            Item := (Kind => Lua_String, Text => To_Unbounded_String (Quoted), others => <>);
         elsif Long_Level >= 0 then
            Item := (Kind => Lua_String, Text => To_Unbounded_String (Long_Text (Long_Level)), others => <>);
         elsif Peek in '0' .. '9' | '-' | '.' then
            declare
               Start : constant Positive := I;
            begin
               I := I + 1;
               while Peek in '0' .. '9' | '.' | 'e' | 'E' | 'x' | 'X' | 'a' .. 'd' | 'f' | 'A' .. 'D' | 'F' | '+'
                 | '-'
               loop
                  I := I + 1;
               end loop;
               Item := (Kind => Lua_Number, Text => To_Unbounded_String (Data (Start .. I - 1)), others => <>);
            end;
         else
            declare
               Start : constant Positive := I;
            begin
               while Peek in 'a' .. 'z' loop
                  I := I + 1;
               end loop;
               if Data (Start .. I - 1) in "true" | "false" then
                  Item := (Kind => Lua_Boolean, Text => To_Unbounded_String (Data (Start .. I - 1)), others => <>);
               elsif Data (Start .. I - 1) = "nil" then
                  Item := (Kind => Lua_Nil, others => <>);
               else
                  raise Not_Lua;
               end if;
            end;
         end if;
         Values.Append (Item);
         return Values.Last_Index;
      end Value;
   begin
      Values.Clear;
      Skip;
      if I + 5 > Data'Last or else Data (I .. I + 5) /= "return" then
         raise Not_Lua;
      end if;
      I := I + 6;
      Root := Value (0);
      Skip;
      if not At_End or else Values (Root).Kind /= Lua_Table then
         raise Not_Lua;
      end if;
   exception
      when Constraint_Error => raise Not_Lua;
   end Parse_Lua;

   --  Taking marks in.

   --  A mark as another reader's file holds it: its chapters (spine places
   --  from 1), where it starts and ends in them, and its text.
   type Position_Kind is (By_CFI, By_XPointer);
   type Foreign_Mark is record
      Is_Bookmark : Boolean := False;
      First_Spine, Limit_Spine : Natural := 0;
      Kind : Position_Kind := By_CFI;
      First, Limit : Unbounded_String;  --  CFIs ("epubcfi(...)") or XPointers.
      Quote, Note : Unbounded_String;
      Color : Reader.Tint := Reader.Gold;
      Created, Modified : Unbounded_String;
   end record;
   package Foreign_Marks is new Ada.Containers.Vectors (Positive, Foreign_Mark);

   --  The spine place, from 1, of a chapter calibre names by its index from
   --  0 and its name: the name decides where they differ.
   function Calibre_Spine (Pub : Publications.Publication; Index : Integer; Name : String) return Natural is
   begin
      if Name /= "" then
         if Index + 1 in 1 .. Pub.Spine.Last_Index
           and then Pub.Manifest (Pub.Spine (Index + 1).Reference).Path = Name
         then
            return Index + 1;
         end if;
         for K in 1 .. Pub.Spine.Last_Index loop
            if Pub.Manifest (Pub.Spine (K).Reference).Path = Name then
               return K;
            end if;
         end loop;
         return 0;
      end if;
      return (if Index + 1 in 1 .. Pub.Spine.Last_Index then Index + 1 else 0);
   end Calibre_Spine;

   --  A calibre CFI of a content document from its root ("/2/4/2/1:0"), as
   --  a CFI of its content document's root element ("epubcfi(/4/2/1:0)").
   function From_Calibre (Value : String) return Unbounded_String is
     (if Value'Length > 2 and then Value (Value'First .. Value'First + 1) = "/2"
        and then (Value'Length = 2 or else Value (Value'First + 2) in '/' | '[' | ':')
      then To_Unbounded_String ("epubcfi(" & Value (Value'First + 2 .. Value'Last) & ")")
      else Null_Unbounded_String);

   function Calibre_Marks (S : Reader.Session; D : Document; Root : Node; List : out Foreign_Marks.Vector)
                           return Boolean is
      Kind : constant Node := D.Member (Root, "type");
      Items : Node;
      function Text (Obj : Node; Name : String) return String is
         N : constant Node := D.Member (Obj, Name);
      begin
         return (if Is_Present (N) and then D.Kind (N) = String_Value then D.As_String (N) else "");
      end Text;
   begin
      List.Clear;
      if not Is_Present (Kind) or else D.Kind (Kind) /= String_Value then
         return False;
      elsif D.As_String (Kind) = "calibre_highlights" then
         Items := D.Member (Root, "highlights");
      elsif D.As_String (Kind) = "calibre_annotation_collection" then
         Items := D.Member (Root, "annotations");
      else
         return False;
      end if;
      if not Is_Present (Items) or else D.Kind (Items) /= Array_Value then
         return False;
      end if;
      for I in 1 .. D.Length (Items) loop
         declare
            Obj : constant Node := D.Element (Items, I);
            M : Foreign_Mark;
         begin
            if D.Kind (Obj) = Object_Value and then Text (Obj, "type") = "highlight"
              and then not (Is_Present (D.Member (Obj, "removed")) and then D.Kind (D.Member (Obj, "removed"))
                              = Boolean_Value and then D.As_Boolean (D.Member (Obj, "removed")))
            then
               declare
                  Index : constant Node := D.Member (Obj, "spine_index");
                  Style : constant Node := D.Member (Obj, "style");
               begin
                  M.First_Spine := Calibre_Spine
                    (S.Pub, (if Is_Present (Index) and then D.Kind (Index) = Integer_Value
                             and then D.As_Integer (Index) in 0 .. 100_000 then Integer (D.As_Integer (Index))
                             else -1), Text (Obj, "spine_name"));
                  M.Limit_Spine := M.First_Spine;
                  M.First := From_Calibre (Text (Obj, "start_cfi"));
                  M.Limit := From_Calibre (Text (Obj, "end_cfi"));
                  M.Quote := To_Unbounded_String (Text (Obj, "highlighted_text"));
                  M.Note := To_Unbounded_String (Text (Obj, "notes"));
                  M.Created := Kept_Time (Text (Obj, "timestamp"), Local => False);
                  M.Modified := M.Created;
                  if Is_Present (Style) and then D.Kind (Style) = Object_Value and then Text (Style, "kind") = "color"
                  then
                     M.Color := Color_Of (Text (Style, "which"));
                  end if;
                  if M.First_Spine /= 0 then
                     List.Append (M);
                  end if;
               end;
            end if;
         end;
      end loop;
      return True;
   end Calibre_Marks;

   function KOReader_Marks (Data : String; List : out Foreign_Marks.Vector) return Boolean is
      Values : Lua_Values.Vector;
      Root : Positive;
      function Field (Table : Positive; Name : String) return Natural is
      begin
         if Values (Table).Kind = Lua_Table then
            for F of Values (Table).Fields loop
               if F.Key = Name then
                  return F.Value;
               end if;
            end loop;
         end if;
         return 0;
      end Field;
      function Text (Table : Positive; Name : String) return String is
         F : constant Natural := Field (Table, Name);
      begin
         return (if F /= 0 and then Values (F).Kind = Lua_String then To_String (Values (F).Text) else "");
      end Text;
      function Is_True (Table : Positive; Name : String) return Boolean is
         F : constant Natural := Field (Table, Name);
      begin
         return F /= 0 and then Values (F).Kind = Lua_Boolean and then Values (F).Text = "true";
      end Is_True;
      Annotations : Natural;
      Legacy : Boolean := False;
   begin
      List.Clear;
      Parse_Lua (Data, Values, Root);
      Annotations := Field (Root, "annotations");
      if Annotations = 0 then
         Annotations := Field (Root, "bookmarks");
         Legacy := True;
      end if;
      if Annotations = 0 or else Values (Annotations).Kind /= Lua_Table then
         return Annotations = 0 and then (Field (Root, "doc_props") /= 0 or else Field (Root, "doc_path") /= 0);
      end if;
      for F of Values (Annotations).Fields loop
         if Values (F.Value).Kind = Lua_Table then
            declare
               Item : constant Positive := F.Value;
               M : Foreign_Mark;
               Start : constant String := Text (Item, "pos0");
               Page : constant String := Text (Item, "page");
               Finish : constant String := Text (Item, "pos1");
            begin
               M.Kind := By_XPointer;
               if Legacy then
                  M.Is_Bookmark := not Is_True (Item, "highlighted") or else Start = "";
                  M.Quote := To_Unbounded_String (if M.Is_Bookmark then "" else Text (Item, "notes"));
               else
                  M.Is_Bookmark := Field (Item, "drawer") = 0 or else Start = "";
                  M.Quote := To_Unbounded_String (if M.Is_Bookmark then "" else Text (Item, "text"));
                  M.Note := To_Unbounded_String (Text (Item, "note"));
                  M.Color := Color_Of (Text (Item, "color"));
               end if;
               M.First := To_Unbounded_String (if M.Is_Bookmark then Page else Start);
               M.Limit := (if M.Is_Bookmark then M.First else To_Unbounded_String (Finish));
               M.First_Spine := CFI.XPointer_Fragment (To_String (M.First));
               M.Limit_Spine := CFI.XPointer_Fragment (To_String (M.Limit));
               M.Created := Kept_Time (Text (Item, "datetime"), Local => True);
               M.Modified := (if Text (Item, "datetime_updated") = "" then M.Created
                              else Kept_Time (Text (Item, "datetime_updated"), Local => True));
               if M.First_Spine /= 0 and then M.Limit_Spine /= 0 then
                  List.Append (M);
               end if;
            end;
         end if;
      end loop;
      return True;
   exception
      when Not_Lua => return False;
   end KOReader_Marks;

   --  Text with its white space runs as one space, and where each of its
   --  bytes is in the text it came from (from 0).
   package Offsets is new Ada.Containers.Vectors (Positive, Natural);
   procedure Normalize (Value : String; Result : out Unbounded_String; From : out Offsets.Vector) is
      Space : Boolean := True;
   begin
      Result := Null_Unbounded_String;
      From.Clear;
      for I in Value'Range loop
         if Value (I) in ' ' | ASCII.LF | ASCII.CR | ASCII.HT then
            if not Space then
               Append (Result, ' ');
               From.Append (I - Value'First);
               Space := True;
            end if;
         else
            Append (Result, Value (I));
            From.Append (I - Value'First);
            Space := False;
         end if;
      end loop;
      if Length (Result) > 0 and then Element (Result, Length (Result)) = ' ' then
         Delete (Result, Length (Result), Length (Result));
         From.Delete_Last;
      end if;
   end Normalize;

   function Normalized (Value : String) return String is
      Result : Unbounded_String;
      From : Offsets.Vector;
   begin
      Normalize (Value, Result, From);
      return To_String (Result);
   end Normalized;

   --  Where Quote is in Doc's Visible, white space aside: the place nearest
   --  Near (the first, where Near is negative); First is -1 where it is not.
   procedure Find (Doc : Documents.Chapter; Quote : String; Near : Integer; First, Limit : out Integer) is
      Wanted : constant String := Normalized (Quote);
      Text : Unbounded_String;
      From : Offsets.Vector;
      Best : Integer := -1;
      At_Index : Natural;
   begin
      First := -1;
      Limit := -1;
      if Wanted = "" then
         return;
      end if;
      Normalize (To_String (Doc.Visible), Text, From);
      At_Index := Index (Text, Wanted);
      while At_Index /= 0 loop
         if Best < 0 or else (Near >= 0 and then abs (From (At_Index) - Near) < abs (From (Best) - Near)) then
            Best := At_Index;
         end if;
         exit when Near < 0;
         At_Index := Index (Text, Wanted, At_Index + 1);
      end loop;
      if Best > 0 then
         First := From (Best);
         Limit := From (Best + Wanted'Length - 1) + 1;
         while Limit < Length (Doc.Visible) and then Character'Pos (Element (Doc.Visible, Limit + 1)) in 128 .. 191
         loop
            Limit := Limit + 1;
         end loop;
      end if;
   end Find;

   function Same_Place (A, B : Locations.Anchor) return Boolean is
     (A.Spine = B.Spine and then A.Path = B.Path
      and then (if A.Text_Offset >= 0 and then B.Text_Offset >= 0 then A.Text_Offset = B.Text_Offset
                else A.Offset = B.Offset));

   function Known (S : Reader.Session; M : Reader.Annotation) return Boolean is
     (for some Other of S.Marks => Other.Is_Bookmark = M.Is_Bookmark and then Same_Place (Other.First, M.First)
                                     and then Same_Place (Other.Limit, M.Limit));

   procedure Take_In (S : in out Reader.Session; List : Foreign_Marks.Vector; Added : out Natural;
                      Status : out Errors.Code) is
      Cache, Other : Chapter_Cache;
      Found : Natural := 0;
      function Spot (Doc : Documents.Chapter; Kind : Position_Kind; Value : Unbounded_String) return Integer is
        (if Length (Value) = 0 then -1
         elsif Kind = By_CFI then CFI.Resolve (Doc, To_String (Value))
         else CFI.From_XPointer (Doc, To_String (Value)));
   begin
      Added := 0;
      Status := Errors.OK;
      for F of List loop
         if Load (S, Cache, F.First_Spine) then
            declare
               M : Reader.Annotation;
               A : Integer := Spot (Cache.Doc, F.Kind, F.First);
               B : Integer := -1;
               Quote : constant String := Cut (To_String (F.Quote), Most_Quote);
               Across : constant Boolean := F.Limit_Spine /= F.First_Spine;
            begin
               if F.Is_Bookmark then
                  B := A;
               elsif not Across then
                  B := Spot (Cache.Doc, F.Kind, F.Limit);
                  --  Where the places do not hold its text, where its text is.
                  if Quote /= ""
                    and then (A < 0 or else B <= A or else B > Ada.Strings.Unbounded.Length (Cache.Doc.Visible)
                                           or else Normalized (Slice (Cache.Doc.Visible, A + 1, B))
                                                     /= Normalized (To_String (F.Quote)))
                  then
                     declare
                        Near : constant Integer := A;
                     begin
                        Find (Cache.Doc, To_String (F.Quote), Near, A, B);
                     end;
                  end if;
               elsif Load (S, Other, F.Limit_Spine) then
                  B := Spot (Other.Doc, F.Kind, F.Limit);
               end if;
               if A >= 0 and then (F.Is_Bookmark or else Across or else B > A) and then B >= 0
                 and then (not Across or else (F.Limit_Spine > F.First_Spine
                                               and then S.Pub.Spine (F.First_Spine).Linear
                                               and then S.Pub.Spine (F.Limit_Spine).Linear))
               then
                  Found := Found + 1;
                  M.First := Locations.Capture (Cache.Doc, A);
                  M.Limit := (if F.Is_Bookmark then M.First
                              elsif Across then Locations.Capture (Other.Doc, B, Types.Before)
                              else Locations.Capture (Cache.Doc, B, Types.Before));
                  M.Is_Bookmark := F.Is_Bookmark;
                  M.Quote := To_Unbounded_String
                    (if F.Is_Bookmark then ""
                     elsif Quote /= "" then Quote
                     elsif Across then ""
                     else Cut (Slice (Cache.Doc.Visible, A + 1, B), Most_Quote));
                  M.Note := To_Unbounded_String
                    (if Guikit.Utf8.Is_Valid (To_String (F.Note)) then Cut (To_String (F.Note), Most_Note) else "");
                  M.Color := F.Color;
                  M.Created := F.Created;
                  M.Modified := F.Modified;
                  if not Known (S, M) then
                     if S.Marks.Last_Index + S.Aside.Last_Index >= Most_Marks then
                        Status := Errors.Too_Large;
                        exit;
                     end if;
                     M.ID := To_Unbounded_String (Files.Random_ID);
                     S.Marks.Append (M);
                     Added := Added + 1;
                  end if;
               end if;
            end;
         end if;
      end loop;
      --  Each captured in its chapter as loaded: nothing to resolve.
      if Status = Errors.OK then
         Status := (if Added > 0 then Errors.Marks_Imported
                    elsif Found > 0 or else List.Is_Empty then Errors.Nothing_Imported
                    else Errors.Unreadable_Marks);
      end if;
   end Take_In;

   procedure Import_Text (S : in out Reader.Session; Data : String; Added : out Natural; Status : out Errors.Code) is
      List : Foreign_Marks.Vector;
      Start : Positive := Data'First;
   begin
      Added := 0;
      if S.Status /= Errors.OK or else S.Loading then
         Status := Errors.Read_Error;
         return;
      end if;
      --  A byte order mark.
      if Data'Length >= 3 and then Data (Data'First .. Data'First + 2) =
        Character'Val (16#EF#) & Character'Val (16#BB#) & Character'Val (16#BF#)
      then
         Start := Data'First + 3;
      end if;
      declare
         Text : constant String := Data (Start .. Data'Last);
         D : Document;
         Error : Jsonlib.Errors.Error_Info;
      begin
         if KOReader_Marks (Text, List) then
            Take_In (S, List, Added, Status);
            return;
         end if;
         Jsonlib.Parsers.Parse (Text, D, Error, (Max_Depth => 16, Max_Length => Most_Bytes, others => <>));
         if Jsonlib.Errors.Failed (Error) or else D.Kind (D.Root) /= Object_Value then
            Status := Errors.Unreadable_Marks;
         elsif Calibre_Marks (S, D, D.Root, List) then
            Take_In (S, List, Added, Status);
         else
            --  Books' own export, of this book.
            declare
               Marks : Reader.Annotations.Vector;
            begin
               if not Storage.Exported_Marks (S, Text, Marks) then
                  Status := Errors.Unreadable_Marks;
                  return;
               end if;
               Status := Errors.OK;
               for M of Marks loop
                  if not Known (S, M) and then not (for some Other of S.Marks => Other.ID = M.ID) then
                     if S.Marks.Last_Index + S.Aside.Last_Index >= Most_Marks then
                        Status := Errors.Too_Large;
                        exit;
                     end if;
                     S.Marks.Append (M);
                     Added := Added + 1;
                  end if;
               end loop;
               if Added > 0 then
                  Reader.Resolve_Marks (S);
               end if;
               if Status = Errors.OK then
                  Status := (if Added > 0 then Errors.Marks_Imported else Errors.Nothing_Imported);
               end if;
            end;
         end if;
      end;
   end Import_Text;

   procedure Import (S : in out Reader.Session; Path : String; Added : out Natural; Status : out Errors.Code) is
   begin
      Added := 0;
      if Path = "" or else not Ada.Directories.Exists (Path)
        or else Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
        or else Ada.Directories.Size (Path) > Most_Bytes
      then
         Status := Errors.Read_Error;
         return;
      end if;
      Import_Text (S, To_String (Files.Read (Path, Most_Bytes)), Added, Status);
   exception
      when Files.File_Error | Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         Added := 0;
         Status := Errors.Read_Error;
   end Import;

end Books.Exchange;
