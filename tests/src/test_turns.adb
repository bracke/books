with Guikit.Utf8;
with Guikit.Bidi;
with Ada.Calendar;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Localization;
with Books.Reader; use Books.Reader;
with Books.Layout;
with Books.Rendering; use Books.Rendering;
with Books.Rendering.Icons;
with Books.Settings;
with Guikit.Command_Palette;
with Guikit.Draw;
with Guikit.Vulkan;
with Textrender;
with Fixtures;

--  Page turns sliding: which turns slide, where the pages are drawn, and
--  what a screen reader finds meanwhile.
procedure Test_Turns is
   use type Guikit.Draw.Accessibility_Role;
   File : constant String := "obj/turns.epub";
   Font : Textrender.Renderer;
   S : aliased Session;
   V : View;
   Frame : Guikit.Vulkan.Submission_Batch;
   --  Text drawn in the last frame.
   function Text_Vertices return Natural is
      Count : Natural := 0;
   begin
      for I in 1 .. Frame.Vertices.Last_Index loop
         if Guikit.Vulkan."=" (Frame.Vertices (I).Texture, Guikit.Vulkan.Texture_Text_Atlas) then
            Count := Count + 1;
         end if;
      end loop;
      return Count;
   end Text_Vertices;
   Body_Text : Unbounded_String := To_Unbounded_String ("<html xmlns='http://www.w3.org/1999/xhtml'><body>");
   type Shot is record
      Texts : Unbounded_String;  --  The text nodes' names, one a line.
      X : Integer := -1;  --  Where the first text node is.
   end record;
   function Take return Shot is
      Result : Shot;
   begin
      Draw (S'Access, V, Font, Frame);
      for N of V.Access_Tree loop
         if N.Role = Guikit.Draw.Role_Static_Text and then Ada.Strings.Fixed.Index (To_String (N.Name), "Line") > 0
         then
            if Result.X < 0 then
               Result.X := N.X;
            end if;
            Append (Result.Texts, N.Name & ASCII.LF);
         end if;
      end loop;
      Assert (Natural (V.Access_Details.Length) = Natural (V.Access_Tree.Length)
              and then Natural (V.Access_Spans.Length) = Natural (V.Access_Tree.Length), "details for each node");
      return Result;
   end Take;
   procedure Slide (From : Natural; Forward : Boolean; Progress : Float) is
   begin
      V.Turn_From := From;
      V.Turn_Forward := Forward;
      V.Turn_Progress := Progress;
   end Slide;
   procedure Still is
   begin
      Slide (0, True, 1.0);
   end Still;
   Shift : constant Integer := Integer (1000.0 * (1.0 - Eased (0.5)));
begin
   --  How far a turn has come.
   Assert (Eased (0.0) = 0.0 and then Eased (1.0) = 1.0 and then Eased (0.5) = 0.875 and then Eased (2.0) = 1.0
           and then Eased (-1.0) = 0.0, "easing");
   --  Which turns slide.
   Assert (Books.Settings.Slides (Books.Settings.System_Turn, False)
           and then not Books.Settings.Slides (Books.Settings.System_Turn, True)
           and then Books.Settings.Slides (Books.Settings.Slide_Turn, True)
           and then not Books.Settings.Slides (Books.Settings.Instant_Turn, False), "the setting");
   for K in 1 .. 60 loop
      Append (Body_Text, "<p>Line" & K'Image & " of the chapter.</p>");
   end loop;
   Append (Body_Text, "</body></html>");
   Assert (Initialize (Font), "font");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML => To_String (Body_Text)));
   Open (S, File, Font, 400, 300);
   Assert (S.Status = OK and then S.Flow.Pages > 3, "pages" & S.Flow.Pages'Image);
   V.Width := 1000;
   V.Height := 380;
   V.Display := Single;
   Books.Localization.Select_Language (Books.Localization.English);
   Assert (Typeset_Value (V, S, Turn_Row) = "As the system", "the panel row");
   V.Preferences.Turns := Books.Settings.Instant_Turn;
   Assert (Typeset_Value (V, S, Turn_Row) = "At once", "the panel row at once");
   V.Preferences.Turns := Books.Settings.System_Turn;
   Assert (Typeset_Value (V, S, Voice_Speed_Row) = "100 %", "the voice's speed row");
   --  The toolbar drawn like Files': icon buttons in groups, the menu at
   --  the right end, each found again where it is drawn, with its state
   --  and tooltip.
   declare
      Found : Tool;
      --  Only whether a button is found matters here, not which.
      pragma Warnings (Off, Found);
      Node : Natural := 0;
      --  The toolbar's top, under Files' tab bar.
      Bar : constant Float := Float (Toolbar_Top (V));
   begin
      for T in Tool loop
         declare
            Icon : constant Guikit.Draw.Icon_Asset := Books.Rendering.Icons.Shape (T);
         begin
            Assert (Icon.Valid and then not (Icon.Rectangles.Is_Empty and then Icon.Triangles.Is_Empty),
                    "an icon for " & T'Image);
         end;
         Assert (Tool_At (V, Float (Tool_X (V, T) + Tool_Width (V) / 2), Bar + 29.0, Found)
                 and then Found = T,
                 "the button of " & T'Image & " where it is drawn");
         if T /= Tool'Last then
            Assert (Tool_X (V, Tool'Succ (T)) >= Tool_X (V, T) + Tool_Width (V), "the buttons apart");
         end if;
      end loop;
      Assert (Tool_Width (V) = 40 and then Tool_X (V, Open_File) = 8
              and then Tool_X (V, Menu_Button) = 1000 - 8 - 40, "Files' sizes, the menu at the right end");
      Assert (not Tool_At (V, Float (Tool_X (V, Prev)) - 6.0, Bar + 29.0, Found), "no button between groups");
      Assert (not Tool_At (V, 500.0, Bar + 29.0, Found), "nor between the tools and the menu");
      Assert (not Tool_At (V, 20.0, Bar + 70.0, Found), "nor below the bar");
      Assert (not Tool_At (V, 20.0, 10.0, Found), "nor on the tab bar over it");
      V.Focus_Mode := True;
      Assert (not Tool_At (V, 20.0, 29.0, Found), "nor with the bar hidden");
      V.Focus_Mode := False;
      V.Width := 300;
      Assert (Tool_X (V, Fullscreen) + Tool_Width (V) <= Tool_X (V, Menu_Button)
              and then Tool_X (V, Menu_Button) + Tool_Width (V) <= 300, "a narrow window's buttons fit");
      V.Width := 1000;
      --  What each can do: the book's tools need a book, previous a page
      --  before this one, the first.
      Assert (Tool_Enabled (V, null, Open_File) and then Tool_Enabled (V, null, Menu_Button)
              and then not Tool_Enabled (V, null, Find_Text) and then not Tool_Enabled (V, null, Next),
              "without a book");
      Assert (Tool_Enabled (V, S'Access, Find_Text) and then Tool_Enabled (V, S'Access, Next)
              and then not Tool_Enabled (V, S'Access, Prev), "on the first page");
      Assert (not Tool_On (V, S'Access, Notes_List) and then not Tool_On (V, S'Access, Fullscreen), "none on");
      V.Panel := True;
      V.Notes := True;
      Assert (Tool_On (V, S'Access, Notes_List) and then not Tool_On (V, S'Access, Table_Of_Contents), "the notes");
      V.Notes := False;
      Assert (Tool_On (V, S'Access, Table_Of_Contents), "the contents");
      V.Panel := False;
      V.Full_Screen := True;
      Assert (Tool_On (V, S'Access, Fullscreen), "full screen");
      V.Full_Screen := False;
      Assert (Tool_Tip (Table_Of_Contents) = "Contents (T)" and then Tool_Tip (Open_File) = "Open (Ctrl+O)"
              and then Tool_Tip (Prev) = "Previous (Page Up)", "the tooltips");
      --  Drawn: each button named, with its tooltip, previous disabled;
      --  hovered, pressed and with its tooltip shown.
      Draw (S'Access, V, Font, Frame);
      for I in V.Access_Tree.First_Index .. V.Access_Tree.Last_Index loop
         if V.Access_Tree (I).Role = Guikit.Draw.Role_Button
           and then To_String (V.Access_Tree (I).Name) = "Previous"
         then
            Node := I;
         end if;
      end loop;
      Assert (Node > 0 and then not V.Access_Tree (Node).Enabled
              and then To_String (V.Access_Tree (Node).Description) = "Previous (Page Up)", "previous drawn");
      V.Hover_X := Tool_X (V, Next) + 4;
      V.Hover_Y := Toolbar_Top (V) + 20;
      Assert (Hovered (V, Found) and then Found = Next, "hovered");
      V.Show_Tip := True;
      Draw (S'Access, V, Font, Frame);
      V.Pointer_Down := True;
      Draw (S'Access, V, Font, Frame);
      V.Pointer_Down := False;
      V.Show_Tip := False;
      V.Hover_X := -1;
      Assert (not Hovered (V, Found), "not hovered");
   end;
   --  The bottom bar as Files': the zoom slider at its right end setting
   --  the text size from 8 to 72 px, gone in focus mode and on a fixed
   --  page; the book's size in KB and pages; both drawn and named.
   declare
      TX, TW, ZX, ZW : Natural;
      Saved_Bytes : constant Long_Long_Integer := S.Bytes;
   begin
      Assert (Zoom_Percent (18) = 100 and then Zoom_Percent (36) = 200, "zoom in percent of 18 px");
      Zoom_Track (V, TX, TW);
      Zoom_Field (V, ZX, ZW);
      Assert (ZX + ZW = V.Width and then TX > ZX and then TX + TW < ZX + ZW, "the slider at the right end");
      Assert (Zoom_Size_At (V, TX - 5) = 8 and then Zoom_Size_At (V, TX + TW + 5) = 72
              and then Zoom_Size_At (V, TX + TW / 2) = 40, "the sizes along the track");
      Assert (Zoom_At (V, S'Access, TX, V.Height - 5) and then not Zoom_At (V, S'Access, TX, V.Height - 100)
              and then not Zoom_At (V, S'Access, 5, V.Height - 5), "the slider takes the pointer");
      V.Focus_Mode := True;
      Assert (not Zoom_At (V, S'Access, TX, V.Height - 5), "none in focus mode");
      V.Focus_Mode := False;
      S.Bytes := 2_048;
      Assert (Size_Text (S) = "2 KB" or else not S.Page_Totals.Is_Empty, "in KB");
      S.Page_Totals.Clear;
      Assert (Size_Text (S) = "2 KB", "in KB, the pages not yet counted: " & Size_Text (S));
      S.Page_Totals.Append (312);
      Assert (Size_Text (S) = "2 KB " & Character'Val (16#C2#) & Character'Val (16#B7#) & " 312 pages",
              "and in pages: " & Size_Text (S));
      S.Bytes := 1_025;
      S.Page_Totals.Replace_Element (S.Page_Totals.Last_Index, 1);
      Assert (Size_Text (S) = "2 KB " & Character'Val (16#C2#) & Character'Val (16#B7#) & " 1 page", "one page");
      S.Bytes := -1;
      Assert (Size_Text (S) = "1 page", "the pages alone");
      S.Bytes := 2_048;
      S.Page_Totals.Replace_Element (S.Page_Totals.Last_Index, 312);
      V.Hover_X := TX + 1;
      V.Hover_Y := V.Height - 5;
      Draw (S'Access, V, Font, Frame);
      Assert ((for some N of V.Access_Tree => To_String (N.Name) = "Zoom" & Zoom_Percent (S.Options.Base_Size)'Image
                 & " %"), "the slider named with its zoom");
      Assert ((for some N of V.Access_Tree => Ada.Strings.Fixed.Index (To_String (N.Name), "312 pages") > 0),
              "the size shown");
      V.Width := 300;
      Draw (S'Access, V, Font, Frame);
      V.Width := 1000;
      V.Hover_X := -1;
      V.Hover_Y := -1;
      S.Page_Totals.Clear;
      S.Bytes := Saved_Bytes;
   end;
   --  Files' tab bar over the toolbar: tabs as wide as their names want in
   --  the room there is, scrolled by a button at either end when too many,
   --  the shown tab and a hovered one with a close button, the new-tab
   --  button after them; each found again where it is drawn.
   declare
      Strip : Tab_Strip;
      First, Close : Tab_Place;
      Hit : Tab_Hit;
      Saved : constant View := V;
      function Count_Of (Role : Guikit.Draw.Accessibility_Role; Name : String) return Natural is
         N : Natural := 0;
      begin
         for Node of V.Access_Tree loop
            if Node.Role = Role and then (Name = "" or else To_String (Node.Name) = Name) then
               N := N + 1;
            end if;
         end loop;
         return N;
      end Count_Of;
   begin
      V.Count := 3;
      V.Current := 2;
      for I in 1 .. 3 loop
         V.Tab_Names (I) := To_Unbounded_String ((case I is when 1 => "One", when 2 => "Two", when others => "Three"));
         V.Tab_Paths (I) := To_Unbounded_String ("/books/" & To_String (V.Tab_Names (I)) & ".epub");
      end loop;
      Strip := Strip_Of (V);
      Assert (not Strip.Scrolls and then Strip.Shown = 3 and then Strip.First = 1 and then Strip.Edges (0) = 0
              and then Strip.Edges (1) = 7 * 18 and then Strip.Edges (3) = 3 * 7 * 18
              and then Strip.New_X = Strip.Edges (3) and then Strip.Button_W = Tab_Bar (V),
              "three short names, seven lines each, the new-tab button after them");
      First := Place_Of (Strip, 1);
      Close := Place_Of (Strip, 2);
      Assert (First.X = 0 and then First.Width = 126 and then First.Name_X = 9 and then First.Close_Width = 18
              and then First.Close_X = 126 - 18 - 5 and then Close.X = 126, "a tab's name and close button");
      Assert (Place_Of (Strip, 4).Width = 0, "none past the last");
      Hit := Tab_Hit_At (V, 20, 10);
      Assert (Hit.Part = Tab_Name and then Hit.Tab = 1, "on the first tab's name");
      Hit := Tab_Hit_At (V, Close.Close_X + 2, 10);
      Assert (Hit.Part = Tab_Close and then Hit.Tab = 2, "on the second's close button");
      Assert (Tab_Hit_At (V, Strip.New_X + 3, 10).Part = New_Tab, "on the new-tab button");
      Assert (Tab_Hit_At (V, Strip.New_X + Strip.Button_W + 3, 10).Part = No_Part, "the bar past it is nothing");
      Assert (Tab_Hit_At (V, 20, Tab_Bar (V) + 5).Part = No_Part, "nor the toolbar under it");
      V.Focus_Mode := True;
      Assert (Tab_Hit_At (V, 20, 10).Part = No_Part and then Toolbar_Top (V) = 0, "no bar in focus mode");
      V.Focus_Mode := False;
      V.Input := Commands;
      Assert (Tab_Hit_At (V, 20, 10).Part = No_Part and then Toolbar_Top (V) = Tab_Bar (V)
              and then List_Height (V) = V.Height - 26, "over a prompt's row the bar takes no clicks");
      --  Shown over a prompt too, its tabs told, none lit.
      V.Input := Recents;
      Draw (S'Access, V, Font, Frame);
      Assert (Count_Of (Guikit.Draw.Role_Tab_List, "Tabs") = 1 and then Count_Of (Guikit.Draw.Role_Tab, "") = 3
              and then Count_Of (Guikit.Draw.Role_Button, "Close tab") = 1, "the bar over a prompt");
      V.Input := Reading;
      --  A long name takes no more than the room there is.
      V.Tab_Names (3) := To_Unbounded_String ([1 .. 400 => 'x']);
      Strip := Strip_Of (V);
      Assert (not Strip.Scrolls and then Strip.Edges (3) <= V.Width - Strip.Button_W
              and then Place_Of (Strip, 3).Width > 7 * 18, "a long name squeezed to fit");
      V.Tab_Names (3) := To_Unbounded_String ("Three");
      --  Where a dragged tab goes, as Files': onto a tab, past the last on
      --  the bar, away below the toolbar or out of the window, nowhere on the
      --  toolbar; the only tab only out of the window, to join another.
      declare
         Bar : constant Tab_Strip := Strip_Of (V);
         Mid : constant Integer := Books.Rendering.Tab_Bar (V) / 2;
         Below : constant Integer := Books.Rendering.Top (V) + 5;
         On_Tools : constant Integer := Books.Rendering.Tab_Bar (V) + 5;
         function X_Of (I : Positive) return Integer is (Place_Of (Bar, I).Name_X + 2);
         Nowhere : constant Tab_Drop := (others => <>);
      begin
         Assert (Tab_Drop_At (V, 1, X_Of (3), Mid, False) = (Target => 3, Window => False), "onto a tab");
         Assert (Tab_Drop_At (V, 2, X_Of (2), Mid, False) = Nowhere, "onto itself");
         Assert (Tab_Drop_At (V, 1, V.Width - 2, Mid, False) = (Target => 3, Window => False), "past the last");
         Assert (Tab_Drop_At (V, 3, V.Width - 2, Mid, False) = Nowhere, "the last past the last");
         Assert (Tab_Drop_At (V, 1, 10, Below, False) = (Target => 0, Window => True), "below the toolbar");
         Assert (Tab_Drop_At (V, 1, 10, On_Tools, False) = Nowhere, "on the toolbar");
         Assert (Tab_Drop_At (V, 1, -5, Mid, True) = (Target => 0, Window => True), "out of the window");
         Assert (Tab_Drop_At (V, 4, X_Of (3), Mid, False) = Nowhere, "a tab there is not");
         Assert (Join_Place (V, X_Of (2), Mid) = 2, "joining before the tab, its left half");
         Assert (Join_Place (V, Place_Of (Bar, 2).X + Place_Of (Bar, 2).Width - 2, Mid) = 3, "after it, its right");
         Assert (Join_Place (V, 10, On_Tools) = 4 and then Join_Place (V, V.Width - 2, Mid) = 4, "last past them");
         Assert (Join_Place (V, 10, Below) = 0 and then Join_Place (V, -1, Mid) = 0, "nowhere on the page or off");
         V.Input := Context_Menu;
         Assert (Join_Place (V, X_Of (2), Mid) = 0, "nowhere with a menu open");
         V.Input := Reading;
         declare
            Only : View := V;
         begin
            Only.Count := 1;
            Assert (Tab_Drop_At (Only, 1, 10, Below, False) = Nowhere
                    and then Tab_Drop_At (Only, 1, -5, Mid, True) = (Target => 0, Window => True), "the only tab");
            Only.Focus_Mode := True;
            Assert (Tab_Drop_At (Only, 1, -5, Mid, True) = Nowhere and then Join_Place (Only, 10, Mid) = 0,
                    "no bar in focus mode");
         end;
         --  Marked as Files marks it: where it comes in from another
         --  window, before a tab or after the last; a tab leaving
         --  underlined.
         Draw (S'Access, V, Font, Frame);
         declare
            Plain : constant Natural := Frame.Rectangle_Vertex_Count;
         begin
            for Mark in 1 .. 4 loop
               V.Tab_Join := Mark;
               Draw (S'Access, V, Font, Frame);
               Assert (Frame.Rectangle_Vertex_Count > Plain, "the place it comes in marked" & Mark'Image);
            end loop;
            V.Tab_Join := 0;
            V.Tab_Drag := 2;
            V.Tab_Out := True;
            Draw (S'Access, V, Font, Frame);
            Assert (Frame.Rectangle_Vertex_Count > Plain, "the tab leaving underlined");
            V.Tab_Drag := 0;
            V.Tab_Out := False;
         end;
      end;
      --  Drawn: the bar a tab list, each tab named and described by its
      --  path, the shown one selected, its close button and the hovered
      --  tab's, the new-tab button; a tab's tooltip its path.
      V.Hover_X := Place_Of (Strip_Of (V), 3).Name_X + 2;
      V.Hover_Y := 10;
      Draw (S'Access, V, Font, Frame);
      Assert (Count_Of (Guikit.Draw.Role_Tab_List, "Tabs") = 1 and then Count_Of (Guikit.Draw.Role_Tab, "") = 3
              and then Count_Of (Guikit.Draw.Role_Button, "Close tab") = 2
              and then Count_Of (Guikit.Draw.Role_Button, "New tab") = 1, "the bar told");
      Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Tab and then To_String (N.Name) = "Two"
                 and then N.Selected and then To_String (N.Description) = "/books/Two.epub"), "the shown tab");
      declare
         Plain : constant Natural := Frame.Overlay_Vertex_Count;
      begin
         V.Rested := True;
         Draw (S'Access, V, Font, Frame);
         Assert (Frame.Overlay_Vertex_Count > Plain, "its path over the frame");
         V.Hover_X := Place_Of (Strip_Of (V), 3).Close_X + 2;
         Draw (S'Access, V, Font, Frame);
         Assert (Frame.Overlay_Vertex_Count > Plain, "what its close button does");
         V.Hover_X := Strip_Of (V).New_X + 2;
         Draw (S'Access, V, Font, Frame);
         Assert (Frame.Overlay_Vertex_Count > Plain, "what the new-tab button does");
         V.Pointer_Down := True;
         Draw (S'Access, V, Font, Frame);
         V.Pointer_Down := False;
         V.Rested := False;
      end;
      --  A tab's menu, as Files': closing others with more than one tab,
      --  those to its right with one there, reopening with one closed.
      declare
         use type Books.Settings.Action;
         function Row_Of (Item : Books.Settings.Action) return Positive is
         begin
            for Row in Tab_Items'Range loop
               if Tab_Items (Row) = Item then
                  return Row;
               end if;
            end loop;
            return Tab_Items'Last;
         end Row_Of;
      begin
         V.Menu_Tab := 3;
         V.Input := Context_Menu;
         V.Menu_X := 40;
         V.Menu_Y := 20;
         Assert (Menu_Items (V) = Tab_Items and then Menu_Enabled (V, S'Access, Row_Of (Books.Settings.Close_Tab))
                 and then Menu_Enabled (V, S'Access, Row_Of (Books.Settings.Close_Other_Tabs))
                 and then Menu_Enabled (V, S'Access, Row_Of (Books.Settings.Tab_To_Window))
                 and then not Menu_Enabled (V, S'Access, Row_Of (Books.Settings.Close_Tabs_Right))
                 and then not Menu_Enabled (V, S'Access, Row_Of (Books.Settings.Reopen_Tab))
                 and then not Menu_Enabled (V, S'Access, 2) and then not Menu_Enabled (V, S'Access, 50),
                 "the last tab's menu");
         V.Menu_Tab := 1;
         V.Reopenable := True;
         Assert (Menu_Enabled (V, S'Access, Row_Of (Books.Settings.Close_Tabs_Right))
                 and then Menu_Enabled (V, S'Access, Row_Of (Books.Settings.Reopen_Tab)), "the first tab's");
         V.Menu_Row := Row_Of (Books.Settings.Close_Tabs_Right);
         Draw (S'Access, V, Font, Frame);
         Assert (Count_Of (Guikit.Draw.Role_List, "Tabs") = 1
                 and then Count_Of (Guikit.Draw.Role_Button, "Close other tabs") = 1
                 and then Count_Of (Guikit.Draw.Role_Button, "Close tabs to the right") = 1
                 and then Count_Of (Guikit.Draw.Role_Button, "Move tab to new window") = 1
                 and then Count_Of (Guikit.Draw.Role_Button, "Reopen closed tab") = 1, "the tab's menu drawn");
         declare
            MX, MY, MW, MH : Natural;
         begin
            Context_Region (V, MX, MY, MW, MH);
            Assert (MH = 2 * Books.Rendering.Px (V, 4) + 6 * Books.Rendering.Px (V, 28) + 2 * Books.Rendering.Px (V, 9)
                    and then Context_Row_At (V, MX + 5, MY + Books.Rendering.Px (V, 4) + 3) = 1,
                    "its rows" & MH'Image);
         end;
         V.Menu_Tab := 0;
         V.Reopenable := False;
         Assert (Menu_Items (V) = Context_Items, "the text's menu again");
         V.Input := Reading;
         V.Menu_Row := 0;
      end;
      --  A title too long for its tab shortened in the middle.
      V.Tab_Names (2) := To_Unbounded_String ("The Very Long Beginning of a Title " & [1 .. 150 => 'x'] & " Its End");
      Draw (S'Access, V, Font, Frame);
      V.Tab_Names (2) := To_Unbounded_String ("Two");
      --  A tab dragged along the bar, marked where it would go.
      V.Tab_Drag := 1;
      V.Tab_Drop := 3;
      Draw (S'Access, V, Font, Frame);
      V.Tab_Drop := 1;
      V.Tab_Drag := 3;
      Draw (S'Access, V, Font, Frame);
      V.Tab_Drag := 0;
      V.Tab_Drop := 0;
      --  Too many for the bar: a scroll button at either end, as many tabs
      --  as fit between them, the earlier one dimmed at the first.
      V.Count := 20;
      for I in 4 .. 20 loop
         V.Tab_Names (I) := To_Unbounded_String ("Book" & I'Image);
      end loop;
      V.First_Tab := 1;
      Strip := Strip_Of (V);
      Assert (Strip.Scrolls and then Strip.Left = Tab_Bar (V) and then Strip.Shown = (1000 - 26 - 52) / 108
              and then Strip.Later_X = Strip.Edges (Strip.Shown)
              and then Strip.New_X = Strip.Later_X + Strip.Button_W, "scrolled:" & Strip.Shown'Image);
      Assert (First_Showing (Strip, 1) = 1 and then First_Showing (Strip, 15) = 15 - Strip.Shown + 1
              and then First_Showing (Strip, 3) = 1, "a tab brought into view");
      Assert (Tab_Hit_At (V, 3, 10).Part = Earlier_Tabs and then Tab_Hit_At (V, Strip.Later_X + 3, 10).Part = Later_Tabs
              and then Tab_Hit_At (V, Strip.Left + 3, 10).Tab = 1, "its buttons and first tab");
      V.Current := 1;
      Draw (S'Access, V, Font, Frame);
      Assert ((for some N of V.Access_Tree => To_String (N.Name) = "Earlier tabs" and then not N.Enabled)
              and then (for some N of V.Access_Tree => To_String (N.Name) = "Later tabs" and then N.Enabled),
              "the earlier one dimmed at the first");
      V.First_Tab := 50;
      Assert (Strip_Of (V).First = 20 - Strip_Of (V).Shown + 1, "scrolled no further than the last");
      V.Hover_X := 3;
      Draw (S'Access, V, Font, Frame);
      V := Saved;
   end;
   --  The command palette, Guikit's as in Files: every command listed with
   --  its key, typing filters them, the highlighted one is the choice; drawn
   --  with its rows named for a screen reader; a click outside closes it.
   declare
      use type Books.Settings.Action;
      Rows : Natural := 0;
      PX, PY, PW, PH : Natural;
   begin
      Open_Palette (V);
      Assert (Guikit.Command_Palette.Result_Count (V.Palette)
              = Books.Settings.Action'Pos (Books.Settings.Menu_Item'Last), "every command");
      Assert (Palette_Choice (V) = Books.Settings.Open_Book, "the first highlighted");
      V.Preferences.Bindings (4) := Books.Settings.Find;
      List_Commands (V);
      Guikit.Command_Palette.Set_Query (V.Palette, "find");
      Assert (Palette_Choice (V) = Books.Settings.Find, "found by its name");
      Assert ((for some C of Guikit.Command_Palette.Results (V.Palette) =>
                 To_String (C.Label) = "Find" and then To_String (C.Shortcut) = "Ctrl+F   Alt+4"), "its keys");
      V.Preferences.Bindings (4) := Books.Settings.Unassigned;
      Guikit.Command_Palette.Set_Query (V.Palette, "zzzz");
      Assert (Palette_Choice (V) = Books.Settings.Unassigned, "none found");
      Guikit.Command_Palette.Set_Query (V.Palette, "");
      V.Input := Commands;
      V.Height := 700;
      Draw (S'Access, V, Font, Frame);
      for N of V.Access_Tree loop
         if N.Role = Guikit.Draw.Role_List_Item then
            Rows := Rows + 1;
         end if;
      end loop;
      Assert (Rows > 3, "its rows drawn" & Rows'Image);
      Palette_Region (V, PX, PY, PW, PH);
      Assert (Palette_Close_At (V, 2, 200) and then not Palette_Close_At (V, PX + PW / 2, PY + PH / 2),
              "closed by a click outside");
      V.Input := Reading;
      V.Height := 380;
   end;
   --  A label of a right-to-left language drawn right to left, its Arabic
   --  letters joined: "Open" in Arabic is feh, teh, hah, drawn as hah's
   --  final form, teh's medial and feh's initial; in Hebrew, its letters
   --  reversed. A left-to-right label is drawn as it is.
   declare
      use type Guikit.Bidi.Codepoint_Vectors.Vector;
      Backward : Boolean;
      function Points (Language : Books.Localization.Language) return Guikit.Bidi.Codepoint_Vectors.Vector is
      begin
         Books.Localization.Select_Language (Language);
         return Label_Points (Font, Books.Localization.Text ("tool.OPEN_FILE"), Backward);
      end Points;
   begin
      Assert (Points (Books.Localization.Arabic) = Guikit.Bidi.Codepoint_Vectors.To_Vector (16#FEA2#, 1)
                & 16#FE98# & 16#FED3# and then Backward, "Arabic, joined and right to left");
      --  Urdu's heh goal and yeh barree joined, by the bundled Arabic face:
      --  "hai" drawn as yeh barree's final form, heh goal's initial.
      Assert (Font.Can_Draw (16#6C1#) and then Font.Can_Draw (16#FBA8#) and then Font.Can_Draw (16#FBAF#),
              "the interface draws Urdu's letters");
      Assert (Label_Points (Font, Guikit.Utf8.Encode (16#6C1#) & Guikit.Utf8.Encode (16#6D2#), Backward)
                = Guikit.Bidi.Codepoint_Vectors.To_Vector (16#FBAF#, 1) & 16#FBA8# and then Backward,
              "Urdu joined and right to left");
      Assert (Points (Books.Localization.Hebrew) = Guikit.Bidi.Codepoint_Vectors.To_Vector (16#5D4#, 1)
                & 16#5D7# & 16#5D9# & 16#5EA# & 16#5E4# and then Backward, "Hebrew, right to left");
      Assert (Points (Books.Localization.English) = Guikit.Bidi.Codepoint_Vectors.To_Vector (Character'Pos ('O'), 1)
                & Character'Pos ('p') & Character'Pos ('e') & Character'Pos ('n') and then not Backward,
              "English as it is");
      --  The window drawn in Arabic: its labels laid out right to left, one
      --  too wide for a narrow window cut at its left end, where it ends.
      Books.Localization.Select_Language (Books.Localization.Arabic);
      --  Drawn mirrored, as Files' window is in Arabic: the toolbar's first
      --  button at the right end, the sidebar on the right, the page beside
      --  it unreflected; the pointer reflected back for the chrome, moved
      --  back for the page.
      V.Input := Reading;
      V.Panel := True;
      Draw (S'Access, V, Font, Frame);
      declare
         Open_Node, Contents_Node : Natural := 0;
         Rows : constant Books.Layout.Lines.Vector := S.Flow.Rows;
         PX, PY : Float;
         On : Positive;
         Left_Glyph : Float := Float'Last;
      begin
         for I in 1 .. V.Access_Tree.Last_Index loop
            if V.Access_Tree (I).Role = Guikit.Draw.Role_Button and then V.Access_Tree (I).Y = Toolbar_Top (V) then
               if Open_Node = 0 then
                  Open_Node := I;
               elsif Contents_Node = 0 then
                  Contents_Node := I;
               end if;
            end if;
         end loop;
         Assert (V.Mirrored and then Open_Node > 0 and then Contents_Node > 0, "mirrored, its buttons told");
         Assert (V.Access_Tree (Open_Node).X + V.Access_Tree (Open_Node).Width > V.Width - Books.Rendering.Px (V, 20)
                 and then V.Access_Tree (Contents_Node).X < V.Access_Tree (Open_Node).X,
                 "the first button at the right end, the next left of it");
         for G of Frame.Vertices loop
            if G.Textured then
               Left_Glyph := Float'Min (Left_Glyph, (G.X + 1.0) / 2.0 * Float (Frame.Width));
            end if;
         end loop;
         Assert (Left_Glyph < Float (V.Width - Sidebar (V)), "the page left of the sidebar");
         --  A pointer reflected (as the window reflects it) over the page's
         --  first glyph locates that glyph.
         PX := Pointer_X (V, Float (Left (V)) + S.Flow.Items (1).X + 1.0);
         PY := Float (Top (V)) + Rows (1).Y + Rows (1).Height / 2.0;
         Assert (abs (Float (V.Width) - PX - (Float (Left (V) - Sidebar (V)) + S.Flow.Items (1).X + 1.0)) < 0.01,
                 "the page drawn the sidebar's width left of where it stood");
         Locate (V, S, PX, PY, On);
         Assert (Books.Layout.Hit (S.Flow, On, PX, PY) = 1, "the pointer finds the glyph under it");
         Assert (Search_Chip_At (V, V.Width - 1 - Books.Rendering.Px (V, 300),
                                 Toolbar_Top (V) + Books.Rendering.Px (V, 29)) = 0,
                 "off the box, no chip");
      end;
      V.Panel := False;
      V.Input := Settings_Form;
      Open_Settings (V, S'Access);
      Draw (S'Access, V, Font, Frame);
      Assert ((for some N of V.Access_Tree => Ada.Strings.Fixed.Index
                 (To_String (N.Name), Books.Localization.Text ("typeset.FONT_ROW")) > 0),
              "the panel's fields in Arabic");
      V.Width := 260;
      Draw (S'Access, V, Font, Frame);
      V.Width := 1000;
      V.Input := Reading;
      Books.Localization.Select_Language (Books.Localization.English);
   end;
   Assert (Typeset_Value (V, S, Narration_Speed_Row) = "100 %" and then Typeset_Value (V, S, Narration_Volume_Row)
           = "100 %", "the narration rows");
   declare
      First : constant Shot := Take;
      Second, Covered, Uncovered, Mirrored : Shot;
   begin
      Execute (S, Font, Next);
      Second := Take;
      Assert (First.X >= 0 and then Second.X = First.X and then Second.Texts /= First.Texts, "two pages");
      --  Forward: the new page slides in over the old one.
      Slide (1, True, 0.5);
      Assert (Sliding (V, S), "sliding");
      Covered := Take;
      Assert (Covered.Texts = Second.Texts, "the screen reader finds the new page alone");
      Assert (Covered.X = Second.X + Shift, "the new page on its way in" & Covered.X'Image & Second.X'Image);
      Slide (1, True, 0.0);
      Assert (Take.X = Second.X + 1000, "at the start, beyond the window's edge");
      --  Back: the old page slides away from over the new one.
      Execute (S, Font, Previous);
      Slide (2, False, 0.5);
      Uncovered := Take;
      Assert (Uncovered.Texts = First.Texts and then Uncovered.X = First.X, "the new page stays in place");
      --  A book read right to left turns the other way.
      Execute (S, Font, Next);
      S.Pub.RTL := True;
      Slide (1, True, 0.5);
      Mirrored := Take;
      Assert (Mirrored.Texts = Second.Texts and then Mirrored.X = Second.X, "right to left: the old page slides");
      S.Pub.RTL := False;
      --  With the sidebar open, the slide spans the page area beside it.
      V.Panel := True;
      Still;
      declare
         Beside : constant Shot := Take;
      begin
         Slide (1, True, 0.5);
         Assert (Take.X = Beside.X + Integer (Float (1000 - Sidebar (V)) * (1.0 - Eased (0.5))),
                 "beside the sidebar");
      end;
      V.Panel := False;
      --  Two pages side by side slide together.
      V.Display := Spread;
      V.Width := 1400;
      Still;
      Execute (S, Font, Books.Reader.First);
      Execute (S, Font, Next);
      Execute (S, Font, Next);
      declare
         Pair : constant Shot := Take;
      begin
         Assert (Two (V) and then S.Page = 3, "a spread" & S.Page'Image);
         Slide (1, True, 0.5);
         Assert (Take.Texts = Pair.Texts, "the spread slides in whole, and alone");
      end;
      V.Display := Single;
      V.Width := 1000;
      Still;
   end;
   --  Following the turns as they come.
   declare
      use type Ada.Calendar.Time;
      Start : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      W : Turn_Watch := (Start => Start, others => <>);
      Other : aliased Session;
   begin
      Execute (S, Font, First);
      Follow_Turn (W, V, S'Access, True, Start);
      Assert (V.Turn_From = 0 and then V.Turn_Progress = 1.0, "the first page drawn is no turn");
      Execute (S, Font, Next);
      Follow_Turn (W, V, S'Access, True, Start + 1.0);
      Assert (V.Turn_From = 1 and then V.Turn_Forward and then V.Turn_Progress = 0.0, "a turn begins");
      Follow_Turn (W, V, S'Access, True, Start + 1.1);
      Assert (V.Turn_From = 1 and then abs (V.Turn_Progress - 0.4) < 0.001, "and goes on");
      Follow_Turn (W, V, S'Access, True, Start + 0.5);
      Assert (V.Turn_Progress = 0.0, "a clock set back holds it at the start");
      Follow_Turn (W, V, S'Access, True, Start + 1.0 + Turn_Time);
      Assert (V.Turn_From = 0 and then V.Turn_Progress = 1.0, "and it ends");
      Execute (S, Font, Previous);
      Follow_Turn (W, V, S'Access, True, Start + 2.0);
      Assert (V.Turn_From = 2 and then not V.Turn_Forward, "back");
      Execute (S, Font, Next);
      Follow_Turn (W, V, S'Access, False, Start + 2.1);
      Assert (V.Turn_From = 2 and then not V.Turn_Forward, "a turn set to be at once starts none");
      Follow_Turn (W, V, S'Access, False, Start + 3.0);
      Assert (V.Turn_From = 0, "and the one under way ends");
      Execute (S, Font, Next);
      Follow_Turn (W, V, S'Access, True, Start + 4.0);
      Assert (V.Turn_From /= 0, "a turn under way");
      Follow_Turn (W, V, null, True, Start + 4.0);
      Assert (V.Turn_From = 0 and then V.Turn_Progress = 1.0, "no book");
      Follow_Turn (W, V, S'Access, True, Start + 4.0);
      Assert (V.Turn_From = 0, "a book after none");
      Open (Other, File, Font, 400, 300);
      Execute (Other, Font, Next);
      Follow_Turn (W, V, Other'Access, True, Start + 5.0);
      Assert (V.Turn_From = 0, "another tab is no turn");
      Open (Other, File, Font, 400, 150);
      Assert (Other.Flow.Pages /= W.Pages, "laid out again" & Other.Flow.Pages'Image);
      Follow_Turn (W, V, Other'Access, True, Start + 5.0);
      Assert (V.Turn_From = 0 and then W.Pages = Other.Flow.Pages, "laid out again is no turn");
      Execute (Other, Font, Next);
      Follow_Turn (W, V, Other'Access, True, Start + 6.0);
      Assert (V.Turn_From = 1, "but the next one is");
      Follow_Turn (W, V, null, True, Start + 6.0);
   end;
   --  Across chapters: from the last page into the next chapter, and back.
   declare
      OPF : constant String :=
        "<package xmlns='http://www.idpf.org/2007/opf' version='3.0' unique-identifier='id'>"
        & "<metadata xmlns:dc='http://purl.org/dc/elements/1.1/'><dc:title>Fixture</dc:title>"
        & "<dc:identifier id='id'>urn:example:turns</dc:identifier><dc:language>en</dc:language>"
        & "<meta property='dcterms:modified'>2026-01-01T00:00:00Z</meta></metadata><manifest>"
        & "<item id='n' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        & "<item id='c' href='one.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='t' href='two.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='h' href='three.xhtml' media-type='application/xhtml+xml'/>"
        & "</manifest><spine><itemref idref='c'/><itemref idref='t'/><itemref idref='h'/></spine></package>";
      Second : Unbounded_String := To_Unbounded_String ("<html xmlns='http://www.w3.org/1999/xhtml'><body>");
      Two_Chapters : aliased Session;
      W : Turn_Watch;
      Start : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      use type Ada.Calendar.Time;
   begin
      for K in 1 .. 30 loop
         Append (Second, "<p>Line" & K'Image & " of the second.</p>");
      end loop;
      Append (Second, "</body></html>");
      Fixtures.Write ("obj/turns2.epub", Fixtures.Build
        (Package_XML => OPF, Chapter_XML => To_String (Body_Text),
         Extra => Fixtures.File ("two.xhtml", To_String (Second)) & Fixtures.File ("three.xhtml", To_String (Second))));
      Open (Two_Chapters, "obj/turns2.epub", Font, 400, 300);
      Assert (Two_Chapters.Status = OK, "two chapters");
      while Two_Chapters.Page < Two_Chapters.Flow.Pages loop
         Execute (Two_Chapters, Font, Next);
      end loop;
      declare
         Worker : Session;
      begin
         Look_Around (Two_Chapters, True);
         Start_Work (Two_Chapters, Worker);
         Process (Worker, Font);
         Collect (Two_Chapters, Worker);
      end;
      Assert (Ready (Two_Chapters, True), "the next chapter laid out");
      Follow_Turn (W, V, Two_Chapters'Access, True, Start);
      declare
         Last : constant Positive := Two_Chapters.Page;
      begin
         Execute (Two_Chapters, Font, Next);
         Assert (Natural (Two_Chapters.Doc.Occurrence) = 3 or else Natural (Two_Chapters.Doc.Occurrence) = 2,
                 "into the next chapter" & Two_Chapters.Doc.Occurrence'Image);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 0.1);
         Assert (V.Turn_From = Last and then V.Turn_Part = -1 and then V.Turn_Forward, "the last page slides away");
         Assert (Sliding (V, Two_Chapters), "sliding into the next chapter");
         declare
            Covered : Shot;
         begin
            Draw (Two_Chapters'Access, V, Font, Frame);
            for N of V.Access_Tree loop
               if N.Role = Guikit.Draw.Role_Static_Text
                 and then Ada.Strings.Fixed.Index (To_String (N.Name), "Line") > 0
               then
                  Append (Covered.Texts, N.Name & ASCII.LF);
               end if;
            end loop;
            Assert (Ada.Strings.Fixed.Index (To_String (Covered.Texts), "second") > 0
                    and then Ada.Strings.Fixed.Index (To_String (Covered.Texts), "chapter") = 0,
                    "the screen reader finds the new chapter's page alone");
         end;
         declare
            Sliding_Text : constant Natural := Text_Vertices;
         begin
            Follow_Turn (W, V, Two_Chapters'Access, True, Start + 1.0);
            Assert (V.Turn_From = 0, "done");
            Draw (Two_Chapters'Access, V, Font, Frame);
            Assert (Sliding_Text > Text_Vertices, "the page turned from drawn as it slides" & Sliding_Text'Image
                    & Text_Vertices'Image);
         end;
         Execute (Two_Chapters, Font, Previous);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 1.1);
         Assert (Two_Chapters.Page = Last and then V.Turn_From = 1 and then V.Turn_Part = 1
                 and then not V.Turn_Forward and then Sliding (V, Two_Chapters), "and back");
         Draw (Two_Chapters'Access, V, Font, Frame);
         --  A jump to another chapter from within a page is no turn.
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 2.0);
         Execute (Two_Chapters, Font, Books.Reader.First);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 2.1);
         Assert (V.Turn_From = 0 or else V.Turn_Part = 0, "a jump");
         Execute (Two_Chapters, Font, Previous);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 3.0);
         Assert (V.Turn_From = 0, "nothing before the first page");
      end;
      --  A turn worked out in the background, as the window does it, keeps
      --  the chapter turned from beside the new one too.
      Open (Two_Chapters, "obj/turns2.epub", Font, 400, 300);
      Follow_Turn (W, V, null, True, Start + 4.0);
      while Two_Chapters.Page < Two_Chapters.Flow.Pages loop
         Execute (Two_Chapters, Font, Next);
      end loop;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 4.0);
      declare
         Worker : Session;
         Last : constant Positive := Two_Chapters.Page;
      begin
         Two_Chapters.Destination := (Two_Chapters.Pub.Spine (Neighbour (Two_Chapters, True)).ID, 0);
         Two_Chapters.Pending := Turn;
         Start_Work (Two_Chapters, Worker);
         Process (Worker, Font);
         Collect (Two_Chapters, Worker);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 4.1);
         Assert (Two_Chapters.Page = 1 and then Ready (Two_Chapters, False) and then V.Turn_From = Last
                 and then V.Turn_Part = -1, "a turn in the background slides too");
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 5.0);
         Two_Chapters.Destination := (Two_Chapters.Pub.Spine (Neighbour (Two_Chapters, False)).ID, Natural'Last);
         Two_Chapters.Pending := Turn;
         Start_Work (Two_Chapters, Worker);
         Process (Worker, Font);
         Collect (Two_Chapters, Worker);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 5.1);
         Assert (Two_Chapters.Page = Last and then Ready (Two_Chapters, True) and then V.Turn_From = 1
                 and then V.Turn_Part = 1, "and back");
      end;
      --  Into a chapter from one not beside it, or laid out at another
      --  length, is no turn to slide.
      Execute (Two_Chapters, Font, Next_Chapter);
      Execute (Two_Chapters, Font, Next_Chapter);
      declare
         Worker : Session;
      begin
         Look_Around (Two_Chapters, False);
         Start_Work (Two_Chapters, Worker);
         Process (Worker, Font);
         Collect (Two_Chapters, Worker);
      end;
      Assert (Natural (Two_Chapters.Doc.Occurrence) = 3 and then Two_Chapters.Page = 1
              and then Ready (Two_Chapters, False), "the third chapter, the second laid out before it");
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 7.0);
      W.Chapter := 1;
      W.Page := Two_Chapters.Behind.Flow.Pages;
      W.Pages := Two_Chapters.Behind.Flow.Pages;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 7.1);
      Assert (V.Turn_From = 0, "from a chapter not beside it");
      W.Chapter := 2;
      W.Page := Two_Chapters.Behind.Flow.Pages + 1;
      W.Pages := Two_Chapters.Behind.Flow.Pages + 1;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 7.2);
      Assert (V.Turn_From = 0, "from the chapter beside it laid out otherwise");
      W.Chapter := 2;
      W.Page := Two_Chapters.Behind.Flow.Pages;
      W.Pages := Two_Chapters.Behind.Flow.Pages;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 7.3);
      Assert (V.Turn_From = W.Pages and then V.Turn_Part = -1, "but from its last page, it is");
      Follow_Turn (W, V, null, True, Start + 8.0);
      --  A jump to a chapter not beside the one left: that one is kept,
      --  and its page slides away.
      Open (Two_Chapters, "obj/turns2.epub", Font, 400, 300);
      Execute (Two_Chapters, Font, Next);
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 9.0);
      declare
         Left : constant Positive := Two_Chapters.Page;
      begin
         Go_To_CFI (Two_Chapters, Font, "epubcfi(/6/6!/2/2)");
         Assert (Natural (Two_Chapters.Doc.Occurrence) = 3 and then Natural (Two_Chapters.Farther.Doc.Occurrence) = 1
                 and then Holds (Two_Chapters, 1), "the chapter left kept" & Two_Chapters.Doc.Occurrence'Image);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 9.1);
         Assert (V.Turn_From = Left and then V.Turn_Part = 2 and then V.Turn_Forward
                 and then Sliding (V, Two_Chapters), "a jump slides");
         Two_Chapters.Farther.Height := Two_Chapters.Farther.Height + 1;
         Assert (not Sliding (V, Two_Chapters), "not from a chapter laid out otherwise");
         Two_Chapters.Farther.Height := Two_Chapters.Farther.Height - 1;
         Draw (Two_Chapters'Access, V, Font, Frame);
         declare
            Sliding_Text : constant Natural := Text_Vertices;
         begin
            Follow_Turn (W, V, Two_Chapters'Access, True, Start + 10.0);
            Assert (V.Turn_From = 0 and then V.Turn_Part = 0, "and ends");
            Draw (Two_Chapters'Access, V, Font, Frame);
            Assert (Sliding_Text > Text_Vertices, "the page left drawn as it slides");
         end;
         --  Back by the history, the other way; and not where turns do not
         --  slide.
         Execute (Two_Chapters, Font, Back);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 10.1);
         Assert (Natural (Two_Chapters.Doc.Occurrence) = 1 and then V.Turn_Part = 2 and then not V.Turn_Forward,
                 "back slides back");
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 11.0);
         Go_To_CFI (Two_Chapters, Font, "epubcfi(/6/6!/2/2)");
         Follow_Turn (W, V, Two_Chapters'Access, False, Start + 11.1);
         Assert (V.Turn_From = 0, "turns set not to slide");
         --  Laid out again since: nothing kept to slide from.
         Two_Chapters.Farther := (others => <>);
         Execute (Two_Chapters, Font, Back);
         Two_Chapters.Farther := (others => <>);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 12.0);
         Assert (V.Turn_From = 0, "the chapter left not kept");
         --  Worked out in the background, as the window does it.
         declare
            Worker : Session;
            From : constant Positive := Two_Chapters.Page;
         begin
            Go_To_CFI (Two_Chapters, Font, "epubcfi(/6/6!/2/2)", Defer => True);
            Start_Work (Two_Chapters, Worker);
            Process (Worker, Font);
            Collect (Two_Chapters, Worker);
            Assert (Natural (Two_Chapters.Doc.Occurrence) = 3
                    and then Natural (Two_Chapters.Farther.Doc.Occurrence) = 1,
                    "the chapter left kept, in the background too");
            Follow_Turn (W, V, Two_Chapters'Access, True, Start + 12.1);
            Assert (V.Turn_From = From and then V.Turn_Part = 2, "and slides");
         end;
         --  The slide over, the chapter left is let go; one next to the
         --  chapter shown is kept beside it.
         Settle_Kept (Two_Chapters);
         Assert (Two_Chapters.Farther.Flow.Rows.Is_Empty and then not Holds (Two_Chapters, 1),
                 "the slide over: a chapter not beside it let go");
         Go_To_CFI (Two_Chapters, Font, "epubcfi(/6/4!/2/2)");
         Go_To_CFI (Two_Chapters, Font, "epubcfi(/6/6!/2/2)");
         Assert (Natural (Two_Chapters.Doc.Occurrence) = 3 and then Natural (Two_Chapters.Farther.Doc.Occurrence) = 2,
                 "kept from the chapter before");
         Two_Chapters.Behind := (others => <>);
         Settle_Kept (Two_Chapters);
         Assert (Two_Chapters.Farther.Flow.Rows.Is_Empty and then Holds (Two_Chapters, 2)
                 and then not Two_Chapters.Behind.Flow.Rows.Is_Empty,
                 "the chapter before kept, as the one behind");
      end;
      Follow_Turn (W, V, null, True, Start + 13.0);

      --  Continuous mode: a move within the chapter glides from where the
      --  text was shown.
      Open (Two_Chapters, "obj/turns2.epub", Font, 400, 300);
      V.Display := Continuous;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 14.0);
      Assert (V.Glide = 0 and then not Moving (V), "still");
      V.Scroll := 50;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 14.0);
      Assert (V.Glide = -50 and then Glide_Offset (V) = -50 and then Moving (V), "fifty pixels down: from above"
              & V.Glide'Image);
      Draw (Two_Chapters'Access, V, Font, Frame);
      declare
         At_Start : constant Natural := Text_Vertices;
      begin
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 14.0 + Turn_Time / 2);
         Assert (Glide_Offset (V) = Integer (-50.0 * (1.0 - Eased (0.5))), "half way" & Glide_Offset (V)'Image);
         --  Moved again on the way: from where it is shown now.
         V.Scroll := 0;
         Execute (Two_Chapters, Font, Next);
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 14.0 + Turn_Time / 2);
         Assert (abs (V.Glide - (50 + Integer (-50.0 * (1.0 - Eased (0.5))) - Height (V))) <= 1,
                 "a page further down, from where it was shown:" & V.Glide'Image);
         Draw (Two_Chapters'Access, V, Font, Frame);
         Assert (Text_Vertices > 0 and then At_Start > 0, "drawn as it glides");
         Follow_Turn (W, V, Two_Chapters'Access, True, Start + 15.0);
         Assert (V.Glide = 0 and then not Moving (V), "ends");
      end;
      --  Drawn where it is shown: half a page further down, the first
      --  page's top lines above the window and the second's in it.
      declare
         function Lines return Unbounded_String is
            Result : Unbounded_String;
         begin
            Draw (Two_Chapters'Access, V, Font, Frame);
            for N of V.Access_Tree loop
               if N.Role = Guikit.Draw.Role_Static_Text
                 and then Ada.Strings.Fixed.Index (To_String (N.Name), "Line") > 0
               then
                  Append (Result, N.Name & ASCII.LF);
               end if;
            end loop;
            return Result;
         end Lines;
         Execute_First : constant Boolean := Two_Chapters.Page > 1;
      begin
         if Execute_First then
            Execute (Two_Chapters, Font, First);
         end if;
         V.Scroll := 0;
         Execute (Two_Chapters, Font, Next);
         Follow_Turn (W, V, Two_Chapters'Access, False, Start + 15.5);
         declare
            Next_Lines : constant String := To_String (Lines);
            --  The second page's first line.
            Next_First : constant String :=
              Next_Lines (Next_Lines'First .. Ada.Strings.Fixed.Index (Next_Lines, [ASCII.LF]));
         begin
            Execute (Two_Chapters, Font, First);
            Follow_Turn (W, V, Two_Chapters'Access, False, Start + 15.5);
            Assert (Ada.Strings.Fixed.Index (To_String (Lines), Next_First) = 0, "the first page alone");
            V.Glide := Height (V) / 2;
            V.Glide_Progress := 0.0;
            Assert (Ada.Strings.Fixed.Index (To_String (Lines), Next_First) > 0,
                    "shown half a page down, with the next page's lines");
            V.Glide := 0;
            V.Glide_Progress := 1.0;
         end;
      end;
      --  Up from the first page's top is held at the chapter's start.
      Execute (Two_Chapters, Font, Previous);
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 16.0);
      Draw (Two_Chapters'Access, V, Font, Frame);
      Follow_Turn (W, V, Two_Chapters'Access, False, Start + 17.0);
      V.Scroll := 30;
      Follow_Turn (W, V, Two_Chapters'Access, False, Start + 17.0);
      Assert (V.Glide = 0, "set not to slide: no glide");
      V.Scroll := 0;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 17.0);
      V.Display := Single;
      Follow_Turn (W, V, Two_Chapters'Access, True, Start + 17.0);
      Assert (V.Glide = 0, "paged: no glide");
      Follow_Turn (W, V, null, True, Start + 18.0);
      Assert (V.Glide = 0, "none");
   end;
   --  What does not slide.
   Slide (1, True, 1.0);
   Assert (not Sliding (V, S), "done");
   Slide (S.Page, True, 0.5);
   Assert (not Sliding (V, S), "no turn");
   Slide (0, True, 0.5);
   Assert (not Sliding (V, S), "from no page");
   Slide (S.Flow.Pages + 1, True, 0.5);
   Assert (not Sliding (V, S), "from a page the chapter no longer has");
   Slide (1, True, 0.5);
   V.Display := Continuous;
   Assert (not Sliding (V, S), "scrolling");
   V.Display := Single;
   Assert (Sliding (V, S), "but paged");
   Still;
end Test_Turns;
