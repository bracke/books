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
      Value.Theme := Guikit.Draw.Theme_Kind'Value (D.As_String (D.Find ("theme")));
      if D.Find ("mode") /= No_Node then
         Value.Mode := Natural (D.As_Integer (D.Find ("mode")));
         Value.Margin := Natural (D.As_Integer (D.Find ("margin")));
         Value.Column := Positive (D.As_Integer (D.Find ("column")));
         Value.Base_Size := Positive (D.As_Integer (D.Find ("size")));
         Value.Publisher := D.As_Boolean (D.Find ("publisher"));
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
         elsif Decode (To_String (Files.Read (Path, 524_288)), Value) then
            return True;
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

   function Save (Store : Files.Owner; Value : Config) return Boolean is
      D : Document;
      Root : constant Node := D.Root;
      List : constant Node := D.New_Array;
      Keys : constant Node := D.New_Array;
      Path : constant String := Files.Folder (Store) & "settings.toml";
      Check : Config;
   begin
      if Files.Folder (Store) = "" or else not Value.Writable then
         return False;
      end if;
      D.Set (Root, "schema", D.New_Integer (1));
      D.Set (Root, "width", D.New_Integer (Long_Long_Integer (Value.Width)));
      D.Set (Root, "height", D.New_Integer (Long_Long_Integer (Value.Height)));
      D.Set (Root, "theme", D.New_String (Value.Theme'Image));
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
      declare
         Data : constant String := Tomllib.Serializers.To_String (D);
      begin
         if not Hostkit.Fs.Entry_Is_Absent (Path) then
            declare
               Old : constant String := To_String (Files.Read (Path, 524_288));
            begin
               if not Decode (Old, Check) then
                  return False;
               elsif Old = Data then
                  return True;
               elsif not Files.Write (Path & ".bak",
                  (if (for some Item of Check.Recent => not Value.Recent.Contains (Item)) then Data else Old), True)
               then
                  return False;
               end if;
            end;
         end if;
         return Files.Write (Path, Data, True);
      end;
   exception
      when others => return False;
   end Save;
end Books.Settings;
