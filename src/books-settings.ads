with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;
with Books.Files;
with Books.Localization;
with Books.Pace;
with Books.Styles;
with Guikit.Draw;

package Books.Settings is
   type Action is (Unassigned, Open_Book, Recent_Books, Close_Tab, Next_Tab, Close_Other_Tabs, Close_Tabs_Right,
                   Tab_To_Window, Reopen_Tab, Export_JSON, Export_MD, Import_Marks, Print,
                   Copy_Text, Copy_Formatted, Copy_Quote, Quote_Card, Select_All, Find, Previous_Hit, Next_Hit,
                   Bookmark,
                   Highlight, Add_Note,
                   Annotations,
                   Contents, Information, Words, Catalogs, Previous_Chapter, Next_Chapter, Go_Page, Back, Forward,
                   Enlarge, Reduce,
                   Reset_Size, Styles, Defaults, Layout, Colors, Typeset, View_Picture, Look_Up, Read_Aloud, Skip_Part,
                   Play_Video, Subtitles, Descriptions,
                   Focus,
                   Fullscreen,
                   Locale,
                   Reset_Book, Quit);
   subtype Menu_Item is Action range Open_Book .. Quit;
   type Shortcuts is array (1 .. 9) of Action;
   package Paths is new Ada.Containers.Indefinite_Vectors (Positive, String);
   --  How the window is colored: as the host's light or dark appearance,
   --  or one chosen here. Sepia is drawn as the light theme in warmer colors.
   type Appearance is (System_Look, Light_Look, Sepia_Look, Dark_Look, Contrast_Look);
   --  How a page turns: sliding unless the system asks for less motion, or
   --  always sliding, or at once.
   type Page_Turn is (System_Turn, Slide_Turn, Instant_Turn);
   function Slides (Turn : Page_Turn; Reduced_Motion : Boolean) return Boolean is
     (case Turn is
         when System_Turn => not Reduced_Motion,
         when Slide_Turn => True,
         when Instant_Turn => False);
   --  The theme Look draws with: Dark_Host says the host's appearance is dark.
   function Theme_For (Look : Appearance; Dark_Host : Boolean) return Guikit.Draw.Theme_Kind is
     (case Look is
         when System_Look => (if Dark_Host then Guikit.Draw.Theme_Dark else Guikit.Draw.Theme_Light),
         when Light_Look | Sepia_Look => Guikit.Draw.Theme_Light,
         when Dark_Look => Guikit.Draw.Theme_Dark,
         when Contrast_Look => Guikit.Draw.Theme_High_Contrast);
   type Config is record
      Width : Positive range 320 .. 16384 := 1024;
      Height : Positive range 240 .. 16384 := 768;
      Look : Appearance := System_Look;
      --  The reading font, and line spacing, paragraph spacing, alignment
      --  and hyphenation in place of the book's (Styles.Preferences).
      Font : Books.Styles.Reader_Font;
      Spacing : Books.Styles.Line_Spacing := Books.Styles.Book_Line_Spacing;
      Paragraphs : Books.Styles.Paragraph_Spacing := Books.Styles.Book_Paragraph_Spacing;
      Align : Books.Styles.Text_Alignment := Books.Styles.Book_Alignment;
      Hyphenate : Books.Styles.Hyphenation_Choice := Books.Styles.Book_Hyphenation;
      Turns : Page_Turn := System_Turn;
      --  A narrated book's narration: its speed (50 to 200 % of the
      --  recording's, at its own pitch) and volume (0 to 100 %).
      Narration_Speed : Positive range 50 .. 200 := 100;
      --  Read-aloud by the system's voice: its speed, 50 to 200 % of the voice's own.
      Voice_Speed : Positive range 50 .. 200 := 100;
      Narration_Volume : Natural range 0 .. 100 := 100;
      --  The skippable structures of a narration not heard: page numbers,
      --  notes, sidebars, and tables and lists (Books.Overlays.Skippable).
      Skip_Pages, Skip_Notes, Skip_Sidebars, Skip_Tables : Boolean := False;
      --  Words per minute, learned from page turns, for the time left.
      Reading_Speed : Books.Pace.Speed := Books.Pace.Default_Speed;
      Mode : Natural range 0 .. 2 := 0;
      Margin : Natural range 8 .. 140 := 36;
      Column : Positive range 320 .. 1400 := 820;
      Base_Size : Positive range 8 .. 72 := 18;
      Publisher : Boolean := True;
      Locale : Localization.Language := Localization.Automatic;
      Bindings : Shortcuts := [others => Unassigned];
      Recovered : Boolean := False;
      Recent : Paths.Vector;
      --  The OPDS catalogues the reader added, by address, at most
      --  Max_Catalogs, in the order added.
      Catalogs : Paths.Vector;
      Writable : Boolean := True;
      --  The file's text as this Books last read or wrote it: what another
      --  Books changed since is told from it.
      Kept : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   Max_Catalogs : constant := 50;
   procedure Remember (Value : in out Config; Path : String);
   function Load (Store : Files.Owner; Value : out Config) return Boolean;
   --  Write Value, as Files saves its settings: what another Books saved
   --  since this one last read or wrote the file is taken in first, each
   --  setting this one has not changed since then taking the other's value,
   --  and the recent books merged (those this one opened first, then the
   --  other's, without those this one forgot). Value is what was written.
   function Save (Store : Files.Owner; Value : in out Config) return Boolean;
   --  Base, Mine, Theirs merged so: each setting Mine changed from Base
   --  keeps Mine's value, the others take Theirs'; the recent books those
   --  Mine opened since Base first, then Theirs' without them and without
   --  those Mine forgot.
   function Merged (Base, Mine, Theirs : Config) return Config;
   --  The text Save writes for Value: two settings alike give the same.
   function Encode (Value : Config) return String;
end Books.Settings;
