with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Guikit.Utf8;
with Hostkit.Fs;
with Tomllib.Documents; use Tomllib.Documents;
with Tomllib.Errors;
with Tomllib.Parsers;
with Tomllib.Serializers;

package body Books.Settings is
   procedure Remember (Value : in out Config; Path : String) is
      Name : constant String := Ada.Directories.Full_Name (Path);
      Index : constant Natural := Value.Recent.Find_Index (Name);
   begin
      if Name'Length > 4096 or else not Guikit.Utf8.Is_Valid (Name) then
         return;
      elsif Index > 0 then
         Value.Recent.Delete (Index);
      elsif Value.Recent.Last_Index >= 20 then
         Value.Recent.Delete_Last;
      end if;
      Value.Recent.Prepend (Name);
   end Remember;

   --  The narration's skip settings, by their keys in the file.
   function Get_Pages (C : Config) return Boolean is (C.Skip_Pages);
   function Get_Notes (C : Config) return Boolean is (C.Skip_Notes);
   function Get_Sidebars (C : Config) return Boolean is (C.Skip_Sidebars);
   function Get_Tables (C : Config) return Boolean is (C.Skip_Tables);
   procedure Set_Pages (C : in out Config; Value : Boolean);
   procedure Set_Notes (C : in out Config; Value : Boolean);
   procedure Set_Sidebars (C : in out Config; Value : Boolean);
   procedure Set_Tables (C : in out Config; Value : Boolean);
   procedure Set_Pages (C : in out Config; Value : Boolean) is
   begin
      C.Skip_Pages := Value;
   end Set_Pages;
   procedure Set_Notes (C : in out Config; Value : Boolean) is
   begin
      C.Skip_Notes := Value;
   end Set_Notes;
   procedure Set_Sidebars (C : in out Config; Value : Boolean) is
   begin
      C.Skip_Sidebars := Value;
   end Set_Sidebars;
   procedure Set_Tables (C : in out Config; Value : Boolean) is
   begin
      C.Skip_Tables := Value;
   end Set_Tables;
   type Skip_Key is record
      Key : not null access constant String;
      Get : not null access function (C : Config) return Boolean;
      Set : not null access procedure (C : in out Config; Value : Boolean);
   end record;
   Pages_Key : aliased constant String := "skip_page_numbers";
   Notes_Key : aliased constant String := "skip_notes";
   Sidebars_Key : aliased constant String := "skip_sidebars";
   Tables_Key : aliased constant String := "skip_tables_lists";
   Skip_Keys : constant array (1 .. 4) of Skip_Key :=
     [(Pages_Key'Access, Get_Pages'Access, Set_Pages'Access),
      (Notes_Key'Access, Get_Notes'Access, Set_Notes'Access),
      (Sidebars_Key'Access, Get_Sidebars'Access, Set_Sidebars'Access),
      (Tables_Key'Access, Get_Tables'Access, Set_Tables'Access)];

   Unknown_Schema : exception;
   function Decode (Data : String; Value : out Config) return Boolean is
      D : Document;
      Error : Tomllib.Errors.Error_Info;
      List : Node;
   begin
      Tomllib.Parsers.Parse (Data, D, Error, (Max_Depth => 4, Max_Length => 524_288));
      if Tomllib.Errors.Failed (Error) then
         return False;
      elsif D.As_Integer (D.Find ("schema")) /= 1 then
         raise Unknown_Schema;
      end if;
      Value := (others => <>);
      if D.Find ("locale") /= No_Node then
         Value.Locale := Localization.Language'Value (D.As_String (D.Find ("locale")));
      end if;
      List := D.Find ("shortcuts");
      if List /= No_Node then
         if D.Kind (List) /= Array_Value or else D.Length (List) /= Value.Bindings'Length then
            return False;
         end if;
         for I in Value.Bindings'Range loop
            Value.Bindings (I) := Action'Value (D.As_String (D.Element (List, I)));
         end loop;
      end if;
      Value.Width := Positive (D.As_Integer (D.Find ("width")));
      Value.Height := Positive (D.As_Integer (D.Find ("height")));
      if D.Find ("appearance") /= No_Node then
         Value.Look := Appearance'Value (D.As_String (D.Find ("appearance")));
      else
         --  Saved before there was a choice of appearance: the theme it had.
         Value.Look :=
           (case Guikit.Draw.Theme_Kind'Value (D.As_String (D.Find ("theme"))) is
               when Guikit.Draw.Theme_Dark => Dark_Look, when Guikit.Draw.Theme_Light => Light_Look,
               when Guikit.Draw.Theme_High_Contrast => Contrast_Look);
      end if;
      if D.Find ("font") /= No_Node then
         declare
            function Field (Name : String) return Unbounded_String is
              (if D.Find ("font." & Name) = No_Node then Null_Unbounded_String
               else To_Unbounded_String (D.As_String (D.Find ("font." & Name))));
         begin
            Value.Font := (Name => Field ("name"), Regular => Field ("regular"), Bold => Field ("bold"),
                           Italic => Field ("italic"), Bold_Italic => Field ("bold_italic"));
            if (for some C of To_String (Value.Font.Regular) => C = ASCII.NUL) or else Length (Value.Font.Regular) = 0
            then
               return False;
            end if;
         end;
      end if;
      if D.Find ("line_spacing") /= No_Node then
         Value.Spacing := Books.Styles.Line_Spacing (D.As_Integer (D.Find ("line_spacing")));
      end if;
      if D.Find ("paragraph_spacing") /= No_Node then
         Value.Paragraphs := Books.Styles.Paragraph_Spacing (D.As_Integer (D.Find ("paragraph_spacing")));
      end if;
      if D.Find ("alignment") /= No_Node then
         Value.Align := Books.Styles.Text_Alignment'Value (D.As_String (D.Find ("alignment")));
      end if;
      if D.Find ("reading_speed") /= No_Node then
         --  Kept within the speeds learned, whatever was written.
         Value.Reading_Speed := Books.Pace.Speed
           (Long_Long_Integer'Max (Long_Long_Integer (Books.Pace.Speed'First),
                                   Long_Long_Integer'Min (Long_Long_Integer (Books.Pace.Speed'Last),
                                                          D.As_Integer (D.Find ("reading_speed")))));
      end if;
      if D.Find ("page_turns") /= No_Node then
         Value.Turns := Page_Turn'Value (D.As_String (D.Find ("page_turns")));
      end if;
      --  Kept within their ranges, whatever was written.
      if D.Find ("narration_speed") /= No_Node then
         Value.Narration_Speed := Positive
           (Long_Long_Integer'Max (50, Long_Long_Integer'Min (200, D.As_Integer (D.Find ("narration_speed")))));
      end if;
      if D.Find ("voice_speed") /= No_Node then
         Value.Voice_Speed := Positive
           (Long_Long_Integer'Max (50, Long_Long_Integer'Min (200, D.As_Integer (D.Find ("voice_speed")))));
      end if;
      if D.Find ("narration_volume") /= No_Node then
         Value.Narration_Volume := Natural
           (Long_Long_Integer'Max (0, Long_Long_Integer'Min (100, D.As_Integer (D.Find ("narration_volume")))));
      end if;
      for Item of Skip_Keys loop
         if D.Find (Item.Key.all) /= No_Node then
            Item.Set (Value, D.As_Boolean (D.Find (Item.Key.all)));
         end if;
      end loop;
      if D.Find ("hyphenation") /= No_Node then
         Value.Hyphenate := Books.Styles.Hyphenation_Choice'Value (D.As_String (D.Find ("hyphenation")));
      end if;
      if D.Find ("mode") /= No_Node then
         Value.Mode := Natural (D.As_Integer (D.Find ("mode")));
         Value.Margin := Natural (D.As_Integer (D.Find ("margin")));
         Value.Column := Positive (D.As_Integer (D.Find ("column")));
         Value.Base_Size := Positive (D.As_Integer (D.Find ("size")));
         Value.Publisher := D.As_Boolean (D.Find ("publisher"));
      end if;
      if D.Find ("catalogs") /= No_Node then
         List := D.Find ("catalogs");
         if D.Kind (List) /= Array_Value or else D.Length (List) > Max_Catalogs then
            return False;
         end if;
         for I in 1 .. D.Length (List) loop
            declare
               Address : constant String := D.As_String (D.Element (List, I));
            begin
               if Address'Length not in 1 .. 4096 or else (for some C of Address => Character'Pos (C) < 32) then
                  return False;
               end if;
               Value.Catalogs.Append (Address);
            end;
         end loop;
      end if;
      List := D.Find ("recent");
      if D.Kind (List) /= Array_Value or else D.Length (List) > 20 then
         return False;
      end if;
      Value.Recent.Clear;
      for I in 1 .. D.Length (List) loop
         declare
            Name : constant String := D.As_String (D.Element (List, I));
         begin
            if Name'Length not in 1 .. 4096 or else (for some C of Name => C = ASCII.NUL) then
               return False;
            end if;
            Value.Recent.Append (Name);
         end;
      end loop;
      return True;
   exception
      when Unknown_Schema => raise;
      when others => return False;
   end Decode;

   function Load (Store : Files.Owner; Value : out Config) return Boolean is
      Path : constant String := Files.Folder (Store) & "settings.toml";
   begin
      Value := (others => <>);
      if Files.Folder (Store) /= "" then
         if Hostkit.Fs.Entry_Is_Absent (Path) then
            if Hostkit.Fs.Entry_Is_Absent (Path & ".bak") then
               return True;
            end if;
         else
            declare
               Text : constant Unbounded_String := Files.Read (Path, 524_288);
            begin
               if Decode (To_String (Text), Value) then
                  Value.Kept := Text;
                  return True;
               end if;
            end;
         end if;
         if not Hostkit.Fs.Entry_Is_Absent (Path & ".bak") then
            declare
               Backup : constant String := To_String (Files.Read (Path & ".bak", 524_288));
            begin
               if Decode (Backup, Value)
                 and then (Hostkit.Fs.Entry_Is_Absent (Path)
                           or else Hostkit.Fs.Move_No_Replace (Path, Path & ".broken-" & Files.Random_ID))
                 and then Files.Write (Path, Backup)
               then
                  Value.Recovered := True;
                  Value.Kept := To_Unbounded_String (Backup);
                  return True;
               end if;
            end;
         end if;
      end if;
      Value := (Writable => False, others => <>);
      return False;
   exception
      when others =>
         Value := (Writable => False, others => <>);
         return False;
   end Load;

   function Merged (Base, Mine, Theirs : Config) return Config is
      use type Books.Styles.Text_Alignment, Books.Styles.Hyphenation_Choice, Books.Styles.Reader_Font,
        Localization.Language;
      Result : Config := Theirs;
      --  Mine's list before the freshest of Base's books it still holds:
      --  the books it opened since.
      Opened : Paths.Vector;
      Freshest : Natural := Mine.Recent.Last_Index + 1;
   begin
      if Mine.Width /= Base.Width or else Mine.Height /= Base.Height then
         Result.Width := Mine.Width;
         Result.Height := Mine.Height;
      end if;
      if Mine.Look /= Base.Look then
         Result.Look := Mine.Look;
      end if;
      if Mine.Font /= Base.Font then
         Result.Font := Mine.Font;
      end if;
      if Mine.Spacing /= Base.Spacing then
         Result.Spacing := Mine.Spacing;
      end if;
      if Mine.Paragraphs /= Base.Paragraphs then
         Result.Paragraphs := Mine.Paragraphs;
      end if;
      if Mine.Align /= Base.Align then
         Result.Align := Mine.Align;
      end if;
      if Mine.Hyphenate /= Base.Hyphenate then
         Result.Hyphenate := Mine.Hyphenate;
      end if;
      if Mine.Turns /= Base.Turns then
         Result.Turns := Mine.Turns;
      end if;
      if Mine.Narration_Speed /= Base.Narration_Speed then
         Result.Narration_Speed := Mine.Narration_Speed;
      end if;
      if Mine.Voice_Speed /= Base.Voice_Speed then
         Result.Voice_Speed := Mine.Voice_Speed;
      end if;
      if Mine.Narration_Volume /= Base.Narration_Volume then
         Result.Narration_Volume := Mine.Narration_Volume;
      end if;
      for Item of Skip_Keys loop
         if Item.Get (Mine) /= Item.Get (Base) then
            Item.Set (Result, Item.Get (Mine));
         end if;
      end loop;
      if Mine.Reading_Speed /= Base.Reading_Speed then
         Result.Reading_Speed := Mine.Reading_Speed;
      end if;
      if Mine.Mode /= Base.Mode then
         Result.Mode := Mine.Mode;
      end if;
      if Mine.Margin /= Base.Margin then
         Result.Margin := Mine.Margin;
      end if;
      if Mine.Column /= Base.Column then
         Result.Column := Mine.Column;
      end if;
      if Mine.Base_Size /= Base.Base_Size then
         Result.Base_Size := Mine.Base_Size;
      end if;
      if Mine.Publisher /= Base.Publisher then
         Result.Publisher := Mine.Publisher;
      end if;
      if Mine.Locale /= Base.Locale then
         Result.Locale := Mine.Locale;
      end if;
      for I in Mine.Bindings'Range loop
         if Mine.Bindings (I) /= Base.Bindings (I) then
            Result.Bindings (I) := Mine.Bindings (I);
         end if;
      end loop;
      if Paths."/=" (Mine.Catalogs, Base.Catalogs) then
         Result.Catalogs := Mine.Catalogs;
      end if;
      for Name of Base.Recent loop
         if Mine.Recent.Contains (Name) then
            Freshest := Mine.Recent.Find_Index (Name);
            exit;
         end if;
      end loop;
      for I in 1 .. Freshest - 1 loop
         Opened.Append (Mine.Recent (I));
      end loop;
      Result.Recent := Opened;
      for Name of Theirs.Recent loop
         exit when Result.Recent.Last_Index >= 20;
         if not Opened.Contains (Name)
           and then not (Base.Recent.Contains (Name) and then not Mine.Recent.Contains (Name))
         then
            Result.Recent.Append (Name);
         end if;
      end loop;
      Result.Writable := Mine.Writable;
      Result.Recovered := Mine.Recovered;
      Result.Kept := Theirs.Kept;
      return Result;
   end Merged;

   function Encode (Value : Config) return String is
      D : Document;
      Root : constant Node := D.Root;
      List : constant Node := D.New_Array;
      Keys : constant Node := D.New_Array;
   begin
      D.Set (Root, "schema", D.New_Integer (1));
      D.Set (Root, "width", D.New_Integer (Long_Long_Integer (Value.Width)));
      D.Set (Root, "height", D.New_Integer (Long_Long_Integer (Value.Height)));
      --  The theme too, for a Books from before the choice of appearance.
      D.Set (Root, "theme", D.New_String (Theme_For (Value.Look, False)'Image));
      D.Set (Root, "appearance", D.New_String (Value.Look'Image));
      if Length (Value.Font.Regular) > 0 then
         declare
            Font : constant Node := D.New_Table;
            procedure Field (Name : String; Text : Unbounded_String) is
            begin
               if Length (Text) > 0 then
                  D.Set (Font, Name, D.New_String (To_String (Text)));
               end if;
            end Field;
         begin
            Field ("name", Value.Font.Name);
            Field ("regular", Value.Font.Regular);
            Field ("bold", Value.Font.Bold);
            Field ("italic", Value.Font.Italic);
            Field ("bold_italic", Value.Font.Bold_Italic);
            D.Set (Root, "font", Font);
         end;
      end if;
      D.Set (Root, "line_spacing", D.New_Integer (Long_Long_Integer (Value.Spacing)));
      D.Set (Root, "paragraph_spacing", D.New_Integer (Long_Long_Integer (Value.Paragraphs)));
      D.Set (Root, "alignment", D.New_String (Value.Align'Image));
      D.Set (Root, "hyphenation", D.New_String (Value.Hyphenate'Image));
      D.Set (Root, "page_turns", D.New_String (Value.Turns'Image));
      D.Set (Root, "narration_speed", D.New_Integer (Long_Long_Integer (Value.Narration_Speed)));
      D.Set (Root, "voice_speed", D.New_Integer (Long_Long_Integer (Value.Voice_Speed)));
      D.Set (Root, "narration_volume", D.New_Integer (Long_Long_Integer (Value.Narration_Volume)));
      D.Set (Root, "reading_speed", D.New_Integer (Long_Long_Integer (Value.Reading_Speed)));
      for Item of Skip_Keys loop
         D.Set (Root, Item.Key.all, D.New_Boolean (Item.Get (Value)));
      end loop;
      D.Set (Root, "locale", D.New_String (Value.Locale'Image));
      for Item of Value.Bindings loop
         D.Append (Keys, D.New_String (Item'Image));
      end loop;
      D.Set (Root, "shortcuts", Keys);
      D.Set (Root, "mode", D.New_Integer (Long_Long_Integer (Value.Mode)));
      D.Set (Root, "margin", D.New_Integer (Long_Long_Integer (Value.Margin)));
      D.Set (Root, "column", D.New_Integer (Long_Long_Integer (Value.Column)));
      D.Set (Root, "size", D.New_Integer (Long_Long_Integer (Value.Base_Size)));
      D.Set (Root, "publisher", D.New_Boolean (Value.Publisher));
      for Item of Value.Recent loop
         D.Append (List, D.New_String (Item));
      end loop;
      D.Set (Root, "recent", List);
      if not Value.Catalogs.Is_Empty then
         declare
            Addresses : constant Node := D.New_Array;
         begin
            for Item of Value.Catalogs loop
               D.Append (Addresses, D.New_String (Item));
            end loop;
            D.Set (Root, "catalogs", Addresses);
         end;
      end if;
      return Tomllib.Serializers.To_String (D);
   end Encode;

   function Save (Store : Files.Owner; Value : in out Config) return Boolean is
      Path : constant String := Files.Folder (Store) & "settings.toml";
      Guard : Files.Hold;
      Check : Config;
   begin
      if Files.Folder (Store) = "" or else not Value.Writable or else not Files.Lock (Files.Folder (Store), Guard) then
         return False;
      end if;
      if not Hostkit.Fs.Entry_Is_Absent (Path) then
         declare
            Old : constant String := To_String (Files.Read (Path, 524_288));
            Base : Config;
         begin
            if not Decode (Old, Check) then
               return False;
            elsif Old /= To_String (Value.Kept) then
               --  Saved by another Books since this one read it: taken in.
               if Length (Value.Kept) = 0 or else not Decode (To_String (Value.Kept), Base) then
                  Base := (others => <>);
               end if;
               Value := Merged (Base, Value, Check);
            end if;
            declare
               Data : constant String := Encode (Value);
            begin
               if Old = Data then
                  Value.Kept := To_Unbounded_String (Data);
                  return True;
               elsif not Files.Write (Path & ".bak",
                  (if (for some Item of Check.Recent => not Value.Recent.Contains (Item)) then Data else Old), True)
               then
                  return False;
               end if;
            end;
         end;
      end if;
      declare
         Data : constant String := Encode (Value);
      begin
         if Files.Write (Path, Data, True) then
            Value.Kept := To_Unbounded_String (Data);
            return True;
         end if;
         return False;
      end;
   exception
      when Unknown_Schema => return False;
      when others => return False;
   end Save;
end Books.Settings;
