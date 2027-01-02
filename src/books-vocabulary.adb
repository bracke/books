with Ada.Calendar.Formatting;
with Ada.Characters.Handling;
with Ada.Directories;
with Hostkit.Fs;
with Books.Sentences;
with Guikit.Utf8;
with Jsonlib.Documents; use Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Jsonlib.Serializers;

with Books.Containers;

package body Books.Vocabulary is
   --  The file's most bytes: 2 000 words of their most, and room.
   Maximum : constant := 4 * 1_048_576;
   Bad : exception;

   function Lower (Value : String) return String renames Ada.Characters.Handling.To_Lower;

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

   --  Value with its white space runs as one space, its ends trimmed.
   function Plain (Value : String) return String is
      Result : Unbounded_String;
      Space : Boolean := True;
   begin
      for C of Value loop
         if C in ' ' | ASCII.LF | ASCII.CR | ASCII.HT | ASCII.NUL .. ASCII.BS | ASCII.VT .. ASCII.FF
           | ASCII.SO .. ASCII.US
         then
            Space := Length (Result) > 0;
         else
            if Space and then Length (Result) > 0 then
               Append (Result, ' ');
            end if;
            Space := False;
            Append (Result, C);
         end if;
      end loop;
      return To_String (Result);
   end Plain;

   function Same_Word (E : Word_Entry; Word, Language : String) return Boolean is
     (Lower (To_String (E.Word)) = Lower (Word) and then Lower (To_String (E.Language)) = Lower (Language));

   procedure Add (L : in out Log; Word, Language, Context, Book, Path, Spot : String; Now : String := "") is
      W : constant String := Cut (Plain (Word), Most_Word);
      Item : Word_Entry;
      Time : constant String :=
        (if Now /= "" then Now
         else Ada.Calendar.Formatting.Image (Ada.Calendar.Clock, Include_Time_Fraction => True));
   begin
      if W = "" or else not Guikit.Utf8.Is_Valid (W) then
         return;
      end if;
      for I in 1 .. L.Words.Last_Index loop
         if Same_Word (L.Words (I), W, Language) then
            Item := L.Words (I);
            Item.Looks := (if Item.Looks = Positive'Last then Item.Looks else Item.Looks + 1);
            L.Words.Delete (I);
            exit;
         end if;
      end loop;
      if Length (Item.ID) = 0 then
         Item.ID := To_Unbounded_String (Files.Random_ID);
         Item.Word := To_Unbounded_String (W);
         Item.Language := To_Unbounded_String (Cut (Language, 35));
      end if;
      Item.Context := To_Unbounded_String (Cut (Plain (Context), Most_Context));
      Item.Book := To_Unbounded_String (Cut (Plain (Book), 512));
      Item.Path := To_Unbounded_String (Cut (Path, 4096));
      Item.Spot := To_Unbounded_String (Cut (Spot, 4096));
      Item.Added := To_Unbounded_String (Time);
      L.Words.Append (Item);
      while L.Words.Last_Index > Most_Words loop
         L.Words.Delete_First;
      end loop;
      L.Dirty := True;
   end Add;

   function Find (L : Log; ID : String) return Natural is
   begin
      for I in 1 .. L.Words.Last_Index loop
         if L.Words (I).ID = ID then
            return I;
         end if;
      end loop;
      return 0;
   end Find;

   procedure Remove (L : in out Log; ID : String) is
      I : constant Natural := Find (L, ID);
   begin
      if I > 0 then
         L.Words.Delete (I);
         L.Dirty := True;
      end if;
   end Remove;

   function Context_Of (Text : String; First, Limit : Natural) return String is
      From : Natural := 0;
      S_First, S_Limit : Natural;
      Word_End : constant Natural := Natural'Max (First, Limit);
   begin
      if Text'Length = 0 or else First > Text'Length then
         return "";
      end if;
      --  Sentences until the one the word ends in.
      while Sentences.Next (Text, From, S_First, S_Limit) loop
         if S_Limit >= Word_End or else S_Limit >= Text'Length then
            exit;
         end if;
         exit when S_Limit <= From;
         From := S_Limit;
      end loop;
      if S_Limit < Word_End or else S_First > First then
         --  The word is not in one sentence: what is around it.
         S_First := (if First > Most_Context / 2 then First - Most_Context / 2 else 0);
         S_Limit := Natural'Min (Text'Length, Word_End + Most_Context / 2);
      end if;
      --  At most Most_Context bytes, the word kept in the middle.
      if S_Limit - S_First > Most_Context then
         declare
            Half : constant Natural := (Most_Context - Natural'Min (Most_Context, Word_End - First)) / 2;
         begin
            S_First := Natural'Max (S_First, (if First > Half then First - Half else 0));
            S_Limit := Natural'Min (S_Limit, S_First + Most_Context);
         end;
      end if;
      --  Whole characters at both ends.
      while S_First > 0 and then S_First < Text'Length
        and then Character'Pos (Text (Text'First + S_First)) in 128 .. 191
      loop
         S_First := S_First - 1;
      end loop;
      while S_Limit < Text'Length and then Character'Pos (Text (Text'First + S_Limit)) in 128 .. 191 loop
         S_Limit := S_Limit - 1;
      end loop;
      return Plain (Text (Text'First + S_First .. Text'First + S_Limit - 1));
   end Context_Of;

   function Encode (L : Log) return String is
      D : Document;
      Root : constant Node := D.New_Object;
      List : constant Node := D.New_Array;
   begin
      D.Set_Member (Root, "schema", D.New_Integer (1));
      for E of L.Words loop
         declare
            Obj : constant Node := D.New_Object;
            procedure Text (Name : String; Value : Unbounded_String) is
            begin
               D.Set_Member (Obj, Name, D.New_String (To_String (Value)));
            end Text;
         begin
            Text ("id", E.ID);
            Text ("word", E.Word);
            Text ("language", E.Language);
            Text ("context", E.Context);
            Text ("book", E.Book);
            Text ("path", E.Path);
            Text ("spot", E.Spot);
            Text ("added", E.Added);
            D.Set_Member (Obj, "looks", D.New_Integer (Long_Long_Integer (E.Looks)));
            D.Append (List, Obj);
         end;
      end loop;
      D.Set_Member (Root, "words", List);
      D.Set_Root (Root);
      return Jsonlib.Serializers.To_String (D, (Form => Jsonlib.Serializers.Pretty, Indent => 2, others => <>));
   end Encode;

   function Decode (Data : String; L : out Log) return Boolean is
      D : Document;
      Error : Jsonlib.Errors.Error_Info;
      function Member (Obj : Node; Name : String; Kind : Value_Kind) return Node is
         N : constant Node := D.Member (Obj, Name);
      begin
         if not Is_Present (N) or else D.Kind (N) /= Kind then
            raise Bad;
         end if;
         return N;
      end Member;
      function Text (Obj : Node; Name : String; Limit : Positive) return Unbounded_String is
         Value : constant String := D.As_String (Member (Obj, Name, String_Value));
      begin
         if Value'Length > Limit or else not Guikit.Utf8.Is_Valid (Value) then
            raise Bad;
         end if;
         return To_Unbounded_String (Value);
      end Text;
   begin
      L := (others => <>);
      if Data'Length > Maximum then
         return False;
      end if;
      Jsonlib.Parsers.Parse (Data, D, Error, (Max_Depth => 4, Max_Length => Maximum, others => <>));
      if Jsonlib.Errors.Failed (Error) or else D.Kind (D.Root) /= Object_Value
        or else D.As_Integer (Member (D.Root, "schema", Integer_Value)) /= 1
      then
         L := (others => <>);
         return False;
      end if;
      declare
         List : constant Node := Member (D.Root, "words", Array_Value);
      begin
         if D.Length (List) > Most_Words then
            raise Bad;
         end if;
         for I in 1 .. D.Length (List) loop
            declare
               Obj : constant Node := D.Element (List, I);
               E : Word_Entry;
               Looks : Long_Long_Integer;
            begin
               if D.Kind (Obj) /= Object_Value then
                  raise Bad;
               end if;
               E.ID := Text (Obj, "id", 64);
               E.Word := Text (Obj, "word", Most_Word);
               E.Language := Text (Obj, "language", 35);
               E.Context := Text (Obj, "context", Most_Context);
               E.Book := Text (Obj, "book", 512);
               E.Path := Text (Obj, "path", 4096);
               E.Spot := Text (Obj, "spot", 4096);
               E.Added := Text (Obj, "added", 64);
               Looks := D.As_Integer (Member (Obj, "looks", Integer_Value));
               if Length (E.ID) = 0 or else Length (E.Word) = 0
                 or else Looks not in 1 .. Long_Long_Integer (Positive'Last)
                 or else Find (L, To_String (E.ID)) > 0
               then
                  raise Bad;
               end if;
               E.Looks := Positive (Looks);
               L.Words.Append (E);
            end;
         end loop;
      end;
      return True;
   exception
      when Bad | Constraint_Error =>
         L := (others => <>);
         return False;
   end Decode;

   function Load (Store : Files.Owner; L : out Log) return Boolean is
      Path : constant String := Files.Folder (Store) & "vocabulary.json";
   begin
      L := (others => <>);
      if Files.Folder (Store) = "" then
         return False;
      elsif Hostkit.Fs.Entry_Is_Absent (Path) and then Hostkit.Fs.Entry_Is_Absent (Path & ".bak") then
         return True;
      elsif not Hostkit.Fs.Entry_Is_Absent (Path) and then Decode (To_String (Files.Read (Path, Maximum)), L) then
         L.Kept := Files.Read (Path, Maximum);
         return True;
      elsif not Hostkit.Fs.Entry_Is_Absent (Path & ".bak")
        and then Decode (To_String (Files.Read (Path & ".bak", Maximum)), L)
      then
         --  The damaged file set aside, the backup taken in its place.
         if not Hostkit.Fs.Entry_Is_Absent (Path) then
            if not Hostkit.Fs.Move_No_Replace (Path, Path & ".broken-" & Files.Random_ID) then
               L := (others => <>);
               return False;
            end if;
         end if;
         L.Dirty := True;
         return True;
      end if;
      L := (others => <>);
      return False;
   exception
      when others =>
         L := (others => <>);
         return False;
   end Load;

   function Merge (Base, Mine, Theirs : Log) return Log is
      Result : Log := Theirs;
   begin
      --  The words Mine removed.
      for E of Base.Words loop
         if Find (Mine, To_String (E.ID)) = 0 then
            Remove (Result, To_String (E.ID));
         end if;
      end loop;
      --  The words Mine added or looked up again, in its order.
      for E of Mine.Words loop
         declare
            Before : constant Natural := Find (Base, To_String (E.ID));
         begin
            if Before = 0 or else Base.Words (Before).Looks /= E.Looks or else Base.Words (Before).Added /= E.Added
            then
               declare
                  Item : Word_Entry := E;
                  Same : Natural := Find (Result, To_String (E.ID));
               begin
                  if Same = 0 then
                     --  The same word another Books noted under its own ID.
                     for I in 1 .. Result.Words.Last_Index loop
                        if Same_Word (Result.Words (I), To_String (E.Word), To_String (E.Language)) then
                           Same := I;
                           exit;
                        end if;
                     end loop;
                  end if;
                  if Same > 0 then
                     declare
                        Other : constant Word_Entry := Result.Words (Same);
                        Mine_Since : constant Natural :=
                          Integer'Max (0, E.Looks - (if Before = 0 then 0 else Base.Words (Before).Looks));
                     begin
                        Item.ID := Other.ID;
                        Item.Looks := Natural'Min (Positive'Last - Mine_Since, Other.Looks) + Mine_Since;
                        if Other.Added > E.Added then
                           Item.Context := Other.Context;
                           Item.Book := Other.Book;
                           Item.Path := Other.Path;
                           Item.Spot := Other.Spot;
                           Item.Added := Other.Added;
                        end if;
                        Result.Words.Delete (Same);
                     end;
                  end if;
                  Result.Words.Append (Item);
               end;
            end if;
         end;
      end loop;
      while Result.Words.Last_Index > Most_Words loop
         Result.Words.Delete_First;
      end loop;
      Result.Dirty := True;
      Result.Kept := Theirs.Kept;
      return Result;
   end Merge;

   function Save (Store : Files.Owner; L : in out Log) return Boolean is
      Path : constant String := Files.Folder (Store) & "vocabulary.json";
      Guard : Files.Hold;
   begin
      if not L.Dirty then
         return True;
      elsif Files.Folder (Store) = "" or else not Files.Lock (Files.Folder (Store), Guard) then
         return False;
      end if;
      if not Hostkit.Fs.Entry_Is_Absent (Path) then
         declare
            Before : constant String := To_String (Files.Read (Path, Maximum));
            Old, Base : Log;
         begin
            if Decode (Before, Old) then
               if Before /= To_String (L.Kept) then
                  --  Noted by another Books since this one read it: taken in.
                  if Length (L.Kept) = 0 or else not Decode (To_String (L.Kept), Base) then
                     Base := (others => <>);
                  end if;
                  L := Merge (Base, L, Old);
               end if;
               if not Files.Write (Path & ".bak", Before, True) then
                  return False;
               end if;
            end if;
         end;
      end if;
      declare
         Data : constant String := Encode (L);
      begin
         if Files.Write (Path, Data, True) then
            L.Dirty := False;
            L.Kept := To_Unbounded_String (Data);
            return True;
         end if;
         return False;
      end;
   exception
      when others => return False;
   end Save;

   function Format_Of (Path : String) return Format is
      Extension : constant String := Lower (Ada.Directories.Extension (Path));
   begin
      return (if Extension in "tsv" | "txt" then Anki elsif Extension = "csv" then CSV else Markdown);
   end Format_Of;

   --  Value with tabs and line breaks as spaces, for a tab-separated field.
   function Field (Value : String) return String is
      Result : String := Value;
   begin
      for C of Result loop
         if C in ASCII.HT | ASCII.LF | ASCII.CR then
            C := ' ';
         end if;
      end loop;
      return Result;
   end Field;

   function HTML (Value : String) return String is
      Result : Unbounded_String;
   begin
      for C of Value loop
         case C is
            when '&' => Append (Result, "&amp;");
            when '<' => Append (Result, "&lt;");
            when '>' => Append (Result, "&gt;");
            when others => Append (Result, C);
         end case;
      end loop;
      return To_String (Result);
   end HTML;

   --  Context with each Word in it (case aside, ASCII letters) between Before and After.
   function Marked (Context, Word, Before, After : String; Escape : Boolean) return String is
      Low : constant String := Lower (Context);
      W : constant String := Lower (Word);
      Result : Unbounded_String;
      I : Positive := Context'First;
      function Part (Value : String) return String is (if Escape then HTML (Value) else Value);
   begin
      if W = "" then
         return Part (Context);
      end if;
      while I <= Context'Last loop
         if I + W'Length - 1 <= Context'Last and then Low (I .. I + W'Length - 1) = W then
            Append (Result, Before & Part (Context (I .. I + W'Length - 1)) & After);
            I := I + W'Length;
         else
            declare
               Next : Positive := I + 1;
            begin
               while Next <= Context'Last and then Character'Pos (Context (Next)) in 128 .. 191 loop
                  Next := Next + 1;
               end loop;
               Append (Result, Part (Context (I .. Next - 1)));
               I := Next;
            end;
         end if;
      end loop;
      return To_String (Result);
   end Marked;

   function CSV_Field (Value : String) return String is
      Result : Unbounded_String := To_Unbounded_String ("""");
   begin
      for C of Value loop
         if C = '"' then
            Append (Result, """""");
         else
            Append (Result, C);
         end if;
      end loop;
      return To_String (Result) & """";
   end CSV_Field;

   function Export_Text (L : Log; Kind : Format) return String is
      Result : Unbounded_String;
      CRLF : constant String := ASCII.CR & ASCII.LF;
   begin
      case Kind is
         when Anki =>
            Append (Result, "#separator:tab" & ASCII.LF & "#html:true" & ASCII.LF);
         when CSV =>
            Append (Result, "Word,Sentence,Book,Language,Looked up,Times" & CRLF);
         when Markdown =>
            Append (Result, "# Vocabulary" & ASCII.LF);
      end case;
      for E of reverse L.Words loop
         declare
            Word : constant String := To_String (E.Word);
            Context : constant String := To_String (E.Context);
            Book : constant String := To_String (E.Book);
         begin
            case Kind is
               when Anki =>
                  Append (Result, Field (HTML (Word)) & ASCII.HT & Field (Marked (Context, Word, "<b>", "</b>", True))
                          & ASCII.HT & Field (HTML (Book)) & ASCII.LF);
               when CSV =>
                  Append (Result, CSV_Field (Word) & "," & CSV_Field (Context) & "," & CSV_Field (Book) & ","
                          & CSV_Field (To_String (E.Language)) & "," & CSV_Field (To_String (E.Added)) & ","
                          & CSV_Field (Ada.Strings.Unbounded.Trim (To_Unbounded_String (E.Looks'Image),
                                                                   Ada.Strings.Left).To_String) & CRLF);
               when Markdown =>
                  Append (Result, ASCII.LF & "## " & Field (Word) & ASCII.LF & ASCII.LF);
                  if Context /= "" then
                     Append (Result, "> " & Field (Marked (Context, Word, "**", "**", False)) & ASCII.LF & ASCII.LF);
                  end if;
                  if Book /= "" then
                     Append (Result, "*" & Field (Book) & "*" & ASCII.LF);
                  end if;
            end case;
         end;
      end loop;
      return To_String (Result);
   end Export_Text;

   function Export (L : Log; Path : String; Replace : Boolean := False) return Boolean is
   begin
      if Path = "" or else Containers.Is_Book_Name (Path) or else Lower (Ada.Directories.Extension (Path)) = "json" then
         return False;
      end if;
      return Files.Write (Path, Export_Text (L, Format_Of (Path)), Replace);
   exception
      when others => return False;
   end Export;
end Books.Vocabulary;
