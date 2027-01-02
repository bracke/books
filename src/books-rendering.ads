with Guikit.Bidi;
with Guikit.Command_Palette;
with Guikit.Settings_Panel;
with Guikit.Row_Form;
with Guikit.Regexp_Builder;
with System;
with Ada.Calendar;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Budgets;
with Books.Printing;
with Books.Reader;
with Books.Search;
with Books.Embedded;
with Books.Chooser;
with Books.Documents;
with Books.Navigation;
with Books.Settings;
with Books.Statistics;
with Books.Lookups;
with Books.OPDS;
with Books.Catalogs;
with Books.Vocabulary;
with Guikit.Draw;
with Guikit.Fonts;
with Guikit.Shared_Bytes;
with Guikit.Vulkan;
with Hostkit;
with Textrender;

package Books.Rendering is
   package Row_Starts is new Ada.Containers.Vectors (Positive, Positive);
   package Mark_Lists is new Ada.Containers.Vectors (Positive, Natural);
   type Mode is (Reading, Opening, Searching, New_Note, Edit_Note, Save_JSON, Save_MD, Load_Marks, Save_Words,
                 Save_Card, Confirm_Replace,
                 Confirm_Clear, Recents, Results_List, Unsaved_Close, Unsaved_Quit, Commands, Page_Number,
                 Confirm_Web, Viewing, Settings_Form, Filter_Notes, Context_Menu, Print_Setup, Regexp_Helper,
                 Catalog, Catalog_Address, Catalog_Search, Catalog_User, Catalog_Password,
                 Catalog_Sign_In);
   package Address_Lists is new Ada.Containers.Vectors (Positive, Ada.Strings.Unbounded.Unbounded_String,
                                                        Ada.Strings.Unbounded."=");
   type Display_Mode is (Single, Spread, Continuous);
   type Tool is (Open_File, Table_Of_Contents, Prev, Next, Find_Text, Mark, Notes_List, Page_Mode, Theme,
                 Fullscreen, Menu_Button);
   type Titles is array (1 .. 32) of Ada.Strings.Unbounded.Unbounded_String;
   type View is record
      Width, Height : Positive := 1024;
      --  Framebuffer pixels per CSS pixel, from the window system
      --  (Guikit.Display_Scale): book text and images are laid out at it.
      Scale : Float range 1.0 .. 8.0 := 1.0;
      Current, Count : Natural := 0;
      Tab_Names : Titles;
      --  Each tab's whole path, its tooltip; the first tab the tab bar shows
      --  when they are too many for it, and the tab it last brought into
      --  view; while a tab is dragged, it and the tab it would take the
      --  place of (0: none).
      Tab_Paths : Titles;
      First_Tab : Positive := 1;
      Tab_Seen : Natural := 0;
      Tab_Drag, Tab_Drop : Natural := 0;
      --  While a tab of another window is dragged over this one's bar or
      --  toolbar, where it would come in (Join_Place); 0 for nowhere.
      Tab_Join : Natural := 0;
      --  The dragged tab would leave for a window of its own.
      Tab_Out : Boolean := False;
      Panel_Width : Positive range 160 .. 560 := 280;
      Info : Boolean := False;
      --  The words panel (W): the words looked up, newest first.
      Words : Boolean := False;
      --  The settings panel (Settings_Form):
      --  the installed text font families, listed when it first opens.
      Families : Guikit.Fonts.Text_Family_Vectors.Vector;
      Families_Listed : Boolean := False;
      --  A note shown over the page (Reader.Note_At), and where its link was
      --  clicked, to follow it from there.
      Note : Ada.Strings.Unbounded.Unbounded_String;
      Note_X, Note_Y : Float := 0.0;
      Note_Page : Natural := 0;
      --  The video played in place (Desktop): its element in the chapter of
      --  Video_Occurrence of the tab shown, its latest picture (RGBA, empty
      --  before the first), and whether it is paused. Video_Node 0: none.
      Video_Node, Video_Occurrence : Natural := 0;
      Video_Width, Video_Height : Natural := 0;
      Video_Pixels : Guikit.Shared_Bytes.Bytes;
      Video_Paused : Boolean := False;
      --  How far it has played and how long it is, in milliseconds (0: not
      --  known).
      Video_Position, Video_Duration : Natural := 0;
      --  Where its chapters start, in milliseconds, marked on its seek bar.
      Video_Marks : Mark_Lists.Vector;
      --  A word looked up, shown over the page while its Status is not Idle.
      Lookup : Lookups.Answer;
      --  How many lines of the note or lookup box are scrolled away, and
      --  whether more follow below what the box shows (set by Draw).
      Box_Scroll : Natural := 0;
      Box_More : Boolean := False;
      --  Where the box's lines start in its text, as far as Draw has laid
      --  them out, for the text, width and size Box_Key names: a box
      --  scrolled far down lays out only what it shows.
      Box_Key : Ada.Strings.Unbounded.Unbounded_String;
      Box_Rows : Row_Starts.Vector;
      --  The picture viewer (Viewing): Zoom times the size that fits the
      --  window, and how far the picture's middle is moved from the
      --  window's, in pixels; Live_X and Live_Y, a drag under way, added.
      Zoom : Float := 1.0;
      Pan_X, Pan_Y, Live_X, Live_Y : Float := 0.0;
      --  Drawn mirrored for a right-to-left language (set by Draw): its
      --  chrome reflected across the window, its pages moved to where the
      --  reflected layout puts them but not reflected, nor its text fields.
      --  The pointer's X is then reflected before it reaches the view
      --  (Desktop), and Locate and Face take it back for the page.
      Mirrored : Boolean := False;
      Theme : Guikit.Draw.Theme_Kind := Guikit.Draw.Theme_Light;
      Panel : Boolean := False;
      Section : Navigation.Section := Navigation.Contents;
      Selected : Positive := 1;
      Menu_Position : Settings.Menu_Item := Settings.Open_Book;
      Input : Mode := Reading;
      Picker : Chooser.Listing;
      Web_Shown : Boolean := False;
      Display : Display_Mode := Single;
      Scroll : Natural := 0;
      Margin : Natural range 8 .. 140 := 36;
      Column : Positive range 320 .. 1400 := 820;
      Focus_Mode : Boolean := False;
      Access_Tree : Guikit.Draw.Accessibility_Node_Vectors.Vector;
      --  What a screen reader reads of each node beyond its name: node N's
      --  is Access_Details (N).
      Access_Details : Guikit.Draw.Accessibility_Detail_Vectors.Vector;
      --  The chapter and page last shown, and what to announce: a page or
      --  chapter turn, or search results, spoken once the frame is published.
      Spoken, Announcement : Ada.Strings.Unbounded.Unbounded_String;
      --  Where node N's text starts in its chapter's Visible, and ends: a
      --  screen reader's caret or selection in it is taken back from them.
      Access_Spans : Documents.Spans.Vector;
      Preferences : Settings.Config;
      --  Reading statistics, shown in the information panel.
      Stats : Statistics.Log;
      --  The words looked up, in every book (Books.Vocabulary).
      Vocab : Vocabulary.Log;
      --  The OPDS catalogues browsed (Catalog): the page shown, empty for
      --  the list of catalogues, its address and those before it (for
      --  Backspace), how it is searched, and what the last request came
      --  to. Catalog_Owner names this window to Books.Catalogs.
      Catalog_Page : OPDS.Feed;
      Catalog_At : Ada.Strings.Unbounded.Unbounded_String;
      Catalog_Back : Address_Lists.Vector;
      Catalog_Template, Catalog_Description : Ada.Strings.Unbounded.Unbounded_String;
      Catalog_Status : Ada.Strings.Unbounded.Unbounded_String;
      Catalog_Failed : Boolean := False;
      --  The page asked for is to be pushed onto Catalog_Back when it comes.
      Catalog_Forward : Boolean := False;
      Catalog_Owner : Natural := 0;
      --  The login a catalogue asks for, and the user name entered for it.
      Catalog_Login : Catalogs.Login_Need;
      Catalog_User_Name : Ada.Strings.Unbounded.Unbounded_String;
      --  The prompt a Confirm_Replace answers: Save_JSON or Save_MD (the
      --  marks), Save_Words or Save_Card.
      Replacing : Mode := Save_JSON;
      --  The passage a card is drawn of, taken when Save_Card is asked.
      Card_Text : Ada.Strings.Unbounded.Unbounded_String;
      --  A page turn sliding in: Turn_From the page turned from in the same
      --  chapter (0 for none), Turn_Forward whether to a later page, and
      --  Turn_Progress from 0.0 at the turn to 1.0 when done.
      Turn_From : Natural := 0;
      --  Where the page turned from is: this chapter (0), the one before
      --  (-1, a turn forward into this one), the one after (1), or a
      --  chapter jumped from (2, the session's Farther).
      Turn_Part : Integer range -1 .. 2 := 0;
      --  Between spreads of fixed pages: Turn_From is then the chapter of
      --  the spread turned from, its pages kept in the session.
      Turn_Spread : Boolean := False;
      Turn_Forward : Boolean := True;
      Turn_Progress : Float range 0.0 .. 1.0 := 1.0;
      --  In continuous mode, a move gliding: how many pixels further down
      --  the text than where it moved to it was shown when the move came
      --  (negative: further up), closing to none as Glide_Progress goes
      --  from 0.0 to 1.0.
      Glide : Integer := 0;
      Glide_Progress : Float range 0.0 .. 1.0 := 1.0;
      Notes, Export_MD, Save_Failed : Boolean := False;
      Ink : Reader.Tint := Reader.Gold;
      Buffer : Ada.Strings.Unbounded.Unbounded_String;
      Caret, Origin : Natural := 0;
      Overflow : Boolean := False;
      Miss : Boolean := False;
      Version : Natural := 0;
      Combined : Embedded.Buffers.Holder;
      --  The display pool's charges (Budgets.Display): Combined while the
      --  view keeps it, and the image rows the last frame cut to fit.
      Combined_Charge, Frame_Charge : Budgets.Lease;
      --  The pointer over the window, in framebuffer pixels (negative: not
      --  over it), whether a button is held down, and whether the tool
      --  under it shows its tooltip: Files' toolbar states.
      Hover_X, Hover_Y : Integer := -1;
      Pointer_Down : Boolean := False;
      Show_Tip : Boolean := False;
      Full_Screen : Boolean := False;
      --  The command palette (Commands): Guikit's, as Files has it.
      Palette : Guikit.Command_Palette.Palette;
      --  The settings, Guikit's panel as Files has it (Settings_Form).
      Form : Guikit.Settings_Panel.Panel;
      --  The notes panel shows only notes and highlights holding this text
      --  (case and accents aside); typed in Filter_Notes, "" for all.
      Note_Filter : Ada.Strings.Unbounded.Unbounded_String;
      --  The text's right-click menu (Context_Menu): where it opened, and
      --  the row the keyboard highlights (0 for none).
      Menu_X, Menu_Y : Natural := 0;
      Menu_Row : Natural := 0;
      --  The tab whose menu is open (0: the text's), and whether a closed
      --  tab can be opened again.
      Menu_Tab : Natural := 0;
      Reopenable : Boolean := False;
      --  Whether the pointer has rested half a second, so the panel's
      --  tooltip shows.
      Rested : Boolean := False;
      --  The print panel (Print_Setup), Guikit's settings panel as Files
      --  draws its dialogs: the printers it offers and the system's
      --  default among them, and what it holds.
      Print_Form : Guikit.Settings_Panel.Panel;
      --  The regexp helper (Regexp_Helper), Files' dialog that builds the
      --  search's expression from blocks: its form, the draft it shows and
      --  the chapter's lines it is tried on.
      Regexp_Form : Guikit.Row_Form.Form;
      Regexp_Draft : Guikit.Regexp_Builder.Draft;
      Regexp_Samples : Guikit.Regexp_Builder.Samples;
      Printers : Hostkit.String_Vectors.Vector;
      Default_Printer : Ada.Strings.Unbounded.Unbounded_String;
      Print_Choice : Printing.Options;
      --  The page a print job is drawing, 0 for none; and whether the last
      --  job went to the printer, shown until the next key or click.
      Print_Page : Natural := 0;
      Print_Sent : Boolean := False;
   end record;
   function Left (V : View) return Natural;
   --  The catalogue browser lists the catalogues (Books' own, then those
   --  added) until one is opened; then the page's entries.
   function Catalog_Listing (V : View) return Boolean is (Ada.Strings.Unbounded.Length (V.Catalog_At) = 0);
   function Catalog_Rows (V : View) return Natural;
   --  Row I's text, as drawn and as a screen reader is told it.
   function Catalog_Caption (V : View; I : Positive) return String;
   --  The first row the browser shows, the selected one in view.
   function Catalog_First (V : View) return Positive;
   --  What the catalogue asking for a login calls itself, else its server.
   function Catalog_Realm (V : View) return String;
   --  An answer of Books.Catalogs taken in: a page shown (pushing the one
   --  before when it was asked for going forward), a book downloaded
   --  given in Opened to be opened in a tab of its own, else what went
   --  wrong said in Catalog_Status and Announcement.
   procedure Catalog_Answer
     (V : in out View; Got : Catalogs.Answer; Opened : out Ada.Strings.Unbounded.Unbounded_String);
   function Sidebar (V : View) return Natural;
   function First_Row (V : View) return Positive;
   function Two (V : View) return Boolean;
   --  The rows of the text settings panel, in order.
   --  How far a page turn has come on screen, at Progress through its
   --  time: fast at first, settling at the end.
   function Eased (Progress : Float) return Float is
     (1.0 - (1.0 - Float'Min (1.0, Float'Max (0.0, Progress))) ** 3);
   --  Whether a page turn slides on screen now: within a chapter, into
   --  the next or previous, or to a chapter jumped to; not in a spread of
   --  fixed pages.
   function Sliding (V : View; S : Reader.Session) return Boolean;
   --  The page last drawn, to see a turn by.
   type Turn_Watch is record
      Of_Session : System.Address := System.Null_Address;  --  Which session, only to compare.
      Chapter, Page, Pages : Natural := 0;
      Scroll : Integer := 0;
      Start, Glide_Start : Ada.Calendar.Time;
   end record;
   --  How far from its place the text is shown now while a move glides.
   function Glide_Offset (V : View) return Integer is
     (Integer (Float (V.Glide) * (1.0 - Eased (V.Glide_Progress))));
   --  Whether a turn slides or a move glides: frames follow quickly.
   function Moving (V : View) return Boolean is (V.Turn_From /= 0 or else V.Glide /= 0);
   Turn_Time : constant Duration := 0.25;
   --  S is drawn next, at Now (null: none, or not ready): a turn to another
   --  page of the same chapter laid out the same, to a neighbouring chapter
   --  or a jump to another one begins sliding if Slides, and V's turn
   --  moves on, to end Turn_Time after it began. In continuous mode a move
   --  within a chapter glides there instead, from where the text was shown.
   procedure Follow_Turn (W : in out Turn_Watch; V : in out View; S : access constant Reader.Session;
                          Slides : Boolean; Now : Ada.Calendar.Time);
   type Typeset_Row is (Font_Row, Size_Row, Spacing_Row, Paragraph_Row, Alignment_Row, Hyphenation_Row,
                        Look_Row, Turn_Row, Voice_Speed_Row, Narration_Speed_Row,
                        Narration_Volume_Row);
   --  What a row of the text settings panel shows: the reading font, the
   --  book's text size, the line and paragraph spacing, the alignment,
   --  hyphenation, or the appearance, each "as the book has it" where none
   --  is chosen.
   --  The byte of Visible where the Offset-th character of a text node's
   --  content starts, the node's text being Span less the marks standing
   --  in for pictures; Span's Limit past its last character.
   function Byte_At
     (Visible : Ada.Strings.Unbounded.Unbounded_String;
      Span    : Documents.Text_Span;
      Offset  : Natural)
      return Natural;

   function Typeset_Value (V : View; S : Reader.Session; Row : Typeset_Row) return String;
   --  Minutes as the status line shows them: "under a minute", "12 min",
   --  "3 h 20 min", in the interface language.
   function Duration_Text (Minutes : Natural) return String;
   --  The time left in the chapter, and in the book once every chapter is
   --  counted, at the reader's speed; "" where the chapter has no text left
   --  to read. Wants Reader.Update_Pace first.
   function Time_Left (V : View; S : Reader.Session) return String;
   --  The hint under a note or lookup box: an ellipsis where More of it did
   --  not fit, arrows where it scrolls (More, or Scrolled already), Hint.
   function Box_Hint (More, Scrolled : Boolean; Hint : String) return String is
     ((if More then Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#) & "   " else "")
      & (if More or else Scrolled then Character'Val (16#E2#) & Character'Val (16#86#) & Character'Val (16#91#)
         & Character'Val (16#E2#) & Character'Val (16#86#) & Character'Val (16#93#) & "   " else "") & Hint);
   --  The viewer's zoom: from 1 (the picture fits the window) to Max_Zoom.
   Max_Zoom : constant := 16.0;
   --  Where the viewer draws the picture, and the rectangle it is shown in.
   procedure Viewer_Area (V : View; X, Y : out Integer; W, H : out Natural);
   --  Whether the window is wider than tall, for rendition:spread landscape.
   function Landscape (V : View) return Boolean;
   --  The toolbar, drawn like Files': icon buttons in groups (open and
   --  contents; previous and next; find, bookmark and notes; view, theme
   --  and full screen) from the left, the menu at the right end.
   --  Tool_Width is a button's width, Tool_X where Action's starts.
   function Tool_Width (V : View) return Natural;
   function Tool_X (V : View; Action : Tool) return Natural;
   --  The button at framebuffer (X, Y), if any.
   function Tool_At (V : View; X, Y : Float; Action : out Tool) return Boolean;
   --  The tool hovered (Tool_At at the pointer).
   function Hovered (V : View; Action : out Tool) return Boolean;
   --  Whether Action does something now, with S the book shown (null:
   --  none): the book's tools need one, previous and next a page to go to.
   function Tool_Enabled (V : View; S : access constant Reader.Session; Action : Tool) return Boolean;
   --  Whether Action's button shows as on: the contents or notes shown,
   --  the page bookmarked, the window full screen.
   function Tool_On (V : View; S : access constant Reader.Session; Action : Tool) return Boolean;
   --  Action's tooltip: what it does and its key, in the interface language.
   function Tool_Tip (Action : Tool) return String;
   --  The command palette, drawn like Files' over the page below the top
   --  bar: its row height, and the region it is drawn in.
   function Palette_Line (V : View) return Positive;
   procedure Palette_Region (V : View; X, Y, W, H : out Natural);
   --  Open the palette on every command in the interface language, each
   --  with its key and any Alt shortcut it is given (Preferences.Bindings),
   --  the first highlighted.
   procedure Open_Palette (V : in out View);
   --  List the commands again, the query kept: after a shortcut changes.
   procedure List_Commands (V : in out View);
   --  The command highlighted, Unassigned for none.
   function Palette_Choice (V : View) return Settings.Action;
   --  Whether (X, Y) is on the palette's close button, or outside it.
   function Palette_Close_At (V : View; X, Y : Integer) return Boolean;
   --  The bottom bar, drawn as Files draws its own: fields parted by
   --  dividers -- the book and its tab, the time left, where it is, its
   --  size -- and at its right end a zoom slider for the text size.
   --  Zoom is the text size in percent of the default 18 px; the slider
   --  runs from 8 to 72 px in the steps Ctrl+plus takes.
   function Bar_Top (V : View) return Natural;
   function Zoom_Percent (Size : Positive) return Natural is (Size * 100 / 18);
   procedure Zoom_Field (V : View; X, W : out Natural);
   procedure Zoom_Track (V : View; X, W : out Natural);
   --  Whether the slider is shown and takes the pointer: a book open and
   --  reflowable (a fixed page has no text size), the bars shown.
   function Zoom_Shown (V : View; S : access constant Reader.Session) return Boolean;
   function Zoom_At (V : View; S : access constant Reader.Session; X, Y : Integer) return Boolean;
   --  The text size a press at X on the slider asks for.
   function Zoom_Size_At (V : View; X : Integer) return Positive;
   --  The book's size, in KB and, once counted, in pages.
   function Size_Text (S : Reader.Session) return String;
   --  The search box at the toolbar's right end, before the menu button,
   --  as Files' filter field: its place, or W = 0 where the window is too
   --  narrow; its four option chips (1 case, 2 accents, 3 whole words,
   --  4 a regular expression) at its right end.
   procedure Search_Field (V : View; X, W : out Natural);
   procedure Search_Chip (V : View; Chip : Positive; X, W : out Natural);
   --  Whether (X, Y) is on the box, and on which chip (0 for none).
   function Search_Field_At (V : View; X, Y : Integer) return Boolean;
   function Search_Chip_At (V : View; X, Y : Integer) return Natural;
   --  The text's right-click menu, as Files' context menu: its rows, the
   --  palette's commands, Unassigned standing for a divider.
   type Action_List is array (Positive range <>) of Settings.Action;
   Context_Items : constant Action_List :=
     [Settings.Copy_Text, Settings.Copy_Formatted, Settings.Unassigned, Settings.Select_All, Settings.Unassigned,
      Settings.Highlight, Settings.Add_Note, Settings.Look_Up, Settings.Read_Aloud];
   --  A tab's right-click menu, as Files' tab menu.
   Tab_Items : constant Action_List :=
     [Settings.Open_Book, Settings.Unassigned, Settings.Close_Tab, Settings.Close_Other_Tabs, Settings.Close_Tabs_Right,
      Settings.Unassigned, Settings.Tab_To_Window, Settings.Reopen_Tab];
   --  The menu open: the tab's when Menu_Tab names one, else the text's.
   function Menu_Items (V : View) return Action_List is (if V.Menu_Tab > 0 then Tab_Items else Context_Items);
   --  Its place: at (Menu_X, Menu_Y), moved in to stay inside the window.
   procedure Context_Region (V : View; X, Y, W, H : out Natural);
   --  Its row at (X, Y): 0 off it or on a divider.
   function Context_Row_At (V : View; X, Y : Integer) return Natural;
   --  Whether row Row can run: those that work on the selection only with
   --  one; all only with a book shown.
   function Context_Enabled (S : access constant Reader.Session; Row : Positive) return Boolean;
   --  Whether row Row of the menu open can run: for a tab's, closing the
   --  others or moving it to a window of its own with more than one tab,
   --  closing those to its right with one there, reopening with a tab
   --  closed; for the text's, Context_Enabled.
   function Menu_Enabled (V : View; S : access constant Reader.Session; Row : Positive) return Boolean;
   --  The bundled face the interface falls back to for Arabic script.
   Arabic_Face : constant String := "NotoSansArabicUI-Regular.ttf";
   --  Chip's tooltip: its option and its key, F4 to F7.
   function Chip_Tip (Chip : Positive) return String;
   --  Chip's option, and whether it is on in Settings.
   function Chip_On (Settings : Search.Options; Chip : Positive) return Boolean;
   --  Whether the notes panel shows mark I: its note, quote or (for a
   --  bookmark) its name holds the filter, or the filter being typed.
   function Note_Shown (V : View; S : Reader.Session; I : Positive) return Boolean;
   --  The mark on row Row of the notes panel, counted from its first row
   --  shown; 0 past the last.
   function Note_At_Row (V : View; S : Reader.Session; Row : Positive) return Natural;
   --  The settings, Guikit's settings panel as Files has it, in sections:
   --  reading, appearance, read aloud, language and the Alt shortcuts. Each
   --  field's Key names its setting and its Value is the setting's own
   --  value (a number, or an enumeration's image), so a change is applied
   --  by Desktop; S gives the book's text size when one is open.
   function Setting_Fields
     (V : View; S : access constant Reader.Session) return Guikit.Settings_Panel.Field_Vectors.Vector;
   --  Open the panel on the first section, or list the fields again after
   --  a change, the focus kept.
   procedure Open_Settings (V : in out View; S : access constant Reader.Session);
   procedure List_Settings (V : in out View; S : access constant Reader.Session);
   --  The region the panel is drawn in, where Files draws its own.
   procedure Settings_Region (V : View; X, Y, W, H : out Natural);
   --  Whether (X, Y) is on the panel's close button, or outside it.
   function Settings_Close_At (V : View; X, Y : Integer) return Boolean;
   --  The regexp helper, as Files': opened on what the search box holds,
   --  an expression when its pattern chip is on, and tried on the lines of
   --  the chapter shown.
   procedure Open_Regexp (V : in out View; S : access constant Reader.Session);
   procedure List_Regexp (V : in out View);
   procedure Regexp_Region (V : View; X, Y, W, H : out Natural);
   function Regexp_Close_At (V : View; X, Y : Integer) return Boolean;
   --  The print panel: opened on V.Print_Choice with V.Printers listed,
   --  in the settings panel's region; listed again after a change.
   procedure Open_Print (V : in out View);
   procedure List_Print (V : in out View);
   --  A field of the print panel changed: Key's value is now Value.
   procedure Apply_Print (V : in out View; Key, Value : String);
   --  A click at X on the page facing this one in a spread of fixed pages
   --  makes that page the session's own (Reader.Adopt), laid out already,
   --  so its links and text are reached; the spread shown stays the same.
   procedure Face (V : View; S : in out Reader.Session; X : Float);
   --  The pointer X standing on page X: the same unless V is mirrored.
   function Pointer_X (V : View; Page_X : Float) return Float;
   procedure Locate (V : View; S : Reader.Session; X, Y : in out Float; Page : out Positive);
   function Width (V : View) return Positive;
   function Height (V : View) return Positive;
   --  A page slot's whole width, which a fixed page fits into: Width
   --  without the reading column's bound.
   function Area_Width (V : View) return Positive;
   --  A length of the window's chrome (toolbar, tabs, panels, lists and
   --  status lines) at the display scale; N is in pixels at scale 1.
   function Px (V : View; N : Integer) return Integer is (Integer (Float (N) * V.Scale));
   --  The window's height at scale 1, for lists that count rows of a fixed height.
   function Unscaled_Height (V : View) return Natural is (Integer (Float (V.Height) / V.Scale));
   --  Where the text area starts: below the toolbar and the tabs.
   function Top (V : View) return Natural is (Px (V, 84));
   --  Files' tab bar across the top of the window and the toolbar under it,
   --  or the row of a prompt open; gone in focus mode. Top stays where it
   --  is: the bar takes the strip the tabs had under the toolbar. The tabs
   --  take the pointer where the toolbar is drawn (Toolbar_Shown): a
   --  prompt is answered first.
   function Toolbar_Shown (V : View) return Boolean;
   function Tab_Bar (V : View) return Natural is (Px (V, 26));
   function Toolbar_Top (V : View) return Natural is (if V.Focus_Mode then 0 else Tab_Bar (V));
   --  The height lists under a prompt have, at scale 1.
   function List_Height (V : View) return Natural is
     (Natural'Max (0, Unscaled_Height (V) - (if V.Focus_Mode then 0 else 26)));
   --  The tabs' places in the bar, as Files' Layouts.Tabs gives them: each
   --  as wide as its name wants within what the bar has room for, after
   --  a scroll button at either end when they are too many to fit, then
   --  the new-tab button. Edges (I) is where the I-th shown tab starts.
   type Edge_Array is array (0 .. 32) of Natural;
   type Tab_Strip is record
      Count, Shown : Natural := 0;
      First : Positive := 1;
      Left, Button_W, Line : Natural := 0;
      Scrolls : Boolean := False;
      Edges : Edge_Array := [others => 0];
      Later_X, New_X : Natural := 0;
   end record;
   function Strip_Of (V : View) return Tab_Strip;
   --  The first tab shown for Tab to be among those shown.
   function First_Showing (Strip : Tab_Strip; Tab : Positive) return Positive;
   type Tab_Place is record
      X, Width, Name_X, Name_Width, Close_X, Close_Width : Natural := 0;
   end record;
   function Place_Of (Strip : Tab_Strip; Index : Positive) return Tab_Place;
   type Tab_Part is (No_Part, Tab_Name, Tab_Close, New_Tab, Earlier_Tabs, Later_Tabs);
   type Tab_Hit is record
      Part : Tab_Part := No_Part;
      Tab : Natural := 0;
   end record;
   function Tab_Hit_At (V : View; X, Y : Integer) return Tab_Hit;
   --  Where a tab dragged from From and let go at X, Y goes, as Files'
   --  Gestures.Tab_Drop_At: Target the place it moves to among the tabs (0
   --  for none), Window whether it leaves for another window or one of its
   --  own. On a scroll button it goes past the tabs shown on that side, on
   --  the bar past the last tab it goes last; well off the bar, on the page
   --  or out of the window (Off), it leaves; on the toolbar it stays. The
   --  only tab leaves only when let go out of the window, to join another.
   type Tab_Drop is record
      Target : Natural := 0;
      Window : Boolean := False;
   end record;
   function Tab_Drop_At (V : View; From : Positive; X, Y : Integer; Off : Boolean) return Tab_Drop;
   --  Where a tab let go at X, Y in this window from another comes in among
   --  its tabs, as Files' Gestures.Join_Place: before or after the tab it is
   --  over, by which half, last on the bar or toolbar past them; 0 for
   --  nowhere (on the page, with a prompt or menu open, no bar or tab).
   function Join_Place (V : View; X, Y : Integer) return Natural;
   --  The application atlas: as wide as a chapter's book-font sheet, and as
   --  high as lets the two, combined for a frame, stay within the most a
   --  glyph atlas the window uploads holds.
   Atlas_Width : constant := Embedded.Width;
   Atlas_Height : constant := Guikit.Draw.Max_Atlas_Bytes / Atlas_Width - Embedded.Height;
   function Initialize (Font : in out Textrender.Renderer) return Boolean;
   --  The batch borrows Font's atlas or V.Combined until presentation.
   --  The code points a label of the window is drawn with, left to right:
   --  Value's own, or for one with right-to-left or Arabic text
   --  (Guikit.Bidi.Needs_Layout) its runs in display order, mirrored, and its
   --  Arabic letters in their joining forms where Font's chain draws them.
   --  Backward tells a right-to-left label.
   function Label_Points (Font : Textrender.Renderer; Value : String; Backward : out Boolean)
     return Guikit.Bidi.Codepoint_Vectors.Vector;

   --  The controls over the foot of a video or sound X, Y, Width by Height
   --  on the page (Reader.Box_Of): the strip's top (all of a sound's), the
   --  play or pause button's width at its left, and the seek bar's start and
   --  width after it.
   type Control_Parts is record
      Top, Button, Bar_X, Bar_Width : Float := 0.0;
   end record;
   function Controls_Of (V : View; X, Y, Width, Height : Float; Sound_Only : Boolean) return Control_Parts;

   procedure Draw
     (S : access Reader.Session; V : in out View; Font : in out Textrender.Renderer;
      Batch : out Guikit.Vulkan.Submission_Batch);
end Books.Rendering;
