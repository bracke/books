with Ada.Containers;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Numerics.Elementary_Functions;
with Ada.Strings.Fixed;
with Books.Layout;
with Books.Math;
with Books.Media;
with Books.Types;
with Books.Pace;
with Books.Storage;
with Books.Styles;
with Books.Localization; use Books.Localization;
with Books.Metadata;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Guikit.Utf8;
with Guikit.Widgets;
with Guikit.Mirroring;
with Interfaces;
with Hostkit.Fs;
with Hostkit.Printing;
with Hostkit.Resources;
with Ada.Unchecked_Deallocation;
with Books.Colors;
with Ada.Directories;
with Books.Limits;
with Books.Last_Resort;

with Books.Online;
with Books.Rendering.Icons;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Wide_Wide_Characters.Handling;
with Guikit.Layout;
with Books.Regexp_Forms;
package body Books.Rendering is
   use type Settings.Action;

   --  Coverage, 0.0 .. 1.0, a row at a time.
   type Coverage is array (Natural range <>) of Float;

   --  Coverage W by H blurred by a Gaussian of deviation Sigma (in its
   --  pixels), its first Crop columns left out, as a picture in Tint, its
   --  alpha multiplied by Fade: the shadow CSS draws, blurred as it says.
   function Shadow_Picture
     (Source : Coverage; W, H : Positive; Sigma : Float; Crop : Natural; Tint : Guikit.Draw.Palette_Color;
      Fade : Float) return Media.Picture
   is
      use Ada.Numerics.Elementary_Functions;
      Reach : constant Natural := Natural (Float'Ceiling (3.0 * Sigma));
      Weights : array (-Reach .. Reach) of Float;
      Total : Float := 0.0;
      Across, Down : Coverage (0 .. W * H - 1) := [others => 0.0];
      Kept : constant Positive := Integer'Max (1, W - Crop);
      Data : Guikit.Shared_Bytes.Byte_Vectors.Vector;
      function Byte (F : Float) return Interfaces.Unsigned_8 is
        (Interfaces.Unsigned_8 (Float'Max (0.0, Float'Min (255.0, F * 255.0 + 0.5))));
   begin
      for K in Weights'Range loop
         Weights (K) := (if Sigma <= 0.0 then 1.0 else Exp (-Float (K * K) / (2.0 * Sigma * Sigma)));
         Total := Total + Weights (K);
      end loop;
      for Y in 0 .. H - 1 loop
         for X in 0 .. W - 1 loop
            declare
               Sum : Float := 0.0;
            begin
               for K in Weights'Range loop
                  if X + K in 0 .. W - 1 then
                     Sum := Sum + Weights (K) * Source (Y * W + X + K);
                  end if;
               end loop;
               Across (Y * W + X) := Sum / Total;
            end;
         end loop;
      end loop;
      for Y in 0 .. H - 1 loop
         for X in 0 .. W - 1 loop
            declare
               Sum : Float := 0.0;
            begin
               for K in Weights'Range loop
                  if Y + K in 0 .. H - 1 then
                     Sum := Sum + Weights (K) * Across ((Y + K) * W + X);
                  end if;
               end loop;
               Down (Y * W + X) := Sum / Total;
            end;
         end loop;
      end loop;
      Data.Reserve_Capacity (Ada.Containers.Count_Type (4 * Kept * H));
      for Y in 0 .. H - 1 loop
         for X in W - Kept .. W - 1 loop
            Data.Append (Byte (Tint.R));
            Data.Append (Byte (Tint.G));
            Data.Append (Byte (Tint.B));
            Data.Append (Byte (Tint.A * Fade * Down (Y * W + X)));
         end loop;
      end loop;
      return (Width => Kept, Height => H, Pixels => Guikit.Shared_Bytes.To_Shared (Data), others => <>);
   end Shadow_Picture;

   --  Shadow pictures drawn already, by what they are made of: glyphs and
   --  rows recur, and a picture alike shares its atlas tile. Cleared when
   --  the atlas they come from changes, and when full.
   package Shadow_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Media.Picture, "=" => Media."=");
   Shadows : Shadow_Maps.Map;
   Shadows_Version : Natural := Natural'Last;
   Max_Shadows : constant := 1_024;
   use type Limits.Size;
   use type Documents.Role;
   use type Reader.Operation;
   use Ada.Strings.Unbounded, Guikit.Draw;
   use type Textrender.Status_Code;
   package Integer_Vectors is new Ada.Containers.Vectors (Positive, Integer);
   package Integer_Sorting is new Integer_Vectors.Generic_Sorting;
   function Byte_At
     (Visible : Unbounded_String;
      Span    : Documents.Text_Span;
      Offset  : Natural)
      return Natural
   is
      B     : Natural := Span.First;
      Count : Natural := 0;
   begin
      while B < Natural'Min (Span.Limit, Length (Visible)) loop
         declare
            Lead : constant Natural := Character'Pos (Element (Visible, B + 1));
            Size : constant Positive :=
              (if Lead < 16#C0# then 1 elsif Lead < 16#E0# then 2 elsif Lead < 16#F0# then 3 else 4);
            Mark : constant Boolean :=
              Size = 3 and then B + 3 <= Length (Visible)
              and then Slice (Visible, B + 1, B + 3) = Character'Val (16#EF#) & Character'Val (16#BF#)
                                                       & Character'Val (16#BC#);
         begin
            if not Mark then
               if Count = Offset then
                  return B;
               end if;
               Count := Count + 1;
            end if;
            B := B + Size;
         end;
      end loop;
      return Span.Limit;
   end Byte_At;

   function Position_Of (S : Reader.Session) return String is
     ((if Reader.Book_Page (S) = 0 then
          Text ("chapter") & S.Doc.Occurrence'Image & "    " & Text ("page") & S.Page'Image & " /" & S.Flow.Pages'Image
       else Text ("book_page") & Reader.Book_Page (S)'Image & " /" & S.Page_Totals.Last_Element'Image));

   function Duration_Text (Minutes : Natural) return String is
      function Image (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
   begin
      if Minutes = 0 then
         return Text ("time.under_minute");
      elsif Minutes < 60 then
         return Text ("time.minutes", "minutes", Image (Minutes));
      elsif Minutes mod 60 = 0 then
         return Text ("time.hours", "hours", Image (Minutes / 60));
      else
         return Text ("time.hours_minutes", "hours", Image (Minutes / 60), "minutes", Image (Minutes mod 60));
      end if;
   end Duration_Text;

   function Time_Left (V : View; S : Reader.Session) return String is
      --  This book's speed once learned, the reader's until then.
      Rate : constant Pace.Speed :=
        (if S.Reading_Speed in Pace.Speed then S.Reading_Speed else V.Preferences.Reading_Speed);
      --  Under a minute's reading shows as none left only at the very end.
      function Left (Words : Natural) return String is
        (Duration_Text (if Words < Rate / 2 then 0 else Pace.Minutes (Words, Rate)));
   begin
      if S.Chapter_Left = 0 then
         return "";
      end if;
      return Text ("time.chapter", "time", Left (S.Chapter_Left))
        & (if Reader.Words_Known (S) then "    " & Text ("time.book", "time", Left (Reader.Book_Words_Left (S)))
           else "");
   end Time_Left;

   function Typeset_Value (V : View; S : Reader.Session; Row : Typeset_Row) return String is
      function Image (N : Integer) return String is
        (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
      function Decimal (Tenths : Natural) return String is
        (Image (Tenths / 10) & (if Tenths mod 10 = 0 then "" else "." & Image (Tenths mod 10)));
      P : Settings.Config renames V.Preferences;
   begin
      return
        (case Row is
            when Font_Row => (if Length (P.Font.Regular) = 0 then Text ("typeset.book") else To_String (P.Font.Name)),
            when Size_Row => Image (S.Options.Base_Size) & " px",
            when Spacing_Row =>
              (if P.Spacing = Styles.Book_Line_Spacing then Text ("typeset.book") else Decimal (P.Spacing / 10)),
            when Paragraph_Row =>
              (if P.Paragraphs = Styles.Book_Paragraph_Spacing then Text ("typeset.book")
               else Decimal (P.Paragraphs) & " em"),
            when Alignment_Row => Text ("typeset." & P.Align'Image),
            when Hyphenation_Row => Text ("typeset." & P.Hyphenate'Image),
            when Look_Row => Text ("typeset." & P.Look'Image),
            when Turn_Row => Text ("typeset." & P.Turns'Image),
            when Voice_Speed_Row => Image (P.Voice_Speed) & " %",
            when Narration_Speed_Row => Image (P.Narration_Speed) & " %",
            when Narration_Volume_Row => Image (P.Narration_Volume) & " %");
   end Typeset_Value;

   function Sidebar (V : View) return Natural is (if V.Panel then Integer'Min (V.Panel_Width, V.Width / 2) else 0);

   function Catalog_Rows (V : View) return Natural is
     (if Catalog_Listing (V) then Catalogs.Presets + Natural (V.Preferences.Catalogs.Length)
      else Natural (V.Catalog_Page.Items.Length));

   function Catalog_Caption (V : View; I : Positive) return String is
      function Image (N : Long_Long_Integer) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
   begin
      if Catalog_Listing (V) then
         return (if I <= Catalogs.Presets then Catalogs.Preset_Name (I)
                 else V.Preferences.Catalogs (I - Catalogs.Presets));
      end if;
      declare
         Item : OPDS.Item renames V.Catalog_Page.Items (I);
         Title : constant String := (if Length (Item.Title) > 0 then To_String (Item.Title) else "?");
      begin
         case Item.Kind is
            when OPDS.Section =>
               return Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#BA#) & " " & Title;
            when OPDS.Publication =>
               return Title & (if Length (Item.Author) > 0 then "  " & Character'Val (16#E2#) & Character'Val (16#80#)
                                  & Character'Val (16#94#) & " " & To_String (Item.Author) else "")
                 & (if Length (Item.Address) = 0 then "  (" & Text ("catalog.no_format") & ")"
                    elsif Item.Size > 0 then "  " & Text ("status.size", "kb", Image ((Item.Size + 1023) / 1024))
                    else "");
         end case;
      end;
   end Catalog_Caption;

   procedure Catalog_Answer (V : in out View; Got : Catalogs.Answer; Opened : out Unbounded_String) is
      use type Catalogs.Outcome, Catalogs.Request_Kind, Catalogs.Remembering, OPDS.Login_Way;
   begin
      Opened := Null_Unbounded_String;
      V.Catalog_Failed := Got.Result not in Catalogs.Done | Catalogs.Cancelled;
      V.Catalog_Status := Null_Unbounded_String;
      case Got.Result is
         when Catalogs.Done =>
            if Got.Kind = Catalogs.Download then
               V.Catalog_Status := To_Unbounded_String (Text ("catalog.saved", "path", To_String (Got.Path)));
               if V.Input in Catalog | Catalog_Address | Catalog_Search | Catalog_User | Catalog_Password
                 | Catalog_Sign_In
               then
                  V.Input := Reading;
               end if;
               Opened := Got.Path;
            else
               if V.Catalog_Forward and then Length (V.Catalog_At) > 0 then
                  if V.Catalog_Back.Last_Index >= 100 then
                     V.Catalog_Back.Delete_First;
                  end if;
                  V.Catalog_Back.Append (V.Catalog_At);
               end if;
               V.Catalog_Page := Got.Feed;
               V.Catalog_At := Got.Address;
               --  The page's own search, else the one the catalogue had.
               if Length (Got.Feed.Search) > 0 then
                  V.Catalog_Template := Got.Feed.Search;
                  V.Catalog_Description := Null_Unbounded_String;
               elsif Length (Got.Feed.Search_Description) > 0 and then Length (V.Catalog_Template) = 0 then
                  V.Catalog_Description := Got.Feed.Search_Description;
               end if;
               V.Selected := 1;
            end if;
         when Catalogs.Not_A_Catalog =>
            V.Catalog_Status := To_Unbounded_String
              (Text (if Got.Kind = Catalogs.Search then "catalog.no_search" else "catalog.not_catalog"));
         when Catalogs.Refused =>
            V.Catalog_Status := To_Unbounded_String
              (Text ("catalog.refused", "code", Ada.Strings.Fixed.Trim (Got.HTTP_Status'Image, Ada.Strings.Left)));
         when Catalogs.Network_Failed =>
            V.Catalog_Status := To_Unbounded_String (Text ("catalog.network"));
         when Catalogs.Too_Large =>
            V.Catalog_Status := To_Unbounded_String (Text ("catalog.too_large"));
         when Catalogs.Write_Failed =>
            V.Catalog_Status := To_Unbounded_String (Text ("catalog.write_failed", "folder",
                                                           Hostkit.Fs.Downloads_Directory));
         when Catalogs.Needs_Login =>
            V.Catalog_Login := Got.Login;
            if Got.Login.Insecure then
               V.Catalog_Status := To_Unbounded_String (Text ("catalog.insecure_login"));
            elsif Got.Login.Way = OPDS.Browser_Way then
               --  Asked first: the web browser is opened only on Enter.
               V.Catalog_Failed := Got.Login.Tried;
               V.Catalog_Status := To_Unbounded_String
                 (Text ((if Got.Login.Tried then "catalog.login_refused" else "catalog.login"), "realm",
                        Catalog_Realm (V)));
               V.Announcement := V.Catalog_Status;
               V.Input := Catalog_Sign_In;
               return;
            else
               V.Catalog_Failed := Got.Login.Tried;
               V.Catalog_Status := To_Unbounded_String
                 (Text ((if Got.Login.Tried then "catalog.login_refused" else "catalog.login"), "realm",
                        Catalog_Realm (V)));
               V.Input := Catalog_User;
               V.Buffer := V.Catalog_User_Name;
               V.Caret := Length (V.Buffer);
               V.Origin := V.Caret;
               V.Miss := False;
               --  Made again once logged in, forward as it was asked.
               if Length (V.Catalog_Status) > 0 then
                  V.Announcement := V.Catalog_Status;
               end if;
               return;
            end if;
         when Catalogs.Cancelled =>
            null;
      end case;
      if Got.Result = Catalogs.Done and then Got.Remembered /= Catalogs.Not_Asked then
         V.Catalog_Status := To_Unbounded_String
           (Text (if Got.Remembered = Catalogs.Remembered then "catalog.remembered" else "catalog.not_remembered"));
      end if;
      V.Catalog_Forward := False;
      if Length (V.Catalog_Status) > 0 then
         V.Announcement := V.Catalog_Status;
      end if;
   end Catalog_Answer;

   function Catalog_Realm (V : View) return String is
     (if Length (V.Catalog_Login.Realm) > 0 then To_String (V.Catalog_Login.Realm)
      else To_String (V.Catalog_Login.Origin));

   function Catalog_First (V : View) return Positive is
      Shown : constant Positive := Integer'Max (1, (V.Height - Px (V, 230) - Toolbar_Top (V)) / Px (V, 28));
   begin
      return Integer'Max (1, V.Selected - Shown + 1);
   end Catalog_First;
   function First_Row (V : View) return Positive is
     (Integer'Max (1, V.Selected - Integer'Max (0, (V.Height - Px (V, 162) - Toolbar_Top (V)) / Px (V, 28))));
   function Two (V : View) return Boolean is
     (V.Display = Spread and then V.Width - Sidebar (V) - 2 * V.Margin >= 500);
   function Width (V : View) return Positive is
     (Integer'Max (1, Integer'Min (V.Column,
      (V.Width - Sidebar (V) - 2 * V.Margin - (if Two (V) then 32 else 0)) / (if Two (V) then 2 else 1))));
   function Height (V : View) return Positive is (Integer'Max (1, V.Height - Top (V) - Px (V, 60)));
   function Left (V : View) return Natural is
     (Sidebar (V) + (V.Width - Sidebar (V) - (if Two (V) then 2 * Width (V) + 32 else Width (V))) / 2);
   --  Files' toolbar at the display scale: buttons up to 40 wide, a gap of
   --  12 between groups, 8 at either end; narrower buttons where the
   --  window is too narrow for that.
   function Tool_Width (V : View) return Natural is
     (Integer'Max (1, Integer'Min (Px (V, 40), (V.Width - Px (V, 16) - 4 * Px (V, 12)) / (Tool'Pos (Tool'Last) + 1))));
   function Group_Of (Action : Tool) return Natural is
     (case Action is
         when Open_File | Table_Of_Contents => 0,
         when Prev | Next => 1,
         when Find_Text | Mark | Notes_List => 2,
         when Page_Mode | Theme | Fullscreen => 3,
         when Menu_Button => 4);
   function Tool_X (V : View; Action : Tool) return Natural is
     (if Action = Menu_Button then Integer'Max (0, V.Width - Px (V, 8) - Tool_Width (V))
      else Px (V, 8) + Tool'Pos (Action) * Tool_Width (V) + Group_Of (Action) * Px (V, 12));
   function Tool_At (V : View; X, Y : Float; Action : out Tool) return Boolean is
   begin
      Action := Tool'First;
      if V.Focus_Mode or else V.Input /= Reading or else Y < Float (Toolbar_Top (V))
        or else Y >= Float (Toolbar_Top (V) + Px (V, 58))
      then
         return False;
      end if;
      for T in Tool loop
         if X >= Float (Tool_X (V, T)) and then X < Float (Tool_X (V, T) + Tool_Width (V)) then
            Action := T;
            return True;
         end if;
      end loop;
      return False;
   end Tool_At;
   function Hovered (V : View; Action : out Tool) return Boolean is
     (V.Hover_X >= 0 and then V.Hover_Y >= 0
      and then Tool_At (V, Float (V.Hover_X) + 0.5, Float (V.Hover_Y) + 0.5, Action));
   function Shown (S : access constant Reader.Session) return Boolean is
     (S /= null and then not S.Loading and then S.Status = OK);
   function Tool_Enabled (V : View; S : access constant Reader.Session; Action : Tool) return Boolean is
     (case Action is
         when Open_File | Page_Mode | Theme | Fullscreen | Menu_Button => True,
         when Prev => Shown (S) and then (S.Page > 1 or else V.Scroll > 0 or else Reader.Neighbour (S.all, False) > 0),
         when Next => Shown (S) and then not Reader.At_Book_End (S.all, (if V.Display = Spread then 2 else 1)),
         when Table_Of_Contents | Find_Text | Mark | Notes_List => Shown (S));
   function Tool_On (V : View; S : access constant Reader.Session; Action : Tool) return Boolean is
     (case Action is
         when Table_Of_Contents => V.Panel and then not (V.Notes or else V.Info or else V.Words),
         when Notes_List => V.Panel and then V.Notes,
         when Mark => Shown (S) and then Reader.Mark_At_Page (S.all) > 0,
         when Fullscreen => V.Full_Screen,
         when others => False);
   function Tool_Tip (Action : Tool) return String is (Text ("tip." & Action'Image));
   function Palette_Line (V : View) return Positive is (Px (V, 24));
   procedure Palette_Region (V : View; X, Y, W, H : out Natural) is
   begin
      W := V.Width * 8 / 10;
      X := (V.Width - W) / 2;
      Y := Integer'Min (Toolbar_Top (V) + Px (V, 66), V.Height);
      H := Integer'Max (0, Integer'Min (V.Height * 8 / 10, V.Height - Y - Px (V, 8)));
   end Palette_Region;
   --  Letters of every script as the palette's filter compares them, in
   --  lower case: guikit's own folding knows ASCII and Latin-1 only.
   function Fold (Value : String) return String is
      use Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
   begin
      return Encode (Ada.Wide_Wide_Characters.Handling.To_Lower (Decode (Value)));
   exception
      when others =>
         return Value;
   end Fold;
   procedure List_Commands (V : in out View) is
      Items : Guikit.Command_Palette.Command_Vectors.Vector;
   begin
      for Item in Settings.Menu_Item loop
         declare
            Whole : constant String := Text ("menu." & Item'Image);
            Cut : constant Natural := Ada.Strings.Fixed.Index (Whole, "    ");
            Name : constant String := (if Cut > 0 then Whole (Whole'First .. Cut - 1) else Whole);
            Keys : Unbounded_String :=
              To_Unbounded_String (if Cut > 0 then Ada.Strings.Fixed.Trim (Whole (Cut .. Whole'Last), Ada.Strings.Both)
                                   else "");
         begin
            for I in V.Preferences.Bindings'Range loop
               if V.Preferences.Bindings (I) = Item then
                  Append (Keys, (if Length (Keys) > 0 then "   " else "") & "Alt+" & Character'Val (48 + I));
               end if;
            end loop;
            Items.Append
              (Guikit.Command_Palette.Command'
                 (Id => Settings.Action'Pos (Item), Identifier => To_Unbounded_String (Item'Image),
                Label => To_Unbounded_String
                  (Name & (if Item = Settings.Locale then " (" & Text ("locale." & V.Preferences.Locale'Image) & ")"
                           else "")),
                Shortcut => Keys, others => <>));
         end;
      end loop;
      Guikit.Command_Palette.Set_Commands (V.Palette, Items);
   end List_Commands;
   procedure Open_Palette (V : in out View) is
   begin
      Guikit.Command_Palette.Reset (V.Palette);
      Guikit.Command_Palette.Set_Configuration
        (V.Palette,
         (Line_Height => Palette_Line (V), Show_Icons => False, Show_Shortcuts => True, Overlay => True,
          Wrap_Selection => True, Filter => True,
          Empty_State => To_Unbounded_String (Text ("palette.empty")),
          Title => To_Unbounded_String (Text ("palette.title")),
          Close_Label => To_Unbounded_String (Text ("palette.close")), others => <>));
      Guikit.Command_Palette.Set_Results_Name (V.Palette, Text ("palette.title"));
      Guikit.Command_Palette.Set_Folding (V.Palette, Fold'Access);
      List_Commands (V);
      Guikit.Command_Palette.Select_First (V.Palette);
   end Open_Palette;
   function Palette_Choice (V : View) return Settings.Action is
      Id : constant Natural := Guikit.Command_Palette.Selected_Id (V.Palette);
   begin
      return (if Id in Settings.Action'Pos (Settings.Menu_Item'First) .. Settings.Action'Pos (Settings.Menu_Item'Last)
              then Settings.Action'Val (Id) else Settings.Unassigned);
   end Palette_Choice;
   --  Whether (X, Y) is outside the panel in a region, or on its close button.
   function Closes (V : View; PX, PY, PW, PH : Natural; X, Y : Integer) return Boolean is
      Button : constant Guikit.Layout.Close_Button_Layout :=
        Guikit.Layout.Panel_Close_Button (PX, PY, PW, PH, Palette_Line (V));
   begin
      return X < PX or else X >= PX + PW or else Y < PY or else Y >= PY + PH
        or else (Button.Visible and then X in Button.X .. Button.X + Button.Width - 1
                 and then Y in Button.Y .. Button.Y + Button.Height - 1);
   end Closes;

   function Palette_Close_At (V : View; X, Y : Integer) return Boolean is
      PX, PY, PW, PH : Natural;
   begin
      Palette_Region (V, PX, PY, PW, PH);
      return Closes (V, PX, PY, PW, PH, X, Y);
   end Palette_Close_At;

   function Note_Shown (V : View; S : Reader.Session; I : Positive) return Boolean is
      Filter : constant String := To_String (if V.Input = Filter_Notes then V.Buffer else V.Note_Filter);
      M : Reader.Annotation renames S.Marks (I);
      Hit, Other : Search.Span;
      Status : Errors.Code;
      Never : Jobs.Cancellation;
   begin
      if Filter = "" then
         return True;
      end if;
      Search.Scan (To_String (M.Note) & ASCII.LF & To_String (M.Quote)
                   & (if M.Is_Bookmark then ASCII.LF & Text ("bookmark") else ""),
                   Filter, 0, False, Never, Hit, Other, Status, (Match_Case => False, Match_Accents => False,
                                                                 others => <>));
      return Hit.Limit > 0 or else Other.Limit > 0;
   end Note_Shown;

   function Note_At_Row (V : View; S : Reader.Session; Row : Positive) return Natural is
      Count : Natural := 0;
   begin
      for I in First_Row (V) .. S.Marks.Last_Index loop
         if Note_Shown (V, S, I) then
            Count := Count + 1;
            if Count = Row then
               return I;
            end if;
         end if;
      end loop;
      return 0;
   end Note_At_Row;

   --  Case, accents, whole words, the pattern switch, and the regexp
   --  helper's button, as Files' search bar has it.
   Chips : constant := 5;

   procedure Search_Field (V : View; X, W : out Natural) is
      Tools_End : constant Natural := Tool_X (V, Fullscreen) + Tool_Width (V) + Px (V, 12);
      Right : constant Integer := Tool_X (V, Menu_Button) - Px (V, 12);
   begin
      W := Natural'Max (0, Integer'Min (Px (V, 300), Right - Tools_End));
      if W < Px (V, 120) + Chips * Px (V, 28) then
         W := 0;
      end if;
      X := Natural'Max (0, Right - W);
   end Search_Field;

   procedure Search_Chip (V : View; Chip : Positive; X, W : out Natural) is
      FX, FW : Natural;
   begin
      Search_Field (V, FX, FW);
      W := Px (V, 26);
      X := FX + FW - Px (V, 3) - (Chips - Chip + 1) * (W + Px (V, 2));
   end Search_Chip;

   function Search_Field_At (V : View; X, Y : Integer) return Boolean is
      FX, FW : Natural;
   begin
      Search_Field (V, FX, FW);
      return FW > 0 and then not V.Focus_Mode and then V.Input in Reading | Searching
        and then X >= FX and then X < FX + FW and then Y >= Toolbar_Top (V) + Px (V, 13)
        and then Y < Toolbar_Top (V) + Px (V, 45);
   end Search_Field_At;

   function Search_Chip_At (V : View; X, Y : Integer) return Natural is
      CX, CW, FX, FW : Natural;
      In_Box : Integer := X;
   begin
      if Search_Field_At (V, X, Y) then
         --  A mirrored frame moves the box without reflecting it.
         Search_Field (V, FX, FW);
         if V.Mirrored then
            In_Box := 2 * FX + FW - 1 - X;
         end if;
         for Chip in 1 .. Chips loop
            Search_Chip (V, Chip, CX, CW);
            if In_Box >= CX and then In_Box < CX + CW then
               return Chip;
            end if;
         end loop;
      end if;
      return 0;
   end Search_Chip_At;

   function Chip_Tip (Chip : Positive) return String is
     ((if Chip = Chips then Text ("regexp.open")
       else Text ("search.chip." & Ada.Strings.Fixed.Trim (Chip'Image, Ada.Strings.Left))) & " (F"
      & Ada.Strings.Fixed.Trim (Natural'Image (Chip + 3), Ada.Strings.Left) & ")");

   function Chip_On (Settings : Search.Options; Chip : Positive) return Boolean is
     (case Chip is
         when 1 => Settings.Match_Case,
         when 2 => Settings.Match_Accents,
         when 3 => Settings.Whole_Word,
         when 4 => Settings.Regular,
         when others => False);

   function Search_Field_Wide (V : View) return Boolean is
      FX, FW : Natural;
   begin
      Search_Field (V, FX, FW);
      return FW > 0;
   end Search_Field_Wide;

   function Toolbar_Shown (V : View) return Boolean is
     (not V.Focus_Mode
      and then (V.Input in Reading | Context_Menu or else (V.Input = Searching and then Search_Field_Wide (V))));

   --  Files' Layouts.Tabs at this window's scale: a tab 7 lines wide unless
   --  its name wants more, none narrower than 6 before the bar scrolls; the
   --  room at either side of the name and beside the close button.
   Usual_Lines : constant := 7;
   Narrowest_Lines : constant := 6;
   function Name_Inset (Line : Natural) return Natural is (Line / 2);
   function Close_Inset (Line : Natural) return Natural is (Line / 4 + 1);

   function Strip_Of (V : View) return Tab_Strip is
      Line : constant Positive := Integer'Max (1, Px (V, 18));
      Count : constant Natural := Integer'Min (V.Count, Titles'Last);
      Button : constant Natural := Integer'Min (V.Width, Tab_Bar (V));
      Narrowest : constant Positive := Narrowest_Lines * Line;
      Room : constant Natural := V.Width - Button;
      Wanted : Edge_Array := [others => 0];
      function Total (Most : Natural) return Natural is
         Sum : Natural := 0;
      begin
         for I in 1 .. Count loop
            Sum := Guikit.Layout.Saturating_Add (Sum, Natural'Min (Wanted (I), Most));
         end loop;
         return Sum;
      end Total;
      --  The most a tab may take for all to fit the bar.
      function Widest_Fitting return Natural is
         Low : Natural := 0;
         High : Natural := Room;
         Mid : Natural;
      begin
         while Low < High loop
            Mid := High - (High - Low) / 2;
            if Total (Mid) <= Room then
               Low := Mid;
            else
               High := Mid - 1;
            end if;
         end loop;
         return Low;
      end Widest_Fitting;
   begin
      return Strip : Tab_Strip := (Count => Count, Line => Line, Button_W => Button, others => <>) do
         if Count > 0 then
            Strip.Scrolls := Count > 1 and then Room / Count < Narrowest;
            if Strip.Scrolls then
               declare
                  Between : constant Natural := (if Room > 2 * Button then Room - 2 * Button else 0);
               begin
                  Strip.Shown := Natural'Min (Count, Natural'Max (1, Between / Narrowest));
                  Strip.Left := Button;
                  Strip.First := Positive'Max (1, Positive'Min (V.First_Tab, Count - Strip.Shown + 1));
                  for Tab in 0 .. Strip.Shown loop
                     Strip.Edges (Tab) := Strip.Left + Tab * (Between / Strip.Shown);
                  end loop;
               end;
            else
               Strip.Shown := Count;
               for I in 1 .. Count loop
                  Wanted (I) := Natural'Max
                    (Usual_Lines * Line,
                     Guikit.Layout.Saturating_Add
                       (Guikit.Layout.Label_Pixel_Width
                          (To_String (V.Tab_Names (I)), Guikit.Layout.Caret_Advance_Width (Line)),
                        2 * Name_Inset (Line) + Line + Close_Inset (Line)));
               end loop;
               declare
                  Most : constant Natural := Widest_Fitting;
               begin
                  for I in 1 .. Count loop
                     Strip.Edges (I) := Strip.Edges (I - 1) + Natural'Min (Wanted (I), Most);
                  end loop;
               end;
            end if;
            Strip.Later_X := Strip.Edges (Strip.Shown);
         end if;
         Strip.New_X := (if Strip.Scrolls then Strip.Later_X + Button else Strip.Later_X);
      end return;
   end Strip_Of;

   function First_Showing (Strip : Tab_Strip; Tab : Positive) return Positive is
     (if Tab < Strip.First then Tab
      elsif Strip.Shown > 0 and then Tab >= Strip.First + Strip.Shown then Tab - Strip.Shown + 1
      else Strip.First);

   function Place_Of (Strip : Tab_Strip; Index : Positive) return Tab_Place is
   begin
      if Strip.Shown = 0 or else Index not in Strip.First .. Strip.First + Strip.Shown - 1 then
         return (others => <>);
      end if;
      declare
         Slot : constant Natural := Index - Strip.First;
         X : constant Natural := Strip.Edges (Slot);
         Width : constant Natural := Strip.Edges (Slot + 1) - X;
         Close : constant Natural := Natural'Min (Strip.Line, Width / 3);
         Inset : constant Natural := Close_Inset (Strip.Line);
         Ahead : constant Natural := Name_Inset (Strip.Line);
         Reach : constant Natural := (if Width > Close + Inset then Width - Close - Inset else 0);
      begin
         return (X => X, Width => Width, Name_X => X + Ahead,
                 Name_Width => (if Reach > 2 * Ahead then Reach - 2 * Ahead else 0),
                 Close_X => X + Reach, Close_Width => Close);
      end;
   end Place_Of;

   function Tab_Hit_At (V : View; X, Y : Integer) return Tab_Hit is
      Strip : constant Tab_Strip := Strip_Of (V);
      function Within (Start, Width : Natural) return Boolean is (X >= Start and then X < Start + Width);
   begin
      if not Toolbar_Shown (V) or else X < 0 or else Y < 0 or else Y >= Tab_Bar (V) then
         return (others => <>);
      elsif Within (Strip.New_X, Strip.Button_W) then
         return (Part => New_Tab, Tab => 0);
      elsif Strip.Scrolls and then Within (0, Strip.Button_W) then
         return (Part => Earlier_Tabs, Tab => 0);
      elsif Strip.Scrolls and then Within (Strip.Later_X, Strip.Button_W) then
         return (Part => Later_Tabs, Tab => 0);
      end if;
      for Tab in Strip.First .. Strip.First + Strip.Shown - 1 loop
         declare
            Place : constant Tab_Place := Place_Of (Strip, Tab);
         begin
            if Within (Place.X, Place.Width) then
               return (Part => (if Within (Place.Close_X, Place.Close_Width) then Tab_Close else Tab_Name),
                       Tab => Tab);
            end if;
         end;
      end loop;
      return (others => <>);
   end Tab_Hit_At;

   function Tab_Drop_At (V : View; From : Positive; X, Y : Integer; Off : Boolean) return Tab_Drop is
      Hit : constant Tab_Hit := (if Off then (others => <>) else Tab_Hit_At (V, X, Y));
      Strip : constant Tab_Strip := Strip_Of (V);
      Over : Natural;
   begin
      if V.Focus_Mode or else From > V.Count then
         return (others => <>);
      elsif V.Count < 2 then
         return (Target => 0, Window => Off);
      end if;
      Over :=
        (case Hit.Part is
            when Earlier_Tabs => Integer'Max (1, Strip.First - 1),
            when Later_Tabs => Natural'Min (V.Count, Strip.First + Strip.Shown),
            when others => Hit.Tab);
      if Over /= 0 then
         return (Target => (if Over /= From then Over else 0), Window => False);
      elsif not Off and then Y >= 0 and then Y < Tab_Bar (V) then
         return (Target => (if From /= V.Count then V.Count else 0), Window => False);
      elsif Off or else Y >= Top (V) then
         return (Target => 0, Window => True);
      end if;
      return (others => <>);
   end Tab_Drop_At;

   function Join_Place (V : View; X, Y : Integer) return Natural is
      Hit : Tab_Hit;
   begin
      if V.Focus_Mode or else V.Input /= Reading or else V.Count = 0 or else X < 0 or else Y < 0
        or else X >= V.Width or else Y >= Top (V)
      then
         return 0;
      end if;
      Hit := Tab_Hit_At (V, X, Y);
      if Hit.Part not in Tab_Name | Tab_Close or else Hit.Tab = 0 then
         return V.Count + 1;
      end if;
      declare
         Place : constant Tab_Place := Place_Of (Strip_Of (V), Hit.Tab);
      begin
         return (if X < Place.X + Place.Width / 2 then Hit.Tab else Hit.Tab + 1);
      end;
   end Join_Place;

   function Context_Height (V : View; Row : Positive) return Positive is
     (if Settings."=" (Menu_Items (V) (Row), Settings.Unassigned) then Px (V, 9) else Px (V, 28));

   procedure Context_Region (V : View; X, Y, W, H : out Natural) is
   begin
      W := Natural'Min (V.Width, Px (V, 320));
      H := 2 * Px (V, 4);
      for Row in Menu_Items (V)'Range loop
         H := H + Context_Height (V, Row);
      end loop;
      H := Natural'Min (V.Height, H);
      X := Natural'Min (V.Menu_X, V.Width - W);
      --  Below the pointer where it fits, else above it.
      Y := (if V.Menu_Y + H <= V.Height then V.Menu_Y else Natural'Max (0, V.Menu_Y - H));
   end Context_Region;

   function Context_Row_At (V : View; X, Y : Integer) return Natural is
      MX, MY, MW, MH : Natural;
      Row_Y : Integer;
   begin
      Context_Region (V, MX, MY, MW, MH);
      if V.Input /= Context_Menu or else X < MX or else X >= MX + MW then
         return 0;
      end if;
      Row_Y := MY + Px (V, 4);
      for Row in Menu_Items (V)'Range loop
         if Y >= Row_Y and then Y < Row_Y + Context_Height (V, Row) then
            return (if Settings."=" (Menu_Items (V) (Row), Settings.Unassigned) then 0 else Row);
         end if;
         Row_Y := Row_Y + Context_Height (V, Row);
      end loop;
      return 0;
   end Context_Row_At;

   function Context_Enabled (S : access constant Reader.Session; Row : Positive) return Boolean is
      Item : constant Settings.Action := Context_Items (Row);
   begin
      if Item = Settings.Unassigned or else not Shown (S) then
         return False;
      elsif Item in Settings.Select_All | Settings.Read_Aloud then
         return True;
      end if;
      return S.Selection_End > S.Selection_Start or else not S.Completed.Is_Empty;
   end Context_Enabled;

   function Menu_Enabled (V : View; S : access constant Reader.Session; Row : Positive) return Boolean is
      Items : constant Action_List := Menu_Items (V);
   begin
      if Row not in Items'Range then
         return False;
      elsif V.Menu_Tab = 0 then
         return Context_Enabled (S, Row);
      end if;
      return (case Items (Row) is
                 when Settings.Unassigned => False,
                 when Settings.Close_Other_Tabs | Settings.Tab_To_Window => V.Count > 1,
                 when Settings.Close_Tabs_Right => V.Menu_Tab < V.Count,
                 when Settings.Reopen_Tab => V.Reopenable,
                 when others => True);
   end Menu_Enabled;

   function Bar_Top (V : View) return Natural is (Natural'Max (0, V.Height - Px (V, 38)));

   procedure Zoom_Field (V : View; X, W : out Natural) is
   begin
      W := Natural'Min (Px (V, 180), V.Width / 4);
      X := V.Width - W;
   end Zoom_Field;

   procedure Zoom_Track (V : View; X, W : out Natural) is
      FX, FW : Natural;
   begin
      Zoom_Field (V, FX, FW);
      X := FX + Natural'Min (FW, Px (V, 66));
      W := Natural'Max (0, FX + FW - Px (V, 14) - X);
   end Zoom_Track;

   function Zoom_Shown (V : View; S : access constant Reader.Session) return Boolean is
     (not V.Focus_Mode and then V.Input = Reading and then S /= null and then S.Status = OK
      and then not S.Loading and then not S.Doc.Fixed);

   function Zoom_At (V : View; S : access constant Reader.Session; X, Y : Integer) return Boolean is
      FX, FW : Natural;
   begin
      Zoom_Field (V, FX, FW);
      return Zoom_Shown (V, S) and then X >= FX and then X < FX + FW and then Y >= Bar_Top (V) and then Y < V.Height;
   end Zoom_At;

   function Zoom_Size_At (V : View; X : Integer) return Positive is
      TX, TW : Natural;
   begin
      Zoom_Track (V, TX, TW);
      if TW = 0 then
         return 18;
      end if;
      declare
         Steps : constant Integer := (72 - 8) / 2;
         Step : constant Integer :=
           Integer'Max (0, Integer'Min (Steps, Integer (Float (X - TX) * Float (Steps) / Float (TW))));
      begin
         return 8 + 2 * Step;
      end;
   end Zoom_Size_At;

   function Size_Text (S : Reader.Session) return String is
      function Image (N : Long_Long_Integer) return String is
        (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
      KB : constant String := Image ((S.Bytes + 1023) / 1024);
      Pages : constant Natural := (if S.Page_Totals.Is_Empty then 0 else S.Page_Totals.Last_Element);
   begin
      if S.Bytes < 0 then
         return (if Pages = 0 then "" else Text ("status.pages", "pages", Image (Long_Long_Integer (Pages))));
      elsif Pages = 0 then
         return Text ("status.size", "kb", KB);
      else
         return Text ("status.size_pages", "kb", KB, "pages", Image (Long_Long_Integer (Pages)));
      end if;
   end Size_Text;

   function Setting_Fields
     (V : View; S : access constant Reader.Session) return Guikit.Settings_Panel.Field_Vectors.Vector
   is
      use Guikit.Settings_Panel;
      P : Settings.Config renames V.Preferences;
      Fields : Field_Vectors.Vector;
      Values, Labels : UString_Vectors.Vector;
      function Image (N : Integer) return String is
        (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
      function Decimal (Tenths : Natural) return String is
        (Image (Tenths / 10) & (if Tenths mod 10 = 0 then "" else "." & Image (Tenths mod 10)));
      procedure Option (Value, Caption : String) is
      begin
         Values.Append (To_Unbounded_String (Value));
         Labels.Append (To_Unbounded_String (Caption));
      end Option;
      --  The numbers From to To in steps, and Now among them where it falls
      --  between, each read with Unit after it.
      procedure Steps (From, To, Step, Now : Integer; Unit : String) is
      begin
         for N in 0 .. (To - From) / Step loop
            if Now > From + (N - 1) * Step and then Now < From + N * Step then
               Option (Image (Now), Image (Now) & Unit);
            end if;
            Option (Image (From + N * Step), Image (From + N * Step) & Unit);
         end loop;
      end Steps;
      procedure Add (Key, Caption, Value : String; Kind : Field_Kind := Dropdown) is
      begin
         Fields.Append
           (Field'(Key => To_Unbounded_String (Key), Label => To_Unbounded_String (Caption), Kind => Kind,
                   Value => To_Unbounded_String (Value), Option_Values => Values, Option_Labels => Labels,
                   others => <>));
         Values.Clear;
         Labels.Clear;
      end Add;
      function Action_Name (Item : Settings.Action) return String is
         Line : constant String := Text ("menu." & Item'Image);
         Gap : constant Natural := Ada.Strings.Fixed.Index (Line, "    ");
      begin
         return (if Gap = 0 then Line else Line (Line'First .. Gap - 1));
      end Action_Name;
      Size : constant Positive := (if S /= null and then S.Status = OK then S.Options.Base_Size else P.Base_Size);
   begin
      Add ("READING", Text ("settings.reading"), "", Section);
      Option ("", Text ("typeset.book"));
      for F of V.Families loop
         Option (To_String (F.Name), To_String (F.Name));
      end loop;
      Add ("FONT", Text ("typeset.FONT_ROW"), (if Length (P.Font.Regular) = 0 then "" else To_String (P.Font.Name)));
      Steps (8, 72, 2, Size, " px");
      Add ("SIZE", Text ("typeset.SIZE_ROW"), Image (Size));
      Option (Image (Styles.Book_Line_Spacing), Text ("typeset.book"));
      for N in 10 .. 25 loop
         Option (Image (10 * N), Decimal (N));
      end loop;
      Add ("SPACING", Text ("typeset.SPACING_ROW"), Image (P.Spacing));
      Option (Image (Styles.Book_Paragraph_Spacing), Text ("typeset.book"));
      for N in 0 .. 15 loop
         Option (Image (2 * N), Decimal (2 * N) & " em");
      end loop;
      Add ("PARAGRAPHS", Text ("typeset.PARAGRAPH_ROW"), Image (P.Paragraphs));
      for A in Styles.Text_Alignment loop
         Option (A'Image, Text ("typeset." & A'Image));
      end loop;
      Add ("ALIGN", Text ("typeset.ALIGNMENT_ROW"), P.Align'Image);
      for H in Styles.Hyphenation_Choice loop
         Option (H'Image, Text ("typeset." & H'Image));
      end loop;
      Add ("HYPHENATE", Text ("typeset.HYPHENATION_ROW"), P.Hyphenate'Image);
      for D in Display_Mode loop
         Option (D'Image, Text ("settings.layout." & D'Image));
      end loop;
      Add ("LAYOUT", Text ("settings.layout"), V.Display'Image);
      Steps (8, 140, 4, V.Margin, " px");
      Add ("MARGIN", Text ("settings.margin"), Image (V.Margin));
      Steps (320, 1400, 20, V.Column, " px");
      Add ("COLUMN", Text ("settings.column"), Image (V.Column));
      for T in Settings.Page_Turn loop
         Option (T'Image, Text ("typeset." & T'Image));
      end loop;
      Add ("TURNS", Text ("typeset.TURN_ROW"), P.Turns'Image);
      Add ("APPEARANCE", Text ("settings.appearance"), "", Section);
      for L in Settings.Appearance loop
         Option (L'Image, Text ("typeset." & L'Image));
      end loop;
      Add ("LOOK", Text ("typeset.LOOK_ROW"), P.Look'Image);
      Add ("READ_ALOUD", Text ("settings.read_aloud"), "", Section);
      Steps (50, 200, 10, P.Voice_Speed, " %");
      Add ("VOICE_SPEED", Text ("typeset.VOICE_SPEED_ROW"), Image (P.Voice_Speed));
      Steps (50, 200, 10, P.Narration_Speed, " %");
      Add ("NARRATION_SPEED", Text ("typeset.NARRATION_SPEED_ROW"), Image (P.Narration_Speed));
      Steps (0, 100, 10, P.Narration_Volume, " %");
      Add ("NARRATION_VOLUME", Text ("typeset.NARRATION_VOLUME_ROW"), Image (P.Narration_Volume));
      Add ("SKIP_PAGES", Text ("typeset.SKIP_PAGES_ROW"), (if P.Skip_Pages then "true" else "false"), Toggle);
      Add ("SKIP_NOTES", Text ("typeset.SKIP_NOTES_ROW"), (if P.Skip_Notes then "true" else "false"), Toggle);
      Add ("SKIP_SIDEBARS", Text ("typeset.SKIP_SIDEBARS_ROW"), (if P.Skip_Sidebars then "true" else "false"),
           Toggle);
      Add ("SKIP_TABLES", Text ("typeset.SKIP_TABLES_ROW"), (if P.Skip_Tables then "true" else "false"), Toggle);
      Add ("LANGUAGE", Text ("settings.language"), "", Section);
      for L in Language loop
         Option (L'Image, Text ("locale." & L'Image));
      end loop;
      Add ("LOCALE", Text ("settings.language"), P.Locale'Image);
      Add ("SHORTCUTS", Text ("settings.shortcuts"), "", Section);
      for Digit in P.Bindings'Range loop
         Option (Settings.Unassigned'Image, Text ("settings.none"));
         for Item in Settings.Menu_Item loop
            Option (Item'Image, Action_Name (Item));
         end loop;
         Add ("BIND_" & Image (Digit), "Alt+" & Image (Digit), P.Bindings (Digit)'Image);
      end loop;
      return Fields;
   end Setting_Fields;

   procedure List_Settings (V : in out View; S : access constant Reader.Session) is
   begin
      Guikit.Settings_Panel.Set_Configuration
        (V.Form,
         (Line_Height => Palette_Line (V), Title => To_Unbounded_String (Text ("settings.title")),
          Switch_Tooltip => To_Unbounded_String (Text ("settings.tabs")),
          Close_Label => To_Unbounded_String (Text ("palette.close")), others => <>));
      Guikit.Settings_Panel.Set_Fields (V.Form, Setting_Fields (V, S));
   end List_Settings;

   procedure Open_Settings (V : in out View; S : access constant Reader.Session) is
   begin
      Guikit.Settings_Panel.Reset (V.Form);
      List_Settings (V, S);
      Guikit.Settings_Panel.Set_Active_Section (V.Form, 1);
   end Open_Settings;

   procedure Settings_Region (V : View; X, Y, W, H : out Natural) is
      Pane : constant Guikit.Layout.Settings_Pane_Layout :=
        Guikit.Layout.Calculate_Settings_Pane_Layout (V.Width, V.Height, Toolbar_Top (V) + Px (V, 58),
                                                      Palette_Line (V));
   begin
      X := Pane.X;
      Y := Pane.Y;
      W := Pane.Width;
      H := Pane.Height;
   end Settings_Region;

   function Settings_Close_At (V : View; X, Y : Integer) return Boolean is
      PX, PY, PW, PH : Natural;
   begin
      Settings_Region (V, PX, PY, PW, PH);
      return Closes (V, PX, PY, PW, PH, X, Y);
   end Settings_Close_At;

   procedure Open_Regexp (V : in out View; S : access constant Reader.Session) is
      Fresh : Guikit.Row_Form.Form;
      Draft : constant Guikit.Regexp_Builder.Draft :=
        Regexp_Forms.Draft_For (To_String (V.Buffer), S /= null and then S.Search_Settings.Regular);

      --  The chapter's lines, as Files tries an open text's.
      procedure Add_Lines (Chapter : String) is
         First : Positive := Chapter'First;
         procedure Add (Line : String) is
         begin
            if Line'Length > 0
              and then Natural (V.Regexp_Samples.Texts.Length) < Guikit.Regexp_Builder.Most_Samples
            then
               V.Regexp_Samples.Texts.Append (To_Unbounded_String (Line));
            end if;
         end Add;
      begin
         for I in Chapter'Range loop
            exit when Natural (V.Regexp_Samples.Texts.Length) >= Guikit.Regexp_Builder.Most_Samples;
            if Chapter (I) = ASCII.LF then
               Add (Chapter (First .. I - 1));
               First := I + 1;
            end if;
         end loop;
         if First <= Chapter'Last then
            Add (Chapter (First .. Chapter'Last));
         end if;
      end Add_Lines;
   begin
      V.Regexp_Draft := Draft;
      V.Regexp_Samples := (Are_Lines => True, others => <>);
      if S /= null and then not S.Loading then
         Add_Lines (Documents.Searchable (S.Doc));
      end if;
      V.Regexp_Form := Fresh;
      List_Regexp (V);
      Guikit.Row_Form.Focus_On (V.Regexp_Form, Regexp_Forms.First_Field (Draft));
   end Open_Regexp;

   procedure List_Regexp (V : in out View) is
   begin
      Guikit.Row_Form.Set_Rows (V.Regexp_Form, Regexp_Forms.Rows_Of (V.Regexp_Draft, V.Regexp_Samples));
   end List_Regexp;

   --  Files' place for it: centred, as wide as a thousand pixels at most,
   --  as tall as six blocks and the rows about the expression.
   procedure Regexp_Region (V : View; X, Y, W, H : out Natural) is
      Edge : constant Natural := Px (V, 8);
      Top : constant Natural := Toolbar_Top (V) + Px (V, 58);
      Room : constant Natural := (if V.Width > 2 * Edge then V.Width - 2 * Edge else V.Width);
      Tall : constant Natural := (if V.Height > Top + 2 * Edge then V.Height - Top - 2 * Edge else 1);
   begin
      W := Natural'Min (Room, Px (V, 1_000));
      H := Natural'Min (Tall, Guikit.Row_Form.Height_For (17, 2, Palette_Line (V)));
      X := (V.Width - W) / 2;
      Y := Top + (Natural'Max (Tall, H) - H) / 2 + Edge;
   end Regexp_Region;

   function Regexp_Close_At (V : View; X, Y : Integer) return Boolean is
      PX, PY, PW, PH : Natural;
   begin
      Regexp_Region (V, PX, PY, PW, PH);
      return Closes (V, PX, PY, PW, PH, X, Y);
   end Regexp_Close_At;

   --  The print panel's fields: the printer, what is printed, the copies,
   --  the sides, the paper and the orientation, then Print and Cancel.
   function Print_Fields (V : View) return Guikit.Settings_Panel.Field_Vectors.Vector is
      use Guikit.Settings_Panel;
      use type Hostkit.Printing.Paper_Size;
      Job : Printing.Options renames V.Print_Choice;
      Fields : Field_Vectors.Vector;
      Values, Labels : UString_Vectors.Vector;
      procedure Option (Value, Caption : String) is
      begin
         Values.Append (To_Unbounded_String (Value));
         Labels.Append (To_Unbounded_String (Caption));
      end Option;
      procedure Add (Key, Caption, Value : String; Kind : Field_Kind := Choice; Low, High : Integer := 0) is
      begin
         Fields.Append
           (Field'(Key => To_Unbounded_String (Key), Label => To_Unbounded_String (Caption), Kind => Kind,
                   Value => To_Unbounded_String (Value), Option_Values => Values, Option_Labels => Labels,
                   Min => Low, Max => High, others => <>));
         Values.Clear;
         Labels.Clear;
      end Add;
   begin
      Add ("PRINT", Text ("print.title"), "", Section);
      Option ("", (if Length (V.Default_Printer) > 0 then Text ("print.default") & " ("
                   & To_String (V.Default_Printer) & ")" else Text ("print.default")));
      for Name of V.Printers loop
         Option (To_String (Name), To_String (Name));
      end loop;
      Add ("PRINTER", Text ("print.printer"), To_String (Job.Printer), Dropdown);
      for E in Printing.Extent loop
         Option (E'Image, Text ("print." & E'Image));
      end loop;
      Add ("PAGES", Text ("print.pages"), Job.Pages'Image);
      Add ("COPIES", Text ("print.copies"), Ada.Strings.Fixed.Trim (Job.Copies'Image, Ada.Strings.Left), Number,
           1, Printing.Most_Copies);
      Option ("ONE", Text ("print.one_sided"));
      Option ("TWO", Text ("print.two_sided"));
      Add ("SIDES", Text ("print.sides"), (if Job.Two_Sided then "TWO" else "ONE"));
      for P in Hostkit.Printing.Paper_Size loop
         Option (P'Image, (if P = Hostkit.Printing.Printer_Paper then Text ("print.printer_paper")
                           else Printing.Media_Name (P)));
      end loop;
      Add ("PAPER", Text ("print.paper"), Job.Paper'Image, Dropdown);
      for O in Hostkit.Printing.Paper_Orientation loop
         Option (O'Image, Text ("print." & O'Image));
      end loop;
      Add ("ORIENTATION", Text ("print.orientation"), Job.Orientation'Image);
      Option ("PRINT", Text ("print.print"));
      Option ("CANCEL", Text ("print.cancel"));
      Add ("ACTIONS", "", "", Buttons);
      return Fields;
   end Print_Fields;

   procedure List_Print (V : in out View) is
   begin
      Guikit.Settings_Panel.Set_Configuration
        (V.Print_Form,
         (Line_Height => Palette_Line (V), Title => To_Unbounded_String (Text ("print.title")),
          Status => To_Unbounded_String
            (if V.Printers.Is_Empty and then Length (V.Default_Printer) = 0 then Text ("print.none") else ""),
          Close_Label => To_Unbounded_String (Text ("palette.close")), others => <>));
      Guikit.Settings_Panel.Set_Fields (V.Print_Form, Print_Fields (V));
   end List_Print;

   procedure Open_Print (V : in out View) is
   begin
      Guikit.Settings_Panel.Reset (V.Print_Form);
      List_Print (V);
      Guikit.Settings_Panel.Set_Active_Section (V.Print_Form, 1);
   end Open_Print;

   procedure Apply_Print (V : in out View; Key, Value : String) is
      Job : Printing.Options renames V.Print_Choice;
   begin
      if Key = "PRINTER" then
         Job.Printer := To_Unbounded_String (Value);
      elsif Key = "PAGES" then
         Job.Pages := Printing.Extent'Value (Value);
      elsif Key = "COPIES" then
         Job.Copies := Integer'Max (1, Integer'Min (Printing.Most_Copies, Integer'Value (Value)));
      elsif Key = "SIDES" then
         Job.Two_Sided := Value = "TWO";
      elsif Key = "PAPER" then
         Job.Paper := Hostkit.Printing.Paper_Size'Value (Value);
      elsif Key = "ORIENTATION" then
         Job.Orientation := Hostkit.Printing.Paper_Orientation'Value (Value);
      end if;
   exception
      when Constraint_Error =>  --  AQ: audited exception boundary. A value that does not read keeps the field.
         null;
   end Apply_Print;

   function Origin (V : View; RTL, Second : Boolean) return Natural is
     (Left (V) + (if Two (V) and then (RTL xor Second) then Width (V) + 32 else 0));
   function Landscape (V : View) return Boolean is (V.Width > V.Height);
   function Area_Width (V : View) return Positive is
     (Integer'Max (1, (V.Width - Sidebar (V) - 2 * V.Margin - (if Two (V) then 32 else 0))
                      / (if Two (V) then 2 else 1)));
   --  Where a fixed page's slot starts: the slot without the reading
   --  column's bound, as wide as Area_Width.
   function Area_Origin (V : View; RTL, Second : Boolean) return Natural is
     (Sidebar (V) + (V.Width - Sidebar (V) - (if Two (V) then 2 * Area_Width (V) + 32 else Area_Width (V))) / 2
      + (if Two (V) and then (RTL xor Second) then Area_Width (V) + 32 else 0));
   --  Whether the whole spread of chapter Index is laid out.
   function Spread_Held (V : View; S : Reader.Session; Index : Natural) return Boolean is
      Pair : constant Reader.Spread_Pages := Reader.Spread_Of (S, Index, Landscape (V));
   begin
      return Index /= 0 and then (Pair.First = 0 or else Reader.Holds (S, Pair.First))
        and then (Pair.Second = 0 or else Reader.Holds (S, Pair.Second))
        and then (Pair.First /= 0 or else Pair.Second /= 0);
   end Spread_Held;

   function Sliding (V : View; S : Reader.Session) return Boolean is
     (if V.Turn_Spread then
        V.Display /= Continuous and then V.Turn_Progress < 1.0 and then Two (V)
        and then Reader.In_Spreads (S, Natural (S.Doc.Occurrence), Landscape (V))
        and then V.Turn_From in 1 .. S.Pub.Spine.Last_Index
        and then Reader.In_Spreads (S, V.Turn_From, Landscape (V))
        and then Spread_Held (V, S, V.Turn_From)
        and then not Reader."=" (Reader.Spread_Of (S, V.Turn_From, Landscape (V)),
                                  Reader.Spread_Of (S, Natural (S.Doc.Occurrence), Landscape (V)))
      else
      V.Display /= Continuous and then V.Turn_Progress < 1.0
      and then (case V.Turn_Part is
                   when 0 => V.Turn_From in 1 .. S.Flow.Pages and then V.Turn_From /= S.Page,
                   when -1 => Reader.Ready (S, False) and then V.Turn_From in 1 .. S.Behind.Flow.Pages,
                   when 1 => Reader.Ready (S, True) and then V.Turn_From in 1 .. S.Ahead.Flow.Pages,
                   when 2 => Natural (S.Farther.Doc.Occurrence) /= Natural (S.Doc.Occurrence)
                     and then Reader.Holds (S, Natural (S.Farther.Doc.Occurrence))
                     and then V.Turn_From in 1 .. S.Farther.Flow.Pages)
      and then not (Two (V) and then Reader.In_Spreads (S, Natural (S.Doc.Occurrence), Landscape (V))));
   procedure Follow_Turn (W : in out Turn_Watch; V : in out View; S : access constant Reader.Session;
                          Slides : Boolean; Now : Ada.Calendar.Time) is
      use type Ada.Calendar.Time, System.Address;
   begin
      if S = null then
         W.Of_Session := System.Null_Address;
         V.Turn_From := 0;
      else
         if S.all'Address /= W.Of_Session then
            V.Turn_From := 0;
         elsif Natural (S.Doc.Occurrence) /= W.Chapter then
            --  Into the next chapter from the last page of the one before, or
            --  back into the one before from the first page of the next; or
            --  from one spread of fixed pages to another.
            V.Turn_From := 0;
            V.Turn_Spread := False;
            if Slides and then Two (V) and then W.Chapter in 1 .. S.Pub.Spine.Last_Index
              and then Reader.In_Spreads (S.all, Natural (S.Doc.Occurrence), Landscape (V))
              and then Reader.In_Spreads (S.all, W.Chapter, Landscape (V))
            then
               V.Turn_Spread := True;
               V.Turn_From := W.Chapter;
               V.Turn_Forward := Natural (S.Doc.Occurrence) > W.Chapter;
               W.Start := Now;
               V.Turn_Progress := 0.0;
               if not Sliding (V, S.all) then
                  V.Turn_From := 0;
               end if;
            elsif Slides and then W.Chapter /= 0 and then W.Page + (if Two (V) then 1 else 0) >= W.Pages
              and then Reader.Neighbour (S.all, False) = W.Chapter and then Reader.Ready (S.all, False)
              and then S.Behind.Flow.Pages = W.Pages and then S.Page = 1
            then
               V.Turn_From := W.Page;
               V.Turn_Part := -1;
               V.Turn_Forward := True;
               W.Start := Now;
            elsif Slides and then W.Chapter /= 0 and then W.Page = 1
              and then Reader.Neighbour (S.all, True) = W.Chapter and then Reader.Ready (S.all, True)
              and then S.Ahead.Flow.Pages = W.Pages and then S.Page + (if Two (V) then 1 else 0) >= S.Flow.Pages
            then
               V.Turn_From := 1;
               V.Turn_Part := 1;
               V.Turn_Forward := False;
               W.Start := Now;
            elsif Slides and then W.Chapter /= 0 and then Natural (S.Farther.Doc.Occurrence) = W.Chapter
              and then S.Farther.Flow.Pages = W.Pages and then W.Page in 1 .. W.Pages
            then
               --  A jump: the chapter left kept.
               V.Turn_From := W.Page;
               V.Turn_Part := 2;
               V.Turn_Forward := Natural (S.Doc.Occurrence) > W.Chapter;
               W.Start := Now;
               V.Turn_Progress := 0.0;
               if not Sliding (V, S.all) then
                  V.Turn_From := 0;
               end if;
            end if;
         elsif S.Flow.Pages /= W.Pages then
            V.Turn_From := 0;
         elsif S.Page /= W.Page and then Slides then
            V.Turn_From := W.Page;
            V.Turn_Spread := False;
            V.Turn_Part := 0;
            V.Turn_Forward := S.Page > W.Page;
            W.Start := Now;
         end if;
         --  Continuous mode: a move within the chapter glides, from where
         --  the text is shown now to where it moved.
         if V.Display = Continuous and then S.all'Address = W.Of_Session
           and then Natural (S.Doc.Occurrence) = W.Chapter and then S.Flow.Pages = W.Pages
           and then (S.Page /= W.Page or else V.Scroll /= W.Scroll)
         then
            declare
               H : constant Long_Long_Integer := Long_Long_Integer (Height (V));
               Shown : constant Long_Long_Integer := Long_Long_Integer (W.Page - 1) * H
                 + Long_Long_Integer (W.Scroll) + Long_Long_Integer (Glide_Offset (V));
               Target : constant Long_Long_Integer := Long_Long_Integer (S.Page - 1) * H + Long_Long_Integer (V.Scroll);
            begin
               V.Glide := (if Slides then Integer (Long_Long_Integer'Max (-(8 * H), Long_Long_Integer'Min
                                                                            (8 * H, Shown - Target)))
                           else 0);
               V.Glide_Progress := 0.0;
               W.Glide_Start := Now;
            end;
         elsif V.Display /= Continuous or else S.all'Address /= W.Of_Session
           or else Natural (S.Doc.Occurrence) /= W.Chapter or else S.Flow.Pages /= W.Pages
         then
            V.Glide := 0;
         end if;
         W := (S.all'Address, Natural (S.Doc.Occurrence), S.Page, S.Flow.Pages, V.Scroll, W.Start, W.Glide_Start);
      end if;
      if S = null then
         V.Glide := 0;
      end if;
      V.Glide_Progress :=
        (if V.Glide = 0 then 1.0
         else Float'Max (0.0, Float'Min (1.0, Float (Now - W.Glide_Start) / Float (Turn_Time))));
      if V.Glide_Progress >= 1.0 then
         V.Glide := 0;
      end if;
      V.Turn_Progress :=
        (if V.Turn_From = 0 then 1.0
         else Float'Max (0.0, Float'Min (1.0, Float (Now - W.Start) / Float (Turn_Time))));
      if V.Turn_Progress >= 1.0 then
         V.Turn_From := 0;
      end if;
      if V.Turn_From = 0 then
         V.Turn_Part := 0;
         V.Turn_Spread := False;
      end if;
   end Follow_Turn;

   --  A pointer X in a mirrored view's reflected frame as the page counts it:
   --  pages move by the sidebar's width rather than being reflected.
   function Page_X (V : View; X : Float) return Float is
     (if V.Mirrored then Float (V.Width) - X + Float (Sidebar (V)) else X);

   function Pointer_X (V : View; Page_X : Float) return Float is
     (if V.Mirrored then Float (V.Width) - Page_X + Float (Sidebar (V)) else Page_X);

   procedure Locate (V : View; S : Reader.Session; X, Y : in out Float; Page : out Positive) is
      Second : Boolean := False;
   begin
      X := Page_X (V, X);
      Y := Y - Float (Top (V));
      if Two (V) then
         Second := S.Pub.RTL xor
           (X >= Float (if S.Doc.Fixed then Area_Origin (V, False, True) - 16 else Left (V) + Width (V) + 16));
      elsif V.Display = Continuous then
         Y := Y + Float (V.Scroll);
         if Y >= Float (Height (V)) then
            Second := True;
            Y := Y - Float (Height (V));
         end if;
      end if;
      if Two (V) and then S.Doc.Fixed
        and then Reader.Spread_Of (S, Natural (S.Doc.Occurrence), Landscape (V)).Second = Natural (S.Doc.Occurrence)
      then
         --  This page on its spread's second side: the first slot is the
         --  facing page's, or empty.
         X := X - Float (Area_Origin (V, S.Pub.RTL, True));
         Page := S.Page + (if Second then 0 else 1);
         return;
      end if;
      X := X - Float (if S.Doc.Fixed then Area_Origin (V, S.Pub.RTL, Second) else Origin (V, S.Pub.RTL, Second));
      Page := S.Page + Boolean'Pos (Second);
   end Locate;
   procedure Face (V : View; S : in out Reader.Session; X : Float) is
      Index : constant Natural := Natural (S.Doc.Occurrence);
      On_Page : constant Float := Page_X (V, X);
   begin
      if Two (V) and then S.Doc.Fixed and then Reader.In_Spreads (S, Index, Landscape (V)) then
         declare
            Pair : constant Reader.Spread_Pages := Reader.Spread_Of (S, Index, Landscape (V));
            Second : constant Boolean := S.Pub.RTL xor (On_Page >= Float (Area_Origin (V, False, True) - 16));
         begin
            if Second and then Pair.First = Index and then Pair.Second /= 0 and then Reader.Ready (S, True) then
               Reader.Adopt (S, True);
            elsif not Second and then Pair.Second = Index and then Pair.First /= 0 and then Reader.Ready (S, False)
            then
               Reader.Adopt (S, False);
            end if;
         end;
      end if;
   end Face;

   --  The bundled face first, then the host's fallback chain for codepoints it
   --  lacks. Layout and drawing use renderers initialized alike, so both
   --  resolve a codepoint through the same font. The atlas leaves room for a
   --  chapter's book fonts (Combine) within what guikit uploads.
   function Initialize (Font : in out Textrender.Renderer) return Boolean is
      Primary : constant String := Hostkit.Resources.Beside_Executable ("share/fonts/DejaVuSans.ttf");
      Used : Limits.Size := 0;
   begin
      if Font.Load_Font (Primary, Layout.Raster_Size, 32, 40, Atlas_Width, Atlas_Height) /= Textrender.Success then
         return False;
      end if;
      --  A full atlas is emptied and packed again rather than drawing U+FFFD:
      --  layout keeps only advances, and Draw takes a frame's glyphs again.
      Font.Set_Atlas_Eviction (True);
      --  Arabic script in every form first, bundled: DejaVu Sans lacks the
      --  Urdu letters heh goal and yeh barree and their joined forms, which a
      --  host may have no font for either.
      declare
         Status : constant Textrender.Status_Code := Font.Add_Fallback_Font
           (Hostkit.Resources.Beside_Executable ("share/fonts/" & Arabic_Face));
         pragma Unreferenced (Status);
      begin
         null;
      end;
      for Path of Guikit.Fonts.Fallback_Font_Paths (Primary) loop
         declare
            Bytes : Limits.Size := Limits.Max_Fallback_Fonts + 1;
         begin
            Bytes := Limits.Size (Ada.Directories.Size (Path));
            if Ada.Directories.Simple_Name (Path) not in "DejaVuSans.ttf" | Books.Math.Face_File | Arabic_Face
              and then Limits.Fits (Used, Bytes, Limits.Max_Fallback_Fonts)
              and then Font.Add_Fallback_Font (Path) = Textrender.Success
            then
               Used := Used + Bytes;
            end if;
         exception
            when Ada.Directories.Name_Error | Ada.Directories.Use_Error => null;
         end;
      end loop;
      --  The maths font last, its own copy: layout draws formulas with its
      --  glyphs by number, which only this file's numbering fits.
      if Books.Math."/=" (Books.Math.Bundled, null) then
         declare
            Status : constant Textrender.Status_Code := Font.Add_Fallback_Font
              (Hostkit.Resources.Beside_Executable ("share/fonts/" & Books.Math.Face_File));
            pragma Unreferenced (Status);
         begin
            null;
         end;
      end if;
      return True;
   end Initialize;

   function Label_Points (Font : Textrender.Renderer; Value : String; Backward : out Boolean)
     return Guikit.Bidi.Codepoint_Vectors.Vector
   is
      function Drawable (C : Natural) return Boolean is (Font.Can_Draw (Textrender.Codepoint (C)));
      Result : Guikit.Bidi.Codepoint_Vectors.Vector;
      I : Integer := Value'First;
      C : Natural;
   begin
      Backward := False;
      if Guikit.Bidi.Needs_Layout (Value) then
         declare
            Laid : constant Guikit.Bidi.Line := Guikit.Bidi.Lay_Out (Value, Drawable'Access);
         begin
            Backward := Laid.Right_To_Left;
            for Item of Laid.Clusters loop
               for G in Item.Glyph_First .. Item.Glyph_First + Item.Glyph_Count - 1 loop
                  Result.Append (Laid.Glyphs (G));
               end loop;
            end loop;
         end;
      else
         while I <= Value'Last loop
            Guikit.Utf8.Decode_Next_Codepoint (Value, I, C);
            Result.Append (C);
         end loop;
      end if;
      return Result;
   end Label_Points;

   --  The badge over a video: a dark disc with a white triangle to play
   --  it, or two white bars while it is paused; Badge_Size square, RGBA.
   Badge_Size : constant := 64;
   Badges : array (Boolean) of Guikit.Shared_Bytes.Bytes;
   Badges_Made : array (Boolean) of Boolean := [others => False];
   function Badge (Paused : Boolean) return Guikit.Shared_Bytes.Bytes is
      Data : Guikit.Shared_Bytes.Byte_Vectors.Vector;
      C : constant Float := Float (Badge_Size - 1) / 2.0;
   begin
      if Badges_Made (Paused) then
         return Badges (Paused);
      end if;
      for Y in 0 .. Badge_Size - 1 loop
         for X in 0 .. Badge_Size - 1 loop
            declare
               DX : constant Float := Float (X) - C;
               DY : constant Float := Float (Y) - C;
               Inside : constant Boolean := DX * DX + DY * DY <= C * C;
               --  The triangle points right, its left edge at a third.
               Mark : constant Boolean :=
                 (if Paused
                  then abs DY < C * 0.45 and then (DX in -C * 0.35 .. -C * 0.1 or else DX in C * 0.1 .. C * 0.35)
                  else DX >= -C * 0.3 and then abs DY <= (C * 0.5 - DX) * 0.62 and then DX <= C * 0.5);
               Shade : constant Interfaces.Unsigned_8 := (if Mark then 255 else 0);
            begin
               Data.Append (Shade);
               Data.Append (Shade);
               Data.Append (Shade);
               Data.Append ((if not Inside then 0 elsif Mark then 240 else 150));
            end;
         end loop;
      end loop;
      Badges (Paused) := Guikit.Shared_Bytes.To_Shared (Data);
      Badges_Made (Paused) := True;
      return Badges (Paused);
   end Badge;

   function Controls_Of (V : View; X, Y, Width, Height : Float; Sound_Only : Boolean) return Control_Parts is
      Strip : constant Float := (if Sound_Only then Height else Float'Min (Height / 3.0, 28.0 * V.Scale));
      Time_Width : constant Float := (if Width >= Strip * 9.0 then Strip * 3.2 else 0.0);
      Pad : constant Float := Strip * 0.3;
   begin
      return (Top => Y + Height - Strip, Button => Float'Min (Width, Strip),
              Bar_X => X + Strip + Pad, Bar_Width => Float'Max (1.0, Width - Strip - 2.0 * Pad - Time_Width));
   end Controls_Of;

   --  The controls' strip, Width by Height RGBA: dark, a play triangle or
   --  pause bars in a Height square at its left, the seek bar filled to
   --  Fraction, and Time at its right in a small pixel font of digits.
   function Strip_Picture
     (Width, Height : Positive; Playing : Boolean; Fraction : Float; Time : String; Bar_X, Bar_Width : Natural;
      Marks : Mark_Lists.Vector := Mark_Lists.Empty_Vector; Length : Natural := 0)
      return Guikit.Shared_Bytes.Bytes
   is
      --  Whether column X is a chapter's mark on the bar.
      function Marked (X : Integer) return Boolean is
        (Length > 0 and then (for some M of Marks =>
           M > 0 and then abs (X - (Bar_X + Integer (Float (Bar_Width) * Float (M) / Float (Length)))) <= 1));
      --  Digits, ':' and '/' as 3 by 5 dots, rows top down, 3 bits a row.
      type Glyph is array (1 .. 5) of Natural range 0 .. 7;
      function Shape (C : Character) return Glyph is
        (case C is
            when '0' => [7, 5, 5, 5, 7], when '1' => [2, 6, 2, 2, 7], when '2' => [7, 1, 7, 4, 7],
            when '3' => [7, 1, 7, 1, 7], when '4' => [5, 5, 7, 1, 1], when '5' => [7, 4, 7, 1, 7],
            when '6' => [7, 4, 7, 5, 7], when '7' => [7, 1, 1, 1, 1], when '8' => [7, 5, 7, 5, 7],
            when '9' => [7, 5, 7, 1, 7], when ':' => [0, 2, 0, 2, 0], when '/' => [1, 1, 2, 4, 4],
            when others => [0, 0, 0, 0, 0]);
      Dot : constant Positive := Positive'Max (1, Height / 12);
      Text_Width : constant Natural := Time'Length * 4 * Dot;
      Text_X : constant Integer := Width - Text_Width - Height / 3;
      Text_Y : constant Integer := (Height - 5 * Dot) / 2;
      Fill_To : constant Integer := Bar_X + Integer (Float (Bar_Width) * Float'Max (0.0, Float'Min (1.0, Fraction)));
      Bar_Top : constant Integer := Height / 2 - Integer'Max (1, Height / 14);
      Bar_Bottom : constant Integer := Height / 2 + Integer'Max (1, Height / 14);
      procedure Fill (Data : out Guikit.Shared_Bytes.Byte_Buffer) is
         C : constant Float := Float (Height - 1) / 2.0;
      begin
         for Y in 0 .. Height - 1 loop
            for X in 0 .. Width - 1 loop
               declare
                  At_Byte : constant Positive := Data'First + 4 * (Y * Width + X);
                  White : Boolean := False;
                  Grey : Boolean := False;
                  DX : constant Float := Float (X) - C;
                  DY : constant Float := Float (Y) - C;
               begin
                  if X < Height then
                     White := (if Playing
                               then abs DY < C * 0.45
                                 and then (DX in -C * 0.35 .. -C * 0.1 or else DX in C * 0.1 .. C * 0.35)
                               else DX >= -C * 0.3 and then abs DY <= (C * 0.5 - DX) * 0.62 and then DX <= C * 0.5);
                  elsif X >= Bar_X and then X < Bar_X + Bar_Width and then Y in Bar_Top - 3 .. Bar_Bottom + 3
                    and then Marked (X)
                  then
                     --  A chapter's start, across the bar.
                     White := True;
                  elsif X >= Bar_X and then X < Bar_X + Bar_Width and then Y in Bar_Top .. Bar_Bottom then
                     White := X < Fill_To;
                     Grey := not White;
                  elsif Text_Width > 0 and then X >= Text_X and then Y >= Text_Y and then Y < Text_Y + 5 * Dot
                    and then X < Text_X + Text_Width
                  then
                     declare
                        Cell : constant Natural := (X - Text_X) / (4 * Dot);
                        Column : constant Natural := (X - Text_X) mod (4 * Dot) / Dot;
                        Row : constant Natural := (Y - Text_Y) / Dot;
                     begin
                        White := Column < 3 and then Cell < Time'Length
                          and then (Shape (Time (Time'First + Cell)) (Row + 1) / 2 ** (2 - Column)) mod 2 = 1;
                     end;
                  end if;
                  Data (At_Byte) := (if White then 255 elsif Grey then 140 else 0);
                  Data (At_Byte + 1) := Data (At_Byte);
                  Data (At_Byte + 2) := Data (At_Byte);
                  Data (At_Byte + 3) := (if White then 245 elsif Grey then 200 else 170);
               end;
            end loop;
         end loop;
      end Fill;
   begin
      return Guikit.Shared_Bytes.Create (4 * Width * Height, Fill'Access);
   end Strip_Picture;

   --  Milliseconds as m:ss, or h:mm:ss from an hour.
   function Clock_Text (Ms : Natural) return String is
      Seconds : constant Natural := Ms / 1_000;
      function Two (N : Natural) return String is
        ([1 => Character'Val (48 + N / 10 mod 10), 2 => Character'Val (48 + N mod 10)]);
      Minutes : constant String := Ada.Strings.Fixed.Trim (Natural'Image (Seconds / 60 mod 60), Ada.Strings.Left);
   begin
      return (if Seconds >= 3_600
              then Ada.Strings.Fixed.Trim (Natural'Image (Seconds / 3_600), Ada.Strings.Left) & ":"
                   & Two (Seconds / 60 mod 60)
              else Minutes) & ":" & Two (Seconds mod 60);
   end Clock_Text;

   procedure Draw_Once
     (S : access Reader.Session; V : in out View; Font : in out Textrender.Renderer;
      Batch : out Guikit.Vulkan.Submission_Batch)
   is
      Background, Overlay : Rectangle_Command_Vectors.Vector;
      Shapes : Triangle_Command_Vectors.Vector;
      Icons : Icon_Command_Vectors.Vector;
      Images : Image_Quad_Vectors.Vector;
      Run : Text_Render_Result;
      --  Drawing into guikit's overlay layer, over the whole main layer: a
      --  page's stacking layers, each a level of it (Page).
      Over : Boolean := False;
      --  The overlay's icons so far.
      Overlay_Icons : Natural := 0;
      --  Not while a prompt or list is drawn over the page.
      Layered : constant Boolean := V.Input = Reading;
      M : Textrender.Glyph_Metric;
      Used_Embedded : Boolean := False;
      Frame_Bytes : Limits.Size := 0;
      Checked, Room : Boolean := False;
      Kept_Room : Boolean with Unreferenced;
      function P (N : Integer) return Integer is (Px (V, N));

      --  What a mirrored frame keeps unreflected: the commands drawn between
      --  Keep and Kept, moved as their box (X0 .. X1) is reflected, so what
      --  is inside it keeps its own direction: a page, a text field.
      type Counts is array (1 .. 8) of Natural;
      type Keep_Span is record
         Shift : Integer := 0;
         From, To : Counts := [others => 0];
      end record;
      package Keep_Vectors is new Ada.Containers.Vectors (Positive, Keep_Span);
      Keeps : Keep_Vectors.Vector;
      --  The glyphs of one label, reflected as one line.
      type Glyph_Run is record
         Over : Boolean := False;
         First, Last : Natural := 0;
      end record;
      package Run_Vectors is new Ada.Containers.Vectors (Positive, Glyph_Run);
      Runs : Run_Vectors.Vector;
      function Now return Counts;
      procedure Keep (X0, X1 : Integer) is
      begin
         if V.Mirrored then
            Keeps.Append (Keep_Span'(Shift => V.Width - X0 - X1, From => Now, To => [others => Natural'Last]));
         end if;
      end Keep;
      procedure Kept is
      begin
         if V.Mirrored and then not Keeps.Is_Empty then
            Keeps (Keeps.Last_Index).To := Now;
         end if;
      end Kept;

      --  Whether the chapter's book fonts may be drawn: their atlas joins
      --  the renderer's in V.Combined, charged against the display pool
      --  while the view keeps it. With no room there, the host's fonts
      --  draw the chapter instead.
      function Book_Fonts return Boolean is
      begin
         if not Checked then
            Checked := True;
            Room := not V.Combined.Is_Empty
              or else Budgets.Reserve
                (V.Combined_Charge, Budgets.Display,
                 Limits.Size (Font.Atlas_Width) * Limits.Size (Font.Atlas_Height + Embedded.Height));
         end if;
         return Room;
      end Book_Fonts;
      function Load (C : Natural; Italic : Boolean := False) return Boolean is
        (Font.Get_Glyph (C, M, (if Italic then Textrender.Italic else Textrender.Regular)) = Textrender.Success
         or else Font.Get_Glyph (16#FFFD#, M) = Textrender.Success);

      --  Whether the glyph Load_Document loaded last is a book's own face's,
      --  drawn as that face has it whatever Italic asks.
      From_Book : Boolean := False;
      function Load_Document (C, Face, Index : Natural; Italic : Boolean; Source : Natural := 0) return Boolean is
         K : constant Natural := Embedded.Key (Face, C);
      begin
         From_Book := False;
         if Source = Embedded.Book_Font then
            if Face > 0 and then S.Doc.Fonts.Shaped.Contains (Embedded.Glyph_Key (Face, Index)) and then Book_Fonts
            then
               M := S.Doc.Fonts.Shaped (Embedded.Glyph_Key (Face, Index)).Metric;
               M.Y := M.Y + Font.Atlas_Height;
               Used_Embedded := True;
               From_Book := True;
               return True;
            end if;
            return Load (C, Italic);
         elsif Index /= 0 or else Source /= 0 then
            return Font.Get_Glyph_By_Index
              (Index, M, Source, (if Italic then Textrender.Italic else Textrender.Regular)) = Textrender.Success;
         elsif Face > 0 and then S.Doc.Fonts.Items.Contains (K) and then Book_Fonts then
            M := S.Doc.Fonts.Items (K).Metric;
            M.Y := M.Y + Font.Atlas_Height;
            Used_Embedded := True;
            From_Book := True;
            return True;
         end if;
         return Load (C, Italic);
      end Load_Document;

      --  The frame reflected for a right-to-left language: each command's
      --  box reflected across the window, a label's glyphs as one line, a
      --  triangle point by point (so an arrow turns); what Keep kept moved
      --  by its span's shift instead.
      procedure Mirror_Frame is
         Wt : constant Integer := V.Width;
         --  The shift of the kept span holding item I of list K, if any.
         function Kept_Shift (K : Positive; I : Positive; Shift : out Integer) return Boolean is
         begin
            for Span of Keeps loop
               if I > Span.From (K) and then I <= Span.To (K) then
                  Shift := Span.Shift;
                  return True;
               end if;
            end loop;
            Shift := 0;
            return False;
         end Kept_Shift;
         function Clamped (X : Integer) return Natural is (Natural'Max (0, X));
         procedure Rectangles (Items : in out Rectangle_Command_Vectors.Vector; K : Positive) is
            D : Integer;
         begin
            for I in 1 .. Items.Last_Index loop
               declare
                  R : Rectangle_Command renames Items (I);
               begin
                  R.X := Clamped (if Kept_Shift (K, I, D) then R.X + D else Wt - R.X - R.Width);
               end;
            end loop;
         end Rectangles;
         procedure Glyphs (Items : in out Glyph_Command_Vectors.Vector; K : Positive; Over_List : Boolean) is
            Done : array (1 .. Natural (Items.Length)) of Boolean := [others => False];
            D : Integer;
         begin
            for R of Runs loop
               if R.Over = Over_List and then R.Last <= Items.Last_Index then
                  declare
                     Low : Float := Float'Last;
                     High : Float := Float'First;
                     Move : Float;
                  begin
                     if Kept_Shift (K, R.First, D) then
                        Move := Float (D);
                     else
                        for I in R.First .. R.Last loop
                           Low := Float'Min (Low, Items (I).X);
                           High := Float'Max (High, Items (I).X + Items (I).Width);
                        end loop;
                        Move := Float (Wt) - Low - High;
                     end if;
                     for I in R.First .. R.Last loop
                        if not Done (I) then
                           Items (I).X := Items (I).X + Move;
                           Done (I) := True;
                        end if;
                     end loop;
                  end;
               end if;
            end loop;
            for I in 1 .. Items.Last_Index loop
               if not Done (I) then
                  Items (I).X := (if Kept_Shift (K, I, D) then Items (I).X + Float (D)
                                  else Float (Wt) - Items (I).X - Items (I).Width);
               end if;
            end loop;
         end Glyphs;
         D : Integer;
      begin
         Rectangles (Background, 1);
         Rectangles (Overlay, 2);
         for I in 1 .. Shapes.Last_Index loop
            declare
               T : Triangle_Command renames Shapes (I);
            begin
               if Kept_Shift (3, I, D) then
                  T.X1 := T.X1 + Float (D);
                  T.X2 := T.X2 + Float (D);
                  T.X3 := T.X3 + Float (D);
               else
                  T.X1 := Float (Wt) - T.X1;
                  T.X2 := Float (Wt) - T.X2;
                  T.X3 := Float (Wt) - T.X3;
               end if;
            end;
         end loop;
         for I in 1 .. Icons.Last_Index loop
            declare
               C : Icon_Command renames Icons (I);
            begin
               C.X := Clamped (if Kept_Shift (4, I, D) then C.X + D else Wt - C.X - C.Size);
            end;
         end loop;
         for I in 1 .. Images.Last_Index loop
            declare
               Q : Image_Quad renames Images (I);
               Keep_It : constant Boolean := Kept_Shift (5, I, D);
            begin
               Q.Destination.X := (if Keep_It then Q.Destination.X + D else Wt - Q.Destination.X - Q.Destination.Width);
               Q.Clip.X := (if Keep_It then Q.Clip.X + D else Wt - Q.Clip.X - Q.Clip.Width);
            end;
         end loop;
         Glyphs (Run.Glyphs, 6, False);
         Glyphs (Run.Overlay_Glyphs, 7, True);
         for I in 1 .. V.Access_Tree.Last_Index loop
            declare
               N : Accessibility_Node renames V.Access_Tree (I);
            begin
               N.X := Clamped (if Kept_Shift (8, I, D) then N.X + D else Wt - N.X - N.Width);
            end;
         end loop;
      end Mirror_Frame;

      procedure Combine is
         type Buffer is access Textrender.Alpha_Buffer;
         procedure Free is new Ada.Unchecked_Deallocation (Textrender.Alpha_Buffer, Buffer);
         Split : constant Natural := Run.Atlas_Bytes;
         Temp : Buffer;
      begin
         Run.Atlas_Height := Run.Atlas_Height + Embedded.Height;
         Run.Atlas_Bytes := Run.Atlas_Width * Run.Atlas_Height;
         if V.Combined.Is_Empty then
            Temp := new Textrender.Alpha_Buffer'(0 .. Run.Atlas_Bytes - 1 => 0);
            V.Combined.Replace_Element (Temp.all);
            Free (Temp);
         end if;
         declare
            Pixels : Textrender.Alpha_Buffer renames V.Combined.Reference.Element.all;
         begin
            Pixels (0 .. Split - 1) := Font.Atlas_Pixels.all;
            Pixels (Split .. Pixels'Last) := S.Doc.Fonts.Pixels.Constant_Reference.Element.all;
            Run.Atlas_Pixels := Pixels'Address;
         end;
      exception
         when others =>
            Free (Temp);
            raise;
      end Combine;

      function Now return Counts is
        ([Natural (Background.Length), Natural (Overlay.Length), Natural (Shapes.Length), Natural (Icons.Length),
          Natural (Images.Length), Natural (Run.Glyphs.Length), Natural (Run.Overlay_Glyphs.Length),
          Natural (V.Access_Tree.Length)]);

      --  The opacity what is drawn now takes (a narration class's), and
      --  the slant its glyphs take (an italic a book's own face cannot draw).
      Fade : Float range 0.0 .. 1.0 := 1.0;
      Lean : Float := 0.0;
      --  Glyphs of vertical text that lie on their side: turned a quarter
      --  turn clockwise about their origin, their top to the right.
      Turning : Boolean := False;

      procedure Box (X, Y, W, H : Integer; Color : Render_Color) is
      begin
         if X in 0 .. V.Width - 1 and then Y in 0 .. V.Height - 1 and then W > 0 and then H > 0 then
            declare
               Item : constant Rectangle_Command :=
                 (X, Y, Integer'Min (W, V.Width - X), Integer'Min (H, V.Height - Y), Color);
            begin
               if Over then
                  Overlay.Append (Item);
                  if Fade < 1.0 then
                     Run.Overlay_Rectangle_Looks.Append
                       (Command_Look'(Index => Overlay.Last_Index, Alpha => Fade, others => <>));
                  end if;
               else
                  Background.Append (Item);
                  if Fade < 1.0 then
                     Run.Rectangle_Looks.Append
                       (Command_Look'(Index => Background.Last_Index, Alpha => Fade, others => <>));
                  end if;
               end if;
            end;
         end if;
      end Box;

      procedure Paint (C : Natural; X, Y, Scale : Float; Color : Render_Color; Column : Integer := -1;
                       Column_Width : Natural := 0) is
         X0 : constant Float := X + M.Bearing_X * Scale;
         Y0 : constant Float := Y - M.Bearing_Y * Scale;
         X1 : constant Float := X0 + Float (M.W) * Scale;
         Y1 : constant Float := Y0 + Float (M.H) * Scale;
         A, B, D, E : Natural := 0;
         function Trim (Distance : Float) return Natural is
           (Natural (Float'Ceiling (Float'Max (0.0, Distance) / Scale)));
      begin
         if Turning then
            --  Turned: what was right of the origin is below it, what was
            --  above it right of it. Not clipped to a column.
            if M.W > 0 and then M.H > 0 then
               declare
                  Item : constant Glyph_Command :=
                    (X + (M.Bearing_Y - Float (M.H)) * Scale, Y + M.Bearing_X * Scale, Float (M.H) * Scale,
                     Float (M.W) * Scale, M.U0, M.V0, M.U1, M.V1, Color, C, M.X, M.Y, M.W, M.H);
                  Look : constant Command_Look := (Index => 1, Alpha => Fade, Turned => True, others => <>);
               begin
                  if Over then
                     Run.Overlay_Glyphs.Append (Item);
                     Run.Overlay_Glyph_Looks.Append
                       (Command_Look'(Look with delta Index => Run.Overlay_Glyphs.Last_Index));
                  else
                     Run.Glyphs.Append (Item);
                     Run.Glyph_Looks.Append (Command_Look'(Look with delta Index => Run.Glyphs.Last_Index));
                  end if;
               end;
            end if;
            return;
         end if;
         if Column >= 0 then
            A := Trim (Float (Column) - X0);
            B := Trim (Float (Top (V)) - Y0);
            D := Trim (X1 - Float (Column + (if Column_Width > 0 then Column_Width else Width (V))));
            E := Trim (Y1 - Float (Top (V) + Height (V)));
         end if;
         if M.W > A + D and then M.H > B + E then
            declare
               Item : constant Glyph_Command :=
                 (X0 + Float (A) * Scale, Y0 + Float (B) * Scale, Float (M.W - A - D) * Scale,
                  Float (M.H - B - E) * Scale, M.U0, M.V0, M.U1, M.V1, Color, C,
                  M.X + A, M.Y + B, M.W - A - D, M.H - B - E);
               Look : constant Command_Look :=
                 (Index => 1, Skew => Lean, Pivot_Y => Y, Alpha => Fade, Turned => False);
            begin
               if Over then
                  Run.Overlay_Glyphs.Append (Item);
                  if Fade < 1.0 or else Lean /= 0.0 then
                     Run.Overlay_Glyph_Looks.Append
                       (Command_Look'(Look with delta Index => Run.Overlay_Glyphs.Last_Index));
                  end if;
               else
                  Run.Glyphs.Append (Item);
                  if Fade < 1.0 or else Lean /= 0.0 then
                     Run.Glyph_Looks.Append (Command_Look'(Look with delta Index => Run.Glyphs.Last_Index));
                  end if;
               end if;
            end;
         end if;
      end Paint;

      function Drawn (Value : String; Backward : out Boolean) return Guikit.Bidi.Codepoint_Vectors.Vector is
        (Label_Points (Font, Value, Backward));

      --  Size is at the display scale unless Scaled is False: book text is laid out at it already.
      --  A right-to-left label too wide for X .. Right loses its left end, where its text ends.
      procedure Label_Glyphs (Value : String; X, Y, Right : Integer; Color : Render_Color; Size : Float;
                              Scaled : Boolean)
      is
         I : Integer := Value'First;
         Pos : Float := Float (X);
         C : Natural;
         Scale : constant Float := Size * (if Scaled then V.Scale else 1.0) / Float (Layout.Raster_Size);
      begin
         if Y <= 0 or else Y > V.Height then
            return;
         elsif Guikit.Bidi.Needs_Layout (Value) then
            declare
               Backward : Boolean;
               Points : constant Guikit.Bidi.Codepoint_Vectors.Vector := Drawn (Value, Backward);
               Width : Float := 0.0;
               First : Positive := 1;
            begin
               for Point of Points loop
                  if Point >= 32 and then Load (Point) then
                     Width := Width + M.Advance_X * Scale;
                  end if;
               end loop;
               while Backward and then Width > Float (Right - X) and then First <= Points.Last_Index loop
                  if Points (First) >= 32 and then Load (Points (First)) then
                     Width := Width - M.Advance_X * Scale;
                  end if;
                  First := First + 1;
               end loop;
               for K in First .. Points.Last_Index loop
                  if Points (K) >= 32 and then Load (Points (K)) then
                     exit when Pos + M.Advance_X * Scale > Float (Right) + 0.5;
                     Paint (Points (K), Pos, Float (Y), Scale, Color);
                     Pos := Pos + M.Advance_X * Scale;
                  end if;
               end loop;
            end;
            return;
         end if;
         while I <= Value'Last loop
            Guikit.Utf8.Decode_Next_Codepoint (Value, I, C);
            if C >= 32 and then Load (C) then
               exit when Pos + M.Advance_X * Scale > Float (Right);
               Paint (C, Pos, Float (Y), Scale, Color);
               Pos := Pos + M.Advance_X * Scale;
            end if;
         end loop;
      end Label_Glyphs;

      --  A mirrored frame reflects a label's glyphs as one line, so its
      --  text reads as it did, against its box's other edge.
      procedure Label (Value : String; X, Y, Right : Integer; Color : Render_Color := Text_Color; Size : Float := 15.0;
                       Scaled : Boolean := True)
      is
         First : constant Positive :=
           Natural (if Over then Run.Overlay_Glyphs.Length else Run.Glyphs.Length) + 1;
         Last : Natural;
      begin
         Label_Glyphs (Value, X, Y, Right, Color, Size, Scaled);
         Last := Natural (if Over then Run.Overlay_Glyphs.Length else Run.Glyphs.Length);
         if V.Mirrored and then Last >= First then
            Runs.Append (Glyph_Run'(Over, First, Last));
         end if;
      end Label;

      procedure Describe (Role : Accessibility_Role; Name : String; X, Y, W, H : Natural;
                          Focused : Boolean := False; Selected : Boolean := False;
                          More : Accessibility_Detail := (others => <>); Enabled : Boolean := True;
                          Description : String := "") is
      begin
         V.Access_Tree.Append (Accessibility_Node'
           (Role => Role, Name => To_Unbounded_String (Name), X => X, Y => Y, Width => W, Height => H,
            Focused => Focused, Selected => Selected, Enabled => Enabled,
            Description => To_Unbounded_String (Description)));
         V.Access_Details.Append (More);
         V.Access_Spans.Append (Documents.Text_Span'(First => 0, Limit => 0));
      end Describe;

      --  A rectangle's outline, one pixel wide.
      procedure Outline (X, Y, W, H : Integer; Color : Render_Color) is
      begin
         Box (X, Y, W, 1, Color);
         Box (X, Y + H - 1, W, 1, Color);
         Box (X, Y, 1, H, Color);
         Box (X + W - 1, Y, 1, H, Color);
      end Outline;

      --  An icon's shapes Size square at (X, Y), as triangles at sub-pixel
      --  precision in one colour, as Files draws its toolbar's.
      --  A mirrored frame moves it but keeps its picture, Turned (an arrow
      --  for the reading direction) aside: drawn flipped here, so the frame's
      --  reflection draws it the right way round.
      procedure Paint_Icon
        (Asset : Icon_Asset; X, Y, Size : Natural; Color : Render_Color; Turned : Boolean := False)
      is
         Flip : constant Boolean := V.Mirrored and then not Turned;
         function GX (G : Natural) return Float is
           (Float (X) + Float (Size) * Float (if Flip then Asset.Grid - G else G) / Float (Asset.Grid));
         function GY (G : Natural) return Float is (Float (Y) + Float (Size) * Float (G) / Float (Asset.Grid));
      begin
         if not Asset.Valid or else Size = 0 or else X + Size > V.Width or else Y + Size > V.Height then
            return;
         end if;
         for R of Asset.Rectangles loop
            declare
               X1 : constant Float := GX (R.Grid_X);
               Y1 : constant Float := GY (R.Grid_Y);
               X2 : constant Float := GX (R.Grid_X + R.Grid_W);
               Y2 : constant Float := GY (R.Grid_Y + R.Grid_H);
            begin
               Shapes.Append (Triangle_Command'(X1, Y1, X2, Y1, X2, Y2, Color));
               Shapes.Append (Triangle_Command'(X1, Y1, X2, Y2, X1, Y2, Color));
            end;
         end loop;
         for T of Asset.Triangles loop
            Shapes.Append (Triangle_Command'(GX (T.X1), GY (T.Y1), GX (T.X2), GY (T.Y2), GX (T.X3), GY (T.Y3), Color));
         end loop;
      end Paint_Icon;

      --  How wide Value is drawn by Label at Size.
      function Measure (Value : String; Size : Float := 15.0) return Float is
         I : Integer := Value'First;
         C : Natural;
         Width : Float := 0.0;
         Scale : constant Float := Size * V.Scale / Float (Layout.Raster_Size);
         Backward : Boolean;
      begin
         if Guikit.Bidi.Needs_Layout (Value) then
            for Point of Drawn (Value, Backward) loop
               if Point >= 32 and then Load (Point) then
                  Width := Width + M.Advance_X * Scale;
               end if;
            end loop;
            return Width;
         end if;
         while I <= Value'Last loop
            Guikit.Utf8.Decode_Next_Codepoint (Value, I, C);
            if C >= 32 and then Load (C) then
               Width := Width + M.Advance_X * Scale;
            end if;
         end loop;
         return Width;
      end Measure;

      --  A box over the lower part of the page: Note wrapped at spaces (and
      --  at line breaks when Breaks), and Hint below it.
      procedure Text_Box (Note, Hint : String; Breaks : Boolean) is
         X : constant Natural := Sidebar (V) + P (24);
         Right : constant Integer := Integer'Max (X + P (40), V.Width - P (24));
         Height : constant Natural := Integer'Max (P (90), (V.Height - P (96)) * 2 / 5);
         Top_Edge : constant Natural := Integer'Max (Toolbar_Top (V) + P (58), V.Height - P (46) - Height);
         Bottom : constant Integer := Top_Edge + Height - P (34);
         Space : constant Float := Measure (" ");
         --  Lines before Skip are laid out, not drawn.
         Skip : constant Natural := V.Box_Scroll;
         Row : Natural := 0;
         function Y return Integer is (Top_Edge + P (28) + (Row - Skip) * P (22));
         Pos : Float := Float (X + P (12));
         I : Positive := Note'First;
         --  What the line starts kept stand for.
         Key : constant String := Note'Length'Image & Integer'Image (Right - X) & V.Scale'Image & Breaks'Image & ":"
           & Note (Note'First .. Natural'Min (Note'Last, Note'First + 127))
           & Note (Natural'Max (Note'First, Note'Last - 127) .. Note'Last);
         --  A new line starts at byte At_Byte.
         procedure New_Row (At_Byte : Positive) is
         begin
            Row := Row + 1;
            Pos := Float (X + P (12));
            if Natural (V.Box_Rows.Length) = Row - 1 then
               V.Box_Rows.Append (At_Byte);
            end if;
         end New_Row;
      begin
         Box (X, Top_Edge, Right - X, Height, Border_Color);
         Box (X + P (1), Top_Edge + P (1), Right - X - P (2), Height - P (2), Pane_Color);
         Describe (Role_Static_Text, Note, X, Top_Edge, Right - X, Height);
         if To_String (V.Box_Key) /= Key then
            V.Box_Key := To_Unbounded_String (Key);
            V.Box_Rows.Clear;
         end if;
         --  From the start of the line Skip, or the last before it, known.
         if Skip > 0 and then not V.Box_Rows.Is_Empty then
            Row := Natural'Min (Skip, Natural (V.Box_Rows.Length));
            I := V.Box_Rows (Row);
         end if;
         while I <= Note'Last and then (Row < Skip or else Y <= Bottom) loop
            if Breaks and then Note (I) = ASCII.LF then
               New_Row (I + 1);
               I := I + 1;
            elsif Note (I) in ' ' | ASCII.LF | ASCII.HT | ASCII.CR then
               I := I + 1;
            else
               declare
                  Last : Natural := I;
               begin
                  while Last < Note'Last and then Note (Last + 1) not in ' ' | ASCII.LF | ASCII.HT | ASCII.CR loop
                     Last := Last + 1;
                  end loop;
                  declare
                     Word : constant String := Note (I .. Last);
                     Wide : constant Float := Measure (Word);
                  begin
                     if Pos > Float (X + P (12)) and then Pos + Wide > Float (Right - P (12)) then
                        New_Row (I);
                     end if;
                     exit when Row >= Skip and then Y > Bottom;
                     if Row >= Skip then
                        Label (Word, Integer (Pos), Y, Right - P (12));
                     end if;
                     Pos := Pos + Wide + Space;
                  end;
                  I := Last + 1;
               end;
            end if;
         end loop;
         --  An ellipsis before the hint says more of the note did not fit,
         --  arrows that it scrolls.
         V.Box_More := I <= Note'Last;
         Label (Box_Hint (V.Box_More, Skip > 0, Hint),
                X + P (12), Top_Edge + Height - P (10), Right - P (12), Muted_Text_Color, 13.0);
      end Text_Box;

      procedure Note_Box is
      begin
         Text_Box (To_String (V.Note), Text ("note_preview"), False);
      end Note_Box;

      --  The word looked up, what was found, and what Enter and Esc do.
      procedure Lookup_Box is
         use type Lookups.State;
         A : Lookups.Answer renames V.Lookup;
         Word : constant String := To_String (A.Word);
      begin
         Text_Box ((if Word = "" then "" else Word & ASCII.LF) & To_String (A.Text),
                   (if Word /= "" and then A.Status in Lookups.Found_Local | Lookups.Missing_Local
                    then Text ("lookup.local_hint")
                    elsif A.Status = Lookups.Found_Web then
                      Text (if Online."=" (A.Site, Online.Wikipedia) then "lookup.from_wikipedia"
                            else "lookup.from_wiktionary")
                    else Text ("lookup.close")), True);
      end Lookup_Box;

      --  Draw page Number of Flow in the first or second slot. Own is False
      --  for a neighbouring chapter shown ahead: the session's marks,
      --  selection and match belong to its own chapter, and so do the
      --  publisher fonts in the atlas.
      procedure Page_Drawn (Second : Boolean; Doc : Documents.Chapter; Flow : Layout.Flow; Number : Positive;
                            Own : Boolean; Shift : Natural) is
         use type Styles.Display_Mode;
         --  Shift: moved right by that much, while a page turn slides.
         L : constant Natural :=
           (if Doc.Fixed then Area_Origin (V, S.Pub.RTL, Second) else Origin (V, S.Pub.RTL, Second)) + Shift;
         --  The slot's width: the reading column's, or the whole slot's for a fixed page.
         Slot : constant Positive := (if Doc.Fixed then Area_Width (V) else Width (V));
         Base : constant Integer := Top (V) + (if V.Display = Continuous then
                                           Boolean'Pos (Second) * Height (V) - V.Scroll else 0);
         --  A rectangle clipped to this page's column and text area: backgrounds,
         --  borders, marks, selections and decorations never spill over the
         --  other page, the margins or the bars.
         --  The stacking layer a node is painted in, after CSS: the flow in
         --  0, a positioned box with z-index auto or 0, and what is in it,
         --  in 1; one with a z-index Z in 2 Z, below the flow for a negative
         --  Z, or 2 Z + 1 above it. The nearest positioned box decides.
         function Stack (Node : Natural) return Integer is
            use type Styles.Position_Kind;
            N : Natural := Node;
         begin
            while N /= 0 loop
               declare
                  Style : Styles.Computed renames Doc.Info (N).Style;
               begin
                  if Style.Position /= Styles.Static_Position then
                     return (if not Style.Stacked or else Style.Z_Index = 0 then 1
                             elsif Style.Z_Index < 0 then 2 * Integer'Max (Style.Z_Index, -100_000)
                             else 2 * Integer'Min (Style.Z_Index, 100_000) + 1);
                  end if;
               end;
               N := Doc.Tree (N).Parent;
            end loop;
            return 0;
         end Stack;
         function Row_Stack (Row : Layout.Line) return Integer is
           (if Row.Start_Glyph <= Row.End_Glyph then Stack (Flow.Items (Row.Start_Glyph).Node) else 0);

         procedure Fill (X, Y, W, H : Integer; Color : Render_Color) is
            X0 : constant Integer := Integer'Max (X, L);
            Y0 : constant Integer := Integer'Max (Y, Top (V));
            X1 : constant Integer := Integer'Min (X + W, L + Slot);
            Y1 : constant Integer := Integer'Min (Y + H, Top (V) + Height (V));
         begin
            if X1 > X0 and then Y1 > Y0 then
               Box (X0, Y0, X1 - X0, Y1 - Y0, Color);
            end if;
         end Fill;
         procedure Picture (P : Media.Picture; X, Y : Integer; W, H : Positive) is
            package Shared renames Guikit.Shared_Bytes;
            First : constant Integer := Integer'Max (Top (V), Y);
            Last : constant Integer := Integer'Min (Top (V) + Height (V), Y + H);
            Skip : constant Natural := Integer'Min (P.Height - 1, (First - Y) * P.Height / H);
            Pixels : Shared.Bytes := P.Pixels;
            Rest : Limits.Size;
         begin
            if First >= Last or else X < L or else X >= L + Slot then
               return;
            end if;
            if Skip > 0 then
               --  The rows left, copied for this frame and charged until the next.
               --  With no room, the picture is left out and the limit shown.
               Rest := Limits.Size (Shared.Length (P.Pixels)) - Limits.Size (4 * P.Width * Skip);
               if not Budgets.Reserve (V.Frame_Charge, Budgets.Display, Frame_Bytes + Rest) then
                  V.Overflow := True;
                  if Frame_Bytes > 0 then
                     Kept_Room := Budgets.Reserve (V.Frame_Charge, Budgets.Display, Frame_Bytes);
                  end if;
                  return;
               end if;
               Frame_Bytes := Frame_Bytes + Rest;
               declare
                  Data : Shared.Byte_Vectors.Vector := Shared.To_Vector (P.Pixels);
               begin
                  Data.Delete_First (Ada.Containers.Count_Type (4 * P.Width * Skip));
                  Pixels := Shared.To_Shared (Data);
               end;
            end if;
            if Over then
               Overlay_Icons := Overlay_Icons + 1;
            end if;
            Icons.Append (Icon_Command'
              (X => X, Y => First, Size => W, Thumbnail_Width => P.Width, Thumbnail_Height => P.Height - Skip,
               Thumbnail_Pixels => Pixels, Draw_Width => Integer'Min (W, L + Slot - X),
               Draw_Height => Y + H - First, Clip_Bottom => Last, Overlay => Over, others => <>));
         end Picture;

         --  One border side, H high and W wide, drawn as its style asks:
         --  dots and dashes along its length, a double line as two thirds
         --  of it with a gap between, at most 512 pieces, else solid.
         --  Groove, ridge, inset and outset shade it in the side's color
         --  (the dark tone) and its tint (the light one): inset darkens the
         --  top and left, outset the bottom and right, groove and ridge
         --  split each side into an outer and inner half of opposite tones.
         procedure Stroke (X, Y, W, H : Integer; Style : Styles.Computed; Side : Styles.Side) is
            use type Styles.Line_Kind, Styles.Side;
            Kind : constant Styles.Line_Kind := Style.Kinds (Side);
            Value : Unbounded_String renames Style.Inks (Side);
            Across : constant Boolean := Side in Styles.Top | Styles.Bottom;
            Far : constant Boolean := Side in Styles.Right | Styles.Bottom;
            Ink : constant Render_Color := Colors.Resolve (Value, V.Theme, Border_Color);
            Dark : constant Render_Color := (if Ink = Border_Color then Muted_Text_Color else Ink);
            Light : constant Render_Color :=
              (if Ink = Border_Color then Border_Color else Colors.Resolve (Value, V.Theme, Border_Color, True));
            Thick : constant Positive := Positive'Max (1, (if Across then H else W));
            Long : constant Integer := (if Across then W else H);
            Piece : constant Positive := (if Kind = Styles.Dashed then 3 * Thick else Thick);
            Step : constant Positive := Piece + (if Kind = Styles.Dashed then 2 * Thick else Thick);
            P : Integer := 0;
            --  The outer or inner half of the side.
            procedure Half (Outer : Boolean; Color : Render_Color) is
               Size : constant Natural := (if Outer then Thick / 2 else Thick - Thick / 2);
               Offset : constant Natural := (if Outer = Far then Thick - Size else 0);
            begin
               if Size > 0 then
                  if Across then
                     Fill (X, Y + Offset, W, Size, Color);
                  else
                     Fill (X + Offset, Y, Size, H, Color);
                  end if;
               end if;
            end Half;
         begin
            if W <= 0 or else H <= 0 then
               return;
            elsif Kind in Styles.Inset | Styles.Outset then
               Fill (X, Y, W, H, (if (Kind = Styles.Inset) /= Far then Dark else Light));
            elsif Kind in Styles.Groove | Styles.Ridge then
               --  Groove: the top and left outer halves dark, the bottom and right outer halves light.
               Half (True, (if (Kind = Styles.Groove) /= Far then Dark else Light));
               Half (False, (if (Kind = Styles.Groove) /= Far then Light else Dark));
            elsif Kind = Styles.Double and then Thick >= 3 then
               declare
                  Band : constant Positive := (Thick + 1) / 3;
               begin
                  if Across then
                     Fill (X, Y, W, Band, Ink);
                     Fill (X, Y + H - Band, W, Band, Ink);
                  else
                     Fill (X, Y, Band, H, Ink);
                     Fill (X + W - Band, Y, Band, H, Ink);
                  end if;
               end;
            elsif Kind in Styles.Dotted | Styles.Dashed and then Long / Step <= 512 then
               while P < Long loop
                  if Across then
                     Fill (X + P, Y, Integer'Min (Piece, Long - P), H, Ink);
                  else
                     Fill (X, Y + P, W, Integer'Min (Piece, Long - P), Ink);
                  end if;
                  P := P + Step;
               end loop;
            else
               Fill (X, Y, W, H, Ink);
            end if;
         end Stroke;

         procedure Decorate (Row : Layout.Line; Node : Positive) is
            N : Documents.Node renames Doc.Info (Node);
            Style : Styles.Computed renames N.Style;
            X : constant Integer := L + Integer (Row.X);
            Y : constant Integer := Base + Integer (Row.Y);
            A : constant Integer := Integer'Max (Y, Top (V));
            B : constant Integer := Integer'Min (Y + Integer (Row.Height), Top (V) + Height (V));
            W : constant Integer := Integer'Min (L + Slot - X, Integer (Row.Width));
            First : constant Boolean := Row.First <= N.First + 1;
            Edge_Top : constant Natural := Natural (Style.Border.Top);
            Edge_Right : constant Natural := Natural (Style.Border.Right);
            Edge_Bottom : constant Natural := Natural (Style.Border.Bottom);
            Edge_Left : constant Natural := Natural (Style.Border.Left);
         begin
            --  Block boxes are drawn whole from the layout's decorations.
            if Style.Display /= Styles.Block_Box and then Length (Style.Background) > 0 then
               declare
                  Paper : constant Render_Color := Colors.Resolve (Style.Background, V.Theme, Main_Color, True);
               begin
                  if Paper /= Main_Color then
                     Fill (X, A, W, B - A, Paper);
                  end if;
               end;
            end if;
            --  An inline box's left border on its first row, its right on its last.
            if Style.Display /= Styles.Block_Box and then Edge_Top + Edge_Right + Edge_Bottom + Edge_Left > 0
              and then X >= L + Edge_Left and then X + W + Edge_Right <= L + Slot
            then
               if First and then Edge_Left > 0 then
                  Stroke (X - Edge_Left, A, Edge_Left, B - A, Style, Styles.Left);
               end if;
               if Row.Limit >= N.Limit and then Edge_Right > 0 then
                  Stroke (X + W, A, Edge_Right, B - A, Style, Styles.Right);
               end if;
               if Edge_Top > 0 and then A = Y then
                  Stroke (X, A, W, Edge_Top, Style, Styles.Top);
               end if;
               if Edge_Bottom > 0 and then B = Y + Integer (Row.Height) then
                  Stroke (X, B - Edge_Bottom, W, Edge_Bottom, Style, Styles.Bottom);
               end if;
            end if;
            if First and then N.Kind = Documents.List_Item and then N.Ordinal > 0
              and then X - L >= 18 and then A = Y and then B = Y + Integer (Row.Height)
            then
               declare
                  Caption : constant String :=
                    (if Style.Marker_Set then To_String (Style.Marker_Content) else Styles.Caption (Style, N.Counter));
                  Size : constant Float :=
                    (if Style.Marker_Size > 0.0 then Style.Marker_Size else Float'Min (Style.Size, 15.0 * V.Scale));
               begin
                  if Caption /= "" then
                     Label (Caption, Integer'Max (L, X - Integer (Float'Max (32.0 * V.Scale, Size * 2.0))),
                            Base + Integer (Row.Baseline), X - Px (V, 2),
                            Colors.Resolve (Style.Marker_Color, V.Theme, Text_Color), Size, Scaled => False);
                  end if;
               end;
            end if;
         end Decorate;

         --  The first row on page Number, or past the last row. Rows are in
         --  the text's order, not always the pages': a named flow goes on in
         --  regions on later pages.
         function First_On_Page return Positive is
         begin
            for I in 1 .. Flow.Rows.Last_Index loop
               if Flow.Rows (I).Page = Number then
                  return I;
               end if;
            end loop;
            return Flow.Rows.Last_Index + 1;
         end First_On_Page;

         --  Each block box with a background or border, outermost first, as
         --  the slices of it on this page, clipped to the page: one in each
         --  column or region its rows are in, where it was opened in one and
         --  goes on in another; one around columns or a holding region spans
         --  them, without the regions its flow went on in.
         procedure Boxes (Layer : Integer) is
            Start : constant Positive := First_On_Page;
            function Fragment_Of (F : Natural) return Layout.Area is
              (if F in 1 .. Flow.Fragments.Last_Index then Flow.Fragments (F) else (others => <>));
         begin
            if Start > Flow.Rows.Last_Index then
               return;
            end if;
            for D of Flow.Decorations loop
               if Stack (D.Node) = Layer and then D.Last_Row >= D.First_Row and then D.Last_Row >= Start then
                  declare
                     Style : Styles.Computed renames Doc.Info (D.Node).Style;
                     Edge_Top : constant Natural := Natural (Style.Border.Top);
                     Edge_Right : constant Natural := Natural (Style.Border.Right);
                     Edge_Bottom : constant Natural := Natural (Style.Border.Bottom);
                     Edge_Left : constant Natural := Natural (Style.Border.Left);
                     Own : constant Layout.Area := Fragment_Of (D.Fragment);
                     Page_Height : constant Float := Float (Height (V));
                     --  The fragment a row of the box is drawn in: the box's own,
                     --  or a sibling it went on in; -1 for a region a flow
                     --  went on in from inside the box.
                     function Drawn_In (F : Natural) return Integer is
                       (if F = D.Fragment then D.Fragment
                        elsif F /= 0 and then Fragment_Of (F).Parent = D.Fragment then
                          (if Fragment_Of (F).Jumped then -1 else D.Fragment)
                        elsif D.Fragment /= 0 and then F /= 0 and then Fragment_Of (F).Parent = Own.Parent then F
                        else D.Fragment);
                     function In_Box (I : Positive) return Boolean is (Drawn_In (Flow.Rows (I).Fragment) >= 0);
                     First_In, Last_In : Natural := 0;
                     Slices : Natural := 0;

                     procedure Slice (Lo, Hi : Positive; In_Fragment : Natural; More_Here : Boolean) is
                        Area_Of : constant Layout.Area := Fragment_Of (In_Fragment);
                        Starts : constant Boolean := Lo = First_In;
                        Ends : constant Boolean := Hi = Last_In;
                        --  A part continued from the page before starts at the
                        --  page's top, and one continued on the next ends at its
                        --  bottom, less what cloned boxes around it repeat there;
                        --  one in another column or region, at its rows.
                        From_Page : constant Boolean := not Starts and then Slices = 1;
                        To_Page : constant Boolean := not Ends and then not More_Here;
                        Y0 : constant Integer := Base + Integer
                          (if Starts then Float'Max (0.0, Flow.Rows (Lo).Y - D.Above)
                           elsif From_Page then Float'Min (D.Edge_Top, Flow.Rows (Lo).Y)
                           else Flow.Rows (Lo).Y);
                        Y1 : constant Integer := Base + Integer
                          (if Ends then Float'Min (Page_Height, Flow.Rows (Hi).Y + Flow.Rows (Hi).Height + D.Below)
                           elsif To_Page then
                             Float'Max (Page_Height - D.Edge_Bottom, Flow.Rows (Hi).Y + Flow.Rows (Hi).Height)
                           else Flow.Rows (Hi).Y + Flow.Rows (Hi).Height);
                        A : constant Integer := Integer'Max (Y0, Top (V));
                        B : constant Integer := Integer'Min (Y1, Top (V) + Height (V));
                        X : constant Integer := L + Integer
                          (if In_Fragment = D.Fragment then D.X else Area_Of.X + (D.X - Own.X));
                        W : constant Integer := Integer'Min
                          (L + Slot - X, Integer (if In_Fragment = D.Fragment then D.Width
                                                  else Float'Max (0.0, D.Width - (Own.Width - Area_Of.Width))));
                     begin
                        if B > A and then W > 0 then
                           if Length (Style.Background) > 0 then
                              declare
                                 Paper : constant Render_Color :=
                                   Colors.Resolve (Style.Background, V.Theme, Main_Color, True);
                              begin
                                 if Paper /= Main_Color then
                                    Fill (X, A, W, B - A, Paper);
                                 end if;
                              end;
                           end if;
                           if W > Edge_Left + Edge_Right then
                              if Edge_Left > 0 then
                                 Stroke (X, A, Edge_Left, B - A, Style, Styles.Left);
                              end if;
                              if Edge_Right > 0 then
                                 Stroke (X + W - Edge_Right, A, Edge_Right, B - A, Style, Styles.Right);
                              end if;
                              --  The top where the box starts, the bottom where it
                              --  ends; both on every slice when it is cloned.
                              if Edge_Top > 0 and then (Starts or else Style.Clone) and then A = Y0 then
                                 Stroke (X, A, W, Edge_Top, Style, Styles.Top);
                              end if;
                              if Edge_Bottom > 0 and then (Ends or else Style.Clone) and then B = Y1 then
                                 Stroke (X, B - Edge_Bottom, W, Edge_Bottom, Style, Styles.Bottom);
                              end if;
                           end if;
                        end if;
                     end Slice;

                     Lo, Hi : Natural := 0;
                     Current : Integer := -1;
                  begin
                     for I in D.First_Row .. D.Last_Row loop
                        if In_Box (I) then
                           if First_In = 0 then
                              First_In := I;
                           end if;
                           Last_In := I;
                        end if;
                     end loop;
                     if First_In /= 0 then
                        for I in Positive'Max (First_In, Start) .. Last_In loop
                           if Flow.Rows (I).Page = Number and then In_Box (I) then
                              if Lo /= 0 and then Drawn_In (Flow.Rows (I).Fragment) /= Current then
                                 Slices := Slices + 1;
                                 Slice (Lo, Hi, Natural (Current), More_Here => True);
                                 Lo := 0;
                              end if;
                              if Lo = 0 then
                                 Lo := I;
                                 Current := Drawn_In (Flow.Rows (I).Fragment);
                              end if;
                              Hi := I;
                           end if;
                        end loop;
                        if Lo /= 0 then
                           Slices := Slices + 1;
                           Slice (Lo, Hi, Natural (Current), More_Here => False);
                        end if;
                     end if;
                  end;
               end if;
            end loop;
         end Boxes;
         --  Whether the page's layers are levels of the overlay: where it
         --  has more than the flow's.
         Leveled : Boolean := False;

         --  A screen reader reads a block's rows on this page as one node,
         --  in the place its first row takes: its text, with the selection
         --  in it, and a heading's level.
         Group_Block : Natural := 0;
         Group_Slot  : Natural := 0;
         Group_Role  : Accessibility_Role := Role_Static_Text;
         Group_Level : Natural := 0;
         Group_First, Group_Limit : Natural := 0;
         GX0, GY0, GX1, GY1 : Integer := 0;
         --  The group's rows, each its first byte and where it is drawn.
         Group_Rows : Accessibility_Line_Vectors.Vector;

         --  A heading's level, from its element's name (h1 .. h6).
         function Heading_Level (Node : Positive) return Natural is
            Name : constant String := To_String (Doc.Tree (Node).Name);
         begin
            return (if Name'Length = 2 and then Name (Name'First) in 'h' | 'H'
                      and then Name (Name'Last) in '1' .. '6'
                    then Character'Pos (Name (Name'Last)) - Character'Pos ('0') else 0);
         end Heading_Level;

         --  Text less the marks that stand in for pictures (U+FFFC).
         function Without_Marks (Item : String) return String is
            Mark : constant String := Character'Val (16#EF#) & Character'Val (16#BF#) & Character'Val (16#BC#);
            At_Mark : constant Natural := Ada.Strings.Fixed.Index (Item, Mark);
         begin
            return (if At_Mark = 0 then Item
                    else Item (Item'First .. At_Mark - 1) & Without_Marks (Item (At_Mark + 3 .. Item'Last)));
         end Without_Marks;

         procedure Flush is
            Content : Unbounded_String;
            Before_Start, Before_End, Before_Caret : Natural := 0;
            --  The rows as lines, each from the character its first byte is.
            Lines : Accessibility_Line_Vectors.Vector;
            Characters : Natural := 0;
            Next_Row : Positive := 1;
            Caret : constant Integer := (if Own then Reader.Caret_At (S.all) else -1);
            Low  : constant Natural := S.Selection_Start;
            High : constant Natural := S.Selection_End;
            Have : constant Boolean :=
              Own and then High > Low and then Low < Group_Limit and then High > Group_First;
            B : Natural := Group_First;
         begin
            if Group_Block = 0 then
               return;
            end if;
            --  The block's characters, less the marks that stand in for
            --  pictures (U+FFFC); the selection counted in them.
            while B < Group_Limit loop
               declare
                  Lead : constant Natural := Character'Pos (Element (Doc.Visible, B + 1));
                  Stop : constant Natural := Natural'Min
                    (Group_Limit, B + (if Lead < 16#C0# then 1 elsif Lead < 16#E0# then 2
                                       elsif Lead < 16#F0# then 3 else 4));
                  Piece : constant String := Slice (Doc.Visible, B + 1, Stop);
               begin
                  while Next_Row <= Group_Rows.Last_Index and then Group_Rows (Next_Row).First <= B loop
                     --  A row of pictures alone starts at the line after it.
                     if Lines.Is_Empty or else Characters > Lines.Last_Element.First then
                        Lines.Append ((Group_Rows (Next_Row) with delta First => Characters));
                     end if;
                     Next_Row := Next_Row + 1;
                  end loop;
                  if Piece /= Character'Val (16#EF#) & Character'Val (16#BF#) & Character'Val (16#BC#) then
                     Characters := Characters + 1;
                     Append (Content, Piece);
                     Before_Start := Before_Start + Boolean'Pos (B < Low);
                     Before_Caret := Before_Caret + Boolean'Pos (B < Caret);
                     Before_End := Before_End + Boolean'Pos (B < High);
                  end if;
                  B := Stop;
               end;
            end loop;
            V.Access_Tree (Group_Slot) :=
              (Role => Group_Role, Name => Content, X => Natural'Max (0, GX0), Y => Natural'Max (0, GY0),
               Width => Natural'Max (1, GX1 - GX0), Height => Natural'Max (1, GY1 - GY0),
               Selected => Have, others => <>);
            V.Access_Details (Group_Slot) :=
              (Has_Content => True, Content => Content,
               Caret => (if Caret in Group_First .. Group_Limit then Before_Caret else -1),
               Selection_First => (if Have then Before_Start else 0),
               Selection_Last  => (if Have then Before_End else 0),
               Level => Group_Level, Lines => (if Natural (Lines.Length) > 1 then Lines
                                                else Accessibility_Line_Vectors.Empty_Vector),
               others => <>);
            if Own then
               V.Access_Spans (Group_Slot) := (First => Group_First, Limit => Group_Limit);
            end if;
            Group_Block := 0;
         end Flush;

         --  Block boxes set in vertical text, or in a flow of another writing
         --  mode than the chapter's, as their panels give them: background,
         --  the edges along their lines on every slice and those across them
         --  where the box starts and ends there (or on each slice cloned).
         --  A vertical box's edges are kept in logical order: its block start
         --  is its right in vertical-rl, its left in vertical-lr.
         procedure Panels (Layer : Integer) is
            use type Styles.Writing_Mode;
         begin
            for P of Flow.Panels loop
               if P.Page = Number and then Stack (P.Node) = Layer then
                  declare
                     Style : Styles.Computed renames Doc.Info (P.Node).Style;
                     Drawn : constant Styles.Computed := Styles.Physical (Style);
                     X : constant Integer := L + Integer (P.X);
                     Y : constant Integer := Base + Integer (P.Y);
                     W : constant Integer := Integer'Min (L + Slot - X, Integer (P.Width));
                     H : constant Integer := Integer (P.Height);
                     A : constant Integer := Integer'Max (Y, Top (V));
                     B : constant Integer := Integer'Min (Y + H, Top (V) + Height (V));
                     Across : constant Boolean := Style.Writing = Styles.Horizontal_TB;
                     Left_Starts : constant Boolean := Style.Writing = Styles.Vertical_LR;
                     function Shown (S : Styles.Side) return Boolean is
                       (case S is
                           when Styles.Top => (not Across or else P.Starts or else Style.Clone) and then A = Y,
                           when Styles.Bottom => (not Across or else P.Ends or else Style.Clone) and then B = Y + H,
                           when Styles.Left =>
                             Across or else Style.Clone or else (if Left_Starts then P.Starts else P.Ends),
                           when Styles.Right =>
                             Across or else Style.Clone or else (if Left_Starts then P.Ends else P.Starts));
                     Edge_Top : constant Natural := Natural (Drawn.Border.Top);
                     Edge_Right : constant Natural := Natural (Drawn.Border.Right);
                     Edge_Bottom : constant Natural := Natural (Drawn.Border.Bottom);
                     Edge_Left : constant Natural := Natural (Drawn.Border.Left);
                  begin
                     if B > A and then W > 0 then
                        if Length (Style.Background) > 0 then
                           declare
                              Paper : constant Render_Color :=
                                Colors.Resolve (Style.Background, V.Theme, Main_Color, True);
                           begin
                              if Paper /= Main_Color then
                                 Fill (X, A, W, B - A, Paper);
                              end if;
                           end;
                        end if;
                        if Edge_Left > 0 and then Shown (Styles.Left) then
                           Stroke (X, A, Edge_Left, B - A, Drawn, Styles.Left);
                        end if;
                        if Edge_Right > 0 and then Shown (Styles.Right) then
                           Stroke (X + W - Edge_Right, A, Edge_Right, B - A, Drawn, Styles.Right);
                        end if;
                        if Edge_Top > 0 and then Shown (Styles.Top) then
                           Stroke (X, A, W, Edge_Top, Drawn, Styles.Top);
                        end if;
                        if Edge_Bottom > 0 and then Shown (Styles.Bottom) then
                           Stroke (X, B - Edge_Bottom, W, Edge_Bottom, Drawn, Styles.Bottom);
                        end if;
                     end if;
                  end;
               end if;
            end loop;
         end Panels;

         procedure Paint_Layer (Layer : Integer) is
         begin
            Over := Leveled;
            Boxes (Layer);
            Panels (Layer);
            --  Column rules, in the rule's color or the border color; across
            --  the page in vertical text.
            for R of Flow.Rules loop
               if R.Page = Number and then Stack (R.Node) = Layer then
                  if R.Turned then
                     Fill (L + Integer (R.Top), Base + Integer (R.X - R.Width / 2.0), Integer (R.Bottom - R.Top),
                           Integer'Max (1, Integer (R.Width)),
                           Colors.Resolve (Doc.Info (R.Node).Style.Rule_Ink, V.Theme, Border_Color));
                  else
                     Fill (L + Integer (R.X - R.Width / 2.0), Base + Integer (R.Top),
                           Integer'Max (1, Integer (R.Width)), Integer (R.Bottom - R.Top),
                           Colors.Resolve (Doc.Info (R.Node).Style.Rule_Ink, V.Theme, Border_Color));
                  end if;
               end if;
            end loop;
            for Row of Flow.Rows loop
               if Row.Page = Number and then Row_Stack (Row) = Layer
              and then Base + Integer (Row.Y + Row.Height) > Top (V)
                 and then Base + Integer (Row.Y) < Top (V) + Height (V)
               then
                  declare
                     Role : Accessibility_Role := Role_Static_Text;
                     Level : Natural := 0;
                     Block : Natural := 0;
                     Node : Natural := (if Row.Start_Glyph <= Row.End_Glyph then
                                           Flow.Items (Row.Start_Glyph).Node else 0);
                     X0 : constant Integer := Natural'Max (0, L + Integer (Row.X));
                     Y0 : constant Integer := Integer'Max (Top (V), Base + Integer (Row.Y));
                     X1 : constant Integer := X0 + Integer'Max (1, Integer (Row.Width));
                     Y1 : constant Integer := Y0 + Integer'Max (1, Integer (Row.Height));
                  begin
                     while Node /= 0 loop
                        Decorate (Row, Node);
                        if Block = 0 and then Doc.Info (Node).Style.Display = Styles.Block_Box then
                           Block := Node;
                        end if;
                        if Doc.Info (Node).Kind = Documents.Heading and then Role /= Role_Heading then
                           Role := Role_Heading;
                           Level := Heading_Level (Node);
                        end if;
                        Node := Doc.Tree (Node).Parent;
                     end loop;
                     if Row.Limit > Row.First then
                        if Block /= 0 and then Block = Group_Block and then Row.First >= Group_Limit then
                           Group_Limit := Row.Limit;
                           --  In vertical text a column of cells is one line.
                           if Row.Vertical and then not Group_Rows.Is_Empty
                             and then Group_Rows.Last_Element.X = X0
                           then
                              declare
                                 Column : Accessibility_Line renames Group_Rows.Reference (Group_Rows.Last_Index);
                              begin
                                 Column.Height := Integer'Max (Column.Height, Y1 - Column.Y);
                              end;
                           else
                              Group_Rows.Append (Accessibility_Line'(Row.First, X0, Y0, X1 - X0,
                                                                        Y1 - Y0));
                           end if;
                           GX0 := Integer'Min (GX0, X0);
                           GY0 := Integer'Min (GY0, Y0);
                           GX1 := Integer'Max (GX1, X1);
                           GY1 := Integer'Max (GY1, Y1);
                        else
                           Flush;
                           Describe (Role, "", X0, Y0, X1 - X0, Y1 - Y0);
                           Group_Slot := Natural (V.Access_Tree.Length);
                           Group_Block := (if Block = 0 then Natural'Last else Block);
                           Group_Role := Role;
                           Group_Level := Level;
                           Group_First := Row.First;
                           Group_Limit := Row.Limit;
                           Group_Rows.Clear;
                           Group_Rows.Append (Accessibility_Line'(Row.First, X0, Y0, X1 - X0,
                                                                     Y1 - Y0));
                           GX0 := X0;
                           GY0 := Y0;
                           GX1 := X1;
                           GY1 := Y1;
                        end if;
                     end if;
                  end;
                  for I in Row.Start_Glyph .. Row.End_Glyph loop
                     declare
                        G : Layout.Glyph renames Flow.Items (I);
                        --  A glyph on a block's first line has its node as ::first-line styles it.
                        function Node_For (Item : Layout.Glyph) return Documents.Nodes.Constant_Reference_Type is
                          (if Item.Line_Style = 0 then Doc.Info.Constant_Reference (Item.Node)
                           else Flow.Line_Nodes.Constant_Reference (Item.Line_Style));
                        Style : Styles.Computed renames Node_For (G).Style;
                        --  Read unconditionally: a reference taken in only one
                        --  branch of a short-circuit leaks the vector's tamper
                        --  count in the optimized build.
                        Face_Of : constant Natural := Doc.Info (G.Node).Face;
                        Embolden : constant Boolean := Doc.Info (G.Node).Embolden;
                        --  Generated content is neither selected nor highlighted.
                        Markable : constant Boolean := Own and then not Documents.Is_Generated (Doc, G.First);
                        Drawn_Bolder : constant Boolean := Face_Of = 0 or else Embolden;
                        X : constant Float := Float (L) + Row.X + G.X;
                        Y : constant Float := Float (Base) + Row.Baseline + Style.Baseline - G.Rise;
                        --  What marks, matches and selection cover: the glyph's
                        --  advance, or in vertical text its whole cell.
                        Box_X : constant Integer := (if Row.Vertical then L + Integer (Row.X) else Integer (X));
                        Box_W : constant Integer := Integer (if Row.Vertical then Row.Width else G.Advance);
                        Link : constant Natural := Doc.Info (G.Node).Link_Node;
                        --  The book's narration plays here: how its classes paint it.
                        Narrating_Here : constant Boolean :=
                          Markable and then S.Spoken_End > 0
                          and then Books.Types."=" (S.Narration_In, Doc.Occurrence) and then not S.Narration.Is_Empty;
                        Narrated : constant Boolean :=
                          Narrating_Here and then Reader.Speaking_Over (S.all, G.First, G.Limit);
                        Book_Paint : constant Styles.Narration_Paint :=
                          (if Narrating_Here then Reader.Narration_Paint (S.all, G.Node) else (others => <>));
                        Painted : constant Boolean :=
                          Length (Book_Paint.Ink) > 0 or else Length (Book_Paint.Paper) > 0
                          or else Book_Paint.Decorated or else Book_Paint.Weighted or else Book_Paint.Slanted
                          or else Book_Paint.Bordered or else Book_Paint.Faded_Set or else Book_Paint.Outline_Width > 0
                          or else Book_Paint.Shadow_Set or else Book_Paint.Box_Set;
                        --  The opacity its class gives it.
                        Own_Fade : constant Float :=
                          (if Painted and then Book_Paint.Faded_Set then Book_Paint.Opacity else 1.0);
                        Slanted : constant Boolean := (if Book_Paint.Slanted then Book_Paint.Italic else Style.Italic);
                        --  Whether the glyph before or after it on the row is in the
                        --  same border: its sides are drawn where not.
                        function Bordered_At (K : Natural) return Boolean is
                          (K in Row.Start_Glyph .. Row.End_Glyph and then Narrating_Here
                           and then Reader.Narration_Paint (S.all, Flow.Items (K).Node).Bordered);
                        function Boxed_At (K : Natural) return Boolean is
                          (K in Row.Start_Glyph .. Row.End_Glyph and then Narrating_Here
                           and then Reader.Narration_Paint (S.all, Flow.Items (K).Node).Box_Shadowed);
                        function Outlined_At (K : Natural) return Boolean is
                          (K in Row.Start_Glyph .. Row.End_Glyph and then Narrating_Here
                           and then Reader.Narration_Paint (S.all, Flow.Items (K).Node).Outline_Width > 0);
                        Color : constant Render_Color :=
                          (if Length (Book_Paint.Ink) > 0
                           then Colors.Resolve (Book_Paint.Ink, V.Theme, Text_Color)
                           else Colors.Resolve
                             (Style.Foreground, V.Theme, (if Link > 0 then Accent_Blue_Color else Text_Color)));
                        Underline : constant Boolean :=
                          (if Book_Paint.Decorated then Book_Paint.Underline else Style.Underline);
                        Strike : constant Boolean := (if Book_Paint.Decorated then Book_Paint.Strike else Style.Strike);
                        Bolder : constant Boolean :=
                          (Style.Weight >= 600 and then Drawn_Bolder)
                          or else (Book_Paint.Weighted and then Book_Paint.Bold and then Style.Weight < 600);
                     begin
                        if G.Codepoint = Books.Math.Picture and then Doc.Pictures.Contains (G.Node) then
                           --  A picture in a formula (mglyph), its bottom at the piece's rise.
                           Picture (Doc.Pictures (G.Node), Integer (X), Integer (Y - G.Scale),
                                    Integer'Max (1, Integer (G.Advance)), Integer'Max (1, Integer (G.Scale)));
                        elsif Doc.Pictures.Contains (G.Node) then
                           Picture (Doc.Pictures (G.Node), Integer (X), Base + Integer (Row.Y),
                                    Integer'Max (1, Integer (Row.Width)), Integer'Max (1, Integer (Row.Height)));
                           if Doc.Videos.Contains (G.Node) then
                              --  A video: its picture playing over its still,
                              --  fitted and centred; a badge to play it, or
                              --  that it is paused.
                              declare
                                 W : constant Positive := Integer'Max (1, Integer (Row.Width));
                                 H : constant Positive := Integer'Max (1, Integer (Row.Height));
                                 Here : constant Boolean :=
                                   V.Video_Node = G.Node and then V.Video_Occurrence = Natural (Doc.Occurrence);
                                 Badge_Side : constant Positive :=
                                   Positive'Max (8, Integer'Min (Integer (48.0 * V.Scale), Integer'Min (W, H) / 2));
                              begin
                                 if Here and then V.Video_Width > 0 and then V.Video_Height > 0 then
                                    declare
                                       Fit : constant Float := Float'Min (Float (W) / Float (V.Video_Width),
                                                                          Float (H) / Float (V.Video_Height));
                                       FW : constant Positive :=
                                         Positive'Max (1, Integer (Float (V.Video_Width) * Fit));
                                       FH : constant Positive :=
                                         Positive'Max (1, Integer (Float (V.Video_Height) * Fit));
                                    begin
                                       Picture ((Width => V.Video_Width, Height => V.Video_Height,
                                                 Pixels => V.Video_Pixels, others => <>),
                                                Integer (X) + (W - FW) / 2, Base + Integer (Row.Y) + (H - FH) / 2,
                                                FW, FH);
                                    end;
                                 end if;
                                 if not Here and then not Doc.Videos (G.Node).Sound_Only then
                                    Picture ((Width => Badge_Size, Height => Badge_Size,
                                              Pixels => Badge (Paused => False), others => <>),
                                             Integer (X) + (W - Badge_Side) / 2,
                                             Base + Integer (Row.Y) + (H - Badge_Side) / 2, Badge_Side, Badge_Side);
                                 end if;
                                 --  Its controls: play or pause, how far it
                                 --  is and the time, over its foot while it
                                 --  plays or is paused; a sound's always.
                                 if Here or else Doc.Videos (G.Node).Sound_Only then
                                    declare
                                       Parts : constant Control_Parts :=
                                         Controls_Of (V, 0.0, 0.0, Float (W), Float (H),
                                                      Doc.Videos (G.Node).Sound_Only);
                                       Strip_H : constant Positive := Positive'Max (1, H - Integer (Parts.Top));
                                       Shown : constant Natural := (if Here then V.Video_Position else 0);
                                       Length : constant Natural := (if Here then V.Video_Duration else 0);
                                    begin
                                       Picture ((Width => W, Height => Strip_H,
                                                 Pixels => Strip_Picture
                                                   (W, Strip_H, Here and then not V.Video_Paused,
                                                    (if Length = 0 then 0.0 else Float (Shown) / Float (Length)),
                                                    Clock_Text (Shown)
                                                    & (if Length = 0 then "" else "/" & Clock_Text (Length)),
                                                    Integer (Parts.Bar_X), Integer (Parts.Bar_Width),
                                                    (if Here then V.Video_Marks else Mark_Lists.Empty_Vector), Length),
                                                 others => <>),
                                                Integer (X), Base + Integer (Row.Y) + Integer (Parts.Top), W, Strip_H);
                                    end;
                                 end if;
                              end;
                           end if;
                           --  The picture, named by its alternative text; a
                           --  video's name says it is one.
                           Describe (Role_Image,
                                     (if Doc.Videos.Contains (G.Node)
                                      then Text ("video") & (if Doc.Info (G.Node).Limit > Doc.Info (G.Node).First + 1
                                                            then ": " else "")
                                      else "")
                                     & Without_Marks (Slice (Doc.Visible, Doc.Info (G.Node).First + 1,
                                                             Doc.Info (G.Node).Limit)),
                                     Natural'Max (0, Integer (X)), Integer'Max (Top (V), Base + Integer (Row.Y)),
                                     Integer'Max (1, Integer (Row.Width)), Integer'Max (1, Integer (Row.Height)));
                           --  A drawing's links, each a link for a screen
                           --  reader: its name, else its href, where it is.
                           declare
                              P : Media.Picture renames Doc.Pictures.Constant_Reference (G.Node);
                              SX : constant Float := Row.Width / Float (Integer'Max (1, P.Width));
                              SY : constant Float := Row.Height / Float (Integer'Max (1, P.Height));
                           begin
                              for Area of P.Links loop
                                 Describe (Role_Link,
                                           (if Length (Area.Name) > 0 then To_String (Area.Name)
                                            else To_String (Area.Href)),
                                           Integer'Max (L, Integer (X + Area.X0 * SX)),
                                           Integer'Max (Top (V), Base + Integer (Row.Y + Area.Y0 * SY)),
                                           Integer'Max (1, Integer ((Area.X1 - Area.X0) * SX)),
                                           Integer'Max (1, Integer ((Area.Y1 - Area.Y0) * SY)));
                              end loop;
                           end;
                        elsif X + G.Advance >= Float (L) and then X < Float (L + Slot) then
                           if Link > 0 and then (I = Row.Start_Glyph or else
                             Doc.Info (Flow.Items (I - 1).Node).Link_Node /= Link)
                           then
                              Describe (Role_Link,
                                        Slice (Doc.Visible, Doc.Info (Link).First + 1, Doc.Info (Link).Limit),
                                        Integer'Max (L, Box_X), Integer'Max (Top (V), Base + Integer (Row.Y)),
                                        Integer'Max (1, Box_W), Natural (Row.Height));
                           end if;
                           for M of S.Marks loop
                              if Markable and then Reader.Covers (S.all, M, G.First, G.Limit) then
                                 Fill (Box_X, Base + Integer (Row.Y), Box_W, Integer (Row.Height),
                                      (case M.Color is
                                          when Reader.Gold => Accent_Gold_Color,
                                          when Reader.Green => Accent_Green_Color,
                                          when Reader.Blue => Accent_Blue_Color,
                                          when Reader.Purple => Accent_Purple_Color));
                              end if;
                           end loop;
                           --  The query's other matches on the page, lighter than
                           --  the one found.
                           if Own and then Markable and then S.Show_Hits
                             and then Reader.Hit_Over (S.all, G.First, G.Limit)
                           then
                              Fill (Box_X, Base + Integer (Row.Y), Box_W, Integer (Row.Height),
                                    Match_Color);
                           end if;
                           --  The shadow its class gives its box, under all else:
                           --  offset and spread; blurred, a picture of each row's
                           --  run of it blurred by a Gaussian of half the blur.
                           if Painted and then Book_Paint.Box_Set and then Book_Paint.Box_Shadowed then
                              declare
                                 Ink : constant Render_Color :=
                                   Colors.Resolve (Book_Paint.Box_Ink, V.Theme, Muted_Text_Color);
                                 DX : constant Integer := Integer (Float (Book_Paint.Box_X) * V.Scale);
                                 DY : constant Integer := Integer (Float (Book_Paint.Box_Y) * V.Scale);
                                 Spread : constant Integer := Integer (Float (Book_Paint.Box_Spread) * V.Scale);
                                 Sigma : constant Float := Float (Book_Paint.Box_Blur) * V.Scale / 2.0;
                                 Pad : constant Natural := Natural (Float'Ceiling (3.0 * Sigma));
                              begin
                                 if Pad = 0 then
                                    declare
                                       Left_X : constant Integer :=
                                         Integer (X) + DX - (if Boxed_At (I - 1) then 0 else Spread);
                                       Right_X : constant Integer :=
                                         Integer (X + G.Advance) + DX + (if Boxed_At (I + 1) then 0 else Spread);
                                    begin
                                       Fade := Own_Fade;
                                       if Right_X > Left_X and then Integer (Row.Height) + 2 * Spread > 0 then
                                          Fill (Left_X, Base + Integer (Row.Y) + DY - Spread, Right_X - Left_X,
                                                Integer (Row.Height) + 2 * Spread, Ink);
                                       end if;
                                       Fade := 1.0;
                                    end;
                                 elsif not Boxed_At (I - 1) then
                                    declare
                                       Last : Positive := I;
                                    begin
                                       while Boxed_At (Last + 1) loop
                                          Last := Last + 1;
                                       end loop;
                                       declare
                                          Run_W : constant Integer :=
                                            Integer (Flow.Items (Last).X + Flow.Items (Last).Advance - G.X)
                                            + 2 * Spread;
                                          Run_H : constant Integer := Integer (Row.Height) + 2 * Spread;
                                          W : constant Integer := Run_W + 2 * Pad;
                                          H : constant Integer := Run_H + 2 * Pad;
                                          Left : constant Integer := Integer (X) + DX - Spread - Pad;
                                          Crop : constant Natural :=
                                            (if Left < L then Natural'Min (W - 1, L - Left) else 0);
                                          Tint : constant Guikit.Draw.Palette_Color :=
                                            Guikit.Draw.Color_For (Ink, V.Theme);
                                          Key : constant String :=
                                            "b" & W'Image & H'Image & Pad'Image & Integer (Sigma * 100.0)'Image
                                            & Crop'Image & Ink'Image & Integer (Own_Fade * 255.0)'Image & V.Theme'Image;
                                       begin
                                          if Run_W > 0 and then Run_H > 0 and then W <= 4_096 and then H <= 1_024 then
                                             if Shadows_Version /= V.Version
                                               or else Natural (Shadows.Length) >= Max_Shadows
                                             then
                                                Shadows.Clear;
                                                Shadows_Version := V.Version;
                                             end if;
                                             if not Shadows.Contains (Key) then
                                                declare
                                                   Source : Coverage (0 .. W * H - 1) := [others => 0.0];
                                                begin
                                                   for Y in Pad .. Pad + Run_H - 1 loop
                                                      Source (Y * W + Pad .. Y * W + Pad + Run_W - 1) :=
                                                        [others => 1.0];
                                                   end loop;
                                                   Shadows.Insert
                                                     (Key, Shadow_Picture (Source, W, H, Sigma, Crop, Tint, Own_Fade));
                                                end;
                                             end if;
                                             Picture (Shadows (Key), Left + Crop,
                                                      Base + Integer (Row.Y) + DY - Spread - Pad,
                                                      W - Crop, H);
                                          end if;
                                       end;
                                    end;
                                 end if;
                              end;
                           end if;
                           if Markable and then ((G.First < S.Match_End and then G.Limit > S.Match)
                             or else (G.First < S.Selection_End and then G.Limit > S.Selection_Start))
                           then
                              Fill (Box_X, Base + Integer (Row.Y), Box_W, Integer (Row.Height),
                                   Selection_Color);
                           elsif Painted and then not (Narrated and then Doc.Active_Paints.Is_Empty) then
                              --  The book's own look for it, where its classes give one;
                              --  the element read keeps Books' mark unless its class has one.
                              if Length (Book_Paint.Paper) > 0 then
                                 Fade := Own_Fade;
                                 Fill (Box_X, Base + Integer (Row.Y), Box_W,
                                       Integer (Row.Height), Colors.Resolve (Book_Paint.Paper, V.Theme, Selection_Color,
                                                                              True));
                                 Fade := 1.0;
                              end if;
                           elsif Markable and then Reader.Speaking_Over (S.all, G.First, G.Limit) then
                              Fill (Box_X, Base + Integer (Row.Y), Box_W, Integer (Row.Height),
                                   Selection_Color);
                           end if;
                           --  What its class draws from here on takes its opacity.
                           Fade := Own_Fade;
                           --  The outline its class draws, outside its border.
                           if Painted and then Book_Paint.Outline_Width > 0 then
                              declare
                                 Line : constant Positive := Positive'Max (1, Integer (Float (Book_Paint.Outline_Width)
                                                                                     * V.Scale));
                                 Ink : constant Render_Color := Colors.Resolve (Book_Paint.Outline_Ink, V.Theme, Color);
                                 Outside : constant Natural :=
                                   (if Book_Paint.Bordered then Integer (Float (Book_Paint.Border_Width) * V.Scale)
                                    else 0);
                                 Top_Y : constant Integer := Base + Integer (Row.Y) - Outside - Line;
                                 Tall : constant Integer := Integer (Row.Height) + 2 * (Outside + Line);
                                 Left_X : constant Integer :=
                                   Integer (X) - (if Outlined_At (I - 1) then 0 else Outside + Line);
                                 Right_X : constant Integer :=
                                   Integer (X + G.Advance) + (if Outlined_At (I + 1) then 0 else Outside + Line);
                              begin
                                 Fill (Left_X, Top_Y, Integer'Max (1, Right_X - Left_X), Line, Ink);
                                 Fill (Left_X, Top_Y + Tall - Line, Integer'Max (1, Right_X - Left_X), Line, Ink);
                                 if not Outlined_At (I - 1) then
                                    Fill (Left_X, Top_Y, Line, Tall, Ink);
                                 end if;
                                 if not Outlined_At (I + 1) then
                                    Fill (Right_X - Line, Top_Y, Line, Tall, Ink);
                                 end if;
                              end;
                           end if;
                           --  The border its class draws round the text read.
                           if Painted and then Book_Paint.Bordered and then Book_Paint.Border_Width > 0 then
                              declare
                                 Line : constant Positive := Positive'Max (1, Integer (Float (Book_Paint.Border_Width)
                                                                                     * V.Scale));
                                 Ink : constant Render_Color := Colors.Resolve (Book_Paint.Border_Ink, V.Theme, Color);
                                 Top_Y : constant Integer := Base + Integer (Row.Y);
                                 Tall : constant Integer := Integer'Max (Line, Integer (Row.Height));
                              begin
                                 Fill (Integer (X), Top_Y, Integer'Max (1, Integer (G.Advance)), Line, Ink);
                                 Fill (Integer (X), Top_Y + Tall - Line, Integer'Max (1, Integer (G.Advance)), Line,
                                       Ink);
                                 if not Bordered_At (I - 1) then
                                    Fill (Integer (X), Top_Y, Line, Tall, Ink);
                                 end if;
                                 if not Bordered_At (I + 1) then
                                    Fill (Integer (X + G.Advance) - Line, Top_Y, Line, Tall, Ink);
                                 end if;
                              end;
                           end if;
                           --  The reading caret, before its character.
                           if Own and then Reader.Caret_At (S.all) = G.First then
                              Fade := 1.0;
                              if Row.Vertical then
                                 Fill (Box_X, Base + Integer (Row.Y), Box_W, Integer'Max (1, P (2)), Text_Color);
                              else
                                 Fill (Integer (X), Base + Integer (Row.Y), Integer'Max (1, P (2)),
                                       Integer (Row.Height), Text_Color);
                              end if;
                              Fade := Own_Fade;
                           end if;
                           if (Underline or else Strike) and then Row.Vertical then
                              --  Down the cell: an underline on the right of the
                              --  characters, a line through them in their middle.
                              Fill (Box_X + Box_W / 2 + (if Strike then 0 else Integer (Style.Size * 0.55)),
                                    Base + Integer (Row.Y), 1, Integer'Max (1, Integer (Row.Height)), Color);
                           elsif Underline or else Strike then
                              Fill (Integer (X), Integer (Y + (if Strike then -Style.Size * 0.3 else 2.0)),
                                   Integer (G.Advance), 1, Color);
                           end if;
                           --  A formula, for a screen reader: what it says, where it is.
                           if Doc.Info (G.Node).Formula /= 0 and then (I = Row.Start_Glyph
                             or else Doc.Info (Flow.Items (I - 1).Node).Formula /= Doc.Info (G.Node).Formula)
                           then
                              declare
                                 F : constant Positive := Doc.Info (G.Node).Formula;
                                 Left, Right : Float := G.X;
                              begin
                                 for K in I .. Row.End_Glyph loop
                                    exit when Doc.Info (Flow.Items (K).Node).Formula /= F;
                                    Left := Float'Min (Left, Flow.Items (K).X);
                                    Right := Float'Max (Right, Flow.Items (K).X + Flow.Items (K).Advance);
                                 end loop;
                                 Describe (Role_Image, Books.Math.Spoken (Doc, F),
                                           Integer'Max (L, Integer (Float (L) + Row.X + Left)),
                                           Integer'Max (Top (V), Base + Integer (Row.Y)),
                                           Integer'Max (1, Integer (Right - Left)),
                                           Integer'Max (1, Integer (Row.Height)));
                              end;
                           end if;
                           if G.Codepoint = Books.Math.Bar then
                              Fill (Integer (X), Integer (Y - G.Scale / 2.0), Integer'Max (1, Integer (G.Advance)),
                                    Integer'Max (1, Integer (G.Scale)), Color);
                           elsif G.Codepoint > 32 and then
                             Load_Document (G.Codepoint, (if Own then Face_Of else 0),
                                            G.Glyph_Index, Slanted, G.Font_Index)
                           then
                              --  A book's own face drawn upright where its class
                              --  asks italic: slanted as an oblique.
                              if Painted and then Book_Paint.Slanted and then Book_Paint.Italic
                                and then not Style.Italic and then From_Book
                              then
                                 Lean := Embedded.Slant;
                              end if;
                              if Painted and then Book_Paint.Shadow_Set and then Book_Paint.Shadowed then
                                 --  Its shadow first, under it; blurred, a picture of the
                                 --  glyph's coverage blurred by a Gaussian of half the
                                 --  blur, as CSS has it.
                                 declare
                                    Ink : constant Render_Color :=
                                      Colors.Resolve (Book_Paint.Shadow_Ink, V.Theme, Muted_Text_Color);
                                    SX : constant Float := X + Float (Book_Paint.Shadow_X) * V.Scale;
                                    SY : constant Float := Y + Float (Book_Paint.Shadow_Y) * V.Scale;
                                    Glyph_Scale : constant Float := Style.Size * G.Scale / Float (Layout.Raster_Size);
                                    --  The deviation in the atlas's pixels.
                                    Sigma : constant Float :=
                                      Float (Book_Paint.Shadow_Blur) * V.Scale / 2.0 / Float'Max (0.01, Glyph_Scale);
                                    Pad : constant Natural := Natural (Float'Ceiling (3.0 * Sigma));
                                 begin
                                    if Pad = 0 or else M.W = 0 or else M.H = 0 or else Pad > 64 then
                                       Fade := Own_Fade;
                                       Paint (G.Codepoint, SX, SY, Glyph_Scale, Ink, L, Slot);
                                    else
                                       declare
                                          W : constant Positive := M.W + 2 * Pad;
                                          H : constant Positive := M.H + 2 * Pad;
                                          Left : constant Float :=
                                            SX + M.Bearing_X * Glyph_Scale - Float (Pad) * Glyph_Scale;
                                          Top_Y : constant Float :=
                                            SY - M.Bearing_Y * Glyph_Scale - Float (Pad) * Glyph_Scale;
                                          Crop : constant Natural :=
                                            (if Left < Float (L)
                                             then Natural'Min
                                               (W - 1, Natural (Float'Ceiling ((Float (L) - Left) / Glyph_Scale)))
                                             else 0);
                                          Tint : constant Guikit.Draw.Palette_Color :=
                                            Guikit.Draw.Color_For (Ink, V.Theme);
                                          Key : constant String :=
                                            "g" & M.X'Image & M.Y'Image & M.W'Image & M.H'Image
                                            & Boolean'Image (From_Book)
                                            & Pad'Image & Integer (Sigma * 100.0)'Image & Crop'Image & Ink'Image
                                            & Integer (Own_Fade * 255.0)'Image & V.Theme'Image;
                                       begin
                                          if Shadows_Version /= V.Version
                                            or else Natural (Shadows.Length) >= Max_Shadows
                                          then
                                             Shadows.Clear;
                                             Shadows_Version := V.Version;
                                          end if;
                                          if not Shadows.Contains (Key) then
                                             declare
                                                Source : Coverage (0 .. W * H - 1) := [others => 0.0];
                                                Across : constant Positive := Font.Atlas_Width;
                                                procedure Take (Pixels : Textrender.Alpha_Buffer; Row_0 : Integer) is
                                                begin
                                                   for GY in 0 .. M.H - 1 loop
                                                      for GX in 0 .. M.W - 1 loop
                                                         declare
                                                            At_Pixel : constant Integer :=
                                                              Pixels'First + (Row_0 + GY) * Across + M.X + GX;
                                                         begin
                                                            if At_Pixel in Pixels'Range then
                                                               Source ((GY + Pad) * W + GX + Pad) :=
                                                                 Float (Pixels (At_Pixel)) / 255.0;
                                                            end if;
                                                         end;
                                                      end loop;
                                                   end loop;
                                                end Take;
                                             begin
                                                if From_Book then
                                                   Take (S.Doc.Fonts.Pixels.Constant_Reference.Element.all,
                                                         M.Y - Font.Atlas_Height);
                                                else
                                                   Take (Font.Atlas_Pixels.all, M.Y);
                                                end if;
                                                Shadows.Insert
                                                  (Key, Shadow_Picture (Source, W, H, Sigma, Crop, Tint, Own_Fade));
                                             end;
                                          end if;
                                          Picture (Shadows (Key), Integer (Left + Float (Crop) * Glyph_Scale),
                                                   Integer (Top_Y),
                                                   Positive'Max (1, Integer (Float (W - Crop) * Glyph_Scale)),
                                                   Positive'Max (1, Integer (Float (H) * Glyph_Scale)));
                                       end;
                                    end if;
                                    Fade := Own_Fade;
                                 end;
                              end if;
                              Turning := G.Turned;
                              Paint (G.Codepoint, X, Y, Style.Size * G.Scale / Float (Layout.Raster_Size), Color,
                                     L, Slot);
                              if Bolder then
                                 --  Along its baseline, which a turned glyph has down the page.
                                 Paint (G.Codepoint, X + (if G.Turned then 0.0 else Style.Size / 28.0),
                                        Y + (if G.Turned then Style.Size / 28.0 else 0.0),
                                        Style.Size * G.Scale / Float (Layout.Raster_Size), Color, L, Slot);
                              end if;
                              Turning := False;
                              Lean := 0.0;
                           end if;
                           Fade := 1.0;
                        end if;
                     end;
                  end loop;
               end if;
            end loop;
            Flush;
            --  Each layer drawn whole over the one before: its backgrounds
            --  over the text and images below.
            if Over then
               Run.Overlay_Levels.Append
                 (Overlay_Level'(Natural (Overlay.Length), Overlay_Icons, Natural (Run.Overlay_Glyphs.Length)));
            end if;
            Over := False;
         end Paint_Layer;

         --  The stacking layers on this page, back to front.
         Layers : Integer_Vectors.Vector;
         procedure Add (Layer : Integer) is
         begin
            if not Layers.Contains (Layer) then
               Layers.Append (Layer);
            end if;
         end Add;
      begin
         Add (0);
         for D of Flow.Decorations loop
            if D.Last_Row >= D.First_Row and then Flow.Rows (D.First_Row).Page <= Number
              and then Flow.Rows (D.Last_Row).Page >= Number
            then
               Add (Stack (D.Node));
            end if;
         end loop;
         for P of Flow.Panels loop
            if P.Page = Number then
               Add (Stack (P.Node));
            end if;
         end loop;
         for Row of Flow.Rows loop
            if Row.Page = Number then
               Add (Row_Stack (Row));
            end if;
         end loop;
         Integer_Sorting.Sort (Layers);
         Leveled := Layered and then Natural (Layers.Length) > 1;
         --  The page, holding what is read on it, named by where it is.
         Describe (Role_Document, (if Own then Position_Of (S.all)
                                     & (if Time_Left (V, S.all) = "" then "" else ", " & Time_Left (V, S.all))
                                   else ""), L, Natural'Max (0, Top (V)), Slot,
                   Height (V));
         for Layer of Layers loop
            Paint_Layer (Layer);
         end loop;
      end Page_Drawn;
      --  A page is moved, not reflected, in a mirrored frame: it keeps the
      --  book's direction.
      procedure Page (Second : Boolean; Doc : Documents.Chapter; Flow : Layout.Flow; Number : Positive;
                      Own : Boolean := True; Shift : Natural := 0) is
      begin
         Keep (Sidebar (V), V.Width);
         Page_Drawn (Second, Doc, Flow, Number, Own, Shift);
         Kept;
      end Page;
      --  The bottom bar, as Files draws its own: fields parted by dividers,
      --  their text muted, and the zoom slider at the right end, lit under
      --  the pointer, a thin track filled up to the zoom and a knob there.
      --  A field that does not fit is left out, the book's name first cut.
      --  The search box, as Files draws its filter field: recessed, its
      --  text or a muted placeholder, the caret and selection while typing
      --  in it, a focus ring then; the option chips raised, lit while on.
      --  Files' tab bar: over the toolbar, the tabs side by side, each with
      --  its book's title and, shown or hovered, a close button, then the
      --  new-tab button. The shown tab takes the toolbar's colour and opens
      --  onto it; the others a colour between it and the bar's, a hovered
      --  one nearer its own, a line under them. Tabs too many for the bar
      --  are scrolled by a button at either end, dimmed when there is
      --  nothing further that way. While a tab is dragged, a bar marks
      --  where it would go.
      --  Value as it fits Width at the tab bar's size: whole, or its start
      --  and end with an ellipsis between, as Files shortens names, so
      --  titles alike at the start stay apart.
      function Fit_Middle (Value : String; Width : Natural) return String is
         use Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
         Ellipsis : constant Wide_Wide_String := [1 => Wide_Wide_Character'Val (16#2026#)];
         Whole : constant Wide_Wide_String := [1 .. 0 => ' '];
      begin
         if Measure (Value, 13.0) <= Float (Width) then
            return Value;
         end if;
         begin
            declare
               Decoded : constant Wide_Wide_String := Decode (Value);
            begin
               for Keep in reverse 1 .. Decoded'Length - 1 loop
                  declare
                     Head : constant Natural := (Keep + 1) / 2;
                     Tail : constant Natural := Keep / 2;
                     Shorter : constant String :=
                       Encode (Decoded (Decoded'First .. Decoded'First + Head - 1) & Ellipsis
                               & Decoded (Decoded'Last - Tail + 1 .. Decoded'Last));
                  begin
                     if Measure (Shorter, 13.0) <= Float (Width) then
                        return Shorter;
                     end if;
                  end;
               end loop;
               return Encode (Ellipsis & Whole);
            end;
         exception
            when others =>
               return Value;
         end;
      end Fit_Middle;

      procedure Tab_Bar_Of is
         Strip : constant Tab_Strip := Strip_Of (V);
         Bar_H : constant Natural := Tab_Bar (V);
         Light : constant Boolean := V.Theme = Guikit.Draw.Theme_Light;
         Bar_Fill : constant Render_Color := (if Light then Border_Color else Hover_Color);
         Tab_Fill : constant Render_Color := (if Light then Hover_Color else Pane_Color);
         Hovered_Fill : constant Render_Color := (if Light then Pane_Color else Main_Color);
         Under : constant Tab_Hit := Tab_Hit_At (V, V.Hover_X, V.Hover_Y);
         Cross : constant String := Character'Val (16#C3#) & Character'Val (16#97#);
         procedure Button_Fill (X : Natural; Part : Tab_Part; Enabled : Boolean) is
         begin
            if Enabled and then Under.Part = Part then
               Box (X, 0, Strip.Button_W, Bar_H - 1, (if V.Pointer_Down then Pressed_Color else Tab_Fill));
            end if;
         end Button_Fill;
         procedure Scroll_Button (X : Natural; Part : Tab_Part; Enabled : Boolean; Key : String) is
            Size : constant Natural := Natural'Min (P (14), Strip.Button_W);
         begin
            Button_Fill (X, Part, Enabled);
            Paint_Icon (Books.Rendering.Icons.Shape (if Part = Earlier_Tabs then Prev else Next),
                        X + (Strip.Button_W - Size) / 2, (Bar_H - Size) / 2, Size,
                        (if Enabled then Text_Color else Disabled_Text_Color), Turned => True);
            Describe (Role_Button, Text (Key), X, 0, Strip.Button_W, Bar_H, Enabled => Enabled);
         end Scroll_Button;
      begin
         Box (0, 0, V.Width, Bar_H, Bar_Fill);
         Box (0, Bar_H - 1, V.Width, 1, Border_Color);
         Describe (Role_Tab_List, Text ("tabs.list"), 0, 0, V.Width, Bar_H);
         if Strip.Scrolls then
            Scroll_Button (0, Earlier_Tabs, Strip.First > 1, "tabs.earlier");
            Scroll_Button (Strip.Later_X, Later_Tabs, Strip.First + Strip.Shown <= Strip.Count, "tabs.later");
         end if;
         for Index in Strip.First .. Strip.First + Strip.Shown - 1 loop
            declare
               Place : constant Tab_Place := Place_Of (Strip, Index);
               Showing : constant Boolean := Index = V.Current;
               Over_It : constant Boolean := Under.Tab = Index;
               Name : constant String := To_String (V.Tab_Names (Index));
               Path : constant String := To_String (V.Tab_Paths (Index));
            begin
               if Showing then
                  Box (Place.X, 0, Place.Width, Bar_H, Toolbar_Color);
               else
                  Box (Place.X, 0, Place.Width, Bar_H - 1, (if Over_It then Hovered_Fill else Tab_Fill));
               end if;
               if Place.Width > 0 then
                  Box (Place.X + Place.Width - 1, 0, 1, Bar_H - 1, Border_Color);
               end if;
               Label (Fit_Middle (Name, Place.Name_Width), Place.Name_X, Bar_H / 2 + P (5),
                      Place.Name_X + Place.Name_Width, (if Showing then Text_Color else Muted_Text_Color), 13.0);
               Describe (Role_Tab, Name, Place.X, 0, Place.Width, Bar_H, Selected => Showing,
                         Description => (if Path = "" then Name else Path));
               --  Where a tab dragged would go, as Files marks it: one from
               --  another window before the tab it comes in at, or after the
               --  last; one of these before or after where it moves to; one
               --  leaving for a window of its own underlined.
               if V.Tab_Join > 0 then
                  if Index = V.Tab_Join then
                     Box (Place.X, 0, 3, Bar_H, Selection_Color);
                  elsif Index = V.Count and then V.Tab_Join > Index and then Place.Width > 3 then
                     Box (Place.X + Place.Width - 3, 0, 3, Bar_H, Selection_Color);
                  end if;
               elsif V.Tab_Drag > 0 and then Index = V.Tab_Drop and then Index /= V.Tab_Drag then
                  Box ((if Index > V.Tab_Drag and then Place.Width > 3 then Place.X + Place.Width - 3 else Place.X),
                       0, 3, Bar_H, Selection_Color);
               elsif V.Tab_Out and then Index = V.Tab_Drag then
                  Box (Place.X, Bar_H - 3, Place.Width, 3, Selection_Color);
               end if;
               if (Showing or else Over_It) and then Place.Close_Width > 0 then
                  declare
                     On_Close : constant Boolean := Over_It and then Under.Part = Tab_Close;
                     CY : constant Natural := (Bar_H - Place.Close_Width) / 2;
                  begin
                     if On_Close then
                        Box (Place.Close_X, CY, Place.Close_Width, Place.Close_Width,
                             (if V.Pointer_Down then Pressed_Color else Hover_Color));
                     end if;
                     Label (Cross, Place.Close_X + (Place.Close_Width - Integer (Measure (Cross, 13.0))) / 2,
                            Bar_H / 2 + P (5), Place.Close_X + Place.Close_Width,
                            (if On_Close then Text_Color else Muted_Text_Color), 13.0);
                     Describe (Role_Button, Text ("tabs.close"), Place.Close_X, CY, Place.Close_Width,
                               Place.Close_Width);
                  end;
               end if;
            end;
         end loop;
         --  The new-tab button: a plus.
         declare
            Arm : constant Natural := Natural'Min (P (10), Strip.Button_W / 2);
            Thick : constant Natural := Natural'Max (1, P (2));
            MX : constant Natural := Strip.New_X + Strip.Button_W / 2;
            MY : constant Natural := Bar_H / 2;
         begin
            if Strip.New_X + Strip.Button_W <= V.Width then
               Button_Fill (Strip.New_X, New_Tab, True);
               Box (MX - Arm / 2, MY - Thick / 2, Arm, Thick, Text_Color);
               Box (MX - Thick / 2, MY - Arm / 2, Thick, Arm, Text_Color);
               Describe (Role_Button, Text ("tabs.new"), Strip.New_X, 0, Strip.Button_W, Bar_H);
            end if;
         end;
      end Tab_Bar_Of;

      procedure Search_Box is
         FX, FW : Natural;
         Top_Y : constant Natural := Toolbar_Top (V) + P (13);
         Tall : constant Natural := P (32);
         Typing : constant Boolean := V.Input = Searching;
         Ready : constant Boolean := Shown (S);
         Value : constant String :=
           (if Typing then To_String (V.Buffer) elsif Ready then To_String (S.Query) else "");
         Chip_X, Chip_W : Natural;
         Text_X : Natural;
         Text_Right : Natural;
         Skip : Natural := 0;
      begin
         Search_Field (V, FX, FW);
         if FW = 0 then
            return;
         end if;
         Search_Chip (V, 1, Chip_X, Chip_W);
         Text_X := FX + P (8);
         Text_Right := Chip_X - P (4);
         Box (FX, Top_Y, FW, Tall, Input_Color);
         Box (FX, Top_Y, FW, 1, (if Typing then Selection_Color else Border_Color));
         Box (FX, Top_Y + Tall - 1, FW, 1, (if Typing then Selection_Color else Border_Color));
         Box (FX, Top_Y, 1, Tall, (if Typing then Selection_Color else Border_Color));
         Box (FX + FW - 1, Top_Y, 1, Tall, (if Typing then Selection_Color else Border_Color));
         if Value = "" then
            Label (Text ("search.placeholder"), Text_X, Top_Y + Tall / 2 + P (5), Text_Right,
                   (if Ready then Muted_Text_Color else Disabled_Text_Color));
         else
            --  A long query shown from where the caret stays in view.
            if Typing then
               while Skip < V.Caret
                 and then Measure (Value (Value'First + Skip .. Value'First + V.Caret - 1))
                   > Float (Text_Right - Text_X)
               loop
                  Skip := Skip + 1;
                  while Skip < V.Caret and then Character'Pos (Value (Value'First + Skip)) in 128 .. 191 loop
                     Skip := Skip + 1;
                  end loop;
               end loop;
            end if;
            declare
               Seen : constant String := Value (Value'First + Skip .. Value'Last);
               function At_Byte (B : Natural) return Integer is
                 (Text_X + Integer (Measure (Seen (Seen'First .. Seen'First + Natural'Max (0, B - Skip) - 1))));
               Low : constant Natural := Natural'Min (V.Caret, V.Origin);
               High : constant Natural := Natural'Max (V.Caret, V.Origin);
            begin
               if Typing and then High > Low and then High > Skip then
                  Box (At_Byte (Natural'Max (Low, Skip)), Top_Y + P (6),
                       Integer'Min (Text_Right, At_Byte (High)) - At_Byte (Natural'Max (Low, Skip)), Tall - P (12),
                       Selection_Color);
               end if;
               Label (Seen, Text_X, Top_Y + Tall / 2 + P (5), Text_Right);
               if Typing then
                  Box (Integer'Min (Text_Right, At_Byte (V.Caret)), Top_Y + P (7), Natural'Max (1, P (1)),
                       Tall - P (14), Text_Color);
               end if;
            end;
         end if;
         Describe (Role_Text_Input, Text ("search.placeholder"), FX, Top_Y, FW, Tall, Typing,
                   More => (Has_Content => True, Content => To_Unbounded_String (Value),
                            Caret => (if Typing then V.Caret else -1), others => <>),
                   Enabled => Ready);
         for Chip in 1 .. Chips loop
            Search_Chip (V, Chip, Chip_X, Chip_W);
            declare
               On : constant Boolean := Ready and then Chip_On (S.Search_Settings, Chip);
               Over : constant Boolean := Ready and then Search_Chip_At (V, V.Hover_X, V.Hover_Y) = Chip;
               Caption : constant String :=
                 (case Chip is
                     when 1 => "Aa",
                     when 2 => Character'Val (16#C3#) & Character'Val (16#A9#),
                     when 3 => "W",
                     when 4 => ".*",
                     --  Files' helper button: an ellipsis.
                     when others => Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#));
               Wide : constant Integer := Integer (Measure (Caption, 13.0));
            begin
               Box (Chip_X, Top_Y + P (4), Chip_W, Tall - P (8),
                    (if On then Selection_Color
                     elsif Over and then V.Pointer_Down then Pressed_Color
                     elsif Over then Hover_Color else Pane_Color));
               Label (Caption, Chip_X + (Chip_W - Wide) / 2, Top_Y + Tall / 2 + P (5), Chip_X + Chip_W,
                      (if not Ready then Disabled_Text_Color elsif On then Text_Color else Muted_Text_Color), 13.0);
               Describe (Role_Button, (if Chip = Chips then Text ("regexp.title")
                                       else Text ("search.chip." & Ada.Strings.Fixed.Trim (Chip'Image,
                                                                                         Ada.Strings.Left))),
                         Chip_X, Top_Y + P (4), Chip_W, Tall - P (8), Selected => On, Enabled => Ready,
                         Description => Chip_Tip (Chip));
            end;
         end loop;
      end Search_Box;
      procedure Bottom_Bar is
         Top_Y : constant Natural := Bar_Top (V);
         Base : constant Integer := V.Height - P (14);
         Ready : constant Boolean := S.Status = OK and then not S.Loading;
         Title : constant String :=
           V.Current'Image & " /" & V.Count'Image & "    " & To_String (if Ready then S.Pub.Title else S.Path);
         Where : constant String := (if Ready then (if Reader.Mark_At_Page (S.all) > 0 then "* " else "")
                                                   & Position_Of (S.all) else "");
         Left_Time : constant String := (if Ready then Time_Left (V, S.all) else "");
         Size : constant String := (if Ready then Size_Text (S.all) else "");
         Pad : constant Natural := P (12);
         ZX, ZW : Natural;
         Right : Integer;
         procedure Divider (X : Integer) is
         begin
            Box (X, Top_Y, 1, V.Height - Top_Y, Border_Color);
         end Divider;
         --  A field of Value ending at Right, if the bar has room for it
         --  beside the book's name; Right moves to its start.
         procedure Field (Value : String; Text_Size : Float := 13.0) is
            Wide : constant Integer := Integer (Measure (Value, Text_Size)) + 2 * Pad;
         begin
            if Value /= "" and then Right - Wide >= P (160) then
               Right := Right - Wide;
               Divider (Right);
               Label (Value, Right + Pad, Base, Right + Wide, Muted_Text_Color, Text_Size);
               Describe (Role_Status, Value, Right, Top_Y, Wide, V.Height - Top_Y);
            end if;
         end Field;
      begin
         Zoom_Field (V, ZX, ZW);
         Right := (if Zoom_Shown (V, S) then ZX else V.Width);
         if Zoom_Shown (V, S) then
            declare
               TX, TW : Natural;
               Over : constant Boolean := Zoom_At (V, S, V.Hover_X, V.Hover_Y);
               Zoom : constant Natural := Zoom_Percent (S.Options.Base_Size);
               Mid : constant Integer := Top_Y + (V.Height - Top_Y) / 2;
               Track_H : constant Positive := Positive'Max (2, P (2));
               Knob_W : constant Positive := Positive'Max (4, P (6));
               Knob_H : constant Positive := Positive'Max (4, P (16));
               Knob_X : Integer;
               Caption : constant String := Ada.Strings.Fixed.Trim (Zoom'Image, Ada.Strings.Left) & " %";
            begin
               Zoom_Track (V, TX, TW);
               if Over then
                  Box (ZX, Top_Y + 1, ZW, V.Height - Top_Y - 1,
                       (if V.Pointer_Down then Pressed_Color else Hover_Color));
               end if;
               Divider (ZX);
               Label (Caption, ZX + Pad, Base, TX, Muted_Text_Color, 13.0);
               if TW > 0 then
                  Knob_X := TX + (S.Options.Base_Size - 8) * TW / (72 - 8);
                  Box (TX, Mid - Track_H / 2, TW, Track_H, Border_Color);
                  Box (TX, Mid - Track_H / 2, Knob_X - TX, Track_H, Selection_Color);
                  Box (Knob_X - Knob_W / 2, Mid - Knob_H / 2, Knob_W, Knob_H, Selection_Color);
               end if;
               Describe (Role_Button, Text ("status.zoom") & " " & Caption, ZX, Top_Y, ZW, V.Height - Top_Y,
                         More => (Value => To_Unbounded_String (Caption), others => <>));
            end;
         end if;
         Field (Size);
         Field (Where, 15.0);
         Field (Left_Time);
         Label (Title, P (16), Base, Right - P (8));
         Describe (Role_Status, Title, 0, Top_Y, Natural'Max (0, Right), V.Height - Top_Y);
      end Bottom_Bar;
   begin
      --  The face of last resort, where layout has asked for it, at the same
      --  place in this renderer's chain as in layout's.
      Last_Resort.Sync (Font);
      --  The last frame's batch has been presented: its rows are given back.
      Budgets.Release (V.Frame_Charge);
      V.Access_Tree.Clear;
      V.Access_Details.Clear;
      V.Access_Spans.Clear;
      Describe (Role_Window, Text ("title"), 0, 0, V.Width, V.Height);
      Box (0, 0, V.Width, V.Height, Main_Color);
      if not V.Focus_Mode then
         Box (0, Toolbar_Top (V), V.Width, P (58), Toolbar_Color);
         Box (0, Toolbar_Top (V) + P (58) - 1, V.Width, 1, Border_Color);
         Tab_Bar_Of;
         Box (0, V.Height - P (38), V.Width, P (38), Bottom_Bar_Color);
         Box (0, V.Height - P (38), V.Width, 1, Border_Color);
      end if;
      if V.Input in Reading | Context_Menu
        or else (V.Input = Searching and then not V.Focus_Mode and then Search_Field_Wide (V))
      then
         if not V.Focus_Mode then
            declare
               FX, FW : Natural;
            begin
               Search_Field (V, FX, FW);
               Keep (FX, FX + FW);
               Search_Box;
               Kept;
            end;
            --  Files' toolbar buttons: an icon, the box only while pressed,
            --  on or hovered, the icon dimmed while the tool can do nothing.
            declare
               Under : Tool;
               Pointed : constant Boolean := Hovered (V, Under);
               W : constant Natural := Tool_Width (V);
               Pad : constant Natural := Integer'Min (P (2), W / 6);
               Button_Y : constant Natural := Toolbar_Top (V) + P (9);
               Button_H : constant Natural := P (40);
               Size : constant Natural := Integer'Max (0, Integer'Min (P (24), W - 2 * Pad));
               Divider : constant Natural := Integer'Max (1, P (58) / 3);
            begin
               for Action in Tool loop
                  declare
                     X : constant Natural := Tool_X (V, Action);
                     Caption : constant String := Text ("tool." & Action'Image);
                     Enabled : constant Boolean := Tool_Enabled (V, S, Action);
                     On : constant Boolean := Tool_On (V, S, Action);
                     Over_It : constant Boolean := Pointed and then Under = Action and then Enabled;
                  begin
                     if Action in Prev | Find_Text | Page_Mode then
                        Box (X - P (6), Toolbar_Top (V) + (P (58) - Divider) / 2, 1, Divider, Border_Color);
                     end if;
                     if W > 2 * Pad and then (On or else Over_It) then
                        Box (X + Pad, Button_Y, W - 2 * Pad, Button_H,
                             (if Over_It and then V.Pointer_Down then Pressed_Color
                              elsif On then Selection_Color else Hover_Color));
                        Outline (X + Pad, Button_Y, W - 2 * Pad, Button_H, Border_Color);
                     end if;
                     Paint_Icon (Books.Rendering.Icons.Shape (Action), X + (W - Size) / 2,
                                 Button_Y + (Button_H - Size) / 2, Size,
                                 (if Enabled then Text_Color else Disabled_Text_Color),
                                 Turned => Action in Prev | Next);
                     Describe (Role_Button, Caption, X, Toolbar_Top (V), W, P (58), Selected => On, Enabled => Enabled,
                               Description => Tool_Tip (Action));
                  end;
               end loop;
            end;
         end if;
      else
         declare
            Prompt : constant String := Text ((case V.Input is
                         when Opening => "open", when Searching => "find", when New_Note | Edit_Note => "note",
                         when Save_JSON => "json", when Save_MD => "markdown", when Load_Marks => "import",
                         when Save_Words => "words_export", when Save_Card => "card",
                         when Confirm_Replace => "overwrite",
                         when Results_List => (if S /= null and then S.Truncated then "partial" else "results"),
                         when Unsaved_Close | Unsaved_Quit => "unsaved",
                         when Commands => "commands", when Settings_Form => "settings.tabs",
                         when Print_Setup => "print.keys", when Regexp_Helper => "regexp.title",
                         when Filter_Notes => "notes_filter",
                         when Page_Number => "goto",
                         when Confirm_Web => "web",
                         when Confirm_Clear => "reset", when Viewing => "viewer.keys",
                         when Catalog => "catalog.keys", when Catalog_Address => "catalog.add",
                         when Catalog_Search => "catalog.search", when Catalog_User => "catalog.user",
                         when Catalog_Password => "catalog.password", when Catalog_Sign_In => "catalog.sign_in",
                         when others => "recent"),
                         "realm", Catalog_Realm (V))
              & (if V.Input = Page_Number and then S /= null and then not S.Page_Totals.Is_Empty then
                   " (1 -" & S.Page_Totals.Last_Element'Image & ")"
                 elsif V.Input = Searching and then S /= null then
                   "   F4 " & Text (if S.Search_Settings.Match_Case then "exact_case" else "any_case")
                   & "   F5 " & Text (if S.Search_Settings.Match_Accents then "exact_marks" else "any_marks")
                   & "   F6 " & Text (if S.Search_Settings.Whole_Word then "whole_words" else "any_words")
                   & "   F7 " & Text (if S.Search_Settings.Regular then "pattern" else "plain")
                 elsif V.Input in New_Note | Edit_Note then "   " & Text ("ink." & V.Ink'Image)
                 else "")
              & "  " & (if V.Input = Catalog_Password then [1 .. Length (V.Buffer) => '*'] else To_String (V.Buffer));
         begin
            Describe ((if V.Input in Viewing | Settings_Form | Print_Setup | Regexp_Helper | Catalog_Sign_In
                       then Role_Static_Text else Role_Text_Input),
                      Prompt, P (12), Toolbar_Top (V), V.Width, P (58),
                      V.Input not in Viewing | Settings_Form | Print_Setup | Regexp_Helper | Catalog_Sign_In);
            if V.Input = Confirm_Web then
               Label (Text ("web"), P (20), Toolbar_Top (V) + P (35), V.Width - P (12));
            elsif V.Input = Viewing then
               --  Zoom in percent of the size that fits, then the keys.
               Label (Integer'Image (Integer (V.Zoom * 100.0)) & "%    " & Text ("viewer.keys"),
                      P (20), Toolbar_Top (V) + P (35), V.Width - P (12));
            elsif V.Input in Confirm_Clear | Recents | Results_List | Confirm_Replace | Unsaved_Close | Unsaved_Quit
              | Commands | Settings_Form | Print_Setup | Regexp_Helper | Catalog | Catalog_Sign_In
            then
               Label (Prompt, P (20), Toolbar_Top (V) + P (35), V.Width - P (12));
            else
               declare
                  Before : constant Natural := Prompt'Last - Length (V.Buffer);
                  A : constant Natural := Before + Natural'Min (V.Caret, V.Origin);
                  B : constant Natural := Before + Natural'Max (V.Caret, V.Origin);
               begin
                  Label (Prompt (1 .. A) & (if A = B then "|" else "[") & Prompt (A + 1 .. B)
                         & (if A = B then "" else "]") & Prompt (B + 1 .. Prompt'Last),
                         P (20), Toolbar_Top (V) + P (35), V.Width - P (12),
                         (if V.Miss then Error_Text_Color else Text_Color));
               end;
            end if;
         end;
      end if;
      V.Web_Shown := False;
      if V.Input = Confirm_Web then
         declare
            Columns : constant Positive := Integer'Max (1, (V.Width - P (40)) / P (18));
            Start : Positive := 1;
            Y : Natural := Toolbar_Top (V) + P (82);
         begin
            while Start <= Length (V.Buffer) and then Y <= V.Height - P (20) loop
               Label (Slice (V.Buffer, Start, Natural'Min (Length (V.Buffer), Start + Columns - 1)),
                      P (20), Y, V.Width - P (12));
               Start := Start + Columns;
               Y := Y + P (22);
            end loop;
            V.Web_Shown := Start > Length (V.Buffer) and then V.Width >= P (360);
            if not V.Web_Shown then
               Label (Text ("enlarge"), P (20), V.Height - P (5), V.Width - P (12), Error_Text_Color);
            end if;
         end;
      elsif V.Input = Opening then
         declare
            Y : Natural := Toolbar_Top (V) + P (124);
            Heading : constant String :=
              (if V.Picker.Failed then Text ("error.read") elsif V.Picker.Partial then Text ("partial")
               else Text ("folder")) & "  " & To_String (V.Picker.Folder);
         begin
            Describe (Role_Static_Text, Heading, P (16), Toolbar_Top (V) + P (62), V.Width - P (24), P (28));
            Label (Heading, P (20), Toolbar_Top (V) + P (84), V.Width - P (12));
            for I in Chooser.First (V.Picker, Integer'Max (1, List_Height (V))) .. V.Picker.Names.Last_Index loop
               exit when Y > V.Height - P (40);
               if I = V.Picker.Selected then
                  Box (P (12), Y - P (20), V.Width - P (24), P (28), Selection_Color);
               end if;
               Describe (Role_Button, V.Picker.Names (I), P (12), Y - P (20), V.Width - P (24), P (28),
                         I = V.Picker.Selected);
               Label (V.Picker.Names (I), P (24), Y, V.Width - P (16));
               Y := Y + P (28);
            end loop;
         end;
      elsif V.Input in Commands | Settings_Form | Print_Setup | Regexp_Helper then
         --  Guikit's command palette or settings panel, as Files draws them:
         --  the panel, its fields or search field and rows, and its close
         --  button over the page, their text in this renderer's fonts.
         declare
            X, Y, W, H : Natural;
            Rects : Rectangle_Command_Vectors.Vector;
            Texts : Text_Command_Vectors.Vector;
            Marks : Icon_Command_Vectors.Vector;
            Nodes : Accessibility_Node_Vectors.Vector;
            function Drawable (C : Natural) return Boolean is (Font.Can_Draw (Textrender.Codepoint (C)));
         begin
            if V.Input = Commands then
               Palette_Region (V, X, Y, W, H);
               Guikit.Command_Palette.Build_Frame
                 (V.Palette, X, Y, W, H, V.Width, V.Height, True, V.Hover_X, V.Hover_Y, Rects, Texts, Marks, Nodes,
                  Drawable'Access);
            elsif V.Input = Regexp_Helper then
               Regexp_Region (V, X, Y, W, H);
               Regexp_Forms.Draw
                 (V.Regexp_Form, X, Y, W, H, V.Width, V.Height, Palette_Line (V), True, V.Hover_X, V.Hover_Y,
                  Rects, Texts, Nodes);
            elsif V.Input = Print_Setup then
               Settings_Region (V, X, Y, W, H);
               Guikit.Settings_Panel.Build_Frame
                 (V.Print_Form, X, Y, W, H, V.Width, V.Height, True, V.Hover_X, V.Hover_Y, Rects, Texts, Nodes,
                  Drawable'Access, Tooltip_Ready => V.Rested);
            else
               Settings_Region (V, X, Y, W, H);
               Guikit.Settings_Panel.Build_Frame
                 (V.Form, X, Y, W, H, V.Width, V.Height, True, V.Hover_X, V.Hover_Y, Rects, Texts, Nodes,
                  Drawable'Access, Tooltip_Ready => V.Rested);
            end if;
            Over := True;
            for R of Rects loop
               Box (R.X, R.Y, R.Width, R.Height, R.Color);
            end loop;
            for T of Texts loop
               declare
                  Value : constant String := To_String (T.Text);
                  Wide : constant Integer := Integer (Measure (Value));
                  --  A lone symbol (the close button's cross) centred in its
                  --  box, however narrow; other text from its start or end.
                  Left : constant Integer :=
                    (if T.Scale_To_Box then T.X + (T.Width - Wide) / 2
                     elsif T.Align_End then T.X + T.Width - Wide else T.X);
               begin
                  Label (Value, Left, T.Y + T.Height / 2 + P (5),
                         (if T.Scale_To_Box then Left + Wide + 1 else T.X + T.Width), T.Color);
               end;
            end loop;
            Over := False;
            for N of Nodes loop
               V.Access_Tree.Append (N);
               --  A setting's list or field tells a screen reader its value,
               --  which the panel gives only as the node's description.
               V.Access_Details.Append
                 (Accessibility_Detail'
                    (Value => (if V.Input in Settings_Form | Print_Setup | Regexp_Helper
                                 and then N.Role in Role_Combo_Box | Role_Text_Input
                               then N.Description else Null_Unbounded_String),
                     others => <>));
               V.Access_Spans.Append (Documents.Text_Span'(First => 0, Limit => 0));
            end loop;
         end;
      elsif V.Input = Results_List and then S /= null then
         declare
            Y : Natural := Toolbar_Top (V) + P (92);
         begin
            for I in Integer'Max (1, V.Selected - (V.Height - P (140) - Toolbar_Top (V)) / P (28))
              .. S.Matches.Last_Index
            loop
               exit when Y > V.Height - P (40);
               declare
                  M : Reader.Result_Item renames S.Matches (I);
                  Caption : constant String :=
                    Text ("chapter") & M.Position.Spine'Image & "   " & To_String (M.Snippet);
               begin
                  if I = V.Selected then
                     Box (P (12), Y - P (20), V.Width - P (24), P (28), Selection_Color);
                  end if;
                  Describe (Role_Button, Caption, P (12), Y - P (20), V.Width - P (24), P (28), I = V.Selected);
                  Label (Caption, P (24), Y, V.Width - P (16));
                  Y := Y + P (28);
               end;
            end loop;
         end;
      elsif V.Input in Catalog | Catalog_Address | Catalog_Search | Catalog_User | Catalog_Password | Catalog_Sign_In
      then
         --  The catalogue browser: the page's title, what the last request
         --  came to or how far it has got, the rows, and the selected
         --  entry's description at the foot.
         declare
            use type Interfaces.Unsigned_64, Catalogs.Request_Kind;
            Top : constant Natural := Toolbar_Top (V) + P (92);
            Y : Natural := Top + P (64);
            Written, Total : Interfaces.Unsigned_64;
            function Image (N : Interfaces.Unsigned_64) return String is
              (Ada.Strings.Fixed.Trim (Interfaces.Unsigned_64'Image ((N + 1023) / 1024), Ada.Strings.Left));
            Loading : constant Boolean := V.Catalog_Owner > 0 and then Catalogs.Waiting (V.Catalog_Owner);
            Status : constant String :=
              (if Loading then
                 (if Catalogs.Waiting_Kind = Catalogs.Download then "" else Text ("catalog.loading"))
               else To_String (V.Catalog_Status));
            Rows : constant Natural := Catalog_Rows (V);
         begin
            Label ((if Catalog_Listing (V) then Text ("catalog.title")
                    elsif Length (V.Catalog_Page.Title) > 0 then To_String (V.Catalog_Page.Title)
                    else To_String (V.Catalog_At)), P (24), Top, V.Width - P (16), Text_Color, 20.0);
            if Loading and then Catalogs.Waiting_Kind = Catalogs.Download then
               Catalogs.Progress (Written, Total);
               Label ((if Total > 0 then Text ("catalog.downloading_of", "kb", Image (Written), "total", Image (Total))
                       else Text ("catalog.downloading", "kb", Image (Written))),
                      P (24), Top + P (30), V.Width - P (16));
            elsif Status /= "" then
               Label (Status, P (24), Top + P (30), V.Width - P (16),
                      (if V.Catalog_Failed then Error_Text_Color else Text_Color));
            elsif not Catalog_Listing (V) and then V.Catalog_Page.Truncated then
               Label (Text ("catalog.truncated"), P (24), Top + P (30), V.Width - P (16));
            elsif not Catalog_Listing (V) and then Rows = 0 then
               Label (Text ("catalog.empty"), P (24), Top + P (30), V.Width - P (16));
            end if;
            for I in Catalog_First (V) .. Rows loop
               exit when Y > V.Height - P (110);
               declare
                  Caption : constant String := Catalog_Caption (V, I);
               begin
                  if I = V.Selected then
                     Box (P (12), Y - P (20), V.Width - P (24), P (28), Selection_Color);
                  end if;
                  Describe (Role_Button, Caption, P (12), Y - P (20), V.Width - P (24), P (28), I = V.Selected);
                  Label (Caption, P (24), Y, V.Width - P (16));
                  Y := Y + P (28);
               end;
            end loop;
            if not Catalog_Listing (V) and then V.Selected in 1 .. Rows then
               declare
                  Summary : constant String := To_String (V.Catalog_Page.Items (V.Selected).Summary);
               begin
                  if Summary /= "" then
                     Label (Summary (Summary'First .. Natural'Min (Summary'Last, Summary'First + 299)),
                            P (24), V.Height - P (70), V.Width - P (16));
                  end if;
               end;
            elsif Catalog_Listing (V) and then V.Selected in 1 .. Rows then
               Label ((if V.Selected <= Catalogs.Presets then Catalogs.Preset_Address (V.Selected)
                       else V.Preferences.Catalogs (V.Selected - Catalogs.Presets)),
                      P (24), V.Height - P (70), V.Width - P (16));
            end if;
         end;
      elsif V.Input = Recents then
         for I in 1 .. V.Preferences.Recent.Last_Index loop
            if I = V.Selected then
               Box (P (12), Toolbar_Top (V) + P (52) + P (28) * I, V.Width - P (24), P (28), Selection_Color);
            end if;
            Label (V.Preferences.Recent (I), P (24), Toolbar_Top (V) + P (72) + P (28) * I, V.Width - P (16));
         end loop;
      elsif V.Input = Viewing and then S /= null and then Reader.Viewing (S.all) then
         --  The picture over the window, fitted and then zoomed, moved as
         --  dragged, its alternative text below.
         declare
            Shown : constant Media.Picture := Reader.Viewed_Picture (S.all);
            Name : constant String := Reader.Picture_Name (S.all);
            AX, AY : Integer;
            AW, AH : Natural;
            Fit : Float;
            DW, DH : Natural;
            Room_X, Room_Y : Float;
         begin
            Viewer_Area (V, AX, AY, AW, AH);
            Fit := Float'Min (Float (AW) / Float (Integer'Max (1, Shown.Width)),
                              Float (AH) / Float (Integer'Max (1, Shown.Height)));
            DW := Integer'Max (1, Integer (Float (Shown.Width) * Fit * V.Zoom));
            DH := Integer'Max (1, Integer (Float (Shown.Height) * Fit * V.Zoom));
            --  Moved no further than keeps the picture over the middle.
            Room_X := Float'Max (0.0, Float (DW - AW) / 2.0);
            Room_Y := Float'Max (0.0, Float (DH - AH) / 2.0);
            V.Pan_X := Float'Max (-Room_X, Float'Min (Room_X, V.Pan_X));
            V.Pan_Y := Float'Max (-Room_Y, Float'Min (Room_Y, V.Pan_Y));
            declare
               PX : constant Float := Float'Max (-Room_X, Float'Min (Room_X, V.Pan_X + V.Live_X));
               PY : constant Float := Float'Max (-Room_Y, Float'Min (Room_Y, V.Pan_Y + V.Live_Y));
               X0 : constant Integer := AX + AW / 2 + Integer (PX) - DW / 2;
               Y0 : constant Integer := AY + AH / 2 + Integer (PY) - DH / 2;
            begin
               if Shown.Width in 1 .. Reader.Viewer_Side and then Shown.Height in 1 .. Reader.Viewer_Side
                 and then Guikit.Shared_Bytes.Length (Shown.Pixels) = 4 * Shown.Width * Shown.Height
               then
                  Images.Append (Image_Quad'
                    (Pixels => Shown.Pixels, Width => Shown.Width, Height => Shown.Height,
                     Destination => (X0, Y0, DW, DH), Clip => (AX, AY, AW, AH)));
               end if;
               Describe (Role_Image, Name, Natural'Max (0, Integer'Max (AX, X0)), Natural'Max (0, Integer'Max (AY, Y0)),
                         Natural'Min (AW, DW), Natural'Min (AH, DH));
            end;
            Label (Name, P (20), V.Height - P (14), V.Width - P (12), Muted_Text_Color, 13.0);
         end;
      elsif S = null then
         Label (Text ("title"), P (42), P (138), V.Width, Text_Color, 28.0);
         Label (Text ("welcome"), P (42), P (184), V.Width);
      else
         if not V.Focus_Mode then
            Bottom_Bar;
         end if;
         if S.Loading then
            Label (Text ("loading"), P (40), P (120), V.Width);
         elsif S.Status /= OK then
            Label (Text (Key (S.Status)), P (40), P (120), V.Width, Error_Text_Color);
         else
            if V.Panel and then V.Info then
               Box (0, Toolbar_Top (V) + P (58), Sidebar (V), V.Height - P (96) - Toolbar_Top (V), Pane_Color);
               declare
                  Y : Natural := Toolbar_Top (V) + P (88);
                  procedure Field (Value : String) is
                  begin
                     if Value /= "" and then Y <= V.Height - P (40) then
                        Label (Value, P (12), Y, Sidebar (V) - P (6));
                        Describe (Role_Static_Text, Value, 0, Y - P (20), Sidebar (V), P (28));
                        Y := Y + P (28);
                     end if;
                  end Field;
               begin
                  Field (Text ("information"));
                  declare
                     package M renames Books.Metadata;
                     Info : M.Book_Metadata renames S.Pub.Info;
                     Locale : constant String := Locale_Code;
                     --  Value in words, on as many lines as it needs, at most
                     --  Most.
                     procedure Paragraph (Value : String; Most : Positive) is
                        Room : constant Float := Float (Sidebar (V) - P (18));
                        Line_Start : Positive := Value'First;
                        Last_Break : Natural := 0;  --  The last space of the line, 0 for none.
                        Lines : Natural := 0;
                        I : Positive := Value'First;
                        procedure Emit (Stop : Natural) is
                           More : constant Boolean := Lines + 1 = Most and then Stop < Value'Last;
                        begin
                           Label (Value (Line_Start .. Stop) & (if More then " ..." else ""), P (12), Y,
                                  Sidebar (V) - P (6));
                           Y := Y + P (22);
                           Lines := Lines + 1;
                        end Emit;
                     begin
                        if Value = "" then
                           return;
                        end if;
                        Describe (Role_Static_Text, Value, 0, Y - P (20), Sidebar (V), P (28));
                        while Lines < Most and then Y <= V.Height - P (40) loop
                           if I > Value'Last or else Value (I) = ' ' then
                              --  A word ends before I.
                              if Last_Break > Line_Start and then Measure (Value (Line_Start .. I - 1)) > Room then
                                 Emit (Last_Break - 1);
                                 Line_Start := Last_Break + 1;
                                 Last_Break := 0;
                              elsif I > Value'Last then
                                 Emit (Value'Last);
                                 exit;
                              else
                                 Last_Break := I;
                                 I := I + 1;
                              end if;
                           else
                              I := I + 1;
                           end if;
                        end loop;
                        Y := Y + P (6);
                     end Paragraph;
                     procedure Name (Who : M.Person) is
                        Shown : constant String := M.In_Language (Who.Name, Who.Scripts, Locale);
                        Role : constant String := To_String (Who.Role);
                     begin
                        if Role in "edt" | "trl" | "ill" | "nrt" | "aui" | "aft" | "pht" then
                           Field (Text ("role." & Role, "name", Shown));
                        else
                           Field (Shown);
                        end if;
                     end Name;
                     function Joined (List : M.Texts.Vector) return String is
                        Result : Unbounded_String;
                     begin
                        for Item of List loop
                           if Length (Result) > 0 then
                              Append (Result, ", ");
                           end if;
                           Append (Result, Item);
                        end loop;
                        return To_String (Result);
                     end Joined;
                     Date : constant String := To_String (Info.Date);
                  begin
                     Field (M.In_Language (S.Pub.Title, Info.Title_Scripts, Locale));
                     Field (To_String (Info.Subtitle));
                     if Length (Info.Series) > 0 then
                        Field (if Length (Info.Series_Position) > 0
                               then Text ("metadata.series", "name", To_String (Info.Series),
                                          "number", To_String (Info.Series_Position))
                               else To_String (Info.Series));
                     end if;
                     if Info.Creators.Is_Empty then
                        Field (To_String (S.Pub.Creator));
                     end if;
                     for Who of Info.Creators loop
                        Name (Who);
                     end loop;
                     for Who of Info.Contributors loop
                        Name (Who);
                     end loop;
                     Field (To_String (Info.Publisher));
                     --  The date's day, without the time of day.
                     Field (Date (Date'First .. Natural'Min (Date'Last, Date'First + 9)));
                     if Length (Info.ISBN) > 0 then
                        Field ("ISBN " & To_String (Info.ISBN));
                     end if;
                     Field (if Info.Languages.Is_Empty then To_String (S.Pub.Language) else Joined (Info.Languages));
                     Field (Joined (Info.Subjects));
                     Paragraph (To_String (Info.Description), 8);
                     Paragraph (To_String (Info.Accessibility_Summary), 4);
                     Field (To_String (Info.Rights));
                  end;
                  Field ("EPUB " & To_String (S.Pub.Version));
                  if S.Pub.Alternatives > 0 then
                     Field (Text ("rendition") & S.Pub.Rendition'Image & " /"
                            & Natural'Image (S.Pub.Alternatives + 1));
                  end if;
                  Field (To_String (S.Pub.Identifier));
                  Field (To_String (S.Doc.Path));
                  Field (Text ("chapter") & S.Doc.Occurrence'Image & " /" & S.Pub.Spine.Last_Index'Image);
                  --  Reading statistics: this book's, then the reader's.
                  declare
                     Today : constant Statistics.Day := Statistics.Day_Of (Ada.Calendar.Clock);
                     Book : constant Statistics.Book_Record := Statistics.Book (V.Stats, Storage.Key (S.Pub.ID));
                     function Count (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
                     function Spent (Seconds : Natural) return String is
                       (if Seconds < 60 then Text ("time.minutes", "minutes", "0") else Duration_Text (Seconds / 60));
                     procedure Line (Key : String; Seconds : Natural) is
                     begin
                        Field (Text (Key, "time", Spent (Seconds)));
                     end Line;
                  begin
                     Y := Y + P (14);
                     Field (Text ("stats"));
                     Line ("stats.book", Book.Seconds);
                     if Book.Finished /= Statistics.No_Day then
                        Field (Text ("stats.finished", "date", Statistics.Image (Book.Finished)));
                     end if;
                     Line ("stats.today", Statistics.Between (V.Stats, Today, Today));
                     Line ("stats.week", Statistics.Between (V.Stats, Today - 6, Today));
                     Line ("stats.month", Statistics.Between (V.Stats, Today - 29, Today));
                     Line ("stats.year", Statistics.Between (V.Stats, Statistics.Year_Start (Today), Today));
                     Line ("stats.total", Statistics.Total (V.Stats));
                     Field (Text ("stats.streak", "count", Count (Statistics.Streak (V.Stats, Today))));
                     Field (Text ("stats.done", "year",
                                  Count (Statistics.Finished_Between (V.Stats, Statistics.Year_Start (Today), Today)),
                                  "total", Count (Statistics.Finished_Between (V.Stats, 0, Today))));
                     --  The last 30 days as bars, the tallest the day read most.
                     declare
                        Most, Most_Day, Days_Read : Natural := 0;
                        Left : constant Natural := P (12);
                        Wide : constant Natural := Natural'Max (1, (Sidebar (V) - P (24)) / 30);
                        Tall : constant Natural := P (48);
                     begin
                        for D in Today - 29 .. Today loop
                           if D >= 0 and then Statistics.Between (V.Stats, D, D) > 0 then
                              Days_Read := Days_Read + 1;
                              if Statistics.Between (V.Stats, D, D) > Most then
                                 Most := Statistics.Between (V.Stats, D, D);
                                 Most_Day := D;
                              end if;
                           end if;
                        end loop;
                        Y := Y + P (14);
                        Field (Text ("stats.history"));
                        if Y + Tall <= V.Height - P (40) then
                           Box (Left, Y - P (14) + Tall, 30 * Wide, 1, Border_Color);
                           for D in Today - 29 .. Today loop
                              if D >= 0 and then Most > 0 and then Statistics.Between (V.Stats, D, D) > 0 then
                                 declare
                                    H : constant Positive := Natural'Max
                                      (1, Natural (Long_Long_Integer (Tall) * Long_Long_Integer
                                         (Statistics.Between (V.Stats, D, D)) / Long_Long_Integer (Most)));
                                 begin
                                    Box (Left + (D - Today + 29) * Wide, Y - P (14) + Tall - H,
                                         Natural'Max (1, Wide - 1), H, Muted_Text_Color);
                                 end;
                              end if;
                           end loop;
                           Describe (Role_Static_Text,
                                     (if Most = 0 then Text ("stats.history_none")
                                      else Text ("stats.history_summary", "days", Count (Days_Read), "time",
                                                 Spent (Most)) & " " & Statistics.Image (Most_Day)),
                                     Left, Y - P (14), 30 * Wide, Tall);
                           Y := Y + Tall + P (8);
                        end if;
                     end;
                     --  The months read, the latest first, at most twelve.
                     declare
                        Shown : Natural := 0;
                        D : Integer := Today;
                     begin
                        while D >= Natural'Max (0, Today - 399) and then Shown < 12 loop
                           declare
                              Month : constant String := Statistics.Image (D) (1 .. 7);
                              First : Integer := D;
                              Sum : Natural := 0;
                           begin
                              while First - 1 >= 0 and then Statistics.Image (First - 1) (1 .. 7) = Month loop
                                 First := First - 1;
                              end loop;
                              Sum := Statistics.Between (V.Stats, First, D);
                              if Sum > 0 then
                                 if Shown = 0 then
                                    Field (Text ("stats.months"));
                                 end if;
                                 Field (Text ("stats.month_line", "month", Month, "time", Spent (Sum)));
                                 Shown := Shown + 1;
                              end if;
                              D := First - 1;
                           end;
                        end loop;
                     end;
                  end;
               end;
            elsif V.Panel and then V.Words then
               --  The words looked up, newest first: the word and its sentence.
               Box (0, Toolbar_Top (V) + P (58), Sidebar (V), V.Height - P (96) - Toolbar_Top (V), Pane_Color);
               Label (Text ("words") & " (" & Ada.Strings.Fixed.Trim (V.Vocab.Words.Last_Index'Image, Ada.Strings.Left)
                      & ")", P (12), Toolbar_Top (V) + P (88), Sidebar (V));
               declare
                  Y : Natural := Toolbar_Top (V) + P (122);
                  Last : constant Natural := V.Vocab.Words.Last_Index;
               begin
                  if Last = 0 then
                     Label (Text ("words.none"), P (12), Y, Sidebar (V) - P (6));
                  end if;
                  for I in First_Row (V) .. Last loop
                     exit when Y > V.Height - P (40);
                     if I = V.Selected then
                        Box (0, Y - P (20), Sidebar (V), P (28), Selection_Color);
                     end if;
                     declare
                        W : Vocabulary.Word_Entry renames V.Vocab.Words (Last - I + 1);
                        Caption : constant String :=
                          To_String (W.Word) & (if Length (W.Context) > 0 then "  " & To_String (W.Context) else "");
                     begin
                        Describe (Role_Button, Caption, 0, Y - P (20), Sidebar (V), P (28), Selected => I = V.Selected);
                        Label (Caption, P (12), Y, Sidebar (V) - P (6));
                     end;
                     Y := Y + P (28);
                  end loop;
               end;
            elsif V.Panel and then V.Notes then
               Box (0, Toolbar_Top (V) + P (58), Sidebar (V), V.Height - P (96) - Toolbar_Top (V), Pane_Color);
               declare
                  Filter : constant String :=
                    To_String (if V.Input = Filter_Notes then V.Buffer else V.Note_Filter);
               begin
                  Label (Text ("marks") & (if Filter = "" then "" else "  " & Character'Val (16#E2#)
                         & Character'Val (16#80#) & Character'Val (16#9C#) & Filter & Character'Val (16#E2#)
                         & Character'Val (16#80#) & Character'Val (16#9D#)), P (12), Toolbar_Top (V) + P (88),
                         Sidebar (V));
               end;
               declare
                  Y : Natural := Toolbar_Top (V) + P (122);
               begin
                  for I in First_Row (V) .. S.Marks.Last_Index loop
                     exit when Y > V.Height - P (40);
                     if Note_Shown (V, S.all, I) then
                        if I = V.Selected then
                           Box (0, Y - P (20), Sidebar (V), P (28), Selection_Color);
                        end if;
                        declare
                           M : Reader.Annotation renames S.Marks (I);
                           Caption : constant String :=
                             (if M.Resolved then "" else "? ") & M.First.Spine'Image & "  "
                             & (if M.Note /= "" then To_String (M.Note) elsif M.Is_Bookmark then Text ("bookmark")
                                else To_String (M.Quote));
                        begin
                           Describe (Role_Button, Caption, 0, Y - P (20), Sidebar (V), P (28),
                                     Selected => I = V.Selected);
                           Label (Caption, P (12), Y, Sidebar (V) - P (6));
                        end;
                        Y := Y + P (28);
                     end if;
                  end loop;
               end;
            elsif V.Panel then
               Box (0, Toolbar_Top (V) + P (58), Sidebar (V), V.Height - P (96) - Toolbar_Top (V), Pane_Color);
               Label (Text (case V.Section is
                         when Navigation.Contents => "contents",
                         when Navigation.Landmarks => "landmarks",
                         when Navigation.Pages => "pages"), P (12), Toolbar_Top (V) + P (88), Sidebar (V));
               declare
                  List : Navigation.Links.Vector renames S.Guide.Lists (V.Section);
                  Y : Natural := Toolbar_Top (V) + P (122);
               begin
                  for I in First_Row (V) .. List.Last_Index loop
                     exit when Y > V.Height - P (40);
                     if I = V.Selected then
                        Box (0, Y - P (20), Sidebar (V), P (28), Selection_Color);
                     end if;
                     Describe (Role_Button, To_String (List (I).Label), 0, Y - P (20), Sidebar (V), P (28),
                               Selected => I = V.Selected);
                     Label (To_String (List (I).Label), (if List (I).Parent > 0 then P (25) else P (12)), Y,
                            Sidebar (V) - P (6));
                     Y := Y + P (28);
                  end loop;
               end;
            end if;
            if Sliding (V, S.all) then
               --  A page turn sliding: forward, the new page slides in over
               --  the old one from the side the book reads towards; back,
               --  the old page slides away and shows the new one under it.
               declare
                  Cover : constant Boolean := V.Turn_Forward xor S.Pub.RTL;
                  E : constant Float := Eased (V.Turn_Progress);
                  Span : constant Natural := V.Width - Sidebar (V);
                  Shift : constant Natural :=
                    Natural'Min (Span, Natural (Float (Span) * (if Cover then 1.0 - E else E)));
                  --  The pages shown at Number of this chapter, or Old, the
                  --  page turned from, in its own chapter.
                  --  Chapter I, a fixed page, on Side, from wherever the
                  --  session keeps it.
                  procedure Held (Side : Boolean; I : Natural; Moved : Natural) is
                     function Fits (P : Reader.Part) return Boolean is
                       (Natural (P.Doc.Occurrence) = I and then not P.Flow.Rows.Is_Empty
                        and then Styles."=" (P.Options, S.Options));
                  begin
                     if I = 0 then
                        null;
                     elsif I = Natural (S.Doc.Occurrence) then
                        Page (Side, S.Doc, S.Flow, S.Page, Shift => Moved);
                     elsif Fits (S.Ahead) then
                        Page (Side, S.Ahead.Doc, S.Ahead.Flow, 1, Own => False, Shift => Moved);
                     elsif Fits (S.Behind) then
                        Page (Side, S.Behind.Doc, S.Behind.Flow, 1, Own => False, Shift => Moved);
                     elsif Fits (S.Farther) then
                        Page (Side, S.Farther.Doc, S.Farther.Flow, 1, Own => False, Shift => Moved);
                     end if;
                  end Held;
                  procedure Fixed_Spread (Index : Natural; Moved : Natural) is
                     Pair : constant Reader.Spread_Pages := Reader.Spread_Of (S.all, Index, Landscape (V));
                  begin
                     Held (False, Pair.First, Moved);
                     Held (True, Pair.Second, Moved);
                  end Fixed_Spread;
                  procedure Spread (Number : Positive; Moved : Natural; Old : Boolean := False) is
                     Part : constant Integer := (if Old then V.Turn_Part else 0);
                     procedure Neighbouring (P : Reader.Part) is
                     begin
                        Page (False, P.Doc, P.Flow, Number, Own => False, Shift => Moved);
                        if Two (V) and then Number < P.Flow.Pages then
                           Page (True, P.Doc, P.Flow, Number + 1, Own => False, Shift => Moved);
                        end if;
                     end Neighbouring;
                  begin
                     if V.Turn_Spread then
                        Fixed_Spread ((if Old then V.Turn_From else Natural (S.Doc.Occurrence)), Moved);
                     elsif Part = 0 then
                        Page (False, S.Doc, S.Flow, Number, Shift => Moved);
                        if Two (V) then
                           Page (True, S.Doc, S.Flow, Number + 1, Shift => Moved);
                        end if;
                     elsif Part < 0 then
                        Neighbouring (S.Behind);
                     elsif Part = 1 then
                        Neighbouring (S.Ahead);
                     else
                        Neighbouring (S.Farther);
                     end if;
                  end Spread;
                  --  The page turned from is drawn but not described: a
                  --  screen reader finds the new page alone.
                  procedure Forget (Kept : Ada.Containers.Count_Type) is
                  begin
                     V.Access_Tree.Set_Length (Kept);
                     V.Access_Details.Set_Length (Kept);
                     V.Access_Spans.Set_Length (Kept);
                  end Forget;
                  Kept : Ada.Containers.Count_Type := V.Access_Tree.Length;
               begin
                  Spread ((if Cover then V.Turn_From else S.Page), 0, Old => Cover);
                  if Cover then
                     Forget (Kept);
                  end if;
                  Kept := V.Access_Tree.Length;
                  Box (Sidebar (V) + Shift, Top (V), Span - Shift, Height (V) + Px (V, 20), Main_Color);
                  Box (Sidebar (V) + Shift, Top (V), Integer'Max (1, Px (V, 1)), Height (V) + Px (V, 20),
                       Border_Color);
                  Spread ((if Cover then S.Page else V.Turn_From), Shift, Old => not Cover);
                  if not Cover then
                     Forget (Kept);
                  end if;
               end;
            elsif V.Display = Continuous and then V.Glide /= 0 then
               --  A move gliding: the text where it is shown now, between
               --  the chapter's start and its end.
               declare
                  H : constant Long_Long_Integer := Long_Long_Integer (Height (V));
                  Last : constant Long_Long_Integer := Long_Long_Integer (S.Flow.Pages - 1) * H
                    + (if Reader.Ready (S.all, True) then H - 1 else 0);
                  Shown : constant Long_Long_Integer := Long_Long_Integer'Max (0, Long_Long_Integer'Min
                    (Last, Long_Long_Integer (S.Page - 1) * H + Long_Long_Integer (V.Scroll)
                     + Long_Long_Integer (Glide_Offset (V))));
                  Number : constant Positive := Positive (Shown / H + 1);
                  Saved : constant Integer := V.Scroll;
               begin
                  V.Scroll := Integer (Shown mod H);
                  Page (False, S.Doc, S.Flow, Number);
                  if V.Scroll > 0 and then Number < S.Flow.Pages then
                     Page (True, S.Doc, S.Flow, Number + 1);
                  elsif V.Scroll > 0 and then Reader.Ready (S.all, True) then
                     Page (True, S.Ahead.Doc, S.Ahead.Flow, 1, Own => False);
                  end if;
                  V.Scroll := Saved;
               end;
            elsif Two (V) and then Reader.In_Spreads (S.all, Natural (S.Doc.Occurrence), Landscape (V)) then
               --  A spread of fixed pages: this page alone on the side read
               --  second, or this page and the next facing it.
               declare
                  Index : constant Natural := Natural (S.Doc.Occurrence);
                  Pair : constant Reader.Spread_Pages := Reader.Spread_Of (S.all, Index, Landscape (V));
               begin
                  if Pair.Second = Index then
                     Page (True, S.Doc, S.Flow, S.Page);
                     if Pair.First /= 0 and then Reader.Ready (S.all, False) then
                        Page (False, S.Behind.Doc, S.Behind.Flow, 1, Own => False);
                     end if;
                  else
                     Page (False, S.Doc, S.Flow, S.Page);
                     if Pair.Second /= 0 and then Reader.Ready (S.all, True) then
                        Page (True, S.Ahead.Doc, S.Ahead.Flow, 1, Own => False);
                     end if;
                  end if;
               end;
            else
               Page (False, S.Doc, S.Flow, S.Page);
            end if;
            if (Two (V) and then Reader.In_Spreads (S.all, Natural (S.Doc.Occurrence), Landscape (V)))
              or else Sliding (V, S.all) or else (V.Display = Continuous and then V.Glide /= 0)
            then
               null;
            elsif V.Display = Continuous and then V.Scroll > 0 and then S.Page = S.Flow.Pages
              and then Reader.Ready (S.all, True)
            then
               --  The next chapter runs on below the last page.
               Page (True, S.Ahead.Doc, S.Ahead.Flow, 1, Own => False);
            elsif Two (V) or else (V.Display = Continuous and then V.Scroll > 0) then
               Page (True, S.Doc, S.Flow, S.Page + 1);
            end if;
            if V.Print_Page > 0 then
               Label (Text ("print.progress") & V.Print_Page'Image, P (20), V.Height - P (44), V.Width);
            elsif V.Print_Sent then
               Label (Text ("print.sent"), P (20), V.Height - P (44), V.Width);
            elsif S.Pending not in Reader.Idle | Reader.Look_Around then
               Label (Text ("working"), P (20), V.Height - P (44), V.Width);
            elsif S.Notice /= OK then
               Label (Text (Key (S.Notice)), P (20), V.Height - P (44), V.Width, Error_Text_Color);
            elsif S.Wrapped then
               Label (Text ("wrapped"), P (20), V.Height - P (44), V.Width);
            elsif S.Flow.Items.Is_Empty then
               Label (Text ("empty"), Left (V), P (130), V.Width);
            end if;
            --  A page or chapter turned: the screen reader hears where to.
            --  Keyed by chapter and page: page totals arriving are no turn.
            declare
               Turned : constant String := S.Doc.Occurrence'Image & S.Page'Image;
            begin
               if Turned /= To_String (V.Spoken) then
                  if Length (V.Spoken) > 0 then
                     V.Announcement := To_Unbounded_String (Position_Of (S.all));
                  end if;
                  V.Spoken := To_Unbounded_String (Turned);
               end if;
            end;
            if V.Input = Reading and then Length (V.Note) > 0 then
               Keep (Sidebar (V), V.Width);
               Note_Box;
               Kept;
            elsif V.Input = Reading and then Lookups."/=" (V.Lookup.Status, Lookups.Idle) then
               Keep (Sidebar (V), V.Width);
               Lookup_Box;
               Kept;
            end if;
         end if;
      end if;
      if V.Preferences.Recovered and then not V.Save_Failed then
         Label (Text ("recovered"), P (12), V.Height - P (46), V.Width);
      elsif V.Save_Failed then
         Label (Text ("error.save"), P (12), V.Height - P (46), V.Width, Error_Text_Color);
      elsif V.Overflow then
         Label (Text ("error.limit"), P (12), V.Height - P (46), V.Width, Error_Text_Color);
      end if;
      --  The tooltip of the tool the pointer rests on, over everything,
      --  under its button and inside the window.
      declare
         Under : Tool;
      begin
         if V.Show_Tip and then not V.Pointer_Down and then Hovered (V, Under) then
            declare
               Tip : constant String := Tool_Tip (Under);
               Tip_W : constant Integer := Integer'Min (V.Width, Integer (Measure (Tip, 13.0)) + P (16));
               Tip_X : constant Integer :=
                 Integer'Max (0, Integer'Min (Tool_X (V, Under) + (Tool_Width (V) - Tip_W) / 2, V.Width - Tip_W));
               Tip_Y : constant Integer := Toolbar_Top (V) + P (54);
            begin
               Over := True;
               Box (Tip_X, Tip_Y, Tip_W, P (26), Pane_Color);
               Outline (Tip_X, Tip_Y, Tip_W, P (26), Border_Color);
               Label (Tip, Tip_X + P (8), Tip_Y + P (18), Tip_X + Tip_W - P (4), Size => 13.0);
               Over := False;
            end;
         elsif V.Rested and then not V.Pointer_Down and then V.Tab_Drag = 0
           and then Tab_Hit_At (V, V.Hover_X, V.Hover_Y).Part /= No_Part
         then
            --  A tab's whole path, or what its close button or a button
            --  of the bar does, under it.
            declare
               Hit : constant Tab_Hit := Tab_Hit_At (V, V.Hover_X, V.Hover_Y);
               Strip : constant Tab_Strip := Strip_Of (V);
               Place : constant Tab_Place := (if Hit.Tab > 0 then Place_Of (Strip, Hit.Tab) else (others => <>));
               Tip : constant String :=
                 (case Hit.Part is
                     when Tab_Name => (if Length (V.Tab_Paths (Hit.Tab)) > 0 then To_String (V.Tab_Paths (Hit.Tab))
                                       else To_String (V.Tab_Names (Hit.Tab))),
                     when Tab_Close => Text ("tabs.close"),
                     when New_Tab => Text ("tabs.new"),
                     when Earlier_Tabs => Text ("tabs.earlier"),
                     when Later_Tabs | No_Part => Text ("tabs.later"));
               From : constant Natural :=
                 (case Hit.Part is
                     when Tab_Name => Place.X, when Tab_Close => Place.Close_X, when New_Tab => Strip.New_X,
                     when Later_Tabs => Strip.Later_X, when others => 0);
               Wide : constant Natural :=
                 (case Hit.Part is
                     when Tab_Name => Place.Width, when Tab_Close => Place.Close_Width,
                     when others => Strip.Button_W);
               Tip_W : constant Integer := Integer'Min (V.Width, Integer (Measure (Tip, 13.0)) + P (16));
               Tip_X : constant Integer := Integer'Max (0, Integer'Min (From + (Wide - Tip_W) / 2, V.Width - Tip_W));
               Tip_Y : constant Integer := Tab_Bar (V) + P (2);
            begin
               Over := True;
               Box (Tip_X, Tip_Y, Tip_W, P (26), Pane_Color);
               Outline (Tip_X, Tip_Y, Tip_W, P (26), Border_Color);
               Label (Tip, Tip_X + P (8), Tip_Y + P (18), Tip_X + Tip_W - P (4), Size => 13.0);
               Over := False;
            end;
         end if;
      end;
      --  The text's right-click menu, over everything, drawn with Guikit's
      --  menu panel and rows as Files draws its context menu.
      if V.Input = Context_Menu and then (Shown (S) or else V.Menu_Tab > 0) then
         declare
            MX, MY, MW, MH : Natural;
            Rects : Rectangle_Command_Vectors.Vector;
            Texts : Text_Command_Vectors.Vector;
            Row_Y : Natural;
            Pad : constant Natural := P (4);
            Under : constant Natural := Context_Row_At (V, V.Hover_X, V.Hover_Y);
         begin
            Context_Region (V, MX, MY, MW, MH);
            Guikit.Widgets.Draw_Drop_Shadow (Rects, V.Width, V.Height, MX, MY, MW, MH, P (20));
            Guikit.Widgets.Draw_Menu_Panel (Rects, V.Width, V.Height, MX, MY, MW, MH);
            Describe (Role_List, Text (if V.Menu_Tab > 0 then "tabs.list" else "context.title"), MX, MY, MW, MH);
            Row_Y := MY + Pad;
            for Row in Menu_Items (V)'Range loop
               declare
                  Item : constant Settings.Action := Menu_Items (V) (Row);
                  Divider : constant Boolean := Settings."=" (Item, Settings.Unassigned);
                  Tall : constant Positive := Context_Height (V, Row);
                  Whole : constant String := (if Divider then "" else Text ("menu." & Item'Image));
                  Cut : constant Natural := Ada.Strings.Fixed.Index (Whole, "    ");
                  Name : constant String := (if Cut = 0 then Whole else Whole (Whole'First .. Cut - 1));
                  Keys : constant String :=
                    (if Cut = 0 then "" else Ada.Strings.Fixed.Trim (Whole (Cut .. Whole'Last), Ada.Strings.Both));
                  Enabled : constant Boolean := Menu_Enabled (V, S, Row);
                  Keys_W : constant Natural := Natural (Measure (Keys)) + P (8);
                  Row_W : constant Natural := MW - 2 * Pad;
               begin
                  Guikit.Widgets.Draw_Menu_Row
                    (Rectangles => Rects, Text => Texts, Clip_Width => V.Width, Clip_Height => V.Height,
                     Row_X => MX + Pad, Row_Y => Row_Y, Row_Width => Row_W, Row_Height => Tall,
                     Is_Separator => Divider, Separator_X => MX + 2 * Pad, Separator_Y => Row_Y + Tall / 2,
                     Separator_Width => MW - 4 * Pad,
                     Highlight => not Divider and then (Row = V.Menu_Row or else (Enabled and then Under = Row)),
                     Label_X => MX + Pad + P (8), Label_Y => Row_Y + (Tall - P (20)) / 2,
                     Label_Width => Natural'Max (1, Row_W - P (16) - Keys_W), Label_Height => P (20),
                     Label_Text => To_Unbounded_String (Name), Label_Truncated => False,
                     Shortcut_X => MX + Pad + Row_W - P (8) - Keys_W, Shortcut_Width => Keys_W,
                     Shortcut_Text => To_Unbounded_String (Keys),
                     Pressed => Enabled and then Under = Row and then V.Pointer_Down, Enabled => Enabled);
                  if not Divider then
                     Describe (Role_Button, Name, MX + Pad, Row_Y, Row_W, Tall, Selected => Row = V.Menu_Row,
                               Enabled => Enabled, Description => Keys);
                  end if;
                  Row_Y := Row_Y + Tall;
               end;
            end loop;
            Over := True;
            for R of Rects loop
               Box (R.X, R.Y, R.Width, R.Height, R.Color);
            end loop;
            for T of Texts loop
               declare
                  Value : constant String := To_String (T.Text);
                  Wide : constant Integer := Integer (Measure (Value));
                  Left : constant Integer := (if T.Align_End then T.X + T.Width - Wide else T.X);
               begin
                  Label (Value, Left, T.Y + T.Height / 2 + P (5), T.X + T.Width, T.Color);
               end;
            end loop;
            Over := False;
         end;
      end if;
      --  A search chip's tooltip: its option and the key that turns it
      --  over while a search is typed.
      declare
         Chip : constant Natural := Search_Chip_At (V, V.Hover_X, V.Hover_Y);
         CX, CW : Natural;
      begin
         if Chip > 0 and then V.Rested and then not V.Pointer_Down and then Shown (S) then
            Search_Chip (V, Chip, CX, CW);
            declare
               Tip : constant String := Chip_Tip (Chip);
               Tip_W : constant Integer := Integer'Min (V.Width, Integer (Measure (Tip, 13.0)) + P (16));
               Tip_X : constant Integer := Integer'Max (0, Integer'Min (CX + (CW - Tip_W) / 2, V.Width - Tip_W));
               Tip_Y : constant Integer := P (54);
            begin
               Over := True;
               Box (Tip_X, Tip_Y, Tip_W, P (26), Pane_Color);
               Outline (Tip_X, Tip_Y, Tip_W, P (26), Border_Color);
               Label (Tip, Tip_X + P (8), Tip_Y + P (18), Tip_X + Tip_W - P (4), Size => 13.0);
               Over := False;
            end;
         end if;
      end;
      V.Version := V.Version mod (Natural'Last - 1) + 1;
      Run.Status := Text_Render_Success;
      Run.Atlas_Width := Font.Atlas_Width;
      Run.Atlas_Height := Font.Atlas_Height;
      Run.Atlas_Bytes := Run.Atlas_Width * Run.Atlas_Height;
      Run.Atlas_Pixels := Font.Atlas_Pixels.all'Address;
      if Used_Embedded then
         Combine;
      else
         V.Combined.Clear;
         Budgets.Release (V.Combined_Charge);
      end if;
      Run.Atlas_Dirty := True;
      Run.Atlas_Version := V.Version;
      if V.Mirrored then
         Mirror_Frame;
      end if;
      Batch := Guikit.Vulkan.Build_Submission
        (Background, Shapes, Icons,
         Overlay,
         (Width => V.Width, Height => V.Height, Main_Width => Width (V), Main_Height => Height (V), others => <>),
         V.Theme, Run, Images);
   end Draw_Once;

   procedure Viewer_Area (V : View; X, Y : out Integer; W, H : out Natural) is
   begin
      X := 0;
      Y := Toolbar_Top (V) + Px (V, 58);
      W := V.Width;
      H := Natural'Max (1, V.Height - Y - Px (V, 38));
   end Viewer_Area;

   procedure Draw
     (S : access Reader.Session; V : in out View; Font : in out Textrender.Renderer;
      Batch : out Guikit.Vulkan.Submission_Batch)
   is
      Generation : constant Natural := Font.Atlas_Generation;
   begin
      --  The words left from the page shown, for the time left.
      if S /= null and then not S.Loading and then S.Status = OK then
         Reader.Update_Pace (S.all);
      end if;
      --  Mirrored in a right-to-left language, as Files' window is; Guikit's
      --  text fields then place their carets for it.
      V.Mirrored := Books.Localization.Right_To_Left;
      Guikit.Mirroring.Set_Mirrored_Layout (V.Mirrored);
      Draw_Once (S, V, Font, Batch);
      --  The atlas was emptied while the frame took its glyphs, so those
      --  taken before point at pixels since packed over. Drawing again takes
      --  them from the refilled atlas, where a frame's glyphs fit unless they
      --  alone fill it; then the last of them are drawn right.
      if Font.Atlas_Generation /= Generation then
         Draw_Once (S, V, Font, Batch);
      end if;
   end Draw;
end Books.Rendering;
