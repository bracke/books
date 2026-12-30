with Ada.Containers;
with Ada.Directories;
with Ada.Strings.Fixed;
with Books.Files;

package body Books.Sessions is

   LF : constant Character := ASCII.LF;

   function Holds_Line_End (Path : Unbounded_String) return Boolean is
     (Index (Path, String'(1 => ASCII.LF)) /= 0 or else Index (Path, String'(1 => ASCII.CR)) /= 0);

   function Image (Value : Natural) return String is
     (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));

   function Plain (Path : String) return Kept_Tab is
     (Path => To_Unbounded_String (Path), others => <>);

   --  The lines after a tab's own: its history and what was selected.
   function Extras (Tab : Kept_Tab) return String is
      Result : Unbounded_String;
   begin
      for Each of Tab.Back loop
         Append (Result, "back=" & Image (Each.Chapter) & ":" & Image (Each.Offset) & LF);
      end loop;
      for Each of Tab.Forward loop
         Append (Result, "forward=" & Image (Each.Chapter) & ":" & Image (Each.Offset) & LF);
      end loop;
      if Tab.Chapter > 0 and then Tab.Limit > Tab.First then
         Append (Result, "selected=" & Image (Tab.Chapter) & ":" & Image (Tab.First) & ":" & Image (Tab.Limit) & LF);
      end if;
      return To_String (Result);
   end Extras;

   function Text_Of (Windows : Window_Vectors.Vector) return String is
      --  Each tab written, open or closed, in the order written: its extra
      --  lines, and whether they go in.
      package Text_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);
      Extra : Text_Vectors.Vector;
      Wanted : Text_Vectors.Vector;
      Open_Count : Natural := 0;
      Base : Natural := 0;
      Result : Unbounded_String;

      procedure Count (Line : String) is
      begin
         Base := Base + Line'Length + 1;
      end Count;
   begin
      --  The lines a session has whatever it keeps beside, and each tab's
      --  extras: the open tabs of every window first, then the closed ones.
      for Window of Windows loop
         Count ("window");
         for Tab of Window.Tabs loop
            if not Holds_Line_End (Tab.Path) then
               Count ("tab=" & To_String (Tab.Path));
               Extra.Append (To_Unbounded_String (Extras (Tab)));
               Open_Count := Open_Count + 1;
            end if;
         end loop;
         Count ("active=" & Image (Window.Active));
      end loop;
      for Window of Windows loop
         for Gone of Window.Closed loop
            if not Holds_Line_End (Gone.Tab.Path) then
               Count ("closed=" & Image (Gone.Place) & ":" & To_String (Gone.Tab.Path));
               Extra.Append (To_Unbounded_String (Extras (Gone.Tab)));
            end if;
         end loop;
      end loop;
      --  Which extras go in: the open tabs' in order, then the closed ones'
      --  from the last closed, while the text stays within Max_Text.
      Wanted.Set_Length (Extra.Length);
      declare
         Total : Natural := Base;

         procedure Consider (Index : Positive) is
            Size : constant Natural := Length (Extra (Index));
         begin
            if Size > 0 and then Total + Size <= Max_Text then
               Total := Total + Size;
               Wanted (Index) := Extra (Index);
            end if;
         end Consider;
      begin
         for Index in 1 .. Open_Count loop
            Consider (Index);
         end loop;
         for Index in reverse Open_Count + 1 .. Extra.Last_Index loop
            Consider (Index);
         end loop;
      end;
      --  Written out, the open tabs' extras numbered first, then the closed
      --  ones' in the order they follow.
      declare
         Open_Seen : Natural := 0;
         Closed_Seen : Natural := Open_Count;
      begin
         for Window of Windows loop
            declare
               Kept : Natural := 0;
               Active : Natural := 0;
            begin
               Append (Result, "window" & LF);
               for Index in Window.Tabs.First_Index .. Window.Tabs.Last_Index loop
                  if not Holds_Line_End (Window.Tabs (Index).Path) then
                     Kept := Kept + 1;
                     Open_Seen := Open_Seen + 1;
                     Append (Result, "tab=" & To_String (Window.Tabs (Index).Path) & LF);
                     Append (Result, Wanted (Open_Seen));
                     if Index = Window.Active then
                        Active := Kept;
                     end if;
                  elsif Index = Window.Active then
                     --  The shown one left out: the one following is shown.
                     Active := Kept + 1;
                  end if;
               end loop;
               if Kept > 0 then
                  Append (Result, "active=" & Image (Natural'Max (1, Natural'Min (Active, Kept))) & LF);
               end if;
               for Gone of Window.Closed loop
                  if not Holds_Line_End (Gone.Tab.Path) then
                     Closed_Seen := Closed_Seen + 1;
                     Append (Result, "closed=" & Image (Gone.Place) & ":" & To_String (Gone.Tab.Path) & LF);
                     Append (Result, Wanted (Closed_Seen));
                  end if;
               end loop;
            end;
         end loop;
      end;
      return To_String (Result);
   end Text_Of;

   function Parse (Text : String) return Window_Vectors.Vector is
      type Last_Line is (Nothing, Open_Tab, Closed_Tab);
      Result : Window_Vectors.Vector;
      Current : Saved_Window;
      Open : Boolean := False;
      Count : Natural := 0;
      Last : Last_Line := Nothing;

      procedure Finish is
      begin
         if Open and then not Current.Tabs.Is_Empty and then Count < Max_Windows then
            if Current.Active > Natural (Current.Tabs.Length) then
               Current.Active := 1;
            end if;
            Result.Append (Current);
            Count := Count + 1;
         end if;
         Current := (others => <>);
         Open := False;
         Last := Nothing;
      end Finish;

      function Starts (Line, Prefix : String) return Boolean is
        (Line'Length > Prefix'Length and then Line (Line'First .. Line'First + Prefix'Length - 1) = Prefix);

      --  Text's numbers between colons, as many as Into holds.
      procedure Numbers (Text : String; Into : out Natural; Then_Into : out Natural) is
         Colon : constant Natural := Ada.Strings.Fixed.Index (Text, ":");
      begin
         if Colon <= Text'First or else Colon >= Text'Last then
            raise Constraint_Error;
         end if;
         Into := Natural'Value (Text (Text'First .. Colon - 1));
         Then_Into := Natural'Value (Text (Colon + 1 .. Text'Last));
      end Numbers;

      --  The tab the extra lines are about: the last open or closed one.
      procedure Update (Change : not null access procedure (Tab : in out Kept_Tab)) is
      begin
         case Last is
            when Nothing =>
               null;
            when Open_Tab =>
               declare
                  Tab : Kept_Tab := Current.Tabs.Last_Element;
               begin
                  Change (Tab);
                  Current.Tabs.Replace_Element (Current.Tabs.Last_Index, Tab);
               end;
            when Closed_Tab =>
               declare
                  Gone : Closed_Book := Current.Closed.Last_Element;
               begin
                  Change (Gone.Tab);
                  Current.Closed.Replace_Element (Current.Closed.Last_Index, Gone);
               end;
         end case;
      end Update;

      procedure Take_Line (Line : String) is
         A, B : Natural;
      begin
         if Line = "window" then
            Finish;
            Open := True;
         elsif Starts (Line, "tab=") then
            Open := True;
            if Natural (Current.Tabs.Length) < Max_Tabs then
               Current.Tabs.Append (Plain (Line (Line'First + 4 .. Line'Last)));
               Last := Open_Tab;
            else
               Last := Nothing;
            end if;
         elsif Starts (Line, "active=") then
            Current.Active := Positive'Value (Line (Line'First + 7 .. Line'Last));
         elsif Starts (Line, "closed=") then
            declare
               Rest : constant String := Line (Line'First + 7 .. Line'Last);
               Colon : constant Natural := Ada.Strings.Fixed.Index (Rest, ":");
            begin
               Last := Nothing;
               if Colon > Rest'First and then Colon < Rest'Last then
                  if Natural (Current.Closed.Length) >= Max_Closed then
                     Current.Closed.Delete_First;
                  end if;
                  Current.Closed.Append
                    (Closed_Book'(Tab => Plain (Rest (Colon + 1 .. Rest'Last)),
                                  Place => Positive'Value (Rest (Rest'First .. Colon - 1))));
                  Last := Closed_Tab;
               end if;
            end;
         elsif Starts (Line, "back=") or else Starts (Line, "forward=") then
            declare
               Forward : constant Boolean := Starts (Line, "forward=");
               Spot : Place;

               procedure Push (List : in out Place_Vectors.Vector) is
               begin
                  if Natural (List.Length) >= Max_History then
                     List.Delete_First;
                  end if;
                  List.Append (Spot);
               end Push;

               procedure Add (Tab : in out Kept_Tab) is
               begin
                  if Forward then
                     Push (Tab.Forward);
                  else
                     Push (Tab.Back);
                  end if;
               end Add;
            begin
               Numbers (Line (Line'First + (if Forward then 8 else 5) .. Line'Last), A, B);
               Spot := (Chapter => Positive (A), Offset => B);
               Update (Add'Access);
            end;
         elsif Starts (Line, "selected=") then
            declare
               Rest : constant String := Line (Line'First + 9 .. Line'Last);
               Colon : constant Natural := Ada.Strings.Fixed.Index (Rest, ":");
               Chapter, First, Limit : Natural;

               procedure Mark (Tab : in out Kept_Tab) is
               begin
                  Tab.Chapter := Chapter;
                  Tab.First := First;
                  Tab.Limit := Limit;
               end Mark;
            begin
               if Colon <= Rest'First then
                  raise Constraint_Error;
               end if;
               Chapter := Positive'Value (Rest (Rest'First .. Colon - 1));
               Numbers (Rest (Colon + 1 .. Rest'Last), First, Limit);
               if Limit > First then
                  Update (Mark'Access);
               end if;
            end;
         end if;
      exception
         when Constraint_Error =>
            --  A number that is none: the line is passed over.
            null;
      end Take_Line;

      First : Positive := Text'First;
   begin
      for Index in Text'Range loop
         if Text (Index) = LF then
            Take_Line (Text (First .. Index - 1));
            First := Index + 1;
         end if;
      end loop;
      if First <= Text'Last then
         Take_Line (Text (First .. Text'Last));
      end if;
      Finish;
      return Result;
   end Parse;

   function Path_For (Folder : String) return String is
     (if Folder = "" then "" else Ada.Directories.Compose (Folder, "session", "conf"));

   procedure Save (Folder : String; Windows : Window_Vectors.Vector) is
      Ignored : Boolean;
   begin
      if Folder /= "" then
         Ignored := Books.Files.Write (Path_For (Folder), Text_Of (Windows), Replace => True);
      end if;
   exception
      when others =>
         null;
   end Save;

   function Take (Folder : String) return Window_Vectors.Vector is
      Path : constant String := Path_For (Folder);
      Kept : Window_Vectors.Vector;
      Result : Window_Vectors.Vector;

      function Exists (Name : Unbounded_String) return Boolean is
      begin
         return Ada.Directories.Exists (To_String (Name))
           and then Ada.Directories."=" (Ada.Directories.Kind (To_String (Name)), Ada.Directories.Ordinary_File);
      exception
         when others =>
            return False;
      end Exists;
   begin
      if Path = "" or else not Ada.Directories.Exists (Path) then
         return Result;
      end if;
      begin
         Kept := Parse (To_String (Books.Files.Read (Path, Max_Text)));
      exception
         when others =>
            Kept.Clear;
      end;
      begin
         Ada.Directories.Delete_File (Path);
      exception
         when others =>
            null;
      end;
      for Window of Kept loop
         declare
            There : Saved_Window := (Closed => Window.Closed, others => <>);
         begin
            for Index in Window.Tabs.First_Index .. Window.Tabs.Last_Index loop
               if Exists (Window.Tabs (Index).Path) then
                  There.Tabs.Append (Window.Tabs (Index));
                  if Index = Window.Active then
                     There.Active := Positive (There.Tabs.Length);
                  end if;
               end if;
            end loop;
            if not There.Tabs.Is_Empty then
               Result.Append (There);
            end if;
         end;
      end loop;
      return Result;
   end Take;

end Books.Sessions;
