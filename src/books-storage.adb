with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Books.Errors;
with Books.CFI;
with Books.Locations;
with Hostkit.Fs;
with Jsonlib.Documents; use Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;
with Jsonlib.Serializers;
with Ada.Directories;
with Ada.Characters.Handling;

with Books.Pace;
package body Books.Storage is
   use type Errors.Code, Types.Occurrence_ID;
   Maximum : constant := 4_194_304;
   function Key (ID : Types.Publication_ID) return String is
      Hex : constant String := "0123456789abcdef";
      Value : String (1 .. 64);
   begin
      for I in ID'Range loop
         Value (2 * I - 1) := Hex (1 + Natural (ID (I)) / 16);
         Value (2 * I) := Hex (1 + Natural (ID (I)) mod 16);
      end loop;
      return Value;
   end Key;

   --  A mark's EPUB CFI: a point for a bookmark, a range for a highlight in
   --  one chapter, its start for one across chapters.
   function Mark_CFI (Pub : Publications.Publication; M : Reader.Annotation) return String is
     (if M.Is_Bookmark or else M.Limit.Spine /= M.First.Spine or else Length (M.Limit.Local_CFI) = 0
      then CFI.Point (Pub, M.First.Spine, To_String (M.First.Local_CFI))
      else CFI.Span (Pub, M.First.Spine, To_String (M.First.Local_CFI), To_String (M.Limit.Local_CFI)));

   --  The marks of the rendition read, then those set aside.
   function All_Marks (S : Reader.Session) return Reader.Annotations.Vector is
     (Reader.Annotations."&" (S.Marks, S.Aside));

   --  A book's saved state, as its file holds it.
   type State is record
      Position : Locations.Anchor;
      Options : Styles.Preferences;
      Marks, Aside : Reader.Annotations.Vector;
      --  Whether Position was kept in another rendition than the one read,
      --  and that rendition's package.
      Elsewhere : Boolean := False;
      Kept_In : Unbounded_String;
      Speed : Natural := 0;
   end record;

   function Encode (Pub : Publications.Publication; Value : State; Exporting : Boolean := False) return String is
      D : Document;
      Root : constant Node := D.New_Object;
      List : constant Node := D.New_Array;
      procedure Number (Obj : Node; Name : String; Value : Natural) is
      begin
         D.Set_Member (Obj, Name, D.New_Integer (Long_Long_Integer (Value)));
      end Number;
      procedure Text (Obj : Node; Name : String; Value : Unbounded_String) is
      begin
         D.Set_Member (Obj, Name, D.New_String (To_String (Value)));
      end Text;
      function Point (A : Locations.Anchor) return Node is
         Obj : constant Node := D.New_Object;
      begin
         Number (Obj, "spine", Positive (A.Spine));
         Number (Obj, "node", A.Node);
         Number (Obj, "scalar", A.Scalar);
         Number (Obj, "offset", A.Offset);
         if A.Text_Offset >= 0 then
            Number (Obj, "text_offset", A.Text_Offset);
         end if;
         if Length (A.Local_CFI) > 0 then
            Text (Obj, "cfi", A.Local_CFI);
         end if;
         Text (Obj, "path", A.Path);
         Text (Obj, "id", A.ID);
         Text (Obj, "prefix", A.Prefix);
         Text (Obj, "suffix", A.Suffix);
         D.Set_Member (Obj, "affinity", D.New_String (A.Side'Image));
         return Obj;
      end Point;
   begin
      Number (Root, "schema", 1);
      D.Set_Member (Root, "sha256", D.New_String (Key (Pub.ID)));
      if Exporting then
         Text (Root, "title", Pub.Title);
         Text (Root, "author", Pub.Creator);
      else
         Number (Root, "size", Value.Options.Base_Size);
         D.Set_Member (Root, "publisher", D.New_Boolean (Value.Options.Publisher));
         D.Set_Member (Root, "position", Point (Value.Position));
         Text (Root, "rendition", (if Value.Elsewhere then Value.Kept_In else Pub.Package_Path));
         if Value.Speed in Pace.Speed then
            Number (Root, "reading_speed", Value.Speed);
         end if;
      end if;
      for M of Reader.Annotations."&" (Value.Marks, Value.Aside) loop
         declare
            Obj : constant Node := D.New_Object;
            Here : constant Boolean := Length (M.Rendition) = 0;
         begin
            Text (Obj, "id", M.ID);
            Text (Obj, "created", M.Created);
            Text (Obj, "modified", M.Modified);
            Text (Obj, "note", M.Note);
            Text (Obj, "quote", M.Quote);
            D.Set_Member (Obj, "bookmark", D.New_Boolean (M.Is_Bookmark));
            D.Set_Member (Obj, "color", D.New_String (M.Color'Image));
            D.Set_Member (Obj, "first", Point (M.First));
            D.Set_Member (Obj, "limit", Point (M.Limit));
            --  The rendition it was made in: the one read, or one set aside.
            Text (Obj, "rendition", (if Here then Pub.Package_Path else M.Rendition));
            if Exporting and then Here and then Length (M.First.Local_CFI) > 0 then
               --  For other reading systems: the mark's EPUB CFI, and its
               --  end's where it ends in another chapter.
               Text (Obj, "epubcfi", To_Unbounded_String (Mark_CFI (Pub, M)));
               if not M.Is_Bookmark and then M.Limit.Spine /= M.First.Spine and then Length (M.Limit.Local_CFI) > 0
               then
                  Text (Obj, "epubcfi_end",
                        To_Unbounded_String (CFI.Point (Pub, M.Limit.Spine, To_String (M.Limit.Local_CFI))));
               end if;
            end if;
            D.Append (List, Obj);
         end;
      end loop;
      D.Set_Member (Root, "annotations", List);
      return Jsonlib.Serializers.To_String (D, Root);
   end Encode;

   function Snapshot (S : Reader.Session; Exporting : Boolean := False) return String is
      Value : State;
   begin
      if not Exporting then
         Value.Position := Locations.Capture (S.Doc, Reader.Here (S).Offset);
      end if;
      Value.Options := S.Options;
      Value.Marks := S.Marks;
      Value.Aside := S.Aside;
      Value.Speed := S.Reading_Speed;
      return Encode (S.Pub, Value, Exporting);
   end Snapshot;

   Bad : exception;
   --  Exported: a file Export wrote (Exporting), which keeps no place or
   --  options: only its marks are read.
   function Decode (Data : String; Pub : Publications.Publication; Options : Styles.Preferences;
                    Value : out State; Exported : Boolean := False) return Outcome is
      D : Document;
      Error : Jsonlib.Errors.Error_Info;
      Root, List : Node;
      function Member (Obj : Node; Name : String; Kind : Value_Kind) return Node is
         N : constant Node := D.Member (Obj, Name);
      begin
         if not Is_Present (N) or else D.Kind (N) /= Kind then
            raise Bad;
         end if;
         return N;
      end Member;
      function Number (Obj : Node; Name : String) return Natural is
        (Natural (D.As_Integer (Member (Obj, Name, Integer_Value))));
      function Text (Obj : Node; Name : String; Max : Positive) return Unbounded_String is
         V : constant String := D.As_String (Member (Obj, Name, String_Value));
      begin
         if V'Length > Max then
            raise Bad;
         end if;
         return To_Unbounded_String (V);
      end Text;
      --  Here: whether it is of the rendition read, whose spine it must fit.
      function Point (Obj : Node; Name : String; Here : Boolean := True) return Locations.Anchor is
         A : Locations.Anchor;
         N : constant Node := Member (Obj, Name, Object_Value);
      begin
         A.Spine := Types.Occurrence_ID (Number (N, "spine"));
         A.Path := Text (N, "path", 4096);
         if Here and then (Positive (A.Spine) > Pub.Spine.Last_Index or else
                           Pub.Manifest (Pub.Spine (Positive (A.Spine)).Reference).Path /= A.Path)
         then
            raise Bad;
         end if;
         A.Node := Number (N, "node");
         A.Scalar := Number (N, "scalar");
         A.Offset := Number (N, "offset");
         A.Text_Offset := (if Is_Present (D.Member (N, "text_offset")) then Number (N, "text_offset") else -1);
         if Is_Present (D.Member (N, "cfi")) then
            A.Local_CFI := Text (N, "cfi", 4096);
         end if;
         A.ID := Text (N, "id", 256);
         A.Prefix := Text (N, "prefix", 32);
         A.Suffix := Text (N, "suffix", 32);
         A.Side := Types.Affinity'Value (To_String (Text (N, "affinity", 8)));
         return A;
      end Point;
   begin
      Value := (others => <>);
      Jsonlib.Parsers.Parse (Data, D, Error, (Max_Depth => 8, Max_Length => Maximum, others => <>));
      if Jsonlib.Errors.Failed (Error) or else D.Kind (D.Root) /= Object_Value then
         return Invalid;
      end if;
      Root := D.Root;
      if D.As_Integer (Member (Root, "schema", Integer_Value)) > 1 then
         return Newer_Schema;
      elsif Number (Root, "schema") /= 1 or else Text (Root, "sha256", 64) /= Key (Pub.ID) then
         return Invalid;
      end if;
      Value.Options := Options;
      if not Exported then
         Value.Options.Base_Size := Number (Root, "size");
         Value.Options.Publisher := D.As_Boolean (Member (Root, "publisher", Boolean_Value));
         Value.Elsewhere := Is_Present (D.Member (Root, "rendition"))
           and then Text (Root, "rendition", 4096) /= Pub.Package_Path;
         if Value.Elsewhere then
            Value.Kept_In := Text (Root, "rendition", 4096);
         end if;
         Value.Position := Point (Root, "position", Here => not Value.Elsewhere);
         if Is_Present (D.Member (Root, "reading_speed")) and then Number (Root, "reading_speed") in Pace.Speed then
            Value.Speed := Number (Root, "reading_speed");
         end if;
      end if;
      List := Member (Root, "annotations", Array_Value);
      if D.Length (List) > 256 then
         return Invalid;
      end if;
      for I in 1 .. D.Length (List) loop
         declare
            Obj : constant Node := D.Element (List, I);
            M : Reader.Annotation;
         begin
            if D.Kind (Obj) /= Object_Value then
               raise Bad;
            end if;
            M.ID := Text (Obj, "id", 32);
            M.Created := Text (Obj, "created", 40);
            M.Modified := Text (Obj, "modified", 40);
            M.Note := Text (Obj, "note", 4096);
            M.Quote := Text (Obj, "quote", 512);
            M.Is_Bookmark := D.As_Boolean (Member (Obj, "bookmark", Boolean_Value));
            M.Color := Reader.Tint'Value (To_String (Text (Obj, "color", 12)));
            if Is_Present (D.Member (Obj, "rendition")) and then Text (Obj, "rendition", 4096) /= Pub.Package_Path then
               --  A mark of another rendition, kept aside as it is.
               M.Rendition := Text (Obj, "rendition", 4096);
            end if;
            M.First := Point (Obj, "first", Here => Length (M.Rendition) = 0);
            M.Limit := Point (Obj, "limit", Here => Length (M.Rendition) = 0);
            if Length (M.ID) /= 32 or else (for some Other of Value.Marks => Other.ID = M.ID)
              or else (for some Other of Value.Aside => Other.ID = M.ID)
              or else M.First.Spine > M.Limit.Spine
              or else (Length (M.Rendition) > 0 and then M.First.Spine = M.Limit.Spine
                       and then M.First.Offset > M.Limit.Offset)
            then
               raise Bad;
            elsif Length (M.Rendition) > 0 then
               Value.Aside.Append (M);
            elsif (if M.First.Spine = M.Limit.Spine then M.First.Offset > M.Limit.Offset
                       else M.Is_Bookmark or else not Pub.Spine (Positive (M.First.Spine)).Linear
                         or else not Pub.Spine (Positive (M.Limit.Spine)).Linear)
            then
               raise Bad;
            else
               Value.Marks.Append (M);
            end if;
         end;
      end loop;
      return Saved;
   exception
      when Bad | Constraint_Error => return Invalid;
   end Decode;

   function Exported_Marks (S : Reader.Session; Data : String; Marks : out Reader.Annotations.Vector) return Boolean is
      Value : State;
   begin
      Marks.Clear;
      if Decode (Data, S.Pub, S.Options, Value, Exported => True) /= Saved then
         return False;
      end if;
      Marks.Move (Value.Marks);
      return True;
   exception
      when others => return False;
   end Exported_Marks;

   function Save (Store : Files.Owner; S : in out Reader.Session; Reset : Boolean := False) return Outcome is
      Item : Pending_Save := Capture (S, Reset);
      Status : constant Outcome := Commit (Store, Item);
   begin
      if Status = Saved then
         if Item.Merged then
            Adopt (S, Item);
         else
            S.Kept := Item.Written;
         end if;
      end if;
      return Status;
   end Save;

   function Written (Item : Pending_Save) return String is (To_String (Item.Written));
   function Taken_In (Item : Pending_Save) return Boolean is (Item.Merged);

   procedure Adopt (S : in out Reader.Session; Item : Pending_Save) is
      Value : State;
   begin
      if Decode (To_String (Item.Written), S.Pub, S.Options, Value) = Saved then
         S.Marks.Move (Value.Marks);
         S.Aside.Move (Value.Aside);
         Reader.Resolve_Marks (S);
         if S.Current_Mark > S.Marks.Last_Index then
            S.Current_Mark := 0;
         end if;
         --  What this tab shows now: the place and options it has, the marks
         --  taken in. A later save tells what changed since from it.
         S.Kept := To_Unbounded_String (Snapshot (S));
      end if;
   exception
      when others => null;
   end Adopt;

   function Same_Place (A, B : Locations.Anchor) return Boolean is
     (A.Spine = B.Spine and then A.Offset = B.Offset and then A.Path = B.Path);

   --  Base, Mine, Theirs merged as Commit tells.
   function Merge (Base, Mine, Theirs : State) return State is
      use type Reader.Annotation;
      Result : State := Mine;
      function Find (List : Reader.Annotations.Vector; ID : Unbounded_String; Found : out Reader.Annotation)
        return Boolean is
      begin
         for M of List loop
            if M.ID = ID then
               Found := M;
               return True;
            end if;
         end loop;
         return False;
      end Find;
      function Find (Value : State; ID : Unbounded_String; Found : out Reader.Annotation) return Boolean is
        (Find (Value.Marks, ID, Found) or else Find (Value.Aside, ID, Found));
      procedure Merge_List (Mine_List, Theirs_List : Reader.Annotations.Vector;
                            Into : out Reader.Annotations.Vector) is
         B, T, M : Reader.Annotation;
      begin
         Into.Clear;
         for Item of Mine_List loop
            declare
               In_Base : constant Boolean := Find (Base, Item.ID, B);
            begin
               if Find (Theirs, Item.ID, T) then
                  Into.Append ((if In_Base and then Item = B then T else Item));
               elsif not In_Base or else Item /= B then
                  --  New here, or changed here where the other deleted it.
                  Into.Append (Item);
               end if;
            end;
         end loop;
         for Item of Theirs_List loop
            declare
               In_Base : constant Boolean := Find (Base, Item.ID, B);
            begin
               if not Find (Mine, Item.ID, M) and then (not In_Base or else Item /= B) then
                  --  New there, or changed there where this one deleted it.
                  Into.Append (Item);
               end if;
            end;
         end loop;
      end Merge_List;
   begin
      if Same_Place (Mine.Position, Base.Position) and then Mine.Elsewhere = Base.Elsewhere then
         Result.Position := Theirs.Position;
         Result.Elsewhere := Theirs.Elsewhere;
         Result.Kept_In := Theirs.Kept_In;
      end if;
      if Mine.Options.Base_Size = Base.Options.Base_Size then
         Result.Options.Base_Size := Theirs.Options.Base_Size;
      end if;
      if Mine.Options.Publisher = Base.Options.Publisher then
         Result.Options.Publisher := Theirs.Options.Publisher;
      end if;
      if Mine.Speed = Base.Speed then
         Result.Speed := Theirs.Speed;
      end if;
      Merge_List (Mine.Marks, Theirs.Marks, Result.Marks);
      Merge_List (Mine.Aside, Theirs.Aside, Result.Aside);
      --  The file holds no more: those taken in from the other dropped first.
      while Result.Marks.Last_Index + Result.Aside.Last_Index > 256 loop
         if Result.Aside.Last_Index > Mine.Aside.Last_Index then
            Result.Aside.Delete_Last;
         else
            Result.Marks.Delete_Last;
         end if;
      end loop;
      return Result;
   end Merge;

   function Capture (S : Reader.Session; Reset : Boolean := False) return Pending_Save is
   begin
      if not S.Writable or else S.Loading or else S.Status /= Errors.OK then
         return (others => <>);
      end if;
      return (Data => To_Unbounded_String (Snapshot (S)), Pub => S.Pub, Options => S.Options, Reset => Reset,
              Base => S.Kept, others => <>);
   exception
      when others => return (others => <>);
   end Capture;

   function Commit (Store : Files.Owner; Item : in out Pending_Save) return Outcome is
      Path : constant String := Files.Folder (Store) & Key (Item.Pub.ID) & ".json";
      Reset : constant Boolean := Item.Reset;
      Previous : State;
      Guard : Files.Hold;
      Data : Unbounded_String := Item.Data;
   begin
      Item.Written := Null_Unbounded_String;
      Item.Merged := False;
      if Files.Folder (Store) = "" or else Length (Item.Data) not in 1 .. Maximum
        or else not Files.Lock (Files.Folder (Store), Guard)
      then
         return Unavailable;
      end if;
      if not Hostkit.Fs.Entry_Is_Absent (Path) then
         declare
            Old : constant String := To_String (Files.Read (Path, Maximum));
            Status : constant Outcome := Decode (Old, Item.Pub, Item.Options, Previous);
            Base, Mine : State;
         begin
            if Status /= Saved then
               return Status;
            elsif not Reset and then Old /= To_String (Item.Base) and then Old /= To_String (Data)
              and then Decode (To_String (Data), Item.Pub, Item.Options, Mine) = Saved
            then
               --  Saved by another Books since the tab read it: taken in. With
               --  nothing read before, every note is new and the rest the tab's.
               if Length (Item.Base) = 0 or else Decode (To_String (Item.Base), Item.Pub, Item.Options, Base) /= Saved
               then
                  Base := Mine;
                  Base.Marks.Clear;
                  Base.Aside.Clear;
               end if;
               Data := To_Unbounded_String (Encode (Item.Pub, Merge (Base, Mine, Previous)));
               Item.Merged := Data /= Item.Data;
               if Length (Data) > Maximum then
                  return Unavailable;
               end if;
            end if;
            if not Reset and then Old = To_String (Data) then
               Item.Written := Data;
               return Saved;
            elsif not Reset and then not Files.Write (Path & ".bak", Old, True) then
               return Unavailable;
            end if;
         end;
      end if;
      if Reset and then not Files.Write (Path & ".bak", To_String (Data), True) then
         return Unavailable;
      elsif Files.Write (Path, To_String (Data), True) then
         Item.Written := Data;
         return Saved;
      end if;
      return Unavailable;
   exception
      when others => return Unavailable;
   end Commit;

   function Load (Store : Files.Owner; S : in out Reader.Session; Font : in out Textrender.Renderer) return Outcome is
      Path : constant String := Files.Folder (Store) & Key (S.Pub.ID) & ".json";
      Value : State;
      Status : Outcome;
      Old : constant Styles.Preferences := S.Options;
      Text : Unbounded_String;
   begin
      S.Writable := False;
      S.Kept := Null_Unbounded_String;
      if Files.Folder (Store) = "" or else S.Loading or else S.Status /= Errors.OK then
         return Unavailable;
      elsif Hostkit.Fs.Entry_Is_Absent (Path) and then Hostkit.Fs.Entry_Is_Absent (Path & ".bak") then
         S.Writable := True;
         return Absent;
      end if;
      if not Hostkit.Fs.Entry_Is_Absent (Path) then
         Text := Files.Read (Path, Maximum);
      end if;
      Status := (if Hostkit.Fs.Entry_Is_Absent (Path) then Invalid
                 else Decode (To_String (Text), S.Pub, S.Options, Value));
      if Status = Invalid and then not Hostkit.Fs.Entry_Is_Absent (Path & ".bak") then
         declare
            Backup : constant String := To_String (Files.Read (Path & ".bak", Maximum));
         begin
            if Decode (Backup, S.Pub, S.Options, Value) = Saved then
               if not Hostkit.Fs.Entry_Is_Absent (Path) and then
                 not Hostkit.Fs.Move_No_Replace (Path, Path & ".broken-" & Files.Random_ID)
               then
                  return Unavailable;
               end if;
               if not Files.Write (Path, Backup) then
                  return Unavailable;
               end if;
               Text := To_Unbounded_String (Backup);
               Status := Recovered;
            end if;
         end;
      end if;
      if Status in Saved | Recovered then
         S.Options := Value.Options;
         S.Reading_Speed := Value.Speed;
         if Value.Elsewhere then
            --  Kept in another rendition: where this one opened, with the size
            --  and styles kept.
            Reader.Apply_Defaults (S, Font, S.Options.Base_Size, S.Options.Publisher);
         else
            Reader.Restore (S, Font, Value.Position);
         end if;
         if S.Notice /= Errors.OK then
            S.Options := Old;
            return Invalid;
         end if;
         S.Marks.Move (Value.Marks);
         S.Aside.Move (Value.Aside);
         Reader.Resolve_Marks (S);
         S.Current_Mark := 0;
         S.Writable := True;
         S.Kept := Text;
      end if;
      return Status;
   exception
      when others => return Unavailable;
   end Load;

   function Export (S : Reader.Session; Path : String; Markdown : Boolean; Replace : Boolean := False) return Boolean is
      Result : Unbounded_String;
      LF : constant Character := ASCII.LF;
      procedure Plain (Value : Unbounded_String) is
      begin
         for C of To_String (Value) loop
            if C in '!' .. '/' | ':' .. '@' | '[' .. '`' | '{' .. '~' then
               Append (Result, '\');
            end if;
            Append (Result, (if C < ' ' then ' ' else C));
         end loop;
      end Plain;
   begin
      if Path = "" or else S.Status /= Errors.OK or else S.Loading
        or else Ada.Characters.Handling.To_Lower (Ada.Directories.Extension (Path)) in "epub" | "cbz"
        or else Ada.Directories.Full_Name (Path) = Ada.Directories.Full_Name (To_String (S.Path))
      then
         return False;
      elsif not Markdown then
         return Files.Write (Path, Snapshot (S, True), Replace);
      end if;
      Append (Result, "# ");
      Plain (S.Pub.Title);
      Append (Result, LF & LF);
      Plain (S.Pub.Creator);
      Append (Result, LF);
      for M of All_Marks (S) loop
         Append (Result, LF & "## ");
         Plain (M.First.Path);
         Append (Result, " (" & M.First.Spine'Image & "," & M.First.Offset'Image & ")");
         if not M.Is_Bookmark then
            Append (Result, " - ");
            Plain (M.Limit.Path);
            Append (Result, " (" & M.Limit.Spine'Image & "," & M.Limit.Offset'Image & ")");
         end if;
         if Length (M.Rendition) > 0 then
            Append (Result, LF & LF & "(");
            Plain (M.Rendition);
            Append (Result, ")");
         elsif Length (M.First.Local_CFI) > 0 then
            Append (Result, LF & LF & "`" & Mark_CFI (S.Pub, M) & "`");
         end if;
         Append (Result, LF & LF & "> ");
         Plain (M.Quote);
         Append (Result, LF & LF);
         Plain (M.Note);
         Append (Result, LF);
      end loop;
      return Files.Write (Path, To_String (Result), Replace);
   exception
      when others => return False;
   end Export;
end Books.Storage;
