with A11y.Hosts;
with GNAT.Source_Info;
with Glfw.Windows.Native;
with Guikit.Accessibility.Session;
with Ada.Command_Line;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Ada.Containers.Vectors;
with Audiolib;
with Books.Containers;
with Ada.Streams;
with Audiolib.Descriptions;
with Audiolib.Readers;
with Videolib.Metadata;
with Videolib.Formats;
with Videolib.Subtitles.Scripts;
with Videolib.Subtitles;
with Guikit.Shared_Bytes;
with Ada.Containers;
with Interfaces;
with Videolib.Rendering;
with Videolib.Players;
with Videolib.Frames;
with Videolib;
with Audiolib.Playback;
with Books.Jobs;
with Books.Overlays;
with Books.Errors; use Books.Errors;
with Books.Localization; use Books.Localization;
with Books.Publications;
with Books.Exchange;
with Books.Quotes;
with Books.Quote_Cards;
with Books.CFI;
with Books.Vocabulary;
with Hostkit.Image_Clipboard;
with Books.Navigation;
with Books.Budgets;
with Books.Limits;
with Books.Reader;
with Books.Search;
with Books.Files;
with Books.Pace;
with Books.Statistics;
with Books.Dictionaries;
with Books.Lookups;
with Books.Catalogs;
with Books.OPDS;
with Books.Settings;
with Books.Styles;
with Books.Looks;
with Books.Storage;
with Books.Printing;
with Books.Print_Jobs;
with Imagelib;
with Hostkit.Fs;
with Hostkit.Process;
with Books.URIs;
with Books.Chooser;
with Ada.Calendar;
with Ada.Strings.Fixed;
with Ada.Directories;
with Ada.Characters.Handling;
with Ada.Text_IO;
with I18N.Segmentation;
with Books.Types;
with Books.Documents;
with Books.Layout;
with Books.Rendering; use Books.Rendering;
with Glfw.Input.Keys;
with Glfw.Input.Keys.Codes;
with Glfw.Input.Mouse;
with Glfw.Windows.Clipboard;
with Glfw.Open_Requests;
with Glfw.Windows.Drop.Paths;
with Glfw.Windows.Full_Screen;
with Glfw.Windows.Content_Scale;
with Glfw.Windows.Cursor_Shape;
with Glfw.Windows.Focusing;
with Books.Sessions;
with Guikit.Command_Palette;
with Guikit.Input;
with Guikit.Settings_Panel;
with Guikit.Row_Form;
with Guikit.Text_Fields;
with Guikit.Regexp_Builder;
with Books.Regexp_Forms;
with Guikit.Device_Memory;
with Guikit.Display_Scale;
with Guikit.Draw;
with Guikit.Fonts;
with Guikit.Utf8;
with Guikit.Vulkan;
with Hostkit.Host;
with Hostkit.Speech;
with Hostkit.Rich_Clipboard;
with Hostkit.Appearance;
with Textrender;

package body Books.Desktop is
   package K renames Glfw.Input.Keys;
   package W renames Glfw.Windows;
   package GPU renames Guikit.Vulkan;
   package AT_Session renames Guikit.Accessibility.Session;
   use type A11y.Hosts.Request_Kind;
   package Paths renames Glfw.Windows.Drop.Paths;

   --  The language to look a word of Book up in: the book's, else, for a
   --  book that names none, the reader's.
   function Lookup_Language (Book : Publications.Publication) return String is
     (if Ada.Strings.Unbounded.Length (Book.Language) = 0 then Locale_Code
      else Ada.Strings.Unbounded.To_String (Book.Language));
   type Inbox is new Paths.Receiver with record
      Pending : Paths.Path_Vectors.Vector;
   end record;
   overriding procedure Receive (Into : in out Inbox; Dropped : Paths.Path_Vectors.Vector) is
   begin
      for Item of Dropped loop
         exit when Into.Pending.Last_Index >= 33;
         Into.Pending.Append (Item);
      end loop;
   end Receive;
   use type K.Action, K.Key, Glfw.Input.Mouse.Button, Glfw.Input.Button_State, Hostkit.Host.Kind;
   use type Books.Lookups.State;
   use type Books.Catalogs.Request_Kind, Books.OPDS.Item_Kind;
   type Event is record
      Key : K.Key := K.Unknown;
      Primary, Shift, Alt, Click : Boolean := False;
      Scalar : Natural := 0;
      Framebuffer : Boolean := False;
      Repeated : Boolean := False;
      Dragging, First_Drag, Last_Drag : Boolean := False;
      Wheel : Float := 0.0;
      X, Y, Start_X, Start_Y : Float := 0.0;
      --  A click's count: 2 for a double click, 3 for a triple one.
      Clicks : Positive := 1;
      --  A right click, at (X, Y): the text's menu asked for.
      Context : Boolean := False;
   end record;
   type Queue is array (1 .. 128) of Event;
   type Window is new W.Window with record
      Drops : aliased Inbox;
      Saved : W.Full_Screen.Windowed_Place;
      Input : Queue;
      Count : Natural := 0;
      Overflow : Boolean := False;
      X, Y, Start_X, Start_Y : Float := 0.0;
      Pressed : Boolean := False;
      Turned : Boolean := False;
      Dirty : Boolean := True;
      --  Whether the pointer is over the window: off it, nothing is hovered.
      Inside : Boolean := True;
      --  When the pointer last came into it, for a tab let go outside another
      --  window where the system does not tell where windows are.
      Entered_At : Ada.Calendar.Time := Ada.Calendar.Time_Of (1901, 1, 1);
      --  Where it is on the screen with no window system to ask (the smoke).
      Left, Top : Integer := 0;
      --  Whether the pointer is reflected: the view is drawn mirrored.
      Mirrored : Boolean := False;
      --  The last press, for counting a double or triple click.
      Last_Press : Ada.Calendar.Time := Ada.Calendar.Time_Of (1901, 1, 1);
      Presses : Positive := 1;
   end record;
   type Handle is access all Window;
   --  Its name inside Run, where Handle is the event handler's.
   subtype Window_Handle is Handle;
   overriding procedure Character_Entered (Object : not null access Window; Char : Wide_Wide_Character);
   overriding procedure Key_Changed
     (Object : not null access Window; Key : K.Key; Scancode : K.Scancode; Action : K.Action; Mods : K.Modifiers);
   overriding procedure Mouse_Position_Changed (Object : not null access Window; X, Y : Glfw.Input.Mouse.Coordinate);
   overriding procedure Mouse_Button_Changed
     (Object : not null access Window; Button : Glfw.Input.Mouse.Button;
      State : Glfw.Input.Button_State; Mods : K.Modifiers);
   overriding procedure Mouse_Scrolled (Object : not null access Window; X, Y : Glfw.Input.Mouse.Scroll_Offset);
   overriding procedure Mouse_Entered (Object : not null access Window; Action : Glfw.Input.Mouse.Enter_Action);
   overriding procedure Refresh (Object : not null access Window);

   procedure Enqueue (Object : not null access Window; E : Event) is
   begin
      if Object.Count = Queue'Last then
         Object.Overflow := True;
         Object.Count := 0;
      elsif not Object.Overflow then
         Object.Count := Object.Count + 1;
         Object.Input (Object.Count) := E;
         Object.Dirty := True;
      end if;
   end Enqueue;

   overriding procedure Character_Entered (Object : not null access Window; Char : Wide_Wide_Character) is
   begin
      Enqueue (Object, (Scalar => Wide_Wide_Character'Pos (Char), others => <>));
   end Character_Entered;

   overriding procedure Key_Changed
     (Object : not null access Window; Key : K.Key; Scancode : K.Scancode; Action : K.Action; Mods : K.Modifiers)
   is
      pragma Unreferenced (Scancode);
   begin
      if Action /= K.Release then
         Enqueue (Object, (Key, (if Hostkit.Host.Current = Hostkit.Host.MacOS then Mods.Super else Mods.Control),
                           Mods.Shift, Mods.Alt, Repeated => Action = K.Repeat, others => <>));
      end if;
   end Key_Changed;

   --  A mirrored view's pointer is reflected here, once, so every hit test
   --  meets the frame as it was laid out (Rendering.View.Mirrored).
   overriding procedure Mouse_Position_Changed (Object : not null access Window; X, Y : Glfw.Input.Mouse.Coordinate) is
      W, H : Glfw.Size;
   begin
      Object.X := Float (X);
      if Object.Mirrored then
         Object.Get_Size (W, H);
         Object.X := Float (W) - Float (X);
      end if;
      Object.Y := Float (Y);
   end Mouse_Position_Changed;

   overriding procedure Mouse_Button_Changed
     (Object : not null access Window; Button : Glfw.Input.Mouse.Button;
      State : Glfw.Input.Button_State; Mods : K.Modifiers)
   is
      pragma Unreferenced (Mods);
   begin
      if Button = Glfw.Input.Mouse.Right_Button and then State = Glfw.Input.Released then
         Enqueue (Object, (Context => True, X => Object.X, Y => Object.Y, others => <>));
         return;
      elsif Button /= Glfw.Input.Mouse.Left_Button then
         return;
      elsif State = Glfw.Input.Pressed then
         declare
            use type Ada.Calendar.Time;
            Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
         begin
            --  Within 0.4 s and 4 pixels of the last press: one more click.
            Object.Presses :=
              (if Now - Object.Last_Press <= 0.4 and then abs (Object.X - Object.Start_X) <= 4.0
                 and then abs (Object.Y - Object.Start_Y) <= 4.0 and then Object.Presses < 3
               then Object.Presses + 1 else 1);
            Object.Last_Press := Now;
         end;
         Object.Pressed := True;
         Object.Turned := False;
         Object.Start_X := Object.X;
         Object.Start_Y := Object.Y;
      elsif Object.Pressed then
         Object.Pressed := False;
         Enqueue (Object, (Click => True, Dragging => Object.Turned, Last_Drag => True,
                           X => Object.X, Y => Object.Y, Start_X => Object.Start_X,
                           Start_Y => Object.Start_Y, Clicks => (if Object.Turned then 1 else Object.Presses),
                           others => <>));
      end if;
   end Mouse_Button_Changed;

   overriding procedure Mouse_Entered (Object : not null access Window; Action : Glfw.Input.Mouse.Enter_Action) is
      use type Glfw.Input.Mouse.Enter_Action;
   begin
      Object.Inside := Action = Glfw.Input.Mouse.Entering;
      if Object.Inside then
         Object.Entered_At := Ada.Calendar.Clock;
      end if;
      Object.Dirty := True;
   end Mouse_Entered;

   overriding procedure Mouse_Scrolled (Object : not null access Window; X, Y : Glfw.Input.Mouse.Scroll_Offset) is
      pragma Unreferenced (X);
   begin
      if Float (Y) = 0.0 then
         return;
      end if;
      Enqueue (Object, (Key => (if Float (Y) > 0.0 then K.Up else K.Down), Wheel => Float (Y),
                        Click => Object.Pressed, Dragging => Object.Pressed, First_Drag => not Object.Turned,
                        X => Object.X, Y => Object.Y, Start_X => Object.Start_X, Start_Y => Object.Start_Y,
                        others => <>));
      Object.Turned := Object.Pressed;
   end Mouse_Scrolled;

   overriding procedure Refresh (Object : not null access Window) is
   begin
      Object.Dirty := True;
   end Refresh;

   type Tab is access Reader.Session;
   type Tab_Array is array (0 .. 32) of Tab;
   procedure Free is new Ada.Unchecked_Deallocation (Reader.Session, Tab);
   procedure Free_Window is new Ada.Unchecked_Deallocation (Window, Handle);

   function Run (First_Path : Positive; Headless, Smoke : Boolean) return Books.Errors.Code is
      use type Glfw.Size, GPU.Vulkan_Status;
      Tabs : Tab_Array := [others => null];
      V : View;
      Font : Textrender.Renderer;
      Batch : GPU.Submission_Batch;
      Device : GPU.Vulkan_Renderer;
      Result : GPU.Vulkan_Status := GPU.Vulkan_Not_Initialized;
      Started, Quit, Success : Boolean := False;
      Win : Handle;
      --  Whether the window had focus at the last frame.
      Was_Focused : Boolean := True;
      Drag_Start : Reader.Drag_Origin;
      Drag_Tab : Natural := 0;
      --  A drag held past the top or bottom of the text turns a page when Edge_Due comes.
      Edge_Armed : Boolean := False;
      --  Whether finished search results were announced: the smoke asks.
      Results_Announced : Boolean := False;
      --  The page being read, for the reading speed: its tab, chapter and
      --  page, when it was shown and its words.
      Pace_Tab, Pace_Chapter, Pace_Page, Pace_Words : Natural := 0;
      Pace_Since : Ada.Calendar.Time := Ada.Calendar.Clock;
      --  Reading statistics: the book (its storage key), chapter, page and
      --  scroll at the last reading action, and when it was; whether they
      --  are written, and when they last were.
      Read_Tracker : Statistics.Tracker := (Since => Ada.Calendar.Clock, others => <>);
      --  Reading aloud: whether it goes on, in which tab, and the chapter it
      --  waits to be loaded to go on in, 0 for none.
      Aloud : Boolean := False;
      Aloud_Tab : Tab;
      Aloud_Wanted : Natural := 0;
      --  Reading aloud the book's own narration (Media Overlays) rather than
      --  in the system's voice: its player, and the audio file in it.
      Narrating : Boolean := False;
      Narrator : Audiolib.Playback.Player;
      Narrator_File : Unbounded_String;
      --  The private copy of it played (Containers.Copy_Out).
      Narrator_Copy : Unbounded_String;
      --  The clip whose audio file is being read in the background, 0 for none.
      Waiting_Clip : Natural := 0;
      --  A video of a book played in place (Videolib.Players): one at a
      --  time, in the tab, chapter and window it was started in, its
      --  element there; its file being read in the background, and whether
      --  that was asked; the picture shown last; the autoplay video last
      --  started, so it starts once.
      Movie : Videolib.Players.Player;
      Movie_Tab : Tab;
      Movie_Node, Movie_Occurrence, Movie_Serial : Natural := 0;
      Movie_Window : Guikit.Accessibility.Window_Id := 1;
      Movie_Path : Unbounded_String;
      Movie_Waiting, Movie_Asked, Movie_Looping, Movie_Muted : Boolean := False;
      --  A sound (an audio element) plays through Listener rather than
      --  Movie. The private copy played (Containers.Copy_Out), its length
      --  in milliseconds (0: not known), its text track, the script read
      --  from it, and whether subtitles are shown (C).
      Listener : Audiolib.Playback.Player;
      Movie_Sound_Only, Movie_Has_Script : Boolean := False;
      Subtitles_On : Boolean := True;
      Movie_File, Movie_Track, Movie_Track_Kind : Unbounded_String;
      --  Its chapters track and its descriptions track, as asked for and as
      --  read; the last description spoken (0 for none yet); whether they
      --  are spoken (D); and whether it is the chapter's background sound,
      --  heard while the chapter is shown, never drawn.
      Movie_Chapters, Movie_Chapters_Kind, Movie_Descriptions, Movie_Descriptions_Kind : Unbounded_String;
      Movie_Description_Cues : Videolib.Subtitles.Cue_Track;
      Described : Natural := 0;
      Describe_On : Boolean := False;
      Movie_Hidden : Boolean := False;
      Movie_Duration : Natural := 0;
      --  Where to start what plays once it is read, in milliseconds: the
      --  time a CFI gone to names (Reader.Session.Media_Start_Ms).
      Movie_Start_Ms : Natural := 0;
      Movie_Script : Videolib.Subtitles.Scripts.Script;
      Autoplayed_Tab : Tab;
      Autoplayed_Occurrence, Autoplayed_Node : Natural := 0;
      --  Narration is read on the window's task and never cancelled.
      Never : Jobs.Cancellation;
      Stats_Written : Ada.Calendar.Time := Ada.Calendar.Clock;
      Stats_Writable : Boolean := False;
      --  Whether the words looked up are kept (Books.Vocabulary).
      Words_Writable : Boolean := False;
      --  Page turns: the page last drawn, and whether the system asks for
      --  less motion (read at start and when the window comes to the front).
      Turns : Rendering.Turn_Watch := (Start => Ada.Calendar.Clock, others => <>);
      Reduced_Motion : Boolean := False;
      --  A digit the command palette leaves out of its query: the one an
      --  Alt+digit shortcut it was given types as well.
      Swallow : Natural := 0;
      Edge_Due : Ada.Calendar.Time;
      function Native return W.Window_Reference is (W.Window_Reference (Win));
      function Active return Tab is (Tabs (V.Current));
      --  Tabs closed, the last at the end, to open again where they were.
      type Closed_Tab is record
         Kept : Sessions.Kept_Tab;
         Index : Positive := 1;
      end record;
      package Closed_Tabs is new Ada.Containers.Vectors (Positive, Closed_Tab);
      Closed : Closed_Tabs.Vector;
      --  As many as Files keeps a window (Max_Closed_Tabs).
      Most_Closed : constant := Sessions.Max_Closed;
      --  A tab as it opens again, as Files keeps one: its book, where Back
      --  and Forward go, what is selected.
      function Kept_Of (T : Tab) return Sessions.Kept_Tab is
         Result : Sessions.Kept_Tab := Sessions.Plain (To_String (T.Path));
      begin
         if T.Loading or else T.Status /= OK then
            return Result;
         end if;
         for Each of T.Past loop
            Result.Back.Append (Sessions.Place'(Chapter => Positive (Each.Spine), Offset => Each.Offset));
         end loop;
         for Each of T.Future loop
            Result.Forward.Append (Sessions.Place'(Chapter => Positive (Each.Spine), Offset => Each.Offset));
         end loop;
         if T.Selection_End > T.Selection_Start then
            Result.Chapter := Positive (Reader.Here (T.all).Spine);
            Result.First := T.Selection_Start;
            Result.Limit := T.Selection_End;
         end if;
         return Result;
      end Kept_Of;
      --  Tabs opened again, waiting to be loaded to take back what they had:
      --  each by the request it was loaded for.
      type Coming_Back is record
         Request : Types.Generation;
         Kept : Sessions.Kept_Tab;
      end record;
      package Coming_Back_Vectors is new Ada.Containers.Vectors (Positive, Coming_Back);
      Returning : Coming_Back_Vectors.Vector;
      --  A tab loaded given back its history, places in its book only, and
      --  its selection where it is in the chapter shown.
      procedure Bring_Back (T : Tab; Kept : Sessions.Kept_Tab) is
         function In_Book (Chapter : Positive) return Boolean is
           (for some Item of T.Pub.Spine => Positive (Item.ID) = Chapter);
      begin
         T.Past.Clear;
         T.Future.Clear;
         for Each of Kept.Back loop
            if In_Book (Each.Chapter) then
               T.Past.Append (Reader.Location'(Spine => Types.Occurrence_ID (Each.Chapter), Offset => Each.Offset));
            end if;
         end loop;
         for Each of Kept.Forward loop
            if In_Book (Each.Chapter) then
               T.Future.Append (Reader.Location'(Spine => Types.Occurrence_ID (Each.Chapter), Offset => Each.Offset));
            end if;
         end loop;
         if Kept.Chapter > 0 and then Positive (Reader.Here (T.all).Spine) = Kept.Chapter
           and then Kept.Limit <= Length (T.Doc.Visible)
         then
            T.Selection_Start := Kept.First;
            T.Selection_End := Kept.Limit;
         end if;
      end Bring_Back;
      use type Types.Generation;
      use type Reader.Command, Reader.Operation;
      Serial, Running : Types.Generation := 1;
      Work : Tab;
      Store : Files.Owner;
      --  When links handed over by another Books were last looked for.
      Handover_Checked : Ada.Calendar.Time := Ada.Calendar.Clock;
      Persistent : Boolean := False;
      Scratch : Unbounded_String;
      use type Ada.Calendar.Time, Storage.Outcome, Types.Publication_ID;
      Save_At : Ada.Calendar.Time := Ada.Calendar.Clock;
      Saving : Tab;
      Saving_Revision : Types.Generation := 1;
      Frozen : Storage.Pending_Save;
      --  Several windows, as Files has. The variables of Run hold the state
      --  of the window served (Served); each other's waits in its slot
      --  (Serve). Its number for the screen reader, whether it is to close,
      --  and whether Ctrl+Q is closing them all.
      use type Guikit.Accessibility.Window_Id;
      Served : Positive := 1;
      Window_Number : Guikit.Accessibility.Window_Id := 1;
      Next_Number : Guikit.Accessibility.Window_Id := 2;
      Doomed : Boolean := False;
      Quitting : Boolean := False;
      --  The window whose tab the loader works for.
      Work_Window : Guikit.Accessibility.Window_Id := 1;
      --  When the window served last had the focus: a window closing hands
      --  its closed tabs to the one used last, and of windows over each other
      --  a tab let go goes to that one.
      Focused_At : Ada.Calendar.Time := Ada.Calendar.Clock;
      --  Where a dragged tab was let go to leave its bar (Files'
      --  Tab_Let_Go): in its window's own coordinates, unmirrored, whether
      --  out of that window, and when; that window and tab.
      type Tab_Let_Go is record
         Pending, Outside : Boolean := False;
         Window : Guikit.Accessibility.Window_Id := 1;
         Tab : Positive := 1;
         X, Y : Float := 0.0;
         At_Time : Ada.Calendar.Time := Ada.Calendar.Clock;
      end record;
      Tab_Off : Tab_Let_Go;
      --  A dragged tab held over a scroll button: when the bar next scrolls,
      --  350 ms after it came there and then each 200 ms, as in Files.
      Drag_Scroll_Holding : Boolean := False;
      Drag_Scroll_At : Ada.Calendar.Time := Ada.Calendar.Clock;
      --  The settings as last written or read, and as last seen: a change is
      --  written at once, one held (a key repeating, the wheel, the window
      --  resized, the reading speed learned) once it has rested 500 ms, as
      --  Files writes its own (Window_Policy.Held_Save_Due).
      Prefs_Written, Prefs_Seen : Unbounded_String;
      Prefs_Changed_At : Ada.Calendar.Time := Ada.Calendar.Clock;
      Prefs_Held, Held_Input : Boolean := False;
      Seen_Width, Seen_Height, Seen_Speed : Integer := 0;
      --  The shared settings the window served last put in force.
      type In_Force is record
         Locale : Localization.Language := Localization.Automatic;
         Look : Settings.Appearance := Settings.System_Look;
         Mode : Natural := 0;
         Margin : Natural := 36;
         Column : Positive := 820;
      end record;
      Applied : In_Force;
      --  Serve window Window: its state in the variables, the one served
      --  before kept in its slot. Settings and statistics stay as they are.
      procedure Serve (Window : Positive);
      --  The numbers the windows have given themselves for Books.Catalogs.
      Catalog_Owners : Natural := 0;
      function Window_Count return Positive;
      --  The window numbered Number; 0 where it closed.
      function Window_Of (Number : Guikit.Accessibility.Window_Id) return Natural;
      --  The window Window's own.
      function Handle_Of (Window : Positive) return Window_Handle;
      --  The shown tab in a window of its own, as Files' Move Tab to New Window.
      procedure Tab_To_Window;
      --  The shown tab moved into the Into-th window, at Place among its
      --  tabs; a window left with none goes.
      procedure Move_Into (Into : Positive; Place : Positive);
      --  The windows and their tabs kept for the next start (Sessions).
      procedure Keep_Session;
      --  The window served closed on the screen, its tabs gone.
      procedure Close_Native;
      task Writer with Storage_Size => 16 * 1024 * 1024 is
         entry Start;
         entry Collect (Result : out Storage.Outcome);
      end Writer;

      task body Writer is
         Status : Storage.Outcome;
      begin
         loop
            select
               accept Start;
            or
               terminate;
            end select;
            Status := Storage.Commit (Store, Frozen);
            select
               accept Collect (Result : out Storage.Outcome) do
                  Result := Status;
               end Collect;
            or
               terminate;
            end select;
         end loop;
      end Writer;

      procedure Begin_Save (Value : Tab) is
      begin
         Frozen := Storage.Capture (Value.all, Value.Reset_Pending);
         Saving_Revision := Value.Revision;
         Saving := Value;
         Writer.Start;
      end Begin_Save;

      procedure Finish_Save (Wait : Boolean) is
         Status : Storage.Outcome;
      begin
         if Saving = null then
            return;
         elsif Wait then
            Writer.Collect (Status);
         else
            select
               Writer.Collect (Status);
            else
               return;
            end select;
         end if;
         if Status = Storage.Saved then
            if Saving.Revision /= Saving_Revision then
               --  Changed meanwhile: what was written is its base unless
               --  another Books' state was taken in, which a later save
               --  merges again from the base it had.
               if not Storage.Taken_In (Frozen) then
                  Saving.Kept := To_Unbounded_String (Storage.Written (Frozen));
               end if;
            elsif Storage.Taken_In (Frozen) then
               --  Another Books' notes taken in, shown here as Files does.
               Storage.Adopt (Saving.all, Frozen);
            else
               Saving.Kept := To_Unbounded_String (Storage.Written (Frozen));
            end if;
         end if;
         if Saving.Revision = Saving_Revision then
            Saving.Save_Error_Pending := Status /= Storage.Saved;
            Saving.Dirty := Saving.Save_Error_Pending;
            if not Saving.Dirty then
               Saving.Reset_Pending := False;
            else
               Save_At := Ada.Calendar.Clock + 10.0;
            end if;
            V.Save_Failed := not V.Preferences.Writable or else
              (for some I in 1 .. V.Count => Tabs (I).Save_Error_Pending);
         end if;
         Saving := null;
         if Win /= null then
            Win.Dirty := True;
         end if;
      end Finish_Save;

      procedure Flush is
      begin
         Finish_Save (True);
         for I in 1 .. V.Count loop
            if Tabs (I).Dirty then
               Begin_Save (Tabs (I));
               Finish_Save (True);
            end if;
         end loop;
      end Flush;

      procedure Service_Saves is
      begin
         Finish_Save (False);
         if Saving = null and then Ada.Calendar.Clock >= Save_At then
            for I in 1 .. V.Count loop
               if Tabs (I).Dirty then
                  Begin_Save (Tabs (I));
                  exit;
               end if;
            end loop;
         end if;
      end Service_Saves;

      procedure Changed (Immediate : Boolean := False; Reset : Boolean := False) is
      begin
         if not Persistent or else Active = null or else Active.Loading or else Active.Status /= OK then
            return;
         end if;
         Active.Revision := Active.Revision + 1;
         Active.Dirty := True;
         Active.Reset_Pending := Active.Reset_Pending or else Reset;
         Save_At := Ada.Calendar.Clock + (if Immediate then 0.0 else 1.0);
         for I in 1 .. V.Count loop
            if Tabs (I) /= Active and then not Tabs (I).Loading and then Tabs (I).Pub.ID = Active.Pub.ID then
               --  A single fingerprint has one position and one set of annotations.
               Active.Reset_Pending := Active.Reset_Pending or else Tabs (I).Reset_Pending;
               Tabs (I).Revision := Tabs (I).Revision + 1;
               Tabs (I).Dirty := False;
               Tabs (I).Reset_Pending := False;
               Tabs (I).Save_Error_Pending := False;
               if Immediate then
                  Tabs (I).Marks := Active.Marks;
                  Reader.Resolve_Marks (Tabs (I).all);
                  Tabs (I).Current_Mark := 0;
               end if;
            end if;
         end loop;
         if Immediate then
            Service_Saves;
         end if;
      end Changed;

      --  Pending tabs form the bounded input queue. A single worker owns a
      --  detached candidate between Start and Collect. No GPU objects cross.
      task Loader with Storage_Size => 16 * 1024 * 1024 is
         entry Start (Value : Tab);
         entry Collect;
      end Loader;
      task body Loader is
         Candidate : Tab;
         Metrics : Textrender.Renderer;
         Loaded : Boolean := False;
      begin
         loop
            select
               accept Start (Value : Tab) do
                  Candidate := Value;
               end Start;
            or
               terminate;
            end select;
            begin
               if Candidate.Pending = Reader.Idle then
                  Reader.Prepare (Candidate.all, To_String (Candidate.Path), Candidate.Options.Width,
                                  Candidate.Height, Candidate.Options);
               else
                  if not Loaded then
                     Loaded := Initialize (Metrics);
                  end if;
                  if Loaded then
                     Reader.Process (Candidate.all, Metrics);
                  else
                     Candidate.Status := Layout_Error;
                  end if;
               end if;
            exception
               when Storage_Error => Candidate.Status := Too_Large;
               when others => Candidate.Status := Read_Error;
            end;
            accept Collect;
         end loop;
      end Loader;

      --  Give Options the reading font, spacing, alignment and hyphenation chosen.
      procedure Reading_Options (Options : in out Styles.Preferences) is
      begin
         Options.Font := V.Preferences.Font;
         Options.Spacing := V.Preferences.Spacing;
         Options.Paragraphs := V.Preferences.Paragraphs;
         Options.Align := V.Preferences.Align;
         Options.Hyphenate := V.Preferences.Hyphenate;
      end Reading_Options;

      procedure Pump (Wait : Boolean := False) is
      begin
         if Work /= null then
            if Wait then
               Loader.Collect;
            else
               select
                  Loader.Collect;
               else
                  return;
               end select;
            end if;
            declare
               Finished : Tab := Work;
               Back : constant Positive := Served;
               Owner : constant Natural := Window_Of (Work_Window);
            begin
               Work := null;
               if Owner > 0 then
                  Serve (Owner);
               end if;
               for I in 1 .. V.Count loop
                  if Tabs (I).Request = Running then
                     if Finished.Pending /= Reader.Idle then
                        Reader.Collect (Tabs (I).all, Finished.all);
                        if Finished.Pending in Reader.Look_Picture | Reader.Count_Words | Reader.Load_Media then
                           --  The picture in the viewer, sharper, or the book's
                           --  words counted; nothing else moves.
                           if Win /= null then
                              Win.Dirty := True;
                           end if;
                        elsif I = V.Current and then Finished.Pending = Reader.Look_Note then
                           --  The note asked for, or else its link followed;
                           --  nothing where another operation replaced it.
                           if Finished.Stop.Requested or else Tabs (I).Pending /= Reader.Idle then
                              null;
                           elsif Reader.Note_At (Tabs (I).all, V.Note_X, V.Note_Y, V.Note_Page) /= "" then
                              V.Note := To_Unbounded_String
                                (Reader.Note_At (Tabs (I).all, V.Note_X, V.Note_Y, V.Note_Page));
                           else
                              declare
                                 Address : Unbounded_String;
                              begin
                                 Reader.Activate (Tabs (I).all, Font, V.Note_X, V.Note_Y, V.Note_Page, Address,
                                                  Defer => True);
                              end;
                           end if;
                           if Win /= null then
                              Win.Dirty := True;
                           end if;
                        elsif I = V.Current and then Finished.Pending /= Reader.Look_Around then
                           V.Scroll := 0;
                           if Tabs (I).Notice = OK and then Finished.Pending in Reader.Look_Up | Reader.Turn
                             | Reader.Restyle | Reader.Leap and then not Finished.Stop.Requested
                           then
                              Changed;
                           elsif Finished.Pending = Reader.Count_Pages and then not Finished.Stop.Requested
                             and then not Tabs (I).Page_Totals.Is_Empty and then V.Input = Reading
                           then
                              V.Input := Page_Number;
                              V.Buffer := Null_Unbounded_String;
                              V.Caret := 0;
                              V.Origin := 0;
                              V.Miss := False;
                           elsif Finished.Pending = Reader.List_Matches and then not Finished.Stop.Requested
                             and then not Tabs (I).Matches.Is_Empty and then V.Input = Reading
                           then
                              V.Selected := 1;
                              V.Input := Results_List;
                              V.Buffer := Tabs (I).Query;
                              V.Announcement := To_Unbounded_String
                                (Text (if Tabs (I).Truncated then "partial" else "results") & ":"
                                 & Tabs (I).Matches.Length'Image);
                              Results_Announced := True;
                           end if;
                           if Win /= null then
                              Win.Dirty := True;
                           end if;
                        end if;
                        exit;
                     end if;
                     Free (Tabs (I));
                     Tabs (I) := Finished;
                     Reader.Finish (Finished.all, Font);
                     if Persistent and then Finished.Status = OK then
                        Flush;
                        if Storage.Load (Store, Finished.all, Font) not in Storage.Saved | Storage.Absent then
                           Finished.Notice := Save_Error;
                        end if;
                        Settings.Remember (V.Preferences, To_String (Finished.Path));
                     end if;
                     --  A tab opened again takes back what it had.
                     for Index in reverse 1 .. Returning.Last_Index loop
                        if Returning (Index).Request = Finished.Request then
                           if Finished.Status = OK then
                              Bring_Back (Finished, Returning (Index).Kept);
                           end if;
                           Returning.Delete (Index);
                        end if;
                     end loop;
                     --  The CFI it was opened at, over where it was left.
                     if Finished.Status = OK and then Length (Finished.Open_At) > 0 then
                        Reader.Go_To_CFI (Finished.all, Font, To_String (Finished.Open_At));
                        Finished.Open_At := Null_Unbounded_String;
                     end if;
                     Finished := null;
                     if Win /= null then
                        Win.Dirty := True;
                     end if;
                     exit;
                  end if;
               end loop;
               Free (Finished);
               Serve (Back);
            end;
         end if;
         for I in 1 .. V.Count loop
            if Tabs (I).Loading then
               Work := new Reader.Session;
               Work.Path := Tabs (I).Path;
               Work.Open_At := Tabs (I).Open_At;
               Work.Options.Width := Width (V);
               Work.Options.Base_Size := V.Preferences.Base_Size;
               Work.Options.Publisher := V.Preferences.Publisher;
               Reading_Options (Work.Options);
               Work.Options.Scale := V.Scale;
               Work.Height := Height (V);
               Work.Options.Height := Height (V);
               Work.Options.Area := Area_Width (V);
               Running := Tabs (I).Request;
               Work.Request := Running;
               Work_Window := Window_Number;
               Loader.Start (Work);
               exit;
            elsif Tabs (I).Pending /= Reader.Idle then
               Work := new Reader.Session;
               Running := Tabs (I).Request;
               Reader.Start_Work (Tabs (I).all, Work.all);
               Work_Window := Window_Number;
               Loader.Start (Work);
               exit;
            end if;
         end loop;
      end Pump;

      --  The word count gives way to what the reader does, in any tab,
      --  keeping the chapters it counted, and goes on once Books is idle.
      procedure Yield_Count is
      begin
         if Work /= null and then Work.Pending = Reader.Count_Words then
            Work.Stop.Cancel;
            while Work /= null loop
               Pump (Wait => True);
            end loop;
         end if;
      end Yield_Count;

      --  Stop the video played in place, and show its still again.
      procedure Stop_Video is
      begin
         if Movie_Tab /= null then
            Movie_Tab.Playing_Node := 0;
         end if;
         Movie_Start_Ms := 0;
         Movie.Stop;
         Listener.Stop;
         Containers.Remove_Media (To_String (Movie_File));
         Movie_File := Null_Unbounded_String;
         Movie_Has_Script := False;
         Movie_Hidden := False;
         Movie_Description_Cues := Videolib.Subtitles.Empty;
         V.Video_Marks.Clear;
         if Described > 0 and then not Aloud then
            Hostkit.Speech.Stop;
         end if;
         Described := 0;
         V.Video_Position := 0;
         V.Video_Duration := 0;
         Movie_Tab := null;
         Movie_Node := 0;
         Movie_Waiting := False;
         Movie_Asked := False;
         Movie_Serial := 0;
         V.Video_Node := 0;
         V.Video_Width := 0;
         V.Video_Height := 0;
         V.Video_Pixels := Guikit.Shared_Bytes.Empty;
         V.Video_Paused := False;
         if Win /= null then
            Win.Dirty := True;
         end if;
      end Stop_Video;

      procedure Stop_Aloud is
      begin
         Narrator.Stop;
         Containers.Remove_Media (To_String (Narrator_Copy));
         Narrator_Copy := Null_Unbounded_String;
         Narrator_File := Null_Unbounded_String;
         Narrating := False;
         Waiting_Clip := 0;
         if Aloud then
            Hostkit.Speech.Stop;
            if Aloud_Tab /= null then
               Reader.Stop_Speaking (Aloud_Tab.all);
            end if;
         end if;
         Aloud := False;
         Aloud_Tab := null;
         Aloud_Wanted := 0;
      end Stop_Aloud;

      --  What the video or sound played in place is doing, through
      --  whichever player plays it.
      type Media_State is (Media_Idle, Media_Playing, Media_Paused, Media_Ended, Media_Failed);
      function Movie_State return Media_State is
      begin
         if Movie_Sound_Only then
            case Listener.State is
               when Audiolib.Playback.Playing => return Media_Playing;
               when Audiolib.Playback.Paused => return Media_Paused;
               when Audiolib.Playback.Ended => return Media_Ended;
               when Audiolib.Playback.Failed => return Media_Failed;
               when others => return Media_Idle;
            end case;
         end if;
         case Movie.State is
            when Videolib.Players.Playing => return Media_Playing;
            when Videolib.Players.Paused => return Media_Paused;
            when Videolib.Players.Ended => return Media_Ended;
            when Videolib.Players.Failed => return Media_Failed;
            when Videolib.Players.Idle => return Media_Idle;
         end case;
      end Movie_State;

      --  How far it has played, in milliseconds.
      function Movie_Position return Natural is
         use type Videolib.Tick;
      begin
         if Movie_Sound_Only then
            return (if Listener.Sample_Rate = 0 then 0
                    else Natural (Long_Long_Integer'Min
                      (Long_Long_Integer (Natural'Last),
                       Long_Long_Integer (Listener.Position) * 1_000 / Long_Long_Integer (Listener.Sample_Rate))));
         end if;
         return Natural (Videolib.Tick'Min (Videolib.Tick (Natural'Last), Videolib.Tick'Max (0, Movie.Position)
                                                                             / 1_000_000));
      end Movie_Position;

      --  Go to Ms milliseconds in, playing on or staying paused as it was.
      procedure Seek_Movie (Ms : Natural) is
         use type Videolib.Tick;
      begin
         if Movie_Sound_Only then
            if Listener.Sample_Rate > 0 then
               Listener.Seek (Audiolib.Frame_Count (Long_Long_Integer (Ms) * Long_Long_Integer (Listener.Sample_Rate)
                                                    / 1_000));
            end if;
         else
            Movie.Seek (Videolib.Tick (Ms) * 1_000_000);
         end if;
         Movie_Serial := 0;
         Described := 0;
         if Win /= null then
            Win.Dirty := True;
         end if;
      end Seek_Movie;

      --  Pause what plays, and play on what is paused or from the start what
      --  ended.
      procedure Toggle_Movie is
      begin
         case Movie_State is
            when Media_Playing =>
               if Movie_Sound_Only then
                  Listener.Pause;
               else
                  Movie.Pause;
               end if;
            when Media_Paused =>
               if Movie_Sound_Only then
                  Listener.Resume;
               else
                  Movie.Resume;
               end if;
            when Media_Ended =>
               if Movie_Sound_Only then
                  Listener.Seek (0);
                  Listener.Resume;
               else
                  Movie.Resume;
               end if;
            when others =>
               null;
         end case;
         if Win /= null then
            Win.Dirty := True;
         end if;
      end Toggle_Movie;

      --  Play video (or sound) Node of the chapter shown in S, in place: its
      --  file copied out in the background, a piece at a time, with its
      --  text track, then played from there (Follow_Video). The one playing
      --  there pauses, a paused one goes on, an ended one starts again.
      --  Reading aloud stops: one sound at a time.
      procedure Play_Video (S : Tab; Node : Positive) is
         Hidden : constant Boolean := Node = S.Doc.Background_Node and then Length (S.Doc.Background.Path) > 0;
      begin
         if not Hidden and then not S.Doc.Videos.Contains (Node) then
            return;
         elsif Movie_Tab = S and then Movie_Node = Node and then Movie_Occurrence = Natural (S.Doc.Occurrence)
           and then not Movie_Waiting
         then
            Toggle_Movie;
            return;
         end if;
         Stop_Video;
         Stop_Aloud;
         declare
            Item : constant Documents.Video := (if Hidden then S.Doc.Background else S.Doc.Videos (Node));
         begin
            Movie_Hidden := Hidden;
            Movie_Chapters := Item.Chapters;
            Movie_Chapters_Kind := Item.Chapters_Kind;
            Movie_Descriptions := Item.Descriptions;
            Movie_Descriptions_Kind := Item.Descriptions_Kind;
            Movie_Tab := S;
            Movie_Node := Node;
            Movie_Occurrence := Natural (S.Doc.Occurrence);
            Movie_Window := Window_Number;
            Movie_Path := Item.Path;
            Movie_Looping := Item.Looping;
            Movie_Muted := Item.Muted;
            Movie_Sound_Only := Item.Sound_Only;
            Movie_Track_Kind := Item.Track_Kind;
            Movie_Track := Item.Track;
            Movie_Waiting := True;
            Movie_Asked := Reader.Ask_Media (S.all, To_String (Item.Path), To_String (Item.Track),
                                             To_String (Item.Chapters), To_String (Item.Descriptions));
            if Movie_Asked then
               Pump;
            end if;
         end;
         if not Hidden then
            V.Announcement := To_Unbounded_String (Text ("video.playing"));
         end if;
      end Play_Video;

      --  A click at X, Y of Page on video (or sound) Node: on the controls of
      --  the one played, the button plays or pauses it and the bar goes
      --  where it is clicked; anywhere else it plays or pauses.
      procedure Click_Video (S : Tab; Node : Positive; X, Y : Float; Page : Positive) is
         BX, BY, BW, BH : Float;
         Found : Boolean;
      begin
         Reader.Box_Of (S.all, Node, BX, BY, BW, BH, Found, Page);
         if Found and then Movie_Tab = S and then Movie_Node = Node and then not Movie_Waiting then
            declare
               Parts : constant Rendering.Control_Parts := Rendering.Controls_Of (V, BX, BY, BW, BH, Movie_Sound_Only);
            begin
               if Y >= Parts.Top and then X >= Parts.Bar_X - 4.0 and then X <= Parts.Bar_X + Parts.Bar_Width + 4.0
                 and then Movie_Duration > 0
               then
                  declare
                     Wanted : Natural :=
                       Natural (Float (Movie_Duration)
                                * Float'Max (0.0, Float'Min (1.0, (X - Parts.Bar_X) / Parts.Bar_Width)));
                  begin
                     --  To a chapter's start where the click is within six
                     --  pixels of its mark.
                     for M of V.Video_Marks loop
                        if abs (X - (Parts.Bar_X + Parts.Bar_Width * Float (M) / Float (Movie_Duration)))
                          <= 6.0 * V.Scale
                        then
                           Wanted := M;
                           exit;
                        end if;
                     end loop;
                     Seek_Movie (Wanted);
                  end;
                  return;
               elsif Y >= Parts.Top and then X >= BX + Parts.Button then
                  return;
               end if;
            end;
         end if;
         Play_Video (S, Node);
      end Click_Video;

      --  The text track read with it, as Videolib's script, shown where
      --  subtitles are on.
      procedure Show_Track (Data : Unbounded_String) is
         use type Videolib.Status_Code;
         Kind : constant String := To_String (Movie_Track_Kind);
         Bytes : Videolib.Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Length (Data)));
         Status : Videolib.Status_Code := Videolib.Ok;
         Cues : Videolib.Subtitles.Cue_Track;
      begin
         Movie_Has_Script := False;
         if Length (Data) = 0 or else Kind = "" then
            return;
         end if;
         for I in Bytes'Range loop
            Bytes (I) := Character'Pos (Element (Data, Positive (I)));
         end loop;
         if Kind in "vtt" | "srt" then
            Videolib.Subtitles.Parse
              (Bytes, (if Kind = "vtt" then Videolib.Subtitles.WebVTT else Videolib.Subtitles.SRT), Cues, Status,
               (Markup => Videolib.Subtitles.Keep_Markup, Errors => Videolib.Subtitles.Skip_Cue));
            if Status = Videolib.Ok then
               Movie_Script := Videolib.Subtitles.Scripts.From_Cues
                 (Cues, (if Kind = "vtt" then Videolib.Subtitles.WebVTT else Videolib.Subtitles.SRT));
            end if;
         else
            Videolib.Subtitles.Scripts.Parse
              (Bytes, (if Kind = "ttml" then Videolib.Subtitles.Scripts.TTML else Videolib.Subtitles.Scripts.ASS),
               Movie_Script, Status);
         end if;
         Movie_Has_Script := Status = Videolib.Ok;
         if Movie_Has_Script and then Subtitles_On then
            Movie.Show_Subtitles (Movie_Script);
         end if;
      end Show_Track;

      --  Cues of a WebVTT or SRT track read with the video (Kind vtt or srt),
      --  their markup left out; none where they do not read.
      function Cues_Of (Data, Kind : Unbounded_String) return Videolib.Subtitles.Cue_Track is
         use type Videolib.Status_Code;
         Bytes : Videolib.Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Length (Data)));
         Status : Videolib.Status_Code := Videolib.Ok;
         Cues : Videolib.Subtitles.Cue_Track;
      begin
         if Length (Data) = 0 or else To_String (Kind) not in "vtt" | "srt" then
            return Videolib.Subtitles.Empty;
         end if;
         for I in Bytes'Range loop
            Bytes (I) := Character'Pos (Element (Data, Positive (I)));
         end loop;
         Videolib.Subtitles.Parse
           (Bytes, (if To_String (Kind) = "vtt" then Videolib.Subtitles.WebVTT else Videolib.Subtitles.SRT), Cues,
            Status, (Markup => Videolib.Subtitles.Strip_Markup, Errors => Videolib.Subtitles.Skip_Cue));
         return (if Status = Videolib.Ok then Cues else Videolib.Subtitles.Empty);
      end Cues_Of;

      --  Start what Play_Video asked for, its file copied out: Status not
      --  Ok where it cannot play.
      procedure Start_Movie (S : Tab; Ok : out Boolean) is
         use type Videolib.Status_Code;
         use type Audiolib.Status_Code;
         use type Videolib.Tick;
         File : constant String := To_String (Movie_File);
      begin
         Ok := False;
         Movie_Duration := 0;
         if Movie_Sound_Only then
            declare
               Status : Audiolib.Status_Code := Audiolib.Ok;
               Probe : Audiolib.Readers.Reader;
               Info : Audiolib.Descriptions.Description;
            begin
               Probe.Open_File (File, Status);
               if Status = Audiolib.Ok then
                  Info := Probe.Description;
                  if Info.Total_Known and then Info.Sample_Rate > 0 then
                     Movie_Duration := Natural (Long_Long_Integer'Min
                       (Long_Long_Integer (Natural'Last),
                        Long_Long_Integer (Info.Total_Frames) * 1_000 / Long_Long_Integer (Info.Sample_Rate)));
                  end if;
               end if;
               Probe.Close;
               Listener.Set_Volume (Long_Float (V.Preferences.Narration_Volume) / 100.0);
               Listener.Play_File (File, Status, "Books");
               Ok := Status = Audiolib.Ok;
            end;
         else
            declare
               Status : Videolib.Status_Code := Videolib.Ok;
               Info : Videolib.Metadata.Media_Info;
            begin
               Videolib.Formats.Probe_File (File, Info, Status);
               if Status = Videolib.Ok and then Info.Duration.Known then
                  Movie_Duration := Natural (Videolib.Tick'Min
                    (Videolib.Tick (Natural'Last), Videolib.Tick'Max (0, Info.Duration.Value) / 1_000_000));
               end if;
               Movie.Play_File (File, Status, Sound => not Movie_Muted and then not Headless, Name_Shown => "Books");
               Ok := Status = Videolib.Ok;
               if Ok then
                  Show_Track (S.Track_Data);
                  --  Its chapters' starts, marked on the seek bar; its
                  --  descriptions, spoken as they come where D asks.
                  declare
                     Marks : constant Videolib.Subtitles.Cue_Track := Cues_Of (S.Chapters_Data, Movie_Chapters_Kind);
                  begin
                     V.Video_Marks.Clear;
                     for I in 1 .. Videolib.Subtitles.Length (Marks) loop
                        exit when Natural (V.Video_Marks.Length) >= 256;
                        V.Video_Marks.Append
                          (Natural (Videolib.Tick'Min
                             (Videolib.Tick (Natural'Last),
                              Videolib.Tick'Max (0, Videolib.Subtitles.Element (Marks, I).Start) / 1_000_000)));
                     end loop;
                  end;
                  Movie_Description_Cues := Cues_Of (S.Descriptions_Data, Movie_Descriptions_Kind);
                  Described := 0;
               end if;
            end;
         end if;
         S.Track_Data := Null_Unbounded_String;
         S.Chapters_Data := Null_Unbounded_String;
         S.Descriptions_Data := Null_Unbounded_String;
      end Start_Movie;

      --  Its description for now, spoken once as it begins, where D asks
      --  and reading aloud is not.
      procedure Describe_Now (S : Tab) is
         use type Videolib.Tick;
         Now : constant Videolib.Tick := Videolib.Tick (Movie_Position) * 1_000_000;
      begin
         if not Describe_On or else Aloud or else Headless then
            return;
         end if;
         for I in Described + 1 .. Videolib.Subtitles.Length (Movie_Description_Cues) loop
            declare
               Cue : constant Videolib.Subtitles.Cue := Videolib.Subtitles.Element (Movie_Description_Cues, I);
            begin
               exit when Cue.Start > Now;
               if Now < Cue.Finish then
                  Described := I;
                  --  No speech on this system: descriptions off again.
                  if not Hostkit.Speech.Speak (To_String (Cue.Text), To_String (S.Pub.Language)) then
                     Describe_On := False;
                  end if;
                  exit;
               end if;
            end;
         end loop;
      end Describe_Now;

      --  The picture of the video played in place for the page, drawn at the
      --  size it is shown at (at most 3840 by 2160): straight into the
      --  bytes the window takes, or through an image where subtitles are
      --  drawn over it.
      procedure Draw_Movie_Frame (S : Tab) is
         use type Videolib.Status_Code;
         use type Videolib.Players.Subtitle_State;
         Frame : Videolib.Frames.Frame;
         X, Y, W, H : Float;
         Found : Boolean;
      begin
         Movie.Current_Frame (Frame);
         if Videolib.Frames.Is_Null (Frame) then
            return;
         end if;
         Reader.Box_Of (S.all, Movie_Node, X, Y, W, H, Found);
         if not Found then
            Reader.Box_Of (S.all, Movie_Node, X, Y, W, H, Found, S.Page + 1);
         end if;
         declare
            Options : constant Videolib.Rendering.Render_Options :=
              (Videolib.Rendering.Default_Options with delta
                 Mode => Videolib.Rendering.Fit_Within,
                 Width => (if Found then Integer'Max (16, Integer'Min (3_840, Integer (W))) else 960),
                 Height => (if Found then Integer'Max (16, Integer'Min (2_160, Integer (H))) else 540));
            Report : Videolib.Rendering.Render_Report;
            Status : Videolib.Status_Code := Videolib.Ok;
            Out_W, Out_H : Natural := 0;
         begin
            if Movie_Has_Script and then Subtitles_On
              and then Movie.Subtitles = Videolib.Players.Shown
            then
               declare
                  Picture : Imagelib.Image;
                  Drawn : Boolean;
                  procedure Fill (Data : out Guikit.Shared_Bytes.Byte_Buffer) is
                     I : Positive := Data'First;
                  begin
                     for B of Picture.Pixels loop
                        Data (I) := Interfaces.Unsigned_8 (B);
                        I := I + 1;
                     end loop;
                  end Fill;
               begin
                  Videolib.Rendering.Render (Frame, Picture, Report, Status, Options);
                  if Status = Videolib.Ok then
                     Movie.Draw_Subtitles (Picture, Drawn, Status);
                  end if;
                  if Picture.Width > 0 and then Natural (Picture.Pixels.Length) = 4 * Picture.Width * Picture.Height
                  then
                     V.Video_Pixels := Guikit.Shared_Bytes.Create (4 * Picture.Width * Picture.Height, Fill'Access);
                     V.Video_Width := Picture.Width;
                     V.Video_Height := Picture.Height;
                  end if;
               end;
               return;
            end if;
            Videolib.Rendering.Output_Size (Videolib.Frames.Info (Frame), Options, Out_W, Out_H, Status);
            if Status /= Videolib.Ok or else Out_W = 0 or else Out_H = 0 then
               return;
            end if;
            declare
               Rendered : Boolean := False;
               procedure Fill (Data : out Guikit.Shared_Bytes.Byte_Buffer) is
                  Target : Videolib.Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Data'Length))
                    with Import, Address => Data (Data'First)'Address;
               begin
                  Videolib.Rendering.Render_To (Frame, Target, Videolib.Byte_Count (4 * Out_W), Report,
                                                Status, Options);
                  Rendered := Status = Videolib.Ok;
               end Fill;
               Pixels : constant Guikit.Shared_Bytes.Bytes :=
                 Guikit.Shared_Bytes.Create (4 * Out_W * Out_H, Fill'Access);
            begin
               if Rendered then
                  V.Video_Pixels := Pixels;
                  V.Video_Width := Out_W;
                  V.Video_Height := Out_H;
               end if;
            end;
         end;
      end Draw_Movie_Frame;

      --  The video or sound played in place, at each frame of the window:
      --  started once its file is copied out; the video's latest picture
      --  drawn for the page; how far it is; looped where it asks; stopped
      --  where its tab, chapter, page or window no longer shows it.
      --  Elsewhere the page shows none. A video or sound that plays itself
      --  (autoplay) starts as its page is shown, once.
      procedure Follow_Video is
         S : constant Tab := Active;
      begin
         --  A place gone to that names a time in audio or video plays it
         --  from there.
         if S /= null and then not S.Loading and then S.Status = OK and then S.Pending = Reader.Idle
           and then S.Media_Start_Node /= 0
         then
            declare
               Node : constant Positive := S.Media_Start_Node;
               Ms : constant Natural := S.Media_Start_Ms;
            begin
               S.Media_Start_Node := 0;
               if Types."=" (S.Media_Start_Spine, S.Doc.Occurrence) and then S.Doc.Videos.Contains (Node) then
                  if Movie_Tab = S and then Movie_Node = Node and then Movie_Occurrence = Natural (S.Doc.Occurrence)
                    and then not Movie_Waiting
                  then
                     Seek_Movie (Ms);
                  else
                     Play_Video (S, Node);
                     if Movie_Tab = S then
                        Movie_Start_Ms := Ms;
                     end if;
                  end if;
               end if;
            end;
         end if;
         if Movie_Tab = null and then S /= null and then not S.Loading and then S.Status = OK
           and then S.Pending = Reader.Idle and then V.Input = Reading and then not Headless
         then
            declare
               Node : constant Natural := Reader.First_Video (S.all);
               Already : constant Boolean :=
                 Autoplayed_Tab = S and then Autoplayed_Occurrence = Natural (S.Doc.Occurrence);
            begin
               if Node /= 0 and then S.Doc.Videos (Node).Autoplay
                 and then not (Already and then Autoplayed_Node = Node)
               then
                  Autoplayed_Tab := S;
                  Autoplayed_Occurrence := Natural (S.Doc.Occurrence);
                  Autoplayed_Node := Node;
                  Play_Video (S, Node);
               elsif S.Doc.Background_Node /= 0 and then not Already then
                  --  The chapter's background sound, once as it is shown.
                  Autoplayed_Tab := S;
                  Autoplayed_Occurrence := Natural (S.Doc.Occurrence);
                  Autoplayed_Node := S.Doc.Background_Node;
                  Play_Video (S, S.Doc.Background_Node);
               end if;
            end;
         end if;
         if Movie_Tab = null or else Window_Number /= Movie_Window then
            if V.Video_Node /= 0 then
               V.Video_Node := 0;
               V.Video_Pixels := Guikit.Shared_Bytes.Empty;
               V.Video_Width := 0;
               Win.Dirty := True;
            end if;
            return;
         elsif S /= Movie_Tab or else S.Loading or else Natural (S.Doc.Occurrence) /= Movie_Occurrence
           or else (not Movie_Hidden and then not S.Doc.Videos.Contains (Movie_Node))
           or else (not Movie_Hidden and then V.Display /= Rendering.Continuous and then S.Pending = Reader.Idle
                    and then not Reader.On_Pages
                      (S.all, Movie_Node, Integer'Max (1, S.Page - (if Two (V) then 1 else 0)),
                       S.Page + (if Two (V) then 1 else 0)))
         then
            Stop_Video;
            return;
         end if;
         V.Video_Node := Movie_Node;
         V.Video_Occurrence := Movie_Occurrence;
         --  A bookmark made now names the time it plays at.
         S.Playing_Node := (if Movie_Hidden then 0 else Movie_Node);
         S.Playing_Ms := (if Movie_Waiting then Movie_Start_Ms else Movie_Position);
         if Movie_Waiting then
            if not Movie_Asked then
               Movie_Asked := Reader.Ask_Media (S.all, To_String (Movie_Path), To_String (Movie_Track),
                                                To_String (Movie_Chapters), To_String (Movie_Descriptions));
               if Movie_Asked then
                  Pump;
               end if;
            elsif S.Pending = Reader.Idle and then S.Media_For = Movie_Path then
               declare
                  Started : Boolean;
               begin
                  Movie_File := S.Media_File;
                  S.Media_File := Null_Unbounded_String;
                  S.Media_For := Null_Unbounded_String;
                  Movie_Waiting := False;
                  if S.Media_Status /= OK or else Length (Movie_File) = 0 then
                     S.Notice := (if S.Media_Status = Too_Large then Too_Large else No_Video);
                     Stop_Video;
                     return;
                  end if;
                  Start_Movie (S, Started);
                  if not Started then
                     S.Notice := No_Video;
                     Stop_Video;
                     return;
                  end if;
                  if Movie_Start_Ms > 0 then
                     Seek_Movie (Movie_Start_Ms);
                     Movie_Start_Ms := 0;
                  end if;
               end;
            end if;
            V.Video_Paused := False;
            return;
         end if;
         case Movie_State is
            when Media_Failed | Media_Idle =>
               S.Notice := No_Video;
               Stop_Video;
               return;
            when Media_Ended =>
               if Movie_Looping then
                  Toggle_Movie;
               end if;
            when others =>
               null;
         end case;
         if not Movie_Sound_Only and then Movie.Serial /= Movie_Serial then
            Movie_Serial := Movie.Serial;
            Draw_Movie_Frame (S);
            Win.Dirty := True;
         end if;
         declare
            Paused : constant Boolean := Movie_State /= Media_Playing;
            Shown : constant Natural := Movie_Position;
         begin
            if Paused /= V.Video_Paused or else Shown / 1_000 /= V.Video_Position / 1_000
              or else V.Video_Duration /= Movie_Duration
            then
               V.Video_Paused := Paused;
               V.Video_Duration := Movie_Duration;
               Win.Dirty := True;
            end if;
            V.Video_Position := Shown;
         end;
         if not Movie_Sound_Only and then Movie_State = Media_Playing then
            Describe_Now (S);
         end if;
      end Follow_Video;

      --  Whether a video or sound plays, or waits for its file: the window
      --  then asks for frames often.
      function Movie_Live return Boolean is
        (Movie_Tab /= null and then (Movie_Waiting or else Movie_State = Media_Playing));

      --  Speak the sentence of S to speak, in its book's language, at the
      --  speed chosen: a change is heard from the next sentence.
      procedure Say_Spoken (S : Tab) is
      begin
         if not Hostkit.Speech.Speak (Reader.Spoken_Text (S.all), To_String (S.Pub.Language),
                                      V.Preferences.Voice_Speed)
         then
            Stop_Aloud;
            S.Notice := No_Speech;
         end if;
      end Say_Spoken;

      --  The narration's speed and volume as chosen.
      procedure Narrator_Sound is
      begin
         Narrator.Set_Speed (Long_Float (V.Preferences.Narration_Speed) / 100.0);
         Narrator.Set_Volume (Long_Float (V.Preferences.Narration_Volume) / 100.0);
      end Narrator_Sound;

      --  Play clip Index of the narration of S's chapter: its audio file
      --  read from the book into the player where another (or none) is in
      --  it, and the sound moved to where the clip starts.
      procedure Play_Clip (S : Tab; Index : Positive) is
         use type Audiolib.Status_Code;
         use type Audiolib.Playback.Player_State;
         Clip : constant Overlays.Clip := S.Narration (Index);
         Status : Audiolib.Status_Code := Audiolib.Ok;
      begin
         Waiting_Clip := 0;
         if Narrator_File /= Clip.Audio or else Narrator.State in Audiolib.Playback.Idle | Audiolib.Playback.Failed
         then
            if S.Media_For /= Clip.Audio then
               --  Copied out in the background, a piece at a time;
               --  Follow_Narration plays it from there once copied.
               Narrator.Stop;
               Narrator_File := Null_Unbounded_String;
               Waiting_Clip := Index;
               Yield_Count;
               if S = Active and then Reader.Ask_Media (S.all, To_String (Clip.Audio)) then
                  Pump;
               end if;
               return;
            elsif S.Media_Status /= OK or else Length (S.Media_File) = 0 then
               Stop_Aloud;
               S.Notice := (if S.Media_Status = OK then No_Sound else S.Media_Status);
               S.Media_For := Null_Unbounded_String;
               return;
            end if;
            Narrator_Sound;
            Narrator.Stop;
            Containers.Remove_Media (To_String (Narrator_Copy));
            Narrator_Copy := S.Media_File;
            S.Media_File := Null_Unbounded_String;
            S.Media_For := Null_Unbounded_String;
            Narrator.Play_File (To_String (Narrator_Copy), Status, "Books");
            if Status /= Audiolib.Ok then
               Stop_Aloud;
               S.Notice := No_Sound;
               return;
            end if;
            Narrator_File := Clip.Audio;
         end if;
         if Narrator.Sample_Rate > 0 then
            Narrator.Seek (Audiolib.Frame_Count (Long_Long_Integer (Clip.First_Ms)
                           * Long_Long_Integer (Narrator.Sample_Rate) / 1_000));
         end if;
         if Narrator.State = Audiolib.Playback.Paused then
            Narrator.Resume;
         end if;
      end Play_Clip;

      procedure Queue_Operation (Kind : Reader.Operation) is
      begin
         Active.Quiet_Work := False;
         Yield_Count;
         if Work /= null and then Active.Request = Running then
            Work.Stop.Cancel;
         end if;
         Active.Pending := Kind;
         Active.Target_Width := Width (V);
         Active.Target_Height := Height (V);
         Active.Target_Area := Area_Width (V);
         Pump;
      end Queue_Operation;

      procedure Next_Aloud (S : Tab);

      --  The skippable structures the reader's settings leave out.
      function Skip_Set return Overlays.Kind_Set is
        ([Overlays.Page_Numbers => V.Preferences.Skip_Pages, Overlays.Notes => V.Preferences.Skip_Notes,
          Overlays.Sidebars => V.Preferences.Skip_Sidebars, Overlays.Tables_Lists => V.Preferences.Skip_Tables]);

      --  Read aloud from byte From of the chapter S shows: its narration,
      --  where it has one and there is a sound output to play it on, else in
      --  the system's voice; past the chapter's end, on to the next.
      procedure Read_From (S : Tab; From : Natural) is
         Status : Errors.Code := Missing;
         Start : Natural := 0;
      begin
         S.Skip := Skip_Set;
         if Reader.Narration_Path (S.all) /= "" and then Audiolib.Playback.Output_Available then
            if Natural (S.Narration_In) = Natural (S.Doc.Occurrence) and then not S.Narration.Is_Empty then
               Status := OK;
            else
               Reader.Load_Narration (S.all, Never, Status);
            end if;
         end if;
         if Status = OK then
            Start := Reader.Narrate_From (S.all, From);
         end if;
         if Status = OK and then Start = 0 then
            --  Everything from here is left out: on to the next chapter.
            Hostkit.Speech.Stop;
            if Narrating then
               Narrator.Stop;
               Narrator_File := Null_Unbounded_String;
            end if;
            Narrating := True;
            Next_Aloud (S);
         elsif Status = OK then
            Hostkit.Speech.Stop;
            Narrating := True;
            Play_Clip (S, Start);
         else
            if Narrating then
               Narrator.Stop;
               Narrator_File := Null_Unbounded_String;
               Narrating := False;
            end if;
            if Reader.Speak_From (S.all, From) then
               Say_Spoken (S);
            else
               Next_Aloud (S);
            end if;
         end if;
      end Read_From;

      --  The narration heard past the end of its clip goes on to the next,
      --  highlighting its element, the sound moved only where the next clip
      --  does not play on from this one; past the chapter's last, on to the
      --  next chapter.
      procedure Follow_Narration (S : Tab) is
         use type Audiolib.Playback.Player_State;
         I : constant Natural := S.Narrated;
      begin
         S.Skip := Skip_Set;
         if Waiting_Clip > 0 then
            --  Its audio file read (or not): play it, or ask again where
            --  another operation came first.
            if Waiting_Clip <= S.Narration.Last_Index then
               Play_Clip (S, Waiting_Clip);
            else
               Stop_Aloud;
            end if;
            return;
         elsif Narrator.State = Audiolib.Playback.Failed then
            Stop_Aloud;
            S.Notice := No_Sound;
            return;
         elsif I = 0 or else I > S.Narration.Last_Index then
            Stop_Aloud;
            return;
         end if;
         declare
            Clip : constant Overlays.Clip := S.Narration (I);
            Rate : constant Natural := Narrator.Sample_Rate;
            Heard_Ms : constant Long_Long_Integer :=
              (if Rate = 0 then 0 else Long_Long_Integer (Narrator.Position) * 1_000 / Long_Long_Integer (Rate));
            Ended : constant Boolean := Narrator.State in Audiolib.Playback.Ended | Audiolib.Playback.Idle;
         begin
            if not Ended and then (Clip.Last_Ms = Natural'Last or else Heard_Ms < Long_Long_Integer (Clip.Last_Ms))
            then
               return;
            elsif Reader.Next_Clip (S.all, I) /= 0 then
               declare
                  Next : constant Positive := Reader.Next_Clip (S.all, I);
               begin
                  Reader.Narrate (S.all, Next);
                  if Ended or else Next /= I + 1 or else not Overlays.Follows (Clip, S.Narration (Next)) then
                     Play_Clip (S, Next);
                  end if;
               end;
            else
               Narrator.Stop;
               Narrator_File := Null_Unbounded_String;
               Next_Aloud (S);
            end if;
         end;
      end Follow_Narration;

      --  Past the last sentence of the chapter of S, which is shown: on to
      --  the next chapter's start, or the end at the book's.
      procedure Next_Aloud (S : Tab) is
         I : constant Natural := Reader.Turn_To (S.all, True, Two (V), Landscape (V));
      begin
         if I = 0 then
            Stop_Aloud;
         else
            Aloud_Wanted := Natural (S.Pub.Spine (I).ID);
            S.Destination := (S.Pub.Spine (I).ID, 0);
            Queue_Operation (Reader.Turn);
         end if;
      end Next_Aloud;

      --  In continuous mode, lay out the neighbouring chapter in the background
      --  when its edge is in view, so scrolling runs on into it.
      procedure Prefetch is
      begin
         if Active /= null and then Two (V) and then Work = null and then not Active.Loading
           and then Active.Status = OK and then Active.Pending = Reader.Idle and then V.Input = Reading
           and then (Reader.Partner (Active.all, Natural (Active.Doc.Occurrence), Landscape (V)) /= 0
                     or else Reader.Facing_Before (Active.all, Natural (Active.Doc.Occurrence), Landscape (V)) /= 0)
         then
            --  The page facing this one in a spread of fixed pages.
            Reader.Look_Around
              (Active.all, Reader.Partner (Active.all, Natural (Active.Doc.Occurrence), Landscape (V)) /= 0);
            if Active.Pending = Reader.Look_Around then
               Pump;
            end if;
         elsif Active /= null and then V.Display = Continuous and then Work = null and then not Active.Loading
           and then Active.Status = OK and then Active.Pending = Reader.Idle and then V.Input = Reading
         then
            if Active.Page = Active.Flow.Pages then
               Reader.Look_Around (Active.all, True);
            end if;
            if Active.Page = 1 then
               Reader.Look_Around (Active.all, False);
            end if;
            if Active.Pending = Reader.Look_Around then
               Pump;
            end if;
         end if;
      end Prefetch;

      --  Count the words of the book's chapters in the background while
      --  nothing else is to be done, for the time left in the book.
      procedure Count_Words is
      begin
         if Active /= null and then Work = null and then V.Input = Reading and then Reader.Wants_Words (Active.all)
         then
            Active.Pending := Reader.Count_Words;
            Pump;
         end if;
      end Count_Words;

      --  A page read through and turned forward tells the reader's speed:
      --  its words over the time it was shown.
      procedure Learn_Pace is
         S : constant Tab := Active;
      begin
         if S = null or else S.Loading or else S.Status /= OK or else V.Input /= Reading or else Headless or else Smoke
         then
            return;
         end if;
         Reader.Update_Pace (S.all);
         if V.Current = Pace_Tab and then Natural (S.Doc.Occurrence) = Pace_Chapter and then S.Page = Pace_Page then
            return;
         end if;
         if V.Current = Pace_Tab
           and then ((Natural (S.Doc.Occurrence) = Pace_Chapter and then S.Page = Pace_Page + 1)
                     or else (Natural (S.Doc.Occurrence) = Reader.Linear_After (S.all, Pace_Chapter, True)
                              and then S.Page = 1))
         then
            declare
               Took : constant Duration := Ada.Calendar."-" (Ada.Calendar.Clock, Pace_Since);
               Own : constant Pace.Speed :=
                 (if S.Reading_Speed in Pace.Speed then S.Reading_Speed else V.Preferences.Reading_Speed);
               Learned : constant Pace.Speed := Pace.Learn (Own, Pace_Words, Took);
            begin
               --  The reader's speed, and this book's own, kept with it.
               V.Preferences.Reading_Speed := Pace.Learn (V.Preferences.Reading_Speed, Pace_Words, Took);
               if Learned /= Own then
                  S.Reading_Speed := Learned;
                  S.Dirty := True;
               end if;
            end;
         end if;
         Pace_Tab := V.Current;
         Pace_Chapter := Natural (S.Doc.Occurrence);
         Pace_Page := S.Page;
         Pace_Words := S.Page_Words;
         Pace_Since := Ada.Calendar.Clock;
      end Learn_Pace;

      --  A page turn or a scroll is a reading action: the time since the
      --  last one in the same book counts (Statistics.Counted). Reaching the
      --  book's end after a minute's reading finishes it. Written once a
      --  minute while they change, and at the end.
      procedure Track_Reading is
         S : constant Tab := Active;
         Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      begin
         if S = null or else S.Loading or else S.Status /= OK or else Headless or else Smoke then
            return;
         end if;
         Statistics.Note (Read_Tracker, V.Stats, Storage.Key (S.Pub.ID), Natural (S.Doc.Occurrence), S.Page, V.Scroll,
                          Now, Reader.At_Book_End (S.all, (if V.Display = Spread then 2 else 1)));
         if Stats_Writable and then V.Stats.Dirty and then Now - Stats_Written >= 60.0 then
            Stats_Writable := Statistics.Save (Store, V.Stats);
            if Words_Writable and then V.Vocab.Dirty and then not Vocabulary.Save (Store, V.Vocab) then
               V.Save_Failed := True;
            end if;
            Stats_Written := Now;
         end if;
      end Track_Reading;

      procedure Reflow_If_Needed is
         Wanted : Styles.Preferences := (if Active = null then (others => <>) else Active.Options);
      begin
         Reading_Options (Wanted);
         if Active /= null and then Active.Show_Hits and then Active.Pending = Reader.Idle then
            Reader.Refresh_Hits (Active.all);
         end if;
         if Active /= null and then not Active.Loading and then Active.Status = OK
           and then Active.Pending in Reader.Idle | Reader.Paginate
           and then V.Input not in Results_List | Page_Number
           and then (Active.Options.Width /= Width (V) or else Active.Height /= Height (V)
                     or else Active.Options.Area /= Area_Width (V))
           and then (Active.Target_Width /= Width (V) or else Active.Target_Height /= Height (V)
                     or else Active.Target_Area /= Area_Width (V))
         then
            Queue_Operation (Reader.Paginate);
         elsif Active /= null and then not Active.Loading and then Active.Status = OK
           and then Active.Pending = Reader.Idle
           and then V.Input not in Results_List | Page_Number
           and then Active.Options.Scale /= V.Scale
         then
            --  Moved to a display with another scale: restyle at it.
            Active.Target_Options := Active.Options;
            Active.Target_Options.Scale := V.Scale;
            Queue_Operation (Reader.Restyle);
         elsif Active /= null and then not Active.Loading and then Active.Status = OK
           and then Active.Pending = Reader.Idle
           and then V.Input not in Results_List | Page_Number
           and then Styles."/=" (Wanted, Active.Options)
         then
            --  The reading font, spacing or alignment changed: restyle with them.
            Active.Target_Options := Wanted;
            Active.Target_Options.Narration := Active.Options.Narration;
            Queue_Operation (Reader.Restyle);
         end if;
      end Reflow_If_Needed;

      --  A book's path, or its path and an EPUB CFI to open it at
      --  ("book.epub#epubcfi(/6/4!/4/2/1:3)"), unless a file has that name.
      procedure Add (Given : String; Allow_Duplicate : Boolean := False);
      --  A tab opened as Kept: its book, and once loaded what it had.
      procedure Open_As (Kept : Sessions.Kept_Tab) is
         Before : constant Natural := V.Count;
      begin
         Add (To_String (Kept.Path), Allow_Duplicate => True);
         if V.Count = Before + 1
           and then (not Kept.Back.Is_Empty or else not Kept.Forward.Is_Empty or else Kept.Chapter > 0)
         then
            Returning.Append (Coming_Back'(Request => Active.Request, Kept => Kept));
         end if;
      end Open_As;

      --  Whether Path names a file there.
      function There (Path : String) return Boolean is
      begin
         return Ada.Directories.Exists (Path)
           and then Ada.Directories."=" (Ada.Directories.Kind (Path), Ada.Directories.Ordinary_File);
      exception
         when others =>
            return False;
      end There;

      --  The window served's tabs told the language in force.
      procedure Retell_Tabs is
      begin
         --  The language chooses among a book's renditions too.
         for I in 1 .. V.Count loop
            if Tabs (I) /= null then
               Tabs (I).Locked_Text := To_Unbounded_String (Localization.Text ("notice.drm_chapter"));
            end if;
            if Tabs (I) /= null and then not Tabs (I).Loading then
               Reader.Set_Language (Tabs (I).all, Font, Localization.Locale_Code);
            end if;
         end loop;
      end Retell_Tabs;

      procedure Change_Language (To : Language) is
      begin
         V.Preferences.Locale := To;
         Select_Language (To);
         Retell_Tabs;
         Applied.Locale := To;
      end Change_Language;

      --  The settings shared by every window put in force in the one served
      --  where they changed since it last did, as each of Files' windows
      --  adopts another's settings (Adopt_Shared_Settings): changed in
      --  another window, or taken in from another Books.
      procedure Follow_Settings is
         P : Settings.Config renames V.Preferences;
      begin
         if P.Locale /= Applied.Locale then
            Select_Language (P.Locale);
            Retell_Tabs;
         end if;
         if Settings."/=" (P.Look, Applied.Look) then
            V.Theme := Looks.Apply (P.Look);
         end if;
         if P.Mode /= Applied.Mode then
            V.Display := Display_Mode'Val (P.Mode);
         end if;
         if P.Margin /= Applied.Margin then
            V.Margin := P.Margin;
         end if;
         if P.Column /= Applied.Column then
            V.Column := P.Column;
         end if;
         if Win /= null and then Applied /= (P.Locale, P.Look, P.Mode, P.Margin, P.Column) then
            Win.Dirty := True;
         end if;
         Applied := (P.Locale, P.Look, P.Mode, P.Margin, P.Column);
      end Follow_Settings;

      --  The settings as they are noted as those written and last seen.
      procedure Written_Now is
      begin
         Prefs_Written := To_Unbounded_String (Settings.Encode (V.Preferences));
         Prefs_Seen := Prefs_Written;
         Seen_Width := V.Preferences.Width;
         Seen_Height := V.Preferences.Height;
         Seen_Speed := V.Preferences.Reading_Speed;
      end Written_Now;

      --  The settings written, as Files writes its own after each change:
      --  what another Books saved meanwhile is taken in and put in force here.
      function Write_Preferences return Boolean is
         Saved : constant Boolean := Settings.Save (Store, V.Preferences);
      begin
         --  In force here at once, in the other windows as each is served.
         Follow_Settings;
         Written_Now;
         return Saved;
      end Write_Preferences;

      --  Settings changed since they were written: written now, or once a
      --  held change has rested.
      procedure Tend_Preferences is
         Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      begin
         if Persistent then
            declare
               Text_Now : constant String := Settings.Encode (V.Preferences);
            begin
               if Text_Now /= To_String (Prefs_Seen) then
                  Prefs_Held := Held_Input or else V.Preferences.Width /= Seen_Width
                    or else V.Preferences.Height /= Seen_Height or else V.Preferences.Reading_Speed /= Seen_Speed;
                  Prefs_Seen := To_Unbounded_String (Text_Now);
                  Prefs_Changed_At := Now;
                  Seen_Width := V.Preferences.Width;
                  Seen_Height := V.Preferences.Height;
                  Seen_Speed := V.Preferences.Reading_Speed;
               end if;
               if Text_Now /= To_String (Prefs_Written)
                 and then (not Prefs_Held or else Now - Prefs_Changed_At >= 0.5)
                 and then not Write_Preferences
               then
                  V.Save_Failed := True;
               end if;
            end;
         end if;
         Held_Input := False;
      end Tend_Preferences;

      procedure Add (Given : String; Allow_Duplicate : Boolean := False) is
         --  A name the host cannot have (one with a colon, on Windows) names
         --  no file.
         function Is_File (Name : String) return Boolean is
         begin
            return Ada.Directories.Exists (Name);
         exception
            when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
               return False;
         end Is_File;
         Mark : constant Natural := Ada.Strings.Fixed.Index (Given, "#epubcfi(", Ada.Strings.Backward);
         Split : constant Boolean := Mark > Given'First and then not Is_File (Given);
         Path : constant String := (if Split then Given (Given'First .. Mark - 1) else Given);
         At_CFI : constant String := (if Split then Given (Mark + 1 .. Given'Last) else "");
      begin
         for I in 1 .. V.Count loop
            if not Allow_Duplicate and then Tabs (I).Path = Path then
               V.Current := I;
               V.Panel := False;
               if At_CFI /= "" and then not Active.Loading then
                  Reader.Go_To_CFI (Active.all, Font, At_CFI, Defer => True);
                  Pump;
               elsif At_CFI /= "" then
                  Active.Open_At := To_Unbounded_String (At_CFI);
               end if;
               return;
            end if;
         end loop;
         if V.Count < Tabs'Last then
            V.Count := V.Count + 1;
            V.Current := V.Count;
            V.Panel := False;
            V.Selected := 1;
            Tabs (V.Current) := new Reader.Session;
            Serial := Serial + 1;
            Active.Request := Serial;
            Active.Loading := True;
            Active.Path := To_Unbounded_String (Path);
            Active.Open_At := To_Unbounded_String (At_CFI);
            Active.Language := To_Unbounded_String (Localization.Locale_Code);
            Active.Locked_Text := To_Unbounded_String (Localization.Text ("notice.drm_chapter"));
            Pump;
         elsif Active /= null then
            Active.Notice := Too_Large;
         end if;
      end Add;

      procedure Close is
      begin
         if Active /= null and then Active = Aloud_Tab then
            Stop_Aloud;
         end if;
         if Active /= null then
            if Saving = Active or else Active.Dirty then
               Flush;
            end if;
            if Work /= null and then Active.Request = Running then
               Work.Stop.Cancel;
            end if;
            --  Its reading stops with it, not at the next book read.
            if not Headless and then not Smoke and then not Active.Loading and then Active.Status = OK then
               Statistics.Close (Read_Tracker, V.Stats, Storage.Key (Active.Pub.ID), Ada.Calendar.Clock);
            end if;
            Closed.Append (Closed_Tab'(Kept => Kept_Of (Active), Index => V.Current));
            if Natural (Closed.Length) > Most_Closed then
               Closed.Delete_First;
            end if;
            Free (Tabs (V.Current));
            for I in V.Current .. V.Count - 1 loop
               Tabs (I) := Tabs (I + 1);
            end loop;
            Tabs (V.Count) := null;
            V.Count := V.Count - 1;
            V.Current := Natural'Min (V.Current, V.Count);
            V.Panel := False;
         end if;
      end Close;

      --  A tab shown, as a click on it shows it.
      procedure Show_Tab (Index : Positive) is
      begin
         V.Current := Integer'Min (V.Count, Index);
         V.Panel := False;
         V.Note := Null_Unbounded_String;
         V.Scroll := 0;
      end Show_Tab;

      --  The tab at From put at To, the tabs between moved up one to make
      --  room, and shown.
      procedure Move_Tab (From, To : Positive) is
         Moved : constant Tab := Tabs (From);
      begin
         if From < To then
            for I in From .. To - 1 loop
               Tabs (I) := Tabs (I + 1);
            end loop;
         else
            for I in reverse To + 1 .. From loop
               Tabs (I) := Tabs (I - 1);
            end loop;
         end if;
         Tabs (To) := Moved;
         Drag_Tab := 0;
         V.Current := To;
      end Move_Tab;

      --  Files' Close Other Tabs and Close Tabs to the Right: all but the tab
      --  at Keep, or those after it, closed once saved; one whose changes
      --  cannot be saved is left open. Keep's tab is shown.
      procedure Close_Tabs (Keep : Positive; Right_Only : Boolean) is
         Kept : constant Tab := Tabs (Keep);
      begin
         Flush;
         for I in reverse 1 .. V.Count loop
            if (if Right_Only then I > Keep else Tabs (I) /= Kept) and then not Tabs (I).Dirty then
               V.Current := I;
               Close;
            end if;
         end loop;
         for I in 1 .. V.Count loop
            if Tabs (I) = Kept then
               V.Current := I;
            end if;
         end loop;
         Drag_Tab := 0;
      end Close_Tabs;

      --  The tab closed last opened again, at the place it had; one whose
      --  book is gone is passed over for the one closed before it, as Files
      --  passes over a folder gone.
      procedure Reopen is
         Before : constant Natural := V.Count;
      begin
         while not Closed.Is_Empty and then V.Count = Before loop
            declare
               Last : constant Closed_Tab := Closed.Last_Element;
            begin
               Closed.Delete_Last;
               if There (To_String (Last.Kept.Path)) then
                  Open_As (Last.Kept);
                  if V.Count = Before + 1 and then Last.Index < V.Count then
                     Move_Tab (V.Count, Last.Index);
                  end if;
               end if;
            end;
         end loop;
      end Reopen;

      --  Ctrl+Q, as in Files: every window closes, each asked first where it
      --  has changes it could not save.
      procedure Quit_All is
         Back : constant Positive := Served;
      begin
         Quitting := True;
         for Window in 1 .. Window_Count loop
            Serve (Window);
            Flush;
            if (for some I in 1 .. V.Count => Tabs (I).Dirty) then
               V.Input := Unsaved_Quit;
               V.Buffer := Null_Unbounded_String;
               Win.Dirty := True;
               Serve (Back);
               return;
            end if;
         end loop;
         Serve (Back);
         Quit := True;
      end Quit_All;

      --  The window served closes once its tabs have: the last one quits
      --  Books; while Ctrl+Q closes them all, the others are asked next.
      procedure Leave_Window is
      begin
         if Quitting then
            Doomed := Window_Count > 1;
            Quit_All;
         elsif Window_Count > 1 then
            Doomed := True;
         else
            Quit := True;
         end if;
      end Leave_Window;

      procedure Request_Close (All_Tabs : Boolean) is
      begin
         Flush;
         if (if All_Tabs then (for some I in 1 .. V.Count => Tabs (I).Dirty)
             else Active /= null and then Active.Dirty)
         then
            V.Input := (if All_Tabs then Unsaved_Quit else Unsaved_Close);
            V.Buffer := Null_Unbounded_String;
            Win.Dirty := True;
         elsif All_Tabs then
            V.Input := Reading;
            Leave_Window;
         else
            V.Input := Reading;
            Close;
         end if;
      end Request_Close;

      procedure Cleanup is
      begin
         Stop_Aloud;
         --  A catalogue page or book on its way is given up: its worker
         --  ends, and a download leaves no part of the file behind.
         Catalogs.Cancel;
         for Window in 1 .. Window_Count loop
            Serve (Window);
            Flush;
         end loop;
         --  The last windows going: they are the session kept.
         if Persistent and then not Headless and then not Smoke then
            Keep_Session;
         end if;
         if not Headless and then not Smoke then
            Statistics.Stop (Read_Tracker, V.Stats, Ada.Calendar.Clock);
         end if;
         if Persistent and then not Settings.Save (Store, V.Preferences) then
            V.Save_Failed := True;
         end if;
         if Stats_Writable and then not Statistics.Save (Store, V.Stats) then
            V.Save_Failed := True;
         end if;
         if Words_Writable and then not Vocabulary.Save (Store, V.Vocab) then
            V.Save_Failed := True;
         end if;
         for Window in 1 .. Window_Count loop
            Serve (Window);
            while V.Count > 0 loop
               Close;
            end loop;
         end loop;
         if Work /= null then
            Pump (Wait => True);
         end if;
         if Length (Scratch) > 0 then
            declare
               use type Hostkit.Fs.Delete_Tree_Outcome;
               Released : constant Boolean := not Files.Acquire (Store, "");
            begin
               if not Released or else Hostkit.Fs.Delete_Tree_No_Follow (To_String (Scratch)) /=
                 Hostkit.Fs.Tree_Deleted
               then
                  V.Save_Failed := True;
               end if;
               Scratch := Null_Unbounded_String;
            end;
         end if;
         if Started then
            for Window in reverse 1 .. Window_Count loop
               Serve (Window);
               Close_Native;
            end loop;
            AT_Session.Stop;
            Glfw.Shutdown;
            Started := False;
         end if;
      end Cleanup;

      --  Files dropped on the window, and those the desktop asked Books to
      --  open (on macOS Finder's open-document event, Glfw.Open_Requests),
      --  each in a tab as if chosen.
      procedure Drain_Drops is
         Asked : constant Glfw.Open_Requests.Path_Vectors.Vector := Glfw.Open_Requests.Take (Tabs'Last + 1);
      begin
         if not Win.Drops.Pending.Is_Empty or else not Asked.Is_Empty then
            Yield_Count;
            V.Input := Reading;
            for Path of Win.Drops.Pending loop
               Add (Path);
            end loop;
            for Path of Asked loop
               Add (Path);
            end loop;
            Win.Drops.Pending.Clear;
            Win.Dirty := True;
         end if;
      end Drain_Drops;

      --  The answer to this window's catalogue request, once it has come: a
      --  page shown, a book downloaded opened in a tab of its own, or what
      --  went wrong said.
      procedure Take_Catalog is
         Got : Catalogs.Answer;
         Opened : Unbounded_String;
         Signed : Boolean := False;
      begin
         --  A sign-in's answer: on macOS a link to this Books, elsewhere
         --  handed over by the Books the browser started with it.
         for Link of Glfw.Open_Requests.Take_Links loop
            --  One for no sign-in waited for is dropped.
            Signed := Catalogs.Signed_In (Link) or else Signed;
         end loop;
         if Catalogs.Signing_In and then Ada.Calendar.Clock - Handover_Checked >= 0.5 then
            Handover_Checked := Ada.Calendar.Clock;
            Catalogs.Take_Handed_Over;
         end if;
         if V.Catalog_Owner = 0 or else not Catalogs.Take (V.Catalog_Owner, Got) then
            return;
         end if;
         Catalog_Answer (V, Got, Opened);
         if Length (Opened) > 0 then
            Add (To_String (Opened));
         end if;
         if Win /= null then
            Win.Dirty := True;
         end if;
      end Take_Catalog;

      --  The answer to the word looked up, once it has come.
      procedure Take_Lookup is
         Got : Lookups.Answer;
      begin
         if Lookups.Take (Got) and then V.Lookup.Status /= Lookups.Idle and then Got.Word = V.Lookup.Word then
            case Got.Status is
               when Lookups.Missing_Local =>
                  Got.Text := To_Unbounded_String
                    (if Got.Dictionaries = 0 then Text ("lookup.none", "folder", Dictionaries.Folder)
                     else Text ("lookup.missing"));
               when Lookups.Missing_Web =>
                  Got.Text := To_Unbounded_String (Text ("lookup.web_missing"));
               when Lookups.Failed_Web =>
                  Got.Text := To_Unbounded_String (Text ("lookup.web_failed"));
               when others =>
                  null;
            end case;
            V.Lookup := Got;
            V.Announcement := Got.Word & ": "
              & Head (Got.Text, Natural'Min (Length (Got.Text), 400));
            if Win /= null then
               Win.Dirty := True;
            end if;
         end if;
      end Take_Lookup;

      --  Reading aloud goes on in the tab it started in, while shown: a
      --  sentence spoken, the next is; past a chapter's last, the next
      --  chapter is loaded and read from its start; past the book's, it
      --  stops. A page or chapter turned to by hand is read on from its
      --  start. Where no speech service answers it stops, saying so.
      procedure Follow_Aloud is
         S : constant Tab := Active;
      begin
         if not Aloud then
            return;
         elsif S = null or else S /= Aloud_Tab then
            Stop_Aloud;
         elsif S.Loading or else S.Status /= OK or else (S.Pending /= Reader.Idle and then not S.Quiet_Work) then
            null;
         elsif Aloud_Wanted /= 0 then
            if Natural (S.Doc.Occurrence) = Aloud_Wanted then
               Aloud_Wanted := 0;
               Read_From (S, 0);
            end if;
         elsif Reader.Moved_Away (S.all) then
            --  Turned by hand: read on from the page turned to.
            Hostkit.Speech.Stop;
            Read_From (S, Reader.Here (S.all).Offset);
         elsif Narrating then
            Follow_Narration (S);
         elsif not Hostkit.Speech.Speaking then
            if Hostkit.Speech.Failed then
               Stop_Aloud;
               S.Notice := No_Speech;
            elsif Reader.Speak_From (S.all, S.Spoken_End) then
               Say_Spoken (S);
            else
               Next_Aloud (S);
            end if;
         end if;
      end Follow_Aloud;

      --  A turn to another page slides where the setting and the system allow it.
      procedure Follow_Turn is
         S : constant Tab := Active;
      begin
         Rendering.Follow_Turn
           (Turns, V, (if S = null or else S.Loading or else S.Status /= OK then null else S.all'Access),
            Settings.Slides (V.Preferences.Turns, Reduced_Motion), Ada.Calendar.Clock);
         --  A chapter a jump left is kept only while its page slides away,
         --  in the tab shown; others need it no longer.
         for I in 1 .. V.Count loop
            if not Tabs (I).Loading and then Tabs (I).Status = OK
              and then (Tabs (I) /= S or else not Rendering.Moving (V))
            then
               Reader.Settle_Kept (Tabs (I).all);
            end if;
         end loop;
      end Follow_Turn;

      --  The print job under way, one at a time for all windows: its pages
      --  drawn by Print_Jobs, one each pass of the event loop so the windows
      --  go on answering, and handed to the printer as they come; and the
      --  window that started it, which shows its progress.
      Print_Work : Print_Jobs.Job;
      Print_Out : Printing.Spool;
      Printing_Now : Boolean := False;
      Print_Window : Guikit.Accessibility.Window_Id := 1;

      --  Start printing the active tab as the print panel holds.
      procedure Start_Print is
         use type Print_Jobs.Outcome;
         Result : Print_Jobs.Outcome := Print_Jobs.Not_Laid_Out;
         S : constant Tab := (if V.Current > 0 then Active else null);
      begin
         if Printing_Now or else S = null or else S.Loading or else S.Status /= OK then
            return;
         end if;
         Print_Jobs.Open (Print_Work, S.all, V, V.Print_Choice, Result);
         if Result /= Print_Jobs.Ready
           or else not Printing.Start (Print_Out, V.Print_Choice, To_String (S.Pub.Title))
         then
            Print_Jobs.Close (Print_Work);
            Printing.Cancel (Print_Out);
            S.Notice := Print_Error;
            V.Announcement := To_Unbounded_String (Text (Key (Print_Error)));
            return;
         end if;
         Printing_Now := True;
         Print_Window := Window_Number;
         V.Print_Page := 1;
         V.Print_Sent := False;
      end Start_Print;

      --  Draw and hand over the next page of the job under way; once the
      --  last is, hand the job to the printer's queue.
      procedure Print_Step is
         Picture : Imagelib.Image;
         Owner : constant Natural := Window_Of (Print_Window);
         Drawn, Sent : Boolean := False;
         Progress : Natural := 0;
      begin
         if not Printing_Now then
            return;
         end if;
         Drawn := Print_Jobs.Next (Print_Work, Picture) and then Printing.Put (Print_Out, Picture);
         if Drawn and then Print_Jobs.More (Print_Work) then
            Progress := Print_Jobs.Drawn (Print_Work) + 1;
         else
            Sent := Drawn and then Print_Jobs.Complete (Print_Work) and then Printing.Finish (Print_Out);
            if not Sent then
               Printing.Cancel (Print_Out);
            end if;
            Print_Jobs.Close (Print_Work);
            Printing_Now := False;
         end if;
         if Owner > 0 then
            Serve (Owner);
            V.Print_Page := Progress;
            if not Printing_Now then
               V.Print_Sent := Sent;
               if not Sent and then V.Current > 0 then
                  Active.Notice := Print_Error;
               end if;
               V.Announcement := To_Unbounded_String (Text (if Sent then "print.sent" else Key (Print_Error)));
            end if;
            Win.Dirty := True;
         end if;
      end Print_Step;

      procedure Render is
      begin
         for I in 1 .. V.Count loop
            V.Tab_Names (I) := (if Tabs (I).Loading or else Tabs (I).Status /= OK then Tabs (I).Path
                               else Tabs (I).Pub.Title);
            V.Tab_Paths (I) := Tabs (I).Path;
         end loop;
         --  Whether a closed tab's book is there is looked at as the tab menu
         --  opens (Open_Tab_Menu), as Files looks.
         V.Reopenable := not Closed.Is_Empty and then (V.Input /= Context_Menu or else V.Reopenable);
         --  A tab shown anew is brought into the bar's view.
         if V.Current > 0 and then V.Current /= V.Tab_Seen then
            V.First_Tab := First_Showing (Strip_Of (V), V.Current);
            V.Tab_Seen := V.Current;
         end if;
         --  A drag under way in the viewer moves the picture as it goes.
         V.Live_X := 0.0;
         V.Live_Y := 0.0;
         if V.Input = Viewing and then Win /= null and then Win.Pressed and then not Headless then
            declare
               X, Y : Glfw.Size;
            begin
               Win.Get_Size (X, Y);
               if X > 0 and then Y > 0 then
                  V.Live_X := (Win.X - Win.Start_X) * Float (V.Width) / Float (X);
                  V.Live_Y := (Win.Y - Win.Start_Y) * Float (V.Height) / Float (Y);
               end if;
            end;
         end if;
         Learn_Pace;
         Track_Reading;
         Follow_Aloud;
         --  Laid out with the narration's sizes and spacing while it reads,
         --  without once it stops.
         if Active /= null and then not Active.Loading and then Active.Status = OK
           and then Active.Pending = Reader.Idle and then V.Input not in Results_List | Page_Number
           and then Reader.Narration_Restyle (Active.all)
         then
            Queue_Operation (Reader.Restyle);
            Active.Quiet_Work := True;
         end if;
         Follow_Turn;
         Draw (Active, V, Font, Batch);
         if Win /= null then
            Win.Mirrored := V.Mirrored;
         end if;
      end Render;

      procedure Dispatch (E : Event);
      procedure Handle (E : Event) is
         S : constant Tab := Active;
         Key : constant K.Key := E.Key;
         use type Settings.Action;
         function Digit return Positive is (K.Key'Pos (Key) - K.Key'Pos (K.Key_0));
         procedure Invoke (Item : Settings.Action) is
            Keys : constant array (Settings.Menu_Item) of K.Key :=
              [Settings.Open_Book => K.O, Settings.Recent_Books => K.R, Settings.Close_Tab => K.W,
               Settings.Next_Tab => K.Tab,
               Settings.Close_Other_Tabs | Settings.Close_Tabs_Right | Settings.Tab_To_Window => K.Unknown,
               Settings.Reopen_Tab => K.T, Settings.Export_JSON | Settings.Export_MD => K.E,
               Settings.Import_Marks => K.M, Settings.Print => K.P,
               Settings.Copy_Text | Settings.Copy_Formatted | Settings.Copy_Quote => K.C, Settings.Quote_Card => K.K,
               Settings.Select_All => K.A,
               Settings.Find => K.F,
               Settings.Previous_Hit | Settings.Next_Hit => K.F3,
               Settings.Bookmark => K.B, Settings.Highlight => K.H, Settings.Add_Note => K.N,
               Settings.Annotations => K.M, Settings.Contents => K.T, Settings.Information => K.I,
               Settings.Words => K.W, Settings.Catalogs => K.O,
               Settings.Previous_Chapter => K.Page_Up, Settings.Next_Chapter => K.Page_Down,
               Settings.Go_Page => K.G, Settings.Back => K.Left, Settings.Forward => K.Right,
               Settings.Enlarge => K.Equal,
               Settings.Reduce => K.Minus, Settings.Reset_Size => K.Key_0, Settings.Styles => K.P,
               Settings.Defaults => K.S, Settings.Layout => K.F6, Settings.Colors => K.F7, Settings.Typeset => K.Y,
               Settings.View_Picture => K.Z, Settings.Look_Up => K.K, Settings.Read_Aloud => K.R,
               Settings.Skip_Part => K.E, Settings.Play_Video => K.V, Settings.Subtitles => K.C,
               Settings.Descriptions => K.D,
               Settings.Focus => K.F10,
               Settings.Fullscreen => K.F11, Settings.Locale => K.L, Settings.Reset_Book => K.Delete,
               Settings.Quit => K.Q];
         begin
            if Item = Settings.Tab_To_Window then
               V.Input := Reading;
               Tab_To_Window;
            elsif Item in Settings.Close_Other_Tabs | Settings.Close_Tabs_Right then
               V.Input := Reading;
               if V.Current > 0 then
                  Close_Tabs (V.Current, Right_Only => Item = Settings.Close_Tabs_Right);
               end if;
            elsif Item /= Settings.Unassigned then
               V.Input := Reading;
               Dispatch ((Key => Keys (Item),
                          Primary => Item in Settings.Open_Book .. Settings.Find | Settings.Add_Note
                            | Settings.Previous_Chapter | Settings.Next_Chapter | Settings.Go_Page
                            | Settings.Enlarge .. Settings.Reset_Size
                            | Settings.Defaults | Settings.Locale .. Settings.Quit,
                          Shift => Item in Settings.Export_MD | Settings.Import_Marks | Settings.Print
                            | Settings.Copy_Formatted
                            | Settings.Previous_Hit
                            | Settings.Reset_Book | Settings.Reopen_Tab,
                          Alt => Item in Settings.Back | Settings.Forward | Settings.Copy_Quote | Settings.Quote_Card,
                          others => <>));
            end if;
         end Invoke;
         function Safe_Export return Boolean is
            Path : constant String := To_String (V.Buffer);
         begin
            if Path = "" or else Hostkit.Fs.Is_Link (Path) then
               return False;
            end if;
            declare
               Folder : constant String := Ada.Directories.Containing_Directory (Path);
               --  A folder not made yet (KOReader's .sdr) judged by the one it is in.
               Real : constant String :=
                 (if Hostkit.Fs.Canonical_Path (Folder) /= "" then Hostkit.Fs.Canonical_Path (Folder)
                  else Hostkit.Fs.Canonical_Path (Ada.Directories.Containing_Directory (Folder)));
            begin
               if Real = "" or else Hostkit.Fs.Is_Same_Or_Inside (Real, Hostkit.Fs.Canonical_Path (Files.Directory))
               then
                  return False;
               end if;
            end;
            if not Hostkit.Fs.Entry_Is_Absent (Path) then
               for I in 1 .. V.Count loop
                  if Hostkit.Fs.Real_Path (Path) = Hostkit.Fs.Real_Path (To_String (Tabs (I).Path)) then
                     return False;
                  end if;
               end loop;
            end if;
            return True;
         exception
            when others => return False;
         end Safe_Export;
         procedure Do_Action (C : Reader.Command) is
            --  Continuous scrolling, which runs on into a neighbouring chapter laid out ahead.
            Flowing : constant Boolean := V.Display = Continuous and then E.Key in K.Up | K.Down;
         begin
            if C in Reader.Larger | Reader.Smaller | Reader.Reset | Reader.Toggle_Styles then
               S.Target_Options := S.Options;
               case C is
                  when Reader.Larger =>
                     S.Target_Options.Base_Size := Integer'Min (72, S.Options.Base_Size + 2);
                  when Reader.Smaller =>
                     S.Target_Options.Base_Size := Integer'Max (8, S.Options.Base_Size - 2);
                  when Reader.Toggle_Styles =>
                     S.Target_Options.Publisher := not S.Options.Publisher;
                  when others =>
                     S.Target_Options.Base_Size := V.Preferences.Base_Size;
                     S.Target_Options.Publisher := V.Preferences.Publisher;
               end case;
               Queue_Operation (Reader.Restyle);
               return;
            elsif C in Reader.Next_Chapter | Reader.Previous_Chapter
              or else (C = Reader.Next and then S.Page + Boolean'Pos (Two (V)) >= S.Flow.Pages
                       and then not (Flowing and then Reader.Ready (S.all, True)))
              or else (C = Reader.Previous and then S.Page = 1 and then V.Scroll = 0
                       and then not (Flowing and then Reader.Ready (S.all, False)))
            then
               declare
                  I : constant Natural :=
                    Reader.Turn_To (S.all, C in Reader.Next | Reader.Next_Chapter, Two (V), Landscape (V));
               begin
                  if I /= 0 then
                     S.Destination := (S.Pub.Spine (I).ID, (if C = Reader.Previous then Natural'Last else 0));
                     Queue_Operation (Reader.Turn);
                  end if;
                  return;
               end;
            end if;
            if V.Display = Continuous and then E.Key in K.Up | K.Down then
               declare
                  Step : constant Positive := (if E.Wheel = 0.0 then Integer'Max (1, Height (V) / 5)
                    else Integer'Max (1, Integer (Float'Min (Float (Height (V)), abs E.Wheel * 48.0))));
                  Before : constant Reader.Location := Reader.Here (S.all);
                  use type Reader.Location;
               begin
                  if C = Reader.Next and then S.Page < S.Flow.Pages then
                     V.Scroll := V.Scroll + Step;
                     if V.Scroll >= Height (V) then
                        V.Scroll := V.Scroll - Height (V);
                        Reader.Execute (S.all, Font, C, Defer => True);
                     end if;
                  elsif C = Reader.Next and then Reader.Ready (S.all, True) then
                     --  The next chapter is drawn below this last page: scroll on into it.
                     V.Scroll := V.Scroll + Step;
                     if V.Scroll >= Height (V) then
                        V.Scroll := V.Scroll - Height (V);
                        Reader.Adopt (S.all, True);
                        Changed;
                     end if;
                  elsif C = Reader.Previous and then V.Scroll > 0 then
                     V.Scroll := Integer'Max (0, V.Scroll - Step);
                  elsif C = Reader.Previous and then S.Page = 1 and then Reader.Ready (S.all, False) then
                     --  Back into the previous chapter's last page, this one following below it.
                     Reader.Adopt (S.all, False);
                     V.Scroll := Height (V) - Step;
                     Changed;
                  else
                     Reader.Execute (S.all, Font, C, Defer => True);
                     V.Scroll := (if C = Reader.Previous and then Reader.Here (S.all) /= Before
                                  then Height (V) - Step else 0);
                  end if;
               end;
            else
               V.Scroll := 0;
               if Two (V) and then ((C = Reader.Next and then S.Page < S.Flow.Pages)
                 or else (C = Reader.Previous and then S.Page > 2))
               then
                  Reader.Execute (S.all, Font, C, Defer => True);
               end if;
               Reader.Execute (S.all, Font, C, Defer => True);
            end if;
            Changed (C = Reader.Bookmark);
         end Do_Action;
         --  Change a row of the text settings panel one step on or back.
         --  A coordinate of the event in the frame's pixels: X when Wide.
         function Scaled (Value : Float; Wide : Boolean) return Integer is
            X, Y : Glfw.Size;
         begin
            if Headless or else E.Framebuffer or else Win = null then
               return Integer (Value);
            end if;
            Win.Get_Size (X, Y);
            if X = 0 or else Y = 0 then
               return Integer (Value);
            end if;
            return Integer (if Wide then Value * Float (V.Width) / Float (X) else Value * Float (V.Height) / Float (Y));
         end Scaled;
         --  The book's text size set to Size, as the zoom slider asks.
         procedure Zoom_To (Size : Positive) is
         begin
            if Size /= (if S.Pending = Reader.Restyle then S.Target_Options.Base_Size else S.Options.Base_Size) then
               S.Target_Options := S.Options;
               S.Target_Options.Base_Size := Size;
               Queue_Operation (Reader.Restyle);
            end if;
         end Zoom_To;
         --  A search option turned over: F4 case, F5 accents, F6 whole words,
         --  F7 a regular expression.
         procedure Toggle_Option (Key : K.Key) is
            O : Search.Options renames S.Search_Settings;
         begin
            case Key is
               when K.F4 => O.Match_Case := not O.Match_Case;
               when K.F5 => O.Match_Accents := not O.Match_Accents;
               when K.F6 => O.Whole_Word := not O.Whole_Word;
               when others => O.Regular := not O.Regular;
            end case;
         end Toggle_Option;
         --  The highlight to the next row that can run, Step rows a time.
         procedure Move_Context (Step : Integer) is
            Row : Integer := V.Menu_Row;
         begin
            for Tried in Menu_Items (V)'Range loop
               Row := (if Row + Step > Menu_Items (V)'Last then Menu_Items (V)'First
                       elsif Row + Step < Menu_Items (V)'First then Menu_Items (V)'Last else Row + Step);
               if Menu_Enabled (V, S, Row) then
                  V.Menu_Row := Row;
                  return;
               end if;
            end loop;
         end Move_Context;
         --  The text's menu, opened at the pointer by a right click, else
         --  over the page with its first row highlighted. Nothing selected,
         --  the word under the pointer is.
         procedure Open_Context_Menu is
            X : constant Integer := (if E.Context then Scaled (E.X, True) else Left (V) + Width (V) / 3);
            Y : constant Integer := (if E.Context then Scaled (E.Y, False) else Top (V) + Height (V) / 3);
            B : Positive;
            BX : Float := Float (X);
            BY : Float := Float (Y);
         begin
            if E.Context and then S.Selection_End <= S.Selection_Start and then S.Completed.Is_Empty
              and then Y >= Top (V) and then Y < Top (V) + Height (V)
              and then not (V.Panel and then X < Sidebar (V))
            then
               Face (V, S.all, BX);
               Locate (V, S.all, BX, BY, B);
               Reader.Select_Around (S.all, BX, BY, B);
            end if;
            V.Menu_X := Natural'Max (0, X);
            V.Menu_Y := Natural'Max (0, Y);
            V.Menu_Row := 0;
            V.Menu_Tab := 0;
            V.Input := Context_Menu;
            if not E.Context then
               Move_Context (1);
            end if;
         end Open_Context_Menu;
         --  A tab's menu, at the pointer that right-clicked it.
         procedure Open_Tab_Menu (Index : Positive) is
         begin
            V.Menu_X := Natural'Max (0, Scaled (E.X, True));
            V.Menu_Y := Natural'Max (0, Scaled (E.Y, False));
            V.Menu_Row := 0;
            V.Menu_Tab := Index;
            V.Input := Context_Menu;
            V.Reopenable := (for some Gone of Closed => There (To_String (Gone.Kept.Path)));
         end Open_Tab_Menu;
         --  Row Row of the menu open run: a tab's on that tab, shown first.
         procedure Run_Menu (Row : Positive) is
            Item : constant Settings.Action := Menu_Items (V) (Row);
         begin
            if V.Menu_Tab > 0 then
               Show_Tab (V.Menu_Tab);
               V.Menu_Tab := 0;
            end if;
            Invoke (Item);
         end Run_Menu;
         procedure Context_Input (E : Event) is
         begin
            if E.Click and then not E.Dragging then
               declare
                  X : constant Integer := Scaled (E.X, True);
                  Y : constant Integer := Scaled (E.Y, False);
                  Row : constant Natural := Context_Row_At (V, X, Y);
                  MX, MY, MW, MH : Natural;
               begin
                  Context_Region (V, MX, MY, MW, MH);
                  if Row > 0 and then Menu_Enabled (V, S, Row) then
                     Run_Menu (Row);
                  elsif X < MX or else X >= MX + MW or else Y < MY or else Y >= MY + MH then
                     V.Input := Reading;
                  end if;
               end;
            elsif E.Context then
               V.Input := Reading;
               if Tab_Hit_At (V, Scaled (E.X, True), Scaled (E.Y, False)).Tab > 0 then
                  Open_Tab_Menu (Tab_Hit_At (V, Scaled (E.X, True), Scaled (E.Y, False)).Tab);
               elsif S /= null and then not S.Loading and then S.Status = OK then
                  Open_Context_Menu;
               end if;
            elsif Key in K.Up | K.Down then
               Move_Context (if Key = K.Down then 1 else -1);
            elsif Key in K.Home | K.Key_End then
               V.Menu_Row := (if Key = K.Home then Menu_Items (V)'Last else Menu_Items (V)'First);
               Move_Context (if Key = K.Home then 1 else -1);
            elsif Key in K.Enter | K.Space | K.Numpad_Enter then
               if V.Menu_Row > 0 and then Menu_Enabled (V, S, V.Menu_Row) then
                  Run_Menu (V.Menu_Row);
               end if;
            end if;
         end Context_Input;
         --  The From-th note the panel shows selected, or the first shown.
         procedure Select_Shown_Note (From : Positive) is
         begin
            for I in From .. S.Marks.Last_Index loop
               if Note_Shown (V, S.all, I) then
                  V.Selected := I;
                  return;
               end if;
            end loop;
            V.Selected := 1;
         end Select_Shown_Note;
         --  A field of the settings panel changed to Value: its setting is
         --  given it (Rendering.Setting_Fields names them), and the page is
         --  laid out again from the preferences where they shape it.
         procedure Apply_Setting (Key, Value : String) is
            P : Settings.Config renames V.Preferences;
            function Number return Integer is (Integer'Value (Value));
         begin
            if Key = "FONT" then
               P.Font := (others => <>);
               for F of V.Families loop
                  if To_String (F.Name) = Value then
                     P.Font := (Name => F.Name, Regular => F.Regular, Bold => F.Bold, Italic => F.Italic,
                                Bold_Italic => F.Bold_Italic);
                  end if;
               end loop;
            elsif Key = "SIZE" then
               if S /= null and then S.Status = OK and then not S.Loading then
                  S.Target_Options := S.Options;
                  S.Target_Options.Base_Size := Number;
                  Queue_Operation (Reader.Restyle);
               else
                  P.Base_Size := Number;
               end if;
            elsif Key = "SPACING" then
               P.Spacing := Number;
            elsif Key = "PARAGRAPHS" then
               P.Paragraphs := Number;
            elsif Key = "ALIGN" then
               P.Align := Styles.Text_Alignment'Value (Value);
            elsif Key = "HYPHENATE" then
               P.Hyphenate := Styles.Hyphenation_Choice'Value (Value);
            elsif Key = "LAYOUT" then
               V.Display := Display_Mode'Value (Value);
               P.Mode := Display_Mode'Pos (V.Display);
               V.Scroll := 0;
            elsif Key = "MARGIN" then
               V.Margin := Number;
               P.Margin := V.Margin;
            elsif Key = "COLUMN" then
               V.Column := Number;
               P.Column := V.Column;
            elsif Key = "TURNS" then
               P.Turns := Settings.Page_Turn'Value (Value);
            elsif Key = "LOOK" then
               P.Look := Settings.Appearance'Value (Value);
               V.Theme := Looks.Apply (P.Look);
            elsif Key = "VOICE_SPEED" then
               P.Voice_Speed := Number;
            elsif Key = "NARRATION_SPEED" then
               P.Narration_Speed := Number;
            elsif Key = "NARRATION_VOLUME" then
               P.Narration_Volume := Number;
            elsif Key = "SKIP_PAGES" then
               P.Skip_Pages := Value = "true";
            elsif Key = "SKIP_NOTES" then
               P.Skip_Notes := Value = "true";
            elsif Key = "SKIP_SIDEBARS" then
               P.Skip_Sidebars := Value = "true";
            elsif Key = "SKIP_TABLES" then
               P.Skip_Tables := Value = "true";
            elsif Key = "LOCALE" then
               Change_Language (Language'Value (Value));
            elsif Key'Length = 6 and then Key (Key'First .. Key'First + 4) = "BIND_" then
               P.Bindings (Character'Pos (Key (Key'Last)) - Character'Pos ('0')) := Settings.Action'Value (Value);
            end if;
            Narrator_Sound;
         exception
            when Constraint_Error => null;
         end Apply_Setting;
         procedure Prompt (Kind : Mode) is
         begin
            V.Buffer := Null_Unbounded_String;
            V.Caret := 0;
            V.Origin := 0;
            V.Miss := False;
            V.Input := Kind;
         end Prompt;
         function Edge (Right : Boolean) return Natural is
            use I18N.Segmentation;
            Points : constant Offset_Array := Boundaries (To_String (V.Buffer), Grapheme);
            Previous : Natural := 0;
         begin
            for Point of Points loop
               if Right and then Point - 1 > V.Caret then
                  return Point - 1;
               elsif not Right and then Point - 1 >= V.Caret then
                  return Previous;
               end if;
               Previous := Point - 1;
            end loop;
            return Length (V.Buffer);
         end Edge;
         --  Picture Node of the chapter shown in the viewer, at the size
         --  that fits, and decoded again larger in the background.
         procedure Open_Viewer (Node : Positive) is
         begin
            Reader.Clear_Selection (S.all);
            V.Note := Null_Unbounded_String;
            V.Zoom := 1.0;
            V.Pan_X := 0.0;
            V.Pan_Y := 0.0;
            if Reader.View_Picture (S.all, Node) then
               Queue_Operation (Reader.Look_Picture);
            end if;
            if Reader.Viewing (S.all) then
               V.Input := Viewing;
               V.Announcement := To_Unbounded_String
                 (Text ("viewer") & (if Reader.Picture_Name (S.all) = "" then ""
                                      else ": " & Reader.Picture_Name (S.all)));
            end if;
         end Open_Viewer;

         procedure Close_Viewer is
         begin
            if S.Pending = Reader.Look_Picture then
               Queue_Operation (Reader.Idle);
            end if;
            Reader.Close_Picture (S.all);
         end Close_Viewer;

         --  The viewer's keys and mouse: the wheel, + and - zoom, about
         --  the middle; 0 fits the picture again; the arrows and a drag move
         --  it; a click closes the viewer.
         procedure Viewer_Input (E : Event) is
            AX, AY : Integer;
            AW, AH : Natural;
            procedure Zoom_By (Factor : Float) is
               Before : constant Float := V.Zoom;
            begin
               V.Zoom := Float'Max (1.0, Float'Min (Max_Zoom, V.Zoom * Factor));
               V.Pan_X := V.Pan_X * V.Zoom / Before;
               V.Pan_Y := V.Pan_Y * V.Zoom / Before;
               V.Announcement := To_Unbounded_String (Integer'Image (Integer (V.Zoom * 100.0)) & "%");
            end Zoom_By;
         begin
            Viewer_Area (V, AX, AY, AW, AH);
            if S = null or else not Reader.Viewing (S.all) then
               V.Input := Reading;
            elsif E.Wheel /= 0.0 then
               Zoom_By (1.25 ** Integer (Float'Max (-4.0, Float'Min (4.0, Float'Rounding (E.Wheel)))));
            elsif E.Click and then E.Dragging then
               declare
                  X, Y : Glfw.Size;
               begin
                  if Headless or else E.Framebuffer then
                     X := Glfw.Size (V.Width);
                     Y := Glfw.Size (V.Height);
                  else
                     Win.Get_Size (X, Y);
                  end if;
                  if X > 0 and then Y > 0 then
                     V.Pan_X := V.Pan_X + (E.X - E.Start_X) * Float (V.Width) / Float (X);
                     V.Pan_Y := V.Pan_Y + (E.Y - E.Start_Y) * Float (V.Height) / Float (Y);
                  end if;
               end;
            elsif E.Click then
               Close_Viewer;
               V.Input := Reading;
            --  By the character typed, as the keyboard's layout has it,
            --  and the same from the number pad.
            elsif E.Scalar in Character'Pos ('+') | Character'Pos ('=') then
               Zoom_By (1.25);
            elsif E.Scalar = Character'Pos ('-') then
               Zoom_By (1.0 / 1.25);
            elsif E.Scalar = Character'Pos ('0') then
               V.Zoom := 1.0;
               V.Pan_X := 0.0;
               V.Pan_Y := 0.0;
               V.Announcement := To_Unbounded_String (Text ("viewer.fit"));
            elsif Key = K.Left then
               V.Pan_X := V.Pan_X + Float (AW) / 10.0;
            elsif Key = K.Right then
               V.Pan_X := V.Pan_X - Float (AW) / 10.0;
            elsif Key = K.Up then
               V.Pan_Y := V.Pan_Y + Float (AH) / 10.0;
            elsif Key = K.Down then
               V.Pan_Y := V.Pan_Y - Float (AH) / 10.0;
            end if;
         end Viewer_Input;

         --  The catalogue browser opened: this window numbered for
         --  Books.Catalogs the first time.
         procedure Open_Catalogs is
         begin
            if V.Catalog_Owner = 0 then
               Catalog_Owners := Catalog_Owners + 1;
               V.Catalog_Owner := Catalog_Owners;
            end if;
            V.Input := Catalog;
            if V.Selected not in 1 .. Integer'Max (1, Catalog_Rows (V)) then
               V.Selected := 1;
            end if;
         end Open_Catalogs;

         --  The browser's keys and clicks: the arrows choose, Enter opens a
         --  catalogue or a section or downloads a book, Backspace goes back,
         --  Page Down and Page Up go to the next and previous pages, S
         --  searches, A adds a catalogue and Delete removes one added.
         procedure Catalog_Input (E : Event) is
            Rows : constant Natural := Catalog_Rows (V);
            Owner : constant Catalogs.Owner := V.Catalog_Owner;
            procedure Say (Key : String) is
            begin
               V.Catalog_Status := To_Unbounded_String (Text (Key));
               V.Catalog_Failed := True;
               V.Announcement := V.Catalog_Status;
            end Say;
            procedure Go (Address : String; Forward : Boolean) is
            begin
               V.Catalog_Status := Null_Unbounded_String;
               V.Catalog_Failed := False;
               V.Catalog_Forward := Forward;
               Catalogs.Open (Owner, Address);
            end Go;
            --  The catalogue at row Row of the list, opened afresh.
            procedure Enter_Catalog (Row : Positive) is
            begin
               V.Catalog_Back.Clear;
               V.Catalog_Description := Null_Unbounded_String;
               if Row <= Catalogs.Presets then
                  V.Catalog_Template := To_Unbounded_String (Catalogs.Preset_Search (Row));
                  Go (Catalogs.Preset_Address (Row), False);
               else
                  V.Catalog_Template := Null_Unbounded_String;
                  Go (V.Preferences.Catalogs (Row - Catalogs.Presets), False);
               end if;
            end Enter_Catalog;
            Key : constant K.Key := E.Key;
         begin
            if E.Click and then not E.Dragging then
               declare
                  Top : constant Integer := Toolbar_Top (V) + Px (V, 136);
               begin
                  if E.Y >= Float (Top) then
                     declare
                        Row : constant Integer :=
                          Catalog_First (V) + Integer (Float'Floor ((E.Y - Float (Top)) / Float (Px (V, 28))));
                     begin
                        if Row in 1 .. Rows then
                           V.Selected := Row;
                           Dispatch ((Key => K.Enter, others => <>));
                        end if;
                     end;
                  end if;
               end;
            elsif E.Wheel /= 0.0 and then Rows > 0 then
               V.Selected := Integer'Max (1, Integer'Min (Rows, V.Selected + (if E.Wheel > 0.0 then -3 else 3)));
            elsif Key = K.Down and then V.Selected < Rows then
               V.Selected := V.Selected + 1;
            elsif Key = K.Up and then V.Selected > 1 then
               V.Selected := V.Selected - 1;
            elsif Key = K.Home then
               V.Selected := 1;
            elsif Key = K.Key_End then
               V.Selected := Integer'Max (1, Rows);
            elsif Key = K.Page_Down then
               if not Catalog_Listing (V) and then Length (V.Catalog_Page.Next) > 0 then
                  Go (To_String (V.Catalog_Page.Next), True);
               else
                  V.Selected := Integer'Max (1, Integer'Min (Rows, V.Selected + 10));
               end if;
            elsif Key = K.Page_Up then
               if not Catalog_Listing (V) and then Length (V.Catalog_Page.Previous) > 0 then
                  Go (To_String (V.Catalog_Page.Previous), True);
               else
                  V.Selected := Integer'Max (1, V.Selected - 10);
               end if;
            elsif Key = K.Backspace and then not Catalog_Listing (V) then
               if V.Catalog_Back.Is_Empty then
                  --  Out of the catalogue, to the list of them.
                  Catalogs.Cancel (Owner);
                  V.Catalog_Page := (others => <>);
                  V.Catalog_At := Null_Unbounded_String;
                  V.Catalog_Status := Null_Unbounded_String;
                  V.Selected := 1;
               else
                  declare
                     Back : constant String := To_String (V.Catalog_Back.Last_Element);
                  begin
                     V.Catalog_Back.Delete_Last;
                     Go (Back, False);
                  end;
               end if;
            elsif Key = K.Enter and then V.Selected in 1 .. Rows then
               if Catalog_Listing (V) then
                  Enter_Catalog (V.Selected);
               else
                  declare
                     Item : constant OPDS.Item := V.Catalog_Page.Items (V.Selected);
                     Folder : constant String := Hostkit.Fs.Downloads_Directory;
                  begin
                     if Item.Kind = OPDS.Section then
                        Go (To_String (Item.Address), True);
                     elsif Length (Item.Address) = 0 then
                        Say ("catalog.no_format");
                     elsif Folder = "" then
                        Say ("catalog.no_downloads");
                     else
                        --  Into the downloads folder, made if need be.
                        if Hostkit.Fs.Entry_Is_Absent (Folder) then
                           begin
                              Ada.Directories.Create_Path (Folder);
                           exception
                              when others =>
                                 null;
                           end;
                        end if;
                        V.Catalog_Status := Null_Unbounded_String;
                        V.Catalog_Failed := False;
                        Catalogs.Download (Owner, To_String (Item.Address), Folder,
                                           OPDS.File_Name (To_String (Item.Title), To_String (Item.Address),
                                                           To_String (Item.Media)));
                     end if;
                  end;
               end if;
            elsif (Key = K.S and then not E.Alt) or else (E.Primary and then Key = K.F) then
               if Catalog_Listing (V) then
                  --  A catalogue of the list searched from here.
                  if V.Selected in 1 .. Catalogs.Presets and then Catalogs.Preset_Search (V.Selected) /= "" then
                     V.Catalog_Template := To_Unbounded_String (Catalogs.Preset_Search (V.Selected));
                     V.Catalog_Description := Null_Unbounded_String;
                     V.Catalog_Back.Clear;
                     Prompt (Catalog_Search);
                  else
                     Say ("catalog.no_search");
                  end if;
               elsif Length (V.Catalog_Template) > 0 or else Length (V.Catalog_Description) > 0 then
                  Prompt (Catalog_Search);
               else
                  Say ("catalog.no_search");
               end if;
            elsif (Key = K.A and then not E.Primary and then not E.Alt) or else Key = K.Insert then
               Prompt (Catalog_Address);
            elsif Key = K.Delete and then Catalog_Listing (V) and then V.Selected > Catalogs.Presets
              and then V.Selected <= Rows
            then
               --  Its login too, if one was kept.
               Catalogs.Forget_Login (OPDS.Origin (V.Preferences.Catalogs.Element (V.Selected - Catalogs.Presets)));
               V.Preferences.Catalogs.Delete (V.Selected - Catalogs.Presets);
               V.Selected := Integer'Max (1, Integer'Min (V.Selected, Catalog_Rows (V)));
            end if;
         end Catalog_Input;

         procedure Insert (Value : String) is
            A : constant Natural := Natural'Min (V.Caret, V.Origin);
            B : constant Natural := Natural'Max (V.Caret, V.Origin);
         begin
            if V.Input = Opening then
               V.Picker.Selected := 0;
            end if;
            if V.Input = Page_Number and then (Value'Length > 10 or else (for some C of Value => C not in '0' .. '9'))
            then
               V.Miss := True;
            elsif Value'Length <= 4096 - Length (V.Buffer) + B - A and then Guikit.Utf8.Is_Valid (Value) then
               Delete (V.Buffer, A + 1, B);
               Ada.Strings.Unbounded.Insert (V.Buffer, A + 1, Value);
               V.Caret := A + Value'Length;
               V.Origin := V.Caret;
               V.Miss := False;
            else
               V.Miss := True;
            end if;
         end Insert;
      begin
         if E.Click or else Key /= K.Unknown then
            V.Print_Sent := False;
         end if;
         if V.Input /= Reading then
            --  Escape leaves a prompt; the regexp helper's goes back to the
            --  search box, or closes the list it has open.
            if Key = K.Escape and then V.Input /= Regexp_Helper then
               if V.Input = Viewing and then S /= null then
                  Close_Viewer;
               elsif V.Input = Catalog and then V.Catalog_Owner > 0
                 and then Catalogs.Waiting_Kind /= Catalogs.Download
               then
                  --  A page on its way is not wanted; a book is still fetched.
                  Catalogs.Cancel (V.Catalog_Owner);
               end if;
               if V.Input = Catalog_Password then
                  V.Buffer := Null_Unbounded_String;
               end if;
               V.Input := (if V.Input in Catalog_Address | Catalog_Search | Catalog_User | Catalog_Password
                             | Catalog_Sign_In then Catalog
                           else Reading);
            elsif V.Input = Viewing then
               Viewer_Input (E);
            elsif V.Input = Context_Menu then
               Context_Input (E);
            elsif V.Input = Catalog then
               Catalog_Input (E);
            elsif V.Input = Confirm_Web then
               if Key = K.Enter and then E.Primary and then not E.Repeated and then V.Web_Shown then
                  V.Input := Reading;
                  V.Web_Shown := False;
                  if S /= null and then not Headless and then not Smoke then
                     S.Notice := (if URIs.Web_Link (To_String (V.Buffer)) and then
                                     Hostkit.Process.Open_Native (To_String (V.Buffer)) then OK else Invalid_URI);
                  end if;
               end if;
            elsif V.Input = Opening and then (Key in K.Up | K.Down or else E.Click) then
               if E.Click and then E.Y >= Float (Toolbar_Top (V) + Px (V, 104))
                 and then E.Y < Float (V.Height - Px (V, 32))
               then
                  declare
                     Row : constant Positive := Chooser.First (V.Picker, Integer'Max (1, List_Height (V)))
                       + Natural (Float'Floor ((E.Y - Float (Toolbar_Top (V) + Px (V, 104))) / Float (Px (V, 28))));
                  begin
                     if Row <= V.Picker.Names.Last_Index then
                        V.Picker.Selected := Row;
                        Dispatch ((Key => K.Enter, others => <>));
                     end if;
                  end;
               elsif Key = K.Down and then V.Picker.Selected < V.Picker.Names.Last_Index then
                  V.Picker.Selected := V.Picker.Selected + 1;
               elsif Key = K.Up and then V.Picker.Selected > 0 then
                  V.Picker.Selected := V.Picker.Selected - 1;
               end if;
            elsif V.Input = Print_Setup then
               --  The print panel, Guikit's settings panel as the settings
               --  are: the arrows and Tab move between fields, Left, Right
               --  and Space step one, Enter opens a list. Enter elsewhere
               --  or Print starts the job, as Files' print dialog; Cancel,
               --  Escape or a click outside the panel closes it.
               declare
                  use Guikit.Settings_Panel;
                  Mods : constant Guikit.Input.Modifier_Set :=
                    [Guikit.Input.Shift_Key => E.Shift, Guikit.Input.Control_Key => E.Primary,
                     Guikit.Input.Alt_Key => E.Alt, Guikit.Input.Meta_Key => False];
                  Pressed : constant Guikit.Input.Key_Code := Glfw.Input.Keys.Codes.To_Key_Code (Key);
                  Done, Go : Boolean := False;
               begin
                  if E.Click then
                     declare
                        X, Y : Glfw.Size;
                        FX : Float := E.X;
                        FY : Float := E.Y;
                     begin
                        if not (Headless or else E.Framebuffer or else Win = null) then
                           Win.Get_Size (X, Y);
                           if X > 0 and then Y > 0 then
                              FX := E.X * Float (V.Width) / Float (X);
                              FY := E.Y * Float (V.Height) / Float (Y);
                           end if;
                        end if;
                        Done := not Click (V.Print_Form, Integer (FX), Integer (FY))
                          and then Settings_Close_At (V, Integer (FX), Integer (FY));
                     end;
                  elsif E.Wheel /= 0.0 then
                     Scroll (V.Print_Form, (if E.Wheel > 0.0 then -3 else 3));
                  elsif E.Scalar >= 32 then
                     Type_Text (V.Print_Form, Guikit.Utf8.Encode (E.Scalar));
                  elsif Handle_Key (V.Print_Form, Pressed, Mods) then
                     null;
                  elsif Key = K.Enter and then not E.Primary then
                     Go := True;
                  end if;
                  declare
                     Edit : constant Change := Take_Change (V.Print_Form);
                  begin
                     if Edit.Kind = Value_Changed then
                        Apply_Print (V, To_String (Edit.Key), To_String (Edit.Value));
                        List_Print (V);
                     elsif Edit.Kind = Button_Pressed then
                        Done := True;
                        Go := To_String (Edit.Value) = "PRINT";
                     end if;
                  end;
                  if Done or else Go then
                     V.Input := Reading;
                  end if;
                  if Go then
                     Start_Print;
                  end if;
               end;
            elsif V.Input = Regexp_Helper then
               --  Files' regexp helper: Tab and the arrows move between its
               --  fields, Enter opens a list or presses a button; typing,
               --  the caret keys and the clipboard edit the field with the
               --  keyboard. Cancel, Escape or a click outside closes it,
               --  back to the search box; Apply puts the expression there,
               --  its pattern chip on.
               declare
                  package RF renames Guikit.Row_Form;
                  use Guikit.Text_Fields;
                  Mods : constant Guikit.Input.Modifier_Set :=
                    [Guikit.Input.Shift_Key => E.Shift, Guikit.Input.Control_Key => E.Primary,
                     Guikit.Input.Alt_Key => E.Alt, Guikit.Input.Meta_Key => False];
                  Code : constant Guikit.Input.Key_Code := Glfw.Input.Keys.Codes.To_Key_Code (Key);
                  Field : Field_State := RF.Focused_Text (V.Regexp_Form);
                  Typed : constant String := To_String (Field.Text);
                  Closed : Boolean := False;
                  --  A character's boundary beside the caret, in UTF-8.
                  function Step (Right : Boolean) return Natural is
                     At_Byte : Natural := Field.Cursor;
                  begin
                     if Right then
                        if At_Byte < Typed'Length then
                           At_Byte := At_Byte + 1;
                           while At_Byte < Typed'Length
                             and then Character'Pos (Typed (Typed'First + At_Byte)) in 16#80# .. 16#BF#
                           loop
                              At_Byte := At_Byte + 1;
                           end loop;
                        end if;
                     elsif At_Byte > 0 then
                        At_Byte := At_Byte - 1;
                        while At_Byte > 0 and then Character'Pos (Typed (Typed'First + At_Byte)) in 16#80# .. 16#BF#
                        loop
                           At_Byte := At_Byte - 1;
                        end loop;
                     end if;
                     return At_Byte;
                  end Step;
                  --  The field's text as edited, its caret kept.
                  procedure Edited is
                  begin
                     RF.Set_Text (V.Regexp_Form, To_String (Field.Text));
                     RF.Select_Text (V.Regexp_Form, Field);
                  end Edited;
               begin
                  if E.Click then
                     declare
                        X, Y : Glfw.Size;
                        FX : Float := E.X;
                        FY : Float := E.Y;
                     begin
                        if not (Headless or else E.Framebuffer or else Win = null) then
                           Win.Get_Size (X, Y);
                           if X > 0 and then Y > 0 then
                              FX := E.X * Float (V.Width) / Float (X);
                              FY := E.Y * Float (V.Height) / Float (Y);
                           end if;
                        end if;
                        Closed := not RF.Click (V.Regexp_Form, Integer (FX), Integer (FY))
                          and then Regexp_Close_At (V, Integer (FX), Integer (FY));
                     end;
                  elsif E.Wheel /= 0.0 then
                     RF.Scroll (V.Regexp_Form, (if E.Wheel > 0.0 then -3 else 3));
                  elsif Key = K.Escape then
                     if RF.List_Is_Open (V.Regexp_Form) then
                        RF.Close_List (V.Regexp_Form);
                     else
                        Closed := True;
                     end if;
                  elsif E.Scalar >= 32 and then not E.Primary then
                     if RF.List_Is_Open (V.Regexp_Form) then
                        RF.Type_In_List (V.Regexp_Form, Guikit.Utf8.Encode (E.Scalar));
                     elsif RF.In_Text (V.Regexp_Form) then
                        Insert (Field, Guikit.Utf8.Encode (E.Scalar));
                        Edited;
                     end if;
                  elsif RF.In_Text (V.Regexp_Form) and then not RF.List_Is_Open (V.Regexp_Form)
                    and then (Key in K.Backspace | K.Delete | K.Left | K.Right | K.Home | K.Key_End
                              or else (E.Primary and then Key in K.A | K.C | K.X | K.V))
                  then
                     case Key is
                        when K.Backspace | K.Delete =>
                           Delete (Field, Backward => Key = K.Backspace, By_Word => E.Primary);
                           Edited;
                        when K.Left | K.Right =>
                           Place_Caret (Field, Step (Key = K.Right), Extend => E.Shift);
                           RF.Select_Text (V.Regexp_Form, Field);
                        when K.Home | K.Key_End =>
                           Place_Caret (Field, (if Key = K.Home then 0 else Typed'Length), Extend => E.Shift);
                           RF.Select_Text (V.Regexp_Form, Field);
                        when K.A =>
                           Choose_All (Field);
                           RF.Select_Text (V.Regexp_Form, Field);
                        when others =>
                           if not Headless and then Win /= null then
                              if Key in K.C | K.X and then Selected_Text (Field) /= "" then
                                 W.Clipboard.Set (Win, Selected_Text (Field));
                                 if Key = K.X then
                                    Insert (Field, "");
                                    Edited;
                                 end if;
                              elsif Key = K.V then
                                 Insert (Field, W.Clipboard.Get (Win));
                                 Edited;
                              end if;
                           end if;
                     end case;
                  elsif RF.Handle_Key (V.Regexp_Form, Code, Mods) then
                     null;
                  end if;
                  declare
                     Draft : Guikit.Regexp_Builder.Draft := V.Regexp_Draft;
                     What : constant RF.Change := RF.Take_Change (V.Regexp_Form);
                     Focus : Unbounded_String;
                     Answer : Books.Regexp_Forms.Outcome;
                     use type RF.Change_Kind;
                     use type Books.Regexp_Forms.Outcome;
                  begin
                     Books.Regexp_Forms.Follow (Draft, What, Focus, Answer);
                     if What.Kind /= RF.Nothing then
                        V.Regexp_Draft := Draft;
                        List_Regexp (V);
                        if Length (Focus) > 0 then
                           RF.Focus_On (V.Regexp_Form, To_String (Focus));
                        end if;
                     end if;
                     if Answer = Books.Regexp_Forms.Accepted then
                        V.Buffer := Draft.Expression;
                        V.Caret := Length (V.Buffer);
                        V.Origin := V.Caret;
                        if S /= null then
                           S.Search_Settings.Regular := True;
                           S.Match := 0;
                           S.Match_End := 0;
                        end if;
                        V.Input := Searching;
                     elsif Closed or else Answer = Books.Regexp_Forms.Cancelled then
                        V.Input := Searching;
                     end if;
                  end;
               end;
            elsif V.Input = Settings_Form then
               --  Guikit's settings panel, as Files': the arrows, Tab and
               --  Ctrl+Tab move between fields and sections, Left, Right and
               --  Space step a field, Enter opens its list; a click on the
               --  panel does the same, outside it or on its close button
               --  closes it, as Escape does when no list is open. A changed
               --  field is applied at once.
               declare
                  use Guikit.Settings_Panel;
                  Mods : constant Guikit.Input.Modifier_Set :=
                    [Guikit.Input.Shift_Key => E.Shift, Guikit.Input.Control_Key => E.Primary,
                     Guikit.Input.Alt_Key => E.Alt, Guikit.Input.Meta_Key => False];
                  Code : constant Guikit.Input.Key_Code := Glfw.Input.Keys.Codes.To_Key_Code (Key);
                  Done : Boolean := False;
               begin
                  if E.Click then
                     declare
                        X, Y : Glfw.Size;
                        FX : Float := E.X;
                        FY : Float := E.Y;
                     begin
                        if not (Headless or else E.Framebuffer or else Win = null) then
                           Win.Get_Size (X, Y);
                           if X > 0 and then Y > 0 then
                              FX := E.X * Float (V.Width) / Float (X);
                              FY := E.Y * Float (V.Height) / Float (Y);
                           end if;
                        end if;
                        if not Click (V.Form, Integer (FX), Integer (FY))
                          and then Settings_Close_At (V, Integer (FX), Integer (FY))
                        then
                           V.Input := Reading;
                        end if;
                     end;
                  elsif E.Wheel /= 0.0 then
                     Scroll (V.Form, (if E.Wheel > 0.0 then -3 else 3));
                  elsif E.Scalar >= 32 then
                     Type_Text (V.Form, Guikit.Utf8.Encode (E.Scalar));
                  elsif Key = K.Escape then
                     Done := not Handle_List_Key (V.Form, Code, Mods);
                  elsif Handle_Key (V.Form, Code, Mods) then
                     null;
                  end if;
                  declare
                     Edit : constant Change := Take_Change (V.Form);
                  begin
                     if Edit.Kind = Value_Changed then
                        Apply_Setting (To_String (Edit.Key), To_String (Edit.Value));
                        List_Settings (V, S);
                     end if;
                  end;
                  if Done then
                     V.Input := Reading;
                  end if;
               end;
            elsif V.Input = Commands then
               --  Guikit's palette, as Files': typing filters the commands,
               --  the arrows, Home, End and the page keys move, Enter runs
               --  the command highlighted, a click runs the one clicked.
               --  Alt+1 to 9 give it a shortcut, Alt+Backspace takes its away.
               declare
                  Choice : constant Settings.Action := Palette_Choice (V);
               begin
                  if E.Alt and then Key in K.Key_1 .. K.Key_9 then
                     if Choice /= Settings.Unassigned then
                        V.Preferences.Bindings (Digit) := Choice;
                        List_Commands (V);
                     end if;
                     --  The digit the key types as well stays out of the query.
                     Swallow := Character'Pos ('0') + Digit;
                  elsif E.Alt and then Key = K.Backspace then
                     for Binding of V.Preferences.Bindings loop
                        if Binding = Choice then
                           Binding := Settings.Unassigned;
                        end if;
                     end loop;
                     List_Commands (V);
                  elsif Key = K.Down then
                     Guikit.Command_Palette.Move_Selection (V.Palette, 1);
                  elsif Key = K.Up then
                     Guikit.Command_Palette.Move_Selection (V.Palette, -1);
                  elsif Key = K.Home then
                     Guikit.Command_Palette.Select_First (V.Palette);
                  elsif Key = K.Key_End then
                     Guikit.Command_Palette.Select_Last (V.Palette);
                  elsif Key in K.Page_Up | K.Page_Down then
                     Guikit.Command_Palette.Page (V.Palette, Key = K.Page_Down);
                  elsif Key = K.Backspace then
                     Guikit.Command_Palette.Backspace (V.Palette, By_Word => E.Primary);
                  elsif Key = K.V and then E.Primary then
                     if not Headless and then Win /= null then
                        Guikit.Command_Palette.Paste (V.Palette, W.Clipboard.Get (Win));
                     end if;
                  elsif Key = K.Enter then
                     Invoke (Choice);
                  elsif E.Wheel /= 0.0 then
                     Guikit.Command_Palette.Move_Selection (V.Palette, (if E.Wheel > 0.0 then -3 else 3));
                  elsif E.Click then
                     declare
                        X, Y : Glfw.Size;
                        FX : Float := E.X;
                        FY : Float := E.Y;
                     begin
                        if not (Headless or else E.Framebuffer or else Win = null) then
                           Win.Get_Size (X, Y);
                           if X > 0 and then Y > 0 then
                              FX := E.X * Float (V.Width) / Float (X);
                              FY := E.Y * Float (V.Height) / Float (Y);
                           end if;
                        end if;
                        if Guikit.Command_Palette.Click (V.Palette, Integer (FX), Integer (FY)) then
                           Invoke (Palette_Choice (V));
                        elsif Palette_Close_At (V, Integer (FX), Integer (FY)) then
                           V.Input := Reading;
                        end if;
                     end;
                  elsif E.Scalar >= 32 then
                     if E.Scalar = Swallow then
                        Swallow := 0;
                     else
                        Guikit.Command_Palette.Insert (V.Palette, Guikit.Utf8.Encode (E.Scalar));
                     end if;
                  end if;
               end;
            elsif V.Input in Unsaved_Close | Unsaved_Quit then
               if Key = K.Enter then
                  Request_Close (V.Input = Unsaved_Quit);
               elsif Key = K.D and then E.Primary then
                  if V.Input = Unsaved_Quit then
                     --  The changes given up, the window closes.
                     for I in 1 .. V.Count loop
                        Tabs (I).Dirty := False;
                     end loop;
                     V.Input := Reading;
                     Leave_Window;
                  else
                     Active.Dirty := False;
                     Close;
                     V.Input := Reading;
                  end if;
               end if;
            elsif V.Input = Searching and then E.Click and then not E.Dragging then
               --  A chip of the toolbar's search box turns its option over.
               declare
                  Chip : constant Natural := Search_Chip_At (V, Scaled (E.X, True), Scaled (E.Y, False));
               begin
                  if Chip = 5 then
                     Open_Regexp (V, S);
                     V.Input := Regexp_Helper;
                  elsif Chip > 0 then
                     Toggle_Option ((case Chip is when 1 => K.F4, when 2 => K.F5,
                                                  when 3 => K.F6, when others => K.F7));
                     S.Match := 0;
                     S.Match_End := 0;
                  end if;
               end;
            elsif V.Input = Searching and then Key = K.F8 then
               --  F8, as the fifth chip: Files' regexp helper.
               Open_Regexp (V, S);
               V.Input := Regexp_Helper;
            elsif V.Input = Searching and then Key in K.F4 | K.F5 | K.F6 | K.F7 then
               Toggle_Option (Key);
               S.Match := 0;
               S.Match_End := 0;
            elsif V.Input = Results_List then
               if E.Click and then E.Y >= Float (Toolbar_Top (V) + Px (V, 72)) then
                  declare
                     Row : constant Integer :=
                       Integer'Max (1, V.Selected - (V.Height - Px (V, 140) - Toolbar_Top (V)) / Px (V, 28))
                       + Integer (Float'Floor ((E.Y - Float (Toolbar_Top (V) + Px (V, 72))) / Float (Px (V, 28))));
                  begin
                     if Row <= S.Matches.Last_Index then
                        V.Selected := Row;
                        Dispatch ((Key => K.Enter, others => <>));
                     end if;
                  end;
               elsif Key = K.Down and then V.Selected < S.Matches.Last_Index then
                  V.Selected := V.Selected + 1;
               elsif Key = K.Up and then V.Selected > 1 then
                  V.Selected := V.Selected - 1;
               elsif Key = K.Enter then
                  Reader.Go_To_Result (S.all, Font, V.Selected, Defer => True);
                  V.Input := Reading;
                  V.Scroll := 0;
                  Changed;
               end if;
            elsif V.Input = Recents then
               if Key = K.Down and then V.Selected < V.Preferences.Recent.Last_Index then
                  V.Selected := V.Selected + 1;
               elsif Key = K.Up and then V.Selected > 1 then
                  V.Selected := V.Selected - 1;
               elsif Key = K.Delete and then E.Shift then
                  V.Preferences.Recent.Clear;
                  V.Selected := 1;
               elsif Key = K.Delete and then V.Selected <= V.Preferences.Recent.Last_Index then
                  V.Preferences.Recent.Delete (V.Selected);
                  V.Selected := Integer'Max (1, Integer'Min (V.Selected, V.Preferences.Recent.Last_Index));
               elsif Key = K.Enter and then V.Selected <= V.Preferences.Recent.Last_Index then
                  Add (V.Preferences.Recent.Element (V.Selected));
                  V.Input := Reading;
               end if;
            elsif Key = K.Enter then
               if V.Input = Page_Number then
                  declare
                     Number : constant String := To_String (V.Buffer);
                  begin
                     if Number'Length not in 1 .. 10 or else S.Page_Totals.Is_Empty
                       or else Long_Long_Integer'Value (Number) not in
                         1 .. Long_Long_Integer (S.Page_Totals.Last_Element)
                     then
                        V.Miss := True;
                     else
                        Reader.Go_To_Page (S.all, Font, Positive'Value (Number), Defer => True);
                        V.Scroll := 0;
                        V.Input := Reading;
                        Changed;
                     end if;
                  end;
               elsif V.Input = Catalog_Address then
                  declare
                     Address : constant String := Ada.Strings.Fixed.Trim (To_String (V.Buffer), Ada.Strings.Both);
                     Scheme : constant String :=
                       Ada.Characters.Handling.To_Lower (Address (Address'First .. Natural'Min
                                                                    (Address'Last, Address'First + 7)));
                  begin
                     if not (Scheme = "https://" or else Scheme (Scheme'First .. Natural'Min
                                                                   (Scheme'Last, Scheme'First + 6)) = "http://")
                       or else Address'Length not in 11 .. 4096
                       or else (for some C of Address => Character'Pos (C) < 33)
                     then
                        V.Miss := True;
                        V.Catalog_Status := To_Unbounded_String (Text ("catalog.bad_address"));
                        V.Catalog_Failed := True;
                     else
                        if not V.Preferences.Catalogs.Contains (Address)
                          and then Natural (V.Preferences.Catalogs.Length) < Settings.Max_Catalogs
                        then
                           V.Preferences.Catalogs.Append (Address);
                        end if;
                        V.Catalog_Page := (others => <>);
                        V.Catalog_At := Null_Unbounded_String;
                        V.Catalog_Status := Null_Unbounded_String;
                        V.Catalog_Failed := False;
                        V.Selected := Catalogs.Presets + V.Preferences.Catalogs.Find_Index (Address);
                        V.Input := Catalog;
                     end if;
                  end;
               elsif V.Input = Catalog_Sign_In then
                  V.Catalog_Failed := not Catalogs.Sign_In (V.Catalog_Owner, To_String (V.Catalog_Login.Origin));
                  V.Catalog_Status := To_Unbounded_String
                    (Text (if V.Catalog_Failed then "catalog.sign_in_failed" else "catalog.signing_in"));
                  V.Announcement := V.Catalog_Status;
                  V.Input := Catalog;
               elsif V.Input = Catalog_User then
                  if Catalogs.Valid_Login (To_String (V.Buffer), "x") then
                     V.Catalog_User_Name := V.Buffer;
                     Prompt (Catalog_Password);
                  else
                     V.Miss := True;
                  end if;
               elsif V.Input = Catalog_Password then
                  if Catalogs.Valid_Login (To_String (V.Catalog_User_Name), To_String (V.Buffer)) then
                     V.Catalog_Status := Null_Unbounded_String;
                     V.Catalog_Failed := False;
                     Catalogs.Log_In (V.Catalog_Owner, To_String (V.Catalog_Login.Origin),
                                      To_String (V.Catalog_User_Name), To_String (V.Buffer));
                     V.Buffer := Null_Unbounded_String;
                     V.Caret := 0;
                     V.Origin := 0;
                     V.Input := Catalog;
                  else
                     V.Miss := True;
                  end if;
               elsif V.Input = Catalog_Search then
                  if Length (V.Buffer) > 0 then
                     V.Catalog_Status := Null_Unbounded_String;
                     V.Catalog_Failed := False;
                     V.Catalog_Forward := not Catalog_Listing (V);
                     Catalogs.Search (V.Catalog_Owner, To_String (V.Catalog_Template),
                                      To_String (V.Catalog_Description), To_String (V.Buffer));
                  end if;
                  V.Input := Catalog;
               elsif V.Input = Opening then
                  declare
                     use type Hostkit.Fs.Entry_Kind;
                     Name : constant String := (if V.Picker.Selected > 0
                       then V.Picker.Names.Element (V.Picker.Selected) else To_String (V.Buffer));
                     Path : constant String := Chooser.Resolve (V.Picker, Name);
                  begin
                     if Path = "" then
                        V.Input := Reading;
                     elsif Hostkit.Fs.Kind_Of (Path) = Hostkit.Fs.Directory_Entry then
                        Prompt (Opening);
                        Chooser.Browse (V.Picker, Path);
                     else
                        Add (Path);
                        V.Input := Reading;
                     end if;
                  end;
               elsif V.Input in New_Note | Edit_Note then
                  if V.Input = New_Note then
                     Reader.Annotate (S.all, To_String (V.Buffer), V.Ink);
                  else
                     Reader.Edit (S.all, V.Selected, To_String (V.Buffer), V.Ink);
                  end if;
                  Changed (True);
                  V.Input := Reading;
               elsif V.Input in Save_JSON | Save_MD | Save_Words | Save_Card | Confirm_Replace then
                  if V.Input /= Confirm_Replace and then Length (V.Buffer) > 0
                    and then not Hostkit.Fs.Entry_Is_Absent (To_String (V.Buffer))
                  then
                     V.Replacing := V.Input;
                     V.Input := Confirm_Replace;
                  elsif (if V.Input = Confirm_Replace then V.Replacing else V.Input) = Save_Words then
                     --  The words looked up, for Anki, as CSV or Markdown by the extension.
                     S.Notice := (if Safe_Export and then Vocabulary.Export
                                  (V.Vocab, To_String (V.Buffer), V.Input = Confirm_Replace)
                                  then OK else Save_Error);
                     V.Input := Reading;
                  elsif (if V.Input = Confirm_Replace then V.Replacing else V.Input) = Save_Card then
                     --  The passage as a picture: a PNG, and on the clipboard where
                     --  the host takes a picture there (Windows).
                     declare
                        Card : Imagelib.Image;
                        Status : Books.Errors.Code;
                        Language : constant String :=
                          (if Length (S.Pub.Language) > 0 then To_String (S.Pub.Language) else Locale_Code);
                     begin
                        Quote_Cards.Draw (S.all, Font, To_String (V.Card_Text), To_String (S.Pub.Creator),
                                          To_String (S.Pub.Title), Language, Card, Status);
                        if Status /= OK then
                           S.Notice := Status;
                        elsif Safe_Export and then Files.Write
                          (To_String (V.Buffer), Quote_Cards.PNG (Card), V.Input = Confirm_Replace)
                        then
                           S.Notice := OK;
                           --  On the clipboard too, but never from a smoke run,
                           --  which would replace what the person copied.
                           if not Headless and then not Smoke then
                              declare
                                 use type Ada.Streams.Stream_Element_Offset;
                                 type Bytes_Access is access Ada.Streams.Stream_Element_Array;
                                 procedure Free is new Ada.Unchecked_Deallocation
                                   (Ada.Streams.Stream_Element_Array, Bytes_Access);
                                 Data : constant String := Quote_Cards.PNG (Card);
                                 Png : Bytes_Access := new Ada.Streams.Stream_Element_Array (1 .. Data'Length);
                                 Pixels : Bytes_Access := new Ada.Streams.Stream_Element_Array
                                   (1 .. Ada.Streams.Stream_Element_Offset (Card.Pixels.Length));
                                 K : Ada.Streams.Stream_Element_Offset := 0;
                                 Ignored : Boolean with Unreferenced;
                              begin
                                 for C of Data loop
                                    K := K + 1;
                                    Png (K) := Character'Pos (C);
                                 end loop;
                                 K := 0;
                                 for B of Card.Pixels loop
                                    K := K + 1;
                                    Pixels (K) := B;
                                 end loop;
                                 Ignored := Hostkit.Image_Clipboard.Put (Card.Width, Card.Height, Pixels.all, Png.all);
                                 Free (Png);
                                 Free (Pixels);
                              end;
                           end if;
                        else
                           S.Notice := Save_Error;
                        end if;
                     end;
                     V.Input := Reading;
                  else
                     --  The format the path's extension names: a Calibre,
                     --  KOReader or Readwise file, else JSON or Markdown.
                     S.Notice := (if Safe_Export and then Exchange.Export
                                  (S.all, To_String (V.Buffer), Exchange.Format_Of (To_String (V.Buffer), V.Export_MD),
                                   V.Input = Confirm_Replace)
                                  then OK else Save_Error);
                     V.Input := Reading;
                  end if;
               elsif V.Input = Load_Marks then
                  declare
                     Added : Natural;
                     Status : Books.Errors.Code;
                  begin
                     Exchange.Import (S.all, To_String (V.Buffer), Added, Status);
                     S.Notice := Status;
                     V.Input := Reading;
                     if Added > 0 then
                        Changed (True);
                     end if;
                  end;
               elsif V.Input = Filter_Notes then
                  V.Note_Filter := V.Buffer;
                  V.Input := Reading;
                  Select_Shown_Note (1);
               elsif V.Input = Confirm_Clear then
                  Reader.Start_Over (S.all, Font, Defer => True);
                  Changed (True, Reset => True);
                  V.Input := Reading;
               else
                  if S.Query /= V.Buffer then
                     S.Match := 0;
                     S.Match_End := 0;
                  end if;
                  S.Query := V.Buffer;
                  S.Matches.Clear;
                  Books.Budgets.Release (S.Matches_Charge);
                  S.Backwards := E.Shift;
                  S.Show_Hits := True;
                  V.Input := Reading;
                  Queue_Operation (if E.Primary then Reader.List_Matches else Reader.Look_Up);
               end if;
            elsif V.Input in Confirm_Clear | Confirm_Replace then
               null;
            elsif Key in K.Left | K.Right | K.Home | K.Key_End then
               V.Caret := (case Key is
                              when K.Home => 0, when K.Key_End => Length (V.Buffer),
                              when others => Edge (Key = K.Right));
               if not E.Shift then
                  V.Origin := V.Caret;
               end if;
            elsif E.Primary and then Key = K.A then
               V.Origin := 0;
               V.Caret := Length (V.Buffer);
            elsif E.Primary and then Key in K.C | K.X and then V.Caret /= V.Origin and then not Headless
              and then V.Input /= Catalog_Password
            then
               W.Clipboard.Set (Win, Slice (V.Buffer, Natural'Min (V.Caret, V.Origin) + 1,
                                             Natural'Max (V.Caret, V.Origin)));
               if Key = K.X then
                  Insert ("");
               end if;
            elsif Key in K.Backspace | K.Delete then
               if V.Caret = V.Origin then
                  V.Origin := Edge (Key = K.Delete);
               end if;
               Insert ("");
            elsif E.Primary and then Key = K.V then
               Insert (W.Clipboard.Get (Win));
            elsif E.Scalar >= 32 then
               Insert (Guikit.Utf8.Encode (E.Scalar));
            end if;
         elsif Lookups."/=" (V.Lookup.Status, Lookups.Idle) then
            --  A word looked up is shown: Enter asks the web, a key closes it.
            if Key = K.Enter and then Length (V.Lookup.Word) > 0 and then S /= null
              and then V.Lookup.Status in Lookups.Found_Local | Lookups.Missing_Local
            then
               Lookups.Ask (To_String (V.Lookup.Word), Lookup_Language (S.Pub), Lookups.Web);
               V.Lookup.Status := Lookups.Looking;
               V.Lookup.Text := To_Unbounded_String (Text ("lookup.looking_web"));
               V.Announcement := V.Lookup.Text;
            elsif Key in K.Up | K.Page_Up then
               V.Box_Scroll := Natural'Max (0, V.Box_Scroll - (if Key = K.Up then 1 else 5));
            elsif Key in K.Down | K.Page_Down then
               if V.Box_More then
                  V.Box_Scroll := V.Box_Scroll + (if Key = K.Down then 1 else 5);
               end if;
            elsif Key not in K.Unknown | K.Left_Shift .. K.Right_Super then
               V.Lookup.Status := Lookups.Idle;
               V.Box_Scroll := 0;
            end if;
         elsif Length (V.Note) > 0 then
            --  A note is shown: Enter follows its link, the arrows scroll it,
            --  any other key closes it.
            if Key in K.Up | K.Page_Up then
               V.Box_Scroll := Natural'Max (0, V.Box_Scroll - (if Key = K.Up then 1 else 5));
               return;
            elsif Key in K.Down | K.Page_Down then
               if V.Box_More then
                  V.Box_Scroll := V.Box_Scroll + (if Key = K.Down then 1 else 5);
               end if;
               return;
            elsif Key = K.Enter and then S /= null and then not S.Loading and then S.Status = OK then
               declare
                  Address : Unbounded_String;
               begin
                  Reader.Activate (S.all, Font, V.Note_X, V.Note_Y, V.Note_Page, Address, Defer => True);
                  Changed;
               end;
            end if;
            V.Note := Null_Unbounded_String;
            V.Box_Scroll := 0;
         elsif Key = K.Y or else (E.Primary and then Key = K.Comma) then
            --  The settings, as Files opens its own with Ctrl+comma.
            if not V.Families_Listed then
               V.Families := Guikit.Fonts.Text_Families;
               V.Families_Listed := True;
            end if;
            Prompt (Settings_Form);
            Open_Settings (V, S);
         elsif E.Primary and then E.Shift and then Key = K.P then
            --  The print panel, as Files' print dialog, on the printers
            --  this system has now; one job at a time.
            if S /= null and then not S.Loading and then S.Status = OK and then not Printing_Now then
               Printing.Find_Printers (V.Printers, V.Default_Printer);
               if not V.Printers.Contains (V.Print_Choice.Printer) then
                  V.Print_Choice.Printer := Null_Unbounded_String;
               end if;
               Prompt (Print_Setup);
               Open_Print (V);
            end if;
         elsif Key = K.F1 or else (E.Primary and then Key = K.P) then
            Prompt (Commands);
            Open_Palette (V);
            Swallow := 0;
         elsif E.Alt and then Key in K.Key_1 .. K.Key_9 then
            Invoke (V.Preferences.Bindings (Digit));
         elsif E.Primary and then Key = K.L then
            Change_Language (if V.Preferences.Locale = Language'Last then Language'First
                             else Language'Succ (V.Preferences.Locale));
         elsif not Headless and then (Key = K.F11 or else
                                      (Key = K.Escape and then W.Full_Screen.Is_Full_Screen (Native)))
         then
            if W.Full_Screen.Is_Full_Screen (Native) then
               W.Full_Screen.Leave (Native, Win.Saved);
            else
               W.Full_Screen.Enter (Native, Win.Saved);
            end if;
         elsif E.Primary and then Key = K.Q then
            Quit_All;
         elsif Key = K.O and then not E.Primary and then not E.Alt then
            Open_Catalogs;
         elsif E.Primary and then Key = K.O then
            Prompt (Opening);
            Chooser.Browse (V.Picker, (if Smoke or else Headless then To_String (Scratch) else "."));
         elsif E.Primary and then Key = K.R then
            Prompt (Recents);
            V.Selected := 1;
         elsif E.Primary and then Key = K.W then
            Request_Close (False);
         elsif E.Primary and then E.Shift and then Key = K.T then
            Reopen;
         elsif E.Primary and then Key = K.Tab and then V.Count > 0 then
            V.Current := (V.Current - 1 + (if E.Shift then -1 else 1)) mod V.Count + 1;
            V.Panel := False;
         elsif Key = K.F7 then
            V.Preferences.Look :=
              (if Settings."=" (V.Preferences.Look, Settings.Appearance'Last) then Settings.Appearance'First
               else Settings.Appearance'Succ (V.Preferences.Look));
            V.Theme := Looks.Apply (V.Preferences.Look);
         elsif E.Context and then V.Input = Reading
           and then Tab_Hit_At (V, Scaled (E.X, True), Scaled (E.Y, False)).Tab > 0
         then
            Open_Tab_Menu (Tab_Hit_At (V, Scaled (E.X, True), Scaled (E.Y, False)).Tab);
         elsif S /= null and then S.Status = OK and then not S.Loading and then V.Input = Reading
           and then (E.Context or else Key = K.Menu or else (Key = K.F10 and then E.Shift))
         then
            Open_Context_Menu;
         elsif Key = K.F10 then
            V.Focus_Mode := not V.Focus_Mode;
            V.Panel := False;
         elsif Key = K.F6 then
            V.Display := Display_Mode'Val ((Display_Mode'Pos (V.Display) + 1) mod 3);
            V.Preferences.Mode := Display_Mode'Pos (V.Display);
            V.Scroll := 0;
         elsif Key = K.F8 then
            V.Column := Integer'Max (320, Integer'Min (1400, V.Column + (if E.Shift then -40 else 40)));
            V.Preferences.Column := V.Column;
         elsif S /= null and then S.Status = OK and then not S.Loading and then E.Primary and then Key = K.F
           and then V.Panel and then V.Notes
         then
            --  The notes panel open: its notes filtered as the text is typed.
            Prompt (Filter_Notes);
            V.Buffer := V.Note_Filter;
            V.Caret := Length (V.Buffer);
            V.Origin := V.Caret;
         elsif S /= null and then S.Status = OK and then not S.Loading and then E.Primary and then Key = K.F then
            Prompt (Searching);
         elsif E.Click and then Zoom_At (V, S, Scaled (E.Start_X, True), Scaled (E.Start_Y, False)) then
            --  The zoom slider: a press or a drag sets the text size where it
            --  is, laid out again at once, a step superseding the last.
            Zoom_To (Zoom_Size_At (V, Scaled (E.X, True)));
         elsif E.Wheel /= 0.0 and then Zoom_At (V, S, V.Hover_X, V.Hover_Y) then
            Zoom_To (Integer'Max (8, Integer'Min (72, (if S.Pending = Reader.Restyle then S.Target_Options.Base_Size
                                                       else S.Options.Base_Size) + (if E.Wheel > 0.0 then 2 else -2))));
         elsif S /= null and then not S.Quiet_Work and then (S.Pending /= Reader.Idle or else
             (Work /= null and then S.Request = Running and then Work.Pending /= Reader.Idle))
           --  Continuous scrolling goes on while a neighbouring chapter is laid out ahead.
           and then not (S.Pending = Reader.Look_Around and then V.Display = Continuous and then Key in K.Up | K.Down)
         then
            if Key = K.Escape then
               Queue_Operation (Reader.Idle);
            end if;
         elsif E.Click then
            declare
               X, Y : Glfw.Size;
            begin
               if Headless or else E.Framebuffer then
                  X := Glfw.Size (V.Width);
                  Y := Glfw.Size (V.Height);
               else
                  Win.Get_Size (X, Y);
               end if;
               if X > 0 and then Y > 0 then
                  declare
                     AX : Float := E.Start_X * Float (V.Width) / Float (X);
                     AY : Float := E.Start_Y * Float (V.Height) / Float (Y);
                     BX : Float := E.X * Float (V.Width) / Float (X);
                     BY : Float := E.Y * Float (V.Height) / Float (Y);
                     A, B : Positive;
                     Button : Tool;
                     Address : Unbounded_String;
                  begin
                     if E.Dragging and then Tab_Hit_At (V, Integer (AX), Integer (AY)).Part = Tab_Name then
                        --  A tab dragged, as in Files (Tab_Drop_At): along the
                        --  bar it is marked where it would go and moved there
                        --  when let go; well off the bar it leaves, into the
                        --  window it is let go over at the tab bar or toolbar,
                        --  else into one of its own (Detach).
                        declare
                           From : constant Positive := Tab_Hit_At (V, Integer (AX), Integer (AY)).Tab;
                           Off : constant Boolean :=
                             E.X < 0.0 or else E.Y < 0.0 or else E.X >= Float (X) or else E.Y >= Float (Y);
                           Drop : constant Tab_Drop :=
                             Tab_Drop_At (V, From, Integer (Float'Floor (BX)), Integer (Float'Floor (BY)), Off);
                        begin
                           V.Tab_Drag := From;
                           V.Tab_Drop := Drop.Target;
                           --  The only tab has a window of its own already.
                           V.Tab_Out := Drop.Window and then V.Count > 1;
                           if E.Last_Drag then
                              if Drop.Target /= 0 then
                                 Move_Tab (From, Drop.Target);
                              elsif Drop.Window then
                                 Tab_Off :=
                                   (Pending => True, Outside => Off, Window => Window_Number, Tab => From,
                                    X => (if Win.Mirrored and then not E.Framebuffer then Float (X) - E.X else E.X),
                                    Y => E.Y, At_Time => Ada.Calendar.Clock);
                              end if;
                              V.Tab_Drag := 0;
                              V.Tab_Drop := 0;
                              V.Tab_Out := False;
                           end if;
                        end;
                        return;
                     elsif E.Dragging then
                        if S = null or else S.Loading or else S.Status /= OK then
                           return;
                        end if;
                        if E.First_Drag then
                           Face (V, S.all, AX);
                           Locate (V, S.all, AX, AY, A);
                           Reader.Drag (S.all, AX, AY, AX, AY, A, A);
                           Drag_Tab := (if S.Selection_End > S.Selection_Start then V.Current else 0);
                           Drag_Start := (S.Doc.Occurrence, S.Selection_Start, S.Selection_End);
                        end if;
                        if Drag_Tab = V.Current and then Drag_Tab /= 0 then
                           if not E.Last_Drag then
                              Reader.Drag_Page (S.all, Font, Drag_Start, Key = K.Down, Defer => True);
                              V.Scroll := 0;
                           end if;
                           Locate (V, S.all, BX, BY, B);
                           Reader.Drag_To (S.all, Drag_Start, BX, BY, Positive'Min (B, S.Flow.Pages));
                           Changed;
                        end if;
                        if E.Last_Drag then
                           Drag_Tab := 0;
                        end if;
                        return;
                     elsif E.Click and then S /= null and then S.Status = OK and then not S.Loading
                       and then Search_Field_At (V, Integer (BX), Integer (BY))
                       and then Search_Field_At (V, Integer (AX), Integer (AY))
                     then
                        --  The toolbar's search box: a chip turns its option over,
                        --  the box itself starts typing a search there.
                        declare
                           Chip : constant Natural := Search_Chip_At (V, Integer (BX), Integer (BY));
                        begin
                           if Chip = 5 then
                              if V.Input /= Searching then
                                 Prompt (Searching);
                                 V.Buffer := S.Query;
                                 V.Caret := Length (V.Buffer);
                                 V.Origin := 0;
                              end if;
                              Open_Regexp (V, S);
                              V.Input := Regexp_Helper;
                           elsif Chip > 0 then
                              Toggle_Option ((case Chip is when 1 => K.F4, when 2 => K.F5,
                                                           when 3 => K.F6, when others => K.F7));
                              S.Match := 0;
                              S.Match_End := 0;
                           elsif V.Input /= Searching then
                              Prompt (Searching);
                              V.Buffer := S.Query;
                              V.Caret := Length (V.Buffer);
                              V.Origin := 0;
                           end if;
                        end;
                        return;
                     elsif Tool_At (V, BX, BY, Button) then
                        declare
                           Keys : constant array (Tool) of K.Key :=
                             [K.O, K.T, K.Page_Up, K.Page_Down, K.F, K.B, K.M, K.F6, K.F7, K.F11, K.F1];
                        begin
                           if Tool_Enabled (V, S, Button) then
                              Dispatch ((Key => Keys (Button), Primary => Button in Open_File | Find_Text,
                                         others => <>));
                           end if;
                        end;
                        return;
                     elsif Tab_Hit_At (V, Integer (BX), Integer (BY)).Part /= No_Part
                       and then Tab_Hit_At (V, Integer (BX), Integer (BY)) = Tab_Hit_At (V, Integer (AX), Integer (AY))
                     then
                        declare
                           Hit : constant Tab_Hit := Tab_Hit_At (V, Integer (BX), Integer (BY));
                           Strip : constant Tab_Strip := Strip_Of (V);
                        begin
                           case Hit.Part is
                              when Tab_Name =>
                                 Show_Tab (Hit.Tab);
                              when Tab_Close =>
                                 Show_Tab (Hit.Tab);
                                 Request_Close (All_Tabs => False);
                              when New_Tab =>
                                 Dispatch ((Key => K.O, Primary => True, others => <>));
                              when Earlier_Tabs =>
                                 V.First_Tab := Positive'Max (1, Strip.First - 1);
                              when Later_Tabs =>
                                 V.First_Tab := Positive'Min (Positive'Max (1, Strip.Count - Strip.Shown + 1),
                                                              Strip.First + 1);
                              when No_Part =>
                                 null;
                           end case;
                        end;
                        return;
                     elsif not V.Focus_Mode and then V.Input = Reading
                       and then BY in 0.0 .. Float (Toolbar_Top (V) + Px (V, 58)) - 1.0
                     then
                        return;
                     elsif S = null or else S.Loading or else S.Status /= OK then
                        return;
                     elsif V.Panel and then abs (AX - Float (Sidebar (V))) <= Float (Px (V, 6)) then
                        V.Panel_Width := Integer'Max (Px (V, 160), Integer'Min (Px (V, 560), Integer (BX)));
                        return;
                     elsif V.Panel and then BX < Float (Sidebar (V)) then
                        if not V.Info
                          and then BY in Float (Toolbar_Top (V) + Px (V, 102)) .. Float (V.Height - Px (V, 40))
                        then
                           declare
                              Row : constant Natural := (Integer (BY) - Toolbar_Top (V) - Px (V, 102)) / Px (V, 28);
                              Index : constant Natural :=
                                (if V.Notes then Note_At_Row (V, S.all, Row + 1) else First_Row (V) + Row);
                              Last : constant Natural := (if V.Notes then S.Marks.Last_Index
                                                         elsif V.Words then V.Vocab.Words.Last_Index
                                                         else S.Guide.Lists (V.Section).Last_Index);
                           begin
                              if Index in 1 .. Last then
                                 V.Selected := Index;
                                 Dispatch ((Key => K.Enter, others => <>));
                              end if;
                           end;
                        end if;
                        return;
                     end if;
                     Face (V, S.all, AX);
                     Locate (V, S.all, AX, AY, A);
                     Locate (V, S.all, BX, BY, B);
                     if Lookups."/=" (V.Lookup.Status, Lookups.Idle) then
                        --  A click closes the word looked up.
                        V.Lookup.Status := Lookups.Idle;
                        V.Box_Scroll := 0;
                     elsif Length (V.Note) > 0 then
                        --  A click closes the note shown.
                        V.Note := Null_Unbounded_String;
                        V.Box_Scroll := 0;
                     elsif E.Clicks > 1 and then abs (E.X - E.Start_X) + abs (E.Y - E.Start_Y) <= 3.0 then
                        --  A double click selects the word, a triple one the
                        --  paragraph.
                        Reader.Select_Around (S.all, BX, BY, B, Paragraph => E.Clicks > 2);
                        Changed;
                     elsif abs (E.X - E.Start_X) + abs (E.Y - E.Start_Y) <= 3.0
                       and then Reader.Note_At (S.all, BX, BY, B) = "" and then Reader.Ask_Note (S.all, BX, BY, B)
                     then
                        --  A note in another chapter: that chapter is loaded
                        --  in the background, and the note shown once it is.
                        Reader.Clear_Selection (S.all);
                        V.Note_X := BX;
                        V.Note_Y := BY;
                        V.Note_Page := B;
                        Queue_Operation (Reader.Look_Note);
                     elsif abs (E.X - E.Start_X) + abs (E.Y - E.Start_Y) <= 3.0
                       and then Reader.Note_At (S.all, BX, BY, B) /= ""
                     then
                        Reader.Clear_Selection (S.all);
                        V.Note := To_Unbounded_String (Reader.Note_At (S.all, BX, BY, B));
                        V.Note_X := BX;
                        V.Note_Y := BY;
                        V.Note_Page := B;
                     elsif abs (E.X - E.Start_X) + abs (E.Y - E.Start_Y) <= 3.0
                       and then Reader.Video_At (S.all, BX, BY, B) /= 0
                     then
                        Reader.Clear_Selection (S.all);
                        Click_Video (S, Reader.Video_At (S.all, BX, BY, B), BX, BY, B);
                     elsif abs (E.X - E.Start_X) + abs (E.Y - E.Start_Y) <= 3.0
                       and then Reader.Picture_At (S.all, BX, BY, B) /= 0
                     then
                        Open_Viewer (Reader.Picture_At (S.all, BX, BY, B));
                     elsif abs (E.X - E.Start_X) + abs (E.Y - E.Start_Y) <= 3.0 then
                        Reader.Clear_Selection (S.all);
                        Reader.Activate (S.all, Font, BX, BY, B, Address, Defer => True);
                        if Length (Address) > 0 then
                           Prompt (Confirm_Web);
                           V.Buffer := Address;
                           V.Web_Shown := False;
                        else
                           Changed;
                        end if;
                     else
                        Reader.Drag (S.all, AX, AY, BX, BY, A, B);
                     end if;
                  end;
               end if;
            end;
         elsif S = null or else S.Loading or else S.Status /= OK then
            return;
         elsif Key = K.K and then not E.Primary then
            --  The selected word, in the local dictionaries.
            V.Box_Scroll := 0;
            declare
               Word : constant String := Dictionaries.Word_Of (Reader.Selected_Text (S.all));
            begin
               if Word = "" then
                  V.Lookup := (Status => Lookups.Missing_Local, Text => To_Unbounded_String (Text ("lookup.select")),
                               others => <>);
               else
                  V.Lookup := (Word => To_Unbounded_String (Word), Status => Lookups.Looking,
                               Text => To_Unbounded_String (Text ("lookup.looking")), others => <>);
                  Lookups.Ask (Word, Lookup_Language (S.Pub), Lookups.Local);
                  --  Kept in the words looked up, with its sentence and place.
                  declare
                     From : constant Natural := Natural'Min (S.Selection_Start, Length (S.Doc.Visible));
                     Till : constant Natural := Natural'Min (S.Selection_End, Length (S.Doc.Visible));
                  begin
                     Vocabulary.Add
                       (V.Vocab, Word, Lookup_Language (S.Pub),
                        (if Till > From then Vocabulary.Context_Of (To_String (S.Doc.Visible), From, Till) else ""),
                        To_String (S.Pub.Title), To_String (S.Path),
                        CFI.Point (S.Pub, S.Doc.Occurrence, CFI.Local (S.Doc, From)));
                  end;
               end if;
               V.Announcement := V.Lookup.Text;
            end;
         elsif Key = K.R and then not E.Primary and then not E.Alt then
            if Aloud then
               Stop_Aloud;
            else
               Stop_Video;
               Aloud := True;
               Aloud_Tab := S;
               Aloud_Wanted := 0;
               Read_From (S, Reader.Reading_Start (S.all));
            end if;
         elsif Key = K.E and then not E.Primary and then not E.Alt then
            --  Out of the table, list or figure the narration reads, on with
            --  what follows it.
            if Narrating and then Aloud_Tab = S then
               S.Skip := Skip_Set;
               declare
                  Past : constant Natural := Reader.Escape_Clip (S.all);
               begin
                  if Past = 0 then
                     Narrator.Stop;
                     Narrator_File := Null_Unbounded_String;
                     Next_Aloud (S);
                  elsif Past /= Natural'Last then
                     Reader.Narrate (S.all, Past);
                     Play_Clip (S, Past);
                  end if;
               end;
            end if;
         elsif Key = K.C and then not E.Primary and then not E.Alt and then Movie_Tab = S then
            --  Subtitles of the video played, shown or not.
            Subtitles_On := not Subtitles_On;
            if not Movie_Sound_Only and then Movie_Has_Script then
               if Subtitles_On then
                  Movie.Show_Subtitles (Movie_Script);
               else
                  Movie.Hide_Subtitles;
               end if;
               Movie_Serial := 0;
            end if;
         elsif Key = K.D and then not E.Primary and then not E.Alt then
            --  The video's descriptions spoken as they come, or not.
            Describe_On := not Describe_On;
            if not Describe_On and then Described > 0 and then not Aloud then
               Hostkit.Speech.Stop;
            end if;
            Described := 0;
            V.Announcement := To_Unbounded_String (Text (if Describe_On then "video.describing" else "video.quiet"));
         elsif Key = K.V and then not E.Primary and then not E.Alt then
            --  The video playing, or else the first on the page: play or
            --  pause it.
            if Movie_Tab = S and then Movie_Node /= 0 then
               Play_Video (S, Movie_Node);
            elsif Reader.First_Video (S.all) /= 0 then
               Play_Video (S, Reader.First_Video (S.all));
            end if;
         elsif Key = K.Z and then not E.Primary then
            --  The first picture on the page, in the viewer.
            if Reader.First_Picture (S.all) /= 0 then
               Open_Viewer (Reader.First_Picture (S.all));
            end if;
         elsif E.Primary and then Key = K.G then
            if S.Page_Totals.Is_Empty then
               Queue_Operation (Reader.Count_Pages);
            else
               Prompt (Page_Number);
            end if;
         elsif E.Primary and then Key = K.N then
            Prompt (New_Note);
         elsif E.Primary and then Key = K.E and then V.Panel and then V.Words then
            --  The words looked up, written for study.
            Prompt (Save_Words);
         elsif E.Primary and then E.Alt and then Key = K.K and then
           (S.Selection_End > S.Selection_Start or else not S.Completed.Is_Empty)
         then
            --  The passage as a card to share.
            V.Card_Text := To_Unbounded_String (Reader.Selected_Text (S.all));
            Prompt (Save_Card);
         elsif E.Primary and then E.Shift and then Key = K.M then
            --  Marks from a Calibre, KOReader or Books file.
            Prompt (Load_Marks);
         elsif E.Primary and then Key = K.E then
            V.Export_MD := E.Shift;
            Prompt (if E.Shift then Save_MD else Save_JSON);
         elsif E.Primary and then E.Shift and then Key = K.Delete then
            Prompt (Confirm_Clear);
         elsif Key = K.H then
            if E.Shift then
               V.Ink := Reader.Tint'Val ((Reader.Tint'Pos (V.Ink) + 1) mod 4);
            else
               Reader.Annotate (S.all, "", V.Ink);
               Changed (True);
            end if;
         elsif E.Primary and then E.Alt and then Key = K.C and then
           (S.Selection_End > S.Selection_Start or else not S.Completed.Is_Empty)
         then
            --  A quote: the passage in its language's quotation marks, with
            --  the book's author and title.
            declare
               Passage : constant String := Reader.Selected_Text (S.all);
               Language : constant String :=
                 (if Length (S.Pub.Language) > 0 then To_String (S.Pub.Language) else Locale_Code);
               Author : constant String := To_String (S.Pub.Creator);
               Title : constant String := To_String (S.Pub.Title);
               Plain : constant String := Quotes.Plain (Passage, Author, Title, Language);
            begin
               if not Hostkit.Rich_Clipboard.Put (Quotes.HTML (Passage, Author, Title, Language), Plain) then
                  W.Clipboard.Set (Win, Plain);
               end if;
            end;
         elsif E.Primary and then E.Shift and then Key = K.C and then
           (S.Selection_End > S.Selection_Start or else not S.Completed.Is_Empty)
         then
            --  Formatted, where the host's clipboard takes HTML; else plain,
            --  and said so.
            if not Hostkit.Rich_Clipboard.Put (Reader.Selected_HTML (S.all), Reader.Selected_Text (S.all)) then
               W.Clipboard.Set (Win, Reader.Selected_Text (S.all));
               S.Notice := Books.Errors.Plain_Copy;
            end if;
         elsif E.Primary and then Key = K.C and then
           (S.Selection_End > S.Selection_Start or else not S.Completed.Is_Empty)
         then
            W.Clipboard.Set (Win, Reader.Selected_Text (S.all));
         elsif Key = K.F3 then
            if S.Query = "" then
               Prompt (Searching);
            else
               S.Backwards := E.Shift;
               S.Show_Hits := True;
               Queue_Operation (Reader.Look_Up);
            end if;
         elsif Key = K.F9 then
            V.Panel_Width := Integer'Max (160, Integer'Min (560, V.Panel_Width + (if E.Shift then -20 else 20)));
         elsif Key in K.T | K.M | K.I | K.Escape or else (Key = K.W and then not E.Primary) then
            if Key = K.Escape then
               --  The query's matches no longer painted; the video played
               --  in place stopped.
               S.Show_Hits := False;
               if Movie_Tab = S then
                  Stop_Video;
               end if;
            end if;
            V.Panel := Key /= K.Escape and then
              (not V.Panel or else V.Notes /= (Key = K.M) or else V.Info /= (Key = K.I)
               or else V.Words /= (Key = K.W));
            V.Notes := Key = K.M;
            V.Info := Key = K.I;
            V.Words := Key = K.W;
            V.Selected := 1;
         elsif V.Panel and then V.Words then
            declare
               Last : constant Natural := V.Vocab.Words.Last_Index;
            begin
               if Key in K.Up | K.Down then
                  V.Selected := Integer'Max (1, Integer'Min (Last, V.Selected + (if Key = K.Down then 1 else -1)));
               elsif Key = K.Enter and then V.Selected in 1 .. Last then
                  --  Its book opened where it was looked up.
                  declare
                     W : constant Vocabulary.Word_Entry := V.Vocab.Words (Last - V.Selected + 1);
                  begin
                     if Length (W.Path) > 0 and then not Hostkit.Fs.Entry_Is_Absent (To_String (W.Path)) then
                        Add (To_String (W.Path) & (if Length (W.Spot) > 0 then "#" & To_String (W.Spot) else ""));
                     end if;
                  end;
               elsif Key = K.Delete and then V.Selected in 1 .. Last then
                  declare
                     ID : constant String := To_String (V.Vocab.Words (Last - V.Selected + 1).ID);
                  begin
                     Vocabulary.Remove (V.Vocab, ID);
                     V.Selected := Integer'Max (1, Integer'Min (V.Selected, V.Vocab.Words.Last_Index));
                  end;
               end if;
            end;
         elsif V.Panel and then V.Notes then
            if Key in K.Up | K.Down then
               --  To the next note shown, past those the filter hides.
               declare
                  I : Integer := V.Selected;
               begin
                  loop
                     I := I + (if Key = K.Down then 1 else -1);
                     exit when I < 1 or else I > S.Marks.Last_Index;
                     if Note_Shown (V, S.all, I) then
                        V.Selected := I;
                        exit;
                     end if;
                  end loop;
               end;
            elsif V.Selected <= S.Marks.Last_Index and then Note_Shown (V, S.all, V.Selected) then
               if Key = K.Enter then
                  Reader.Jump_To (S.all, Font, S.Marks.Element (V.Selected).First, V.Selected, Defer => True);
                  Changed;
               elsif Key = K.Delete then
                  Reader.Remove (S.all, V.Selected);
                  V.Selected := Integer'Max (1, Integer'Min (V.Selected, S.Marks.Last_Index));
                  Changed (True);
               elsif Key = K.F2 then
                  Prompt (Edit_Note);
                  V.Ink := S.Marks (V.Selected).Color;
                  V.Buffer := S.Marks (V.Selected).Note;
                  V.Caret := Length (V.Buffer);
                  V.Origin := V.Caret;
               end if;
            end if;
         elsif V.Panel and then not V.Info and then not V.Words and then Key in K.Up | K.Down | K.Enter | K.Tab then
            declare
               List : Navigation.Links.Vector renames S.Guide.Lists (V.Section);
            begin
               if Key = K.Tab then
                  V.Section := Navigation.Section'Val ((Navigation.Section'Pos (V.Section) + 1) mod 3);
                  V.Selected := 1;
               elsif Key = K.Enter and then V.Selected <= List.Last_Index then
                  Reader.Follow (S.all, Font, List.Element (V.Selected), Defer => True);
                  Changed;
               elsif Key = K.Down and then V.Selected < List.Last_Index then
                  V.Selected := V.Selected + 1;
               elsif Key = K.Up and then V.Selected > 1 then
                  V.Selected := V.Selected - 1;
               end if;
            end;
         elsif E.Alt and then Key in K.Left | K.Right then
            Do_Action (if Key = K.Left then Reader.Back else Reader.Forward);
         elsif E.Shift and then Key in K.Left | K.Right | K.Page_Up | K.Page_Down then
            Reader.Extend_Across (S.all, Font,
              (if Key in K.Left | K.Right then (Key = K.Right) xor S.Pub.RTL else Key = K.Page_Down),
              Whole => Key in K.Page_Up | K.Page_Down, Defer => True);
            V.Scroll := 0;
            Changed;
         elsif E.Primary then
            case Key is
               when K.A =>
                  Reader.Clear_Selection (S.all);
                  S.Selection_End := Length (S.Doc.Visible);
                  S.Extending_Left := False;
               when K.Equal | K.Numpad_Add => Do_Action (Reader.Larger);
               when K.Minus | K.Numpad_Substract => Do_Action (Reader.Smaller);
               when K.Key_0 => Do_Action (Reader.Reset);
               when K.S =>
                  V.Preferences.Base_Size := S.Options.Base_Size;
                  V.Preferences.Publisher := S.Options.Publisher;
                  if Persistent then
                     V.Save_Failed := not Write_Preferences;
                  end if;
               when K.Right | K.Page_Down => Do_Action (Reader.Next_Chapter);
               when K.Left | K.Page_Up => Do_Action (Reader.Previous_Chapter);
               when others => null;
            end case;
         else
            case Key is
               when K.Right | K.Left => Do_Action (if (Key = K.Right) xor S.Pub.RTL then Reader.Next
                                                   else Reader.Previous);
               when K.Down | K.Page_Down | K.Space => Do_Action (Reader.Next);
               when K.Up | K.Page_Up => Do_Action (Reader.Previous);
               when K.Home => Do_Action (Reader.First);
               when K.Key_End => Do_Action (Reader.Last);
               when K.B => Do_Action (if E.Shift then Reader.Next_Mark else Reader.Bookmark);
               when K.P => Do_Action (Reader.Toggle_Styles);
               when others => null;
            end case;
         end if;
      end Handle;

      --  While a drag that began in the text is held past its top or bottom
      --  edge, turn the page back or on as a wheel step does: first after a
      --  short pause, then at a steady pace, so the selection runs on.
      procedure Edge_Scroll (Now : Ada.Calendar.Time) is
         X, Y : Glfw.Size;
         Start_Y, Pointer_Y : Float;
         Above, Below : Boolean;
      begin
         if Win = null or else not Win.Pressed or else Active = null or else V.Input /= Reading then
            Edge_Armed := False;
            return;
         end if;
         if Headless then
            X := Glfw.Size (V.Width);
            Y := Glfw.Size (V.Height);
         else
            Win.Get_Size (X, Y);
         end if;
         if X = 0 or else Y = 0 then
            Edge_Armed := False;
            return;
         end if;
         Start_Y := Win.Start_Y * Float (V.Height) / Float (Y);
         Pointer_Y := Win.Y * Float (V.Height) / Float (Y);
         Above := Pointer_Y < Float (Top (V));
         Below := Pointer_Y >= Float (Top (V) + Height (V));
         if Start_Y not in Float (Top (V)) .. Float (Top (V) + Height (V)) or else not (Above or else Below) then
            Edge_Armed := False;
         elsif not Edge_Armed then
            Edge_Armed := True;
            Edge_Due := Now + 0.3;
         elsif Now >= Edge_Due then
            Edge_Due := Now + 0.45;
            Enqueue (Win, (Key => (if Below then K.Down else K.Up), Click => True, Dragging => True,
                           First_Drag => not Win.Turned, X => Win.X, Y => Win.Y, Start_X => Win.Start_X,
                           Start_Y => Win.Start_Y, others => <>));
            Win.Turned := True;
         end if;
      end Edge_Scroll;

      --  The hand over a link, an element's or one a drawing draws, the
      --  arrow elsewhere: set only when it changes.
      Pointer_Over_Link : Boolean := False;
      --  The tool the pointer was last over, and since when: its tooltip
      --  shows once the pointer has rested there half a second, as Files'.
      Tip_Tool : Tool := Tool'First;
      Tip_Over : Boolean := False;
      Tip_Since : Ada.Calendar.Time := Ada.Calendar.Clock;
      Rest_Since : Ada.Calendar.Time := Ada.Calendar.Clock;

      --  What a window holds of its own; the rest (the loader, saving,
      --  speech, the settings and statistics) all windows share.
      type Window_State is record
         Tabs : Tab_Array := [others => null];
         V : View;
         Batch : GPU.Submission_Batch;
         Device : GPU.Vulkan_Renderer;
         Result : GPU.Vulkan_Status := GPU.Vulkan_Not_Initialized;
         Win : Window_Handle;
         Was_Focused : Boolean := True;
         Drag_Start : Reader.Drag_Origin;
         Drag_Tab : Natural := 0;
         Edge_Armed, Results_Announced : Boolean := False;
         Pace_Tab, Pace_Chapter, Pace_Page, Pace_Words : Natural := 0;
         Pace_Since : Ada.Calendar.Time := Ada.Calendar.Clock;
         Turns : Rendering.Turn_Watch := (Start => Ada.Calendar.Clock, others => <>);
         Swallow : Natural := 0;
         Edge_Due : Ada.Calendar.Time := Ada.Calendar.Clock;
         Closed : Closed_Tabs.Vector;
         Pointer_Over_Link : Boolean := False;
         Tip_Tool : Tool := Tool'First;
         Tip_Over : Boolean := False;
         Tip_Since, Rest_Since : Ada.Calendar.Time := Ada.Calendar.Clock;
         Number : Guikit.Accessibility.Window_Id := 1;
         Doomed : Boolean := False;
         Focused_At : Ada.Calendar.Time := Ada.Calendar.Clock;
         Applied : In_Force;
      end record;
      type State_Access is access Window_State;
      procedure Free_State is new Ada.Unchecked_Deallocation (Window_State, State_Access);
      package Window_Vectors is new Ada.Containers.Vectors (Positive, State_Access);
      --  One slot a window; the served one's is out of date while it is served.
      Slots : Window_Vectors.Vector := Window_Vectors.To_Vector (null, 1);

      procedure Keep (Into : in out State_Access) is
      begin
         if Into = null then
            Into := new Window_State;
         end if;
         Into.all := (Tabs => Tabs, V => V, Batch => Batch, Device => Device, Result => Result, Win => Win,
                      Was_Focused => Was_Focused, Drag_Start => Drag_Start, Drag_Tab => Drag_Tab,
                      Edge_Armed => Edge_Armed, Results_Announced => Results_Announced, Pace_Tab => Pace_Tab,
                      Pace_Chapter => Pace_Chapter, Pace_Page => Pace_Page, Pace_Words => Pace_Words,
                      Pace_Since => Pace_Since, Turns => Turns, Swallow => Swallow, Edge_Due => Edge_Due,
                      Closed => Closed, Pointer_Over_Link => Pointer_Over_Link, Tip_Tool => Tip_Tool,
                      Tip_Over => Tip_Over, Tip_Since => Tip_Since, Rest_Since => Rest_Since,
                      Number => Window_Number, Doomed => Doomed, Focused_At => Focused_At, Applied => Applied);
      end Keep;

      procedure Take (From : Window_State) is
         Preferences : constant Settings.Config := V.Preferences;
         Stats : constant Statistics.Log := V.Stats;
      begin
         Tabs := From.Tabs;
         V := From.V;
         V.Preferences := Preferences;
         V.Stats := Stats;
         Batch := From.Batch;
         Device := From.Device;
         Result := From.Result;
         Win := From.Win;
         Was_Focused := From.Was_Focused;
         Drag_Start := From.Drag_Start;
         Drag_Tab := From.Drag_Tab;
         Edge_Armed := From.Edge_Armed;
         Results_Announced := From.Results_Announced;
         Pace_Tab := From.Pace_Tab;
         Pace_Chapter := From.Pace_Chapter;
         Pace_Page := From.Pace_Page;
         Pace_Words := From.Pace_Words;
         Pace_Since := From.Pace_Since;
         Turns := From.Turns;
         Swallow := From.Swallow;
         Edge_Due := From.Edge_Due;
         Closed := From.Closed;
         Pointer_Over_Link := From.Pointer_Over_Link;
         Tip_Tool := From.Tip_Tool;
         Tip_Over := From.Tip_Over;
         Tip_Since := From.Tip_Since;
         Rest_Since := From.Rest_Since;
         Window_Number := From.Number;
         Doomed := From.Doomed;
         Focused_At := From.Focused_At;
         Applied := From.Applied;
      end Take;

      procedure Serve (Window : Positive) is
      begin
         if Window /= Served and then Window <= Slots.Last_Index then
            Keep (Slots (Served));
            Take (Slots (Window).all);
            Served := Window;
            Follow_Settings;
         end if;
      end Serve;

      function Window_Count return Positive is (Slots.Last_Index);

      function Window_Of (Number : Guikit.Accessibility.Window_Id) return Natural is
      begin
         for Window in 1 .. Slots.Last_Index loop
            if (if Window = Served then Window_Number else Slots (Window).Number) = Number then
               return Window;
            end if;
         end loop;
         return 0;
      end Window_Of;

      function Handle_Of (Window : Positive) return Window_Handle is
        (if Window = Served then Win else Slots (Window).Win);

      --  The window served opened on the screen, with its callbacks.
      procedure Open_Native is
      begin
         GPU.Configure_Window_Hints (Resizable => True, Visible => True);
         W.Init (Native, Glfw.Size (V.Width), Glfw.Size (V.Height), Text ("title"));
         W.Show (Native);
         Paths.Watch (Native, Win.Drops'Access, Tabs'Last + 1);
         AT_Session.Attach_Window (Window_Number, W.Native.Handle (Native));
         W.Enable_Callback (Native, W.Callbacks.Key);
         W.Enable_Callback (Native, W.Callbacks.Char);
         W.Enable_Callback (Native, W.Callbacks.Mouse_Position);
         W.Enable_Callback (Native, W.Callbacks.Mouse_Button);
         W.Enable_Callback (Native, W.Callbacks.Mouse_Scroll);
         W.Enable_Callback (Native, W.Callbacks.Mouse_Enter);
         W.Enable_Callback (Native, W.Callbacks.Refresh);
      end Open_Native;

      procedure Close_Native is
      begin
         AT_Session.Forget (Window_Number);
         GPU.Shutdown (Device);
         if Win /= null then
            if Started and then W.Initialized (Native) then
               Paths.Forget (Native);
               W.Destroy (Native);
            end if;
            Free_Window (Win);
         end if;
      end Close_Native;

      --  The window served gone, its tabs closed, another served instead.
      procedure Remove_Window is
         Gone : State_Access := Slots (Served);
      begin
         while Work /= null and then Work_Window = Window_Number loop
            Pump (Wait => True);
         end loop;
         --  Closed from the last, so the first opens again first.
         V.Current := V.Count;
         while V.Count > 0 loop
            Close;
         end loop;
         --  Its tabs, and those closed in it, can be opened again in the
         --  window used last, after its own (Files' Hand_Over_Tabs).
         declare
            Heir : Natural := 0;
         begin
            for Window in 1 .. Window_Count loop
               if Window /= Served
                 and then (Heir = 0 or else Slots (Window).Focused_At > Slots (Heir).Focused_At)
               then
                  Heir := Window;
               end if;
            end loop;
            if Heir /= 0 then
               for Gone of Closed loop
                  if Natural (Slots (Heir).Closed.Length) >= Most_Closed then
                     Slots (Heir).Closed.Delete_First;
                  end if;
                  Slots (Heir).Closed.Append (Closed_Tab'(Kept => Gone.Kept, Index => Positive'Last));
               end loop;
            end if;
         end;
         Close_Native;
         Free_State (Gone);
         Slots.Delete (Served);
         Served := Integer'Min (Served, Slots.Last_Index);
         Take (Slots (Served).all);
      end Remove_Window;

      --  A new window's state, with the look and settings of the one served,
      --  and its number.
      function New_Window_State return State_Access is
         Fresh : constant State_Access := new Window_State;
      begin
         Fresh.V.Width := V.Preferences.Width;
         Fresh.V.Height := V.Preferences.Height;
         Fresh.V.Scale := V.Scale;
         Fresh.V.Theme := V.Theme;
         Fresh.V.Display := V.Display;
         Fresh.V.Margin := V.Margin;
         Fresh.V.Column := V.Column;
         Fresh.V.Mirrored := V.Mirrored;
         Fresh.V.Preferences := V.Preferences;
         Fresh.V.Stats := V.Stats;
         Fresh.Win := new Window;
         Fresh.Number := Next_Number;
         Fresh.Focused_At := Ada.Calendar.Clock;
         Fresh.Applied := Applied;
         Next_Number := Next_Number + 1;
         return Fresh;
      end New_Window_State;

      procedure Tab_To_Window is
         Moving : constant Tab := Active;
         Back : constant Positive := Served;
         Fresh : State_Access := New_Window_State;
      begin
         if V.Count < 2 or else Moving = null then
            Free_State (Fresh);
            return;
         end if;
         while Work /= null loop
            Pump (Wait => True);
         end loop;
         if Aloud_Tab = Moving then
            Stop_Aloud;
         end if;
         --  Out of this window, the tabs after it moving up.
         for I in V.Current .. V.Count - 1 loop
            Tabs (I) := Tabs (I + 1);
         end loop;
         Tabs (V.Count) := null;
         V.Count := V.Count - 1;
         V.Current := Integer'Min (V.Current, V.Count);
         Drag_Tab := 0;
         V.Input := Reading;
         Win.Dirty := True;
         --  Into a new one, as large as this one is, as Files sizes it, the
         --  same look, given the focus.
         Fresh.Tabs (1) := Moving;
         Fresh.V.Count := 1;
         Fresh.V.Current := 1;
         if Started and then not Headless and then Win /= null then
            declare
               Wide, High : Glfw.Size := 0;
            begin
               Win.Get_Size (Wide, High);
               if Wide > 0 and then High > 0 then
                  Fresh.V.Width := Positive (Wide);
                  Fresh.V.Height := Positive (High);
               end if;
            end;
         end if;
         Slots.Append (Fresh);
         Serve (Slots.Last_Index);
         if Started then
            Open_Native;
            Glfw.Windows.Focusing.Request (Glfw.Windows.Window (Win.all)'Access);
         end if;
         Win.Dirty := True;
         Serve (Back);
      end Tab_To_Window;

      procedure Move_Into (Into : Positive; Place : Positive) is
         Moving : constant Tab := Active;
         Back : constant Positive := Served;
      begin
         if Moving = null or else Into = Served or else Into > Window_Count
           or else Slots (Into).V.Count >= Tabs'Last
         then
            return;
         end if;
         while Work /= null loop
            Pump (Wait => True);
         end loop;
         if Aloud_Tab = Moving then
            Stop_Aloud;
         end if;
         for I in V.Current .. V.Count - 1 loop
            Tabs (I) := Tabs (I + 1);
         end loop;
         Tabs (V.Count) := null;
         V.Count := V.Count - 1;
         V.Current := Integer'Min (V.Current, V.Count);
         Drag_Tab := 0;
         V.Input := Reading;
         Win.Dirty := True;
         --  Its last tab gone, a window goes with it.
         Doomed := Doomed or else V.Count = 0;
         Serve (Into);
         declare
            At_Place : constant Positive := Positive'Min (Place, V.Count + 1);
         begin
            for I in reverse At_Place .. V.Count loop
               Tabs (I + 1) := Tabs (I);
            end loop;
            Tabs (At_Place) := Moving;
            V.Count := V.Count + 1;
            V.Current := At_Place;
            V.Panel := False;
            V.Input := Reading;
         end;
         Focused_At := Ada.Calendar.Clock;
         Win.Dirty := True;
         if Started and then not Headless then
            Glfw.Windows.Focusing.Request (Glfw.Windows.Window (Win.all)'Access);
         end if;
         Serve (Back);
      end Move_Into;

      --  The window over a point outside the Source-th, in that window's
      --  coordinates, unmirrored; and the point in its own. Known: whether
      --  the system tells where windows are (Wayland does not: each is at
      --  0, 0), as Files' Window_Under.
      type Under_Point is record
         Window : Natural := 0;
         X, Y : Float := 0.0;
         Known : Boolean := False;
      end record;

      function Focused_Of (Window : Positive) return Ada.Calendar.Time is
        (if Window = Served then Focused_At else Slots (Window).Focused_At);

      --  The Window-th window's size and place on the screen; with no
      --  window system (the headless smoke), its frame's size and the place
      --  it was given.
      procedure Size_Of (Window : Positive; Wide, High : out Natural) is
         H : constant Window_Handle := Handle_Of (Window);
         X, Y : Glfw.Size := 0;
      begin
         if H /= null and then Started and then not Headless then
            H.Get_Size (X, Y);
            Wide := Natural (X);
            High := Natural (Y);
         else
            Wide := (if Window = Served then V.Width else Slots (Window).V.Width);
            High := (if Window = Served then V.Height else Slots (Window).V.Height);
         end if;
      end Size_Of;

      procedure Place_Of_Window (Window : Positive; X, Y : out Integer) is
         H : constant Window_Handle := Handle_Of (Window);
         At_X, At_Y : Glfw.Windows.Coordinate := 0;
      begin
         if H = null then
            X := 0;
            Y := 0;
         elsif Started and then not Headless then
            H.Get_Position (At_X, At_Y);
            X := Integer (At_X);
            Y := Integer (At_Y);
         else
            X := H.Left;
            Y := H.Top;
         end if;
      end Place_Of_Window;

      --  The pointer's place in the Window-th window, unmirrored.
      function Raw_X (Window : Positive) return Float is
         H : constant Window_Handle := Handle_Of (Window);
         Wide, High : Natural;
      begin
         if H = null then
            return 0.0;
         elsif not H.Mirrored then
            return H.X;
         end if;
         Size_Of (Window, Wide, High);
         return Float (Wide) - H.X;
      end Raw_X;

      function Window_Under (Source : Positive; X, Y : Float) return Under_Point is
         Result : Under_Point;
         From_X, From_Y, At_X, At_Y : Integer;
         Wide, High : Natural;
         Here_X, Here_Y : Float;
      begin
         Place_Of_Window (Source, From_X, From_Y);
         Result.Known := From_X /= 0 or else From_Y /= 0;
         for Window in 1 .. Window_Count loop
            if Window /= Source and then Handle_Of (Window) /= null then
               Place_Of_Window (Window, At_X, At_Y);
               Result.Known := Result.Known or else At_X /= 0 or else At_Y /= 0;
               Size_Of (Window, Wide, High);
               Here_X := X + Float (From_X - At_X);
               Here_Y := Y + Float (From_Y - At_Y);
               if Here_X >= 0.0 and then Here_Y >= 0.0 and then Here_X < Float (Wide) and then Here_Y < Float (High)
                 and then (Result.Window = 0 or else Focused_Of (Window) > Focused_Of (Result.Window))
               then
                  Result := (Window => Window, X => Here_X, Y => Here_Y, Known => Result.Known);
               end if;
            end if;
         end loop;
         return (if Result.Known then Result else (others => <>));
      end Window_Under;

      --  The window other than Source the pointer came into since Since, and
      --  where it is there.
      function Window_Entered (Source : Positive; Since : Ada.Calendar.Time) return Under_Point is
         Result : Under_Point;
      begin
         for Window in 1 .. Window_Count loop
            if Window /= Source and then Handle_Of (Window) /= null and then Handle_Of (Window).Inside
              and then Handle_Of (Window).Entered_At >= Since
            then
               Result := (Window => Window, X => Raw_X (Window), Y => Handle_Of (Window).Y, Known => False);
            end if;
         end loop;
         return Result;
      end Window_Entered;

      --  Where a tab let go at Over comes in, 0 for nowhere (Join_Place).
      function Join_At (Over : Under_Point) return Natural is
         Its : constant View := (if Over.Window = Served then V else Slots (Over.Window).V);
         Wide, High : Natural;
         X : Integer;
      begin
         if Over.Window = 0 or else Handle_Of (Over.Window) = null then
            return 0;
         end if;
         Size_Of (Over.Window, Wide, High);
         if Wide = 0 or else High = 0 then
            return 0;
         end if;
         X := Integer (Float'Floor (Over.X * Float (Its.Width) / Float (Wide)));
         if Handle_Of (Over.Window).Mirrored then
            X := Its.Width - 1 - X;
         end if;
         return Join_Place (Its, X, Integer (Float'Floor (Over.Y * Float (Its.Height) / Float (High))));
      end Join_At;

      --  The Window-th window's mark of where a tab would come in.
      procedure Set_Join (Window : Positive; Place : Natural) is
      begin
         if Window = Served then
            if V.Tab_Join /= Place then
               V.Tab_Join := Place;
               Win.Dirty := True;
            end if;
         elsif Slots (Window).V.Tab_Join /= Place then
            Slots (Window).V.Tab_Join := Place;
            if Slots (Window).Win /= null then
               Slots (Window).Win.Dirty := True;
            end if;
         end if;
      end Set_Join;

      --  Mark, in the window a tab is dragged over from another, where it
      --  would come in (Files' Mark_Join).
      procedure Mark_Join is
         Over : Under_Point;
         Wide, High : Natural;
      begin
         for Window in 1 .. Window_Count loop
            declare
               H : constant Window_Handle := Handle_Of (Window);
               Dragged : constant Natural := (if Window = Served then V.Tab_Drag else Slots (Window).V.Tab_Drag);
            begin
               if Over.Window = 0 and then Dragged /= 0 and then H /= null and then H.Pressed and then H.Turned then
                  Size_Of (Window, Wide, High);
                  if Raw_X (Window) < 0.0 or else H.Y < 0.0 or else Raw_X (Window) >= Float (Wide)
                    or else H.Y >= Float (High)
                  then
                     Over := Window_Under (Window, Raw_X (Window), H.Y);
                  end if;
               end if;
            end;
         end loop;
         for Window in 1 .. Window_Count loop
            Set_Join (Window, (if Window = Over.Window then Join_At (Over) else 0));
         end loop;
      end Mark_Join;

      --  Take the tab let go off its bar out of the window served: into the
      --  window it was let go over, at the tab bar or toolbar, else into one
      --  of its own; the only tab, let go anywhere else, stays (Files'
      --  Detach). Where the system does not tell where windows are, the
      --  window the pointer comes into within 250 ms is the one.
      procedure Detach is
         Off : constant Tab_Let_Go := Tab_Off;
         Over : Under_Point;
         Into, Place : Natural := 0;
      begin
         if Off.Tab > V.Count then
            Tab_Off := (others => <>);
            return;
         end if;
         if Off.Outside then
            Over := Window_Under (Served, Off.X, Off.Y);
            if not Over.Known then
               Over := Window_Entered (Served, Off.At_Time);
               if Over.Window = 0 and then not Headless and then Ada.Calendar.Clock < Off.At_Time + 0.25 then
                  --  Asked again on the next pass.
                  return;
               end if;
            end if;
         end if;
         Tab_Off := (others => <>);
         if Over.Window /= 0 then
            Place := Join_At (Over);
            if Place /= 0 then
               Into := Over.Window;
            end if;
         end if;
         if V.Count < 2 and then Into = 0 then
            return;
         end if;
         V.Current := Off.Tab;
         if Into /= 0 then
            Move_Into (Into, Place);
         else
            Tab_To_Window;
         end if;
      end Detach;

      procedure Keep_Session is
         Kept : Sessions.Window_Vectors.Vector;
         Back : constant Positive := Served;

         function Full (Path : Unbounded_String) return Unbounded_String is
         begin
            return To_Unbounded_String (Ada.Directories.Full_Name (To_String (Path)));
         exception
            when others =>
               return Path;
         end Full;
      begin
         for Window in 1 .. Window_Count loop
            Serve (Window);
            declare
               One : Sessions.Saved_Window;
            begin
               for I in 1 .. V.Count loop
                  if Tabs (I) /= null and then Length (Tabs (I).Path) > 0 then
                     declare
                        Kept : Sessions.Kept_Tab := Kept_Of (Tabs (I));
                     begin
                        Kept.Path := Full (Kept.Path);
                        One.Tabs.Append (Kept);
                     end;
                     if I = V.Current then
                        One.Active := Positive (One.Tabs.Length);
                     end if;
                  end if;
               end loop;
               for Gone of Closed loop
                  declare
                     Kept : Sessions.Kept_Tab := Gone.Kept;
                  begin
                     Kept.Path := Full (Kept.Path);
                     One.Closed.Append (Sessions.Closed_Book'(Tab => Kept, Place => Gone.Index));
                  end;
               end loop;
               if not One.Tabs.Is_Empty then
                  Kept.Append (One);
               end if;
            end;
         end loop;
         Serve (Back);
         Sessions.Save (Files.Folder (Store), Kept);
      end Keep_Session;

      --  The windows a session kept opened again: the first in the window
      --  served, the others in windows of their own, opened on the screen
      --  once Books has its first.
      procedure Open_Session (Kept : Sessions.Window_Vectors.Vector) is
         Back : constant Positive := Served;
      begin
         for Index in Kept.First_Index .. Kept.Last_Index loop
            if Index > Kept.First_Index then
               Slots.Append (New_Window_State);
               Serve (Slots.Last_Index);
            end if;
            for Each of Kept (Index).Tabs loop
               Open_As (Each);
            end loop;
            if Kept (Index).Active in 1 .. V.Count then
               V.Current := Kept (Index).Active;
            end if;
            Closed.Clear;
            for Gone of Kept (Index).Closed loop
               Closed.Append (Closed_Tab'(Kept => Gone.Tab, Index => Gone.Place));
            end loop;
         end loop;
         Serve (Back);
      end Open_Session;

      --  A dragged tab held over a scroll button scrolls the bar a tab at a
      --  time (Files' Update_Tab_Drag).
      procedure Drag_Scroll is
         Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
         Part : Tab_Part := No_Part;
         Wide, High : Natural;
      begin
         if V.Tab_Drag /= 0 and then Win /= null and then Win.Pressed then
            Size_Of (Served, Wide, High);
            if Wide > 0 and then High > 0 then
               declare
                  X : Integer := Integer (Float'Floor (Raw_X (Served) * Float (V.Width) / Float (Wide)));
                  Y : constant Integer := Integer (Float'Floor (Win.Y * Float (V.Height) / Float (High)));
               begin
                  if Win.Mirrored then
                     X := V.Width - 1 - X;
                  end if;
                  Part := Tab_Hit_At (V, X, Y).Part;
               end;
            end if;
         end if;
         if Part not in Earlier_Tabs | Later_Tabs then
            Drag_Scroll_Holding := False;
         elsif not Drag_Scroll_Holding then
            Drag_Scroll_Holding := True;
            Drag_Scroll_At := Now + 0.35;
         elsif Now >= Drag_Scroll_At then
            Drag_Scroll_At := Now + 0.2;
            declare
               Strip : constant Tab_Strip := Strip_Of (V);
            begin
               V.First_Tab :=
                 (if Part = Earlier_Tabs then Positive'Max (1, Strip.First - 1)
                  else Positive'Min (Positive'Max (1, Strip.Count - Strip.Shown + 1), Strip.First + 1));
            end;
            Win.Dirty := True;
         end if;
      end Drag_Scroll;
      procedure Update_Pointer is
         X, Y : Glfw.Size;
         Over : Boolean := False;
      begin
         if Headless or else Win = null then
            return;
         end if;
         Win.Get_Size (X, Y);
         if X > 0 and then Y > 0 then
            declare
               Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
               HX : constant Integer := Integer (Float'Floor (Win.X * Float (V.Width) / Float (X)));
               HY : constant Integer := Integer (Float'Floor (Win.Y * Float (V.Height) / Float (Y)));
               Under : Tool;
               Now_Over : Boolean;
               Was : constant Boolean := Hovered (V, Under);
               Was_Tool : constant Tool := Under;
               Was_Down : constant Boolean := V.Pointer_Down;
               Was_Tip : constant Boolean := V.Show_Tip;
               Was_X : constant Integer := V.Hover_X;
               Was_Y : constant Integer := V.Hover_Y;
               Was_Rested : constant Boolean := V.Rested;
               Was_Zoom : constant Boolean := Zoom_At (V, Active, V.Hover_X, V.Hover_Y);
               Full : constant Boolean := W.Full_Screen.Is_Full_Screen (Native);
            begin
               V.Hover_X := (if Win.Inside and then HX in 0 .. V.Width - 1 and then HY in 0 .. V.Height - 1 then HX
                             else -1);
               V.Hover_Y := (if V.Hover_X >= 0 then HY else -1);
               V.Pointer_Down := Win.Pressed;
               Now_Over := Hovered (V, Under);
               if Now_Over /= Tip_Over or else (Now_Over and then Under /= Tip_Tool) or else V.Pointer_Down then
                  Tip_Over := Now_Over;
                  Tip_Tool := Under;
                  Tip_Since := Now;
               end if;
               V.Show_Tip := Now_Over and then not V.Pointer_Down and then Now - Tip_Since >= 0.5;
               if Was_X /= V.Hover_X or else Was_Y /= V.Hover_Y or else V.Pointer_Down then
                  Rest_Since := Now;
               end if;
               V.Rested := Now - Rest_Since >= 0.5;
               if Was /= Now_Over or else (Now_Over and then Was_Tool /= Under) or else Was_Down /= V.Pointer_Down
                 or else Was_Tip /= V.Show_Tip or else Full /= V.Full_Screen
                 or else (V.Input in Commands | Settings_Form | Context_Menu
                          and then (Was_X /= V.Hover_X or else Was_Y /= V.Hover_Y or else Was_Rested /= V.Rested))
                 or else Was_Zoom /= Zoom_At (V, Active, V.Hover_X, V.Hover_Y)
                 or else Search_Chip_At (V, Was_X, Was_Y) /= Search_Chip_At (V, V.Hover_X, V.Hover_Y)
                 or else Tab_Hit_At (V, Was_X, Was_Y) /= Tab_Hit_At (V, V.Hover_X, V.Hover_Y)
                 or else (Tab_Hit_At (V, V.Hover_X, V.Hover_Y).Part /= No_Part and then Was_Rested /= V.Rested)
                 or else (Search_Chip_At (V, V.Hover_X, V.Hover_Y) > 0 and then Was_Rested /= V.Rested)
               then
                  V.Full_Screen := Full;
                  Win.Dirty := True;
               end if;
            end;
         end if;
         if X > 0 and then Y > 0 and then Active /= null and then not Active.Loading and then Active.Status = OK
           and then V.Input = Reading and then not Win.Pressed
         then
            declare
               BX : Float := Win.X * Float (V.Width) / Float (X);
               BY : Float := Win.Y * Float (V.Height) / Float (Y);
               On : Positive;
            begin
               if not (V.Panel and then BX < Float (Sidebar (V))) and then BY >= Float (Top (V))
                 and then BY < Float (Top (V) + Height (V))
               then
                  Locate (V, Active.all, BX, BY, On);
                  Over := Reader.Link_At (Active.all, BX, BY, On);
               end if;
            end;
         end if;
         if Over /= Pointer_Over_Link then
            Pointer_Over_Link := Over;
            Glfw.Windows.Cursor_Shape.Set
              (Native, (if Over then Glfw.Windows.Cursor_Shape.Hand else Glfw.Windows.Cursor_Shape.Arrow));
         end if;
      end Update_Pointer;

      --  A move to another chapter that an event staged runs on the loader, so the window stays live.
      procedure Dispatch (E : Event) is
      begin
         Yield_Count;
         Handle (E);
         if Active /= null and then Active.Queued then
            Active.Queued := False;
            Queue_Operation (Reader.Leap);
         end if;
      end Dispatch;

      procedure Answer_Text (Text_Item : A11y.Hosts.Text_Request);
      procedure Service_Accessibility is
         Window_ID : Guikit.Accessibility.Window_Id;
         Item : A11y.Hosts.Request;
         Text_Item : A11y.Hosts.Text_Request;
      begin
         AT_Session.Service;
         --  The window with the focus is the one the screen reader is in.
         for Window in 1 .. Window_Count loop
            if Handle_Of (Window) /= null and then not Headless and then Handle_Of (Window).Focused then
               AT_Session.Set_Active (if Window = Served then Window_Number else Slots (Window).Number);
            end if;
         end loop;
         while AT_Session.Next_Request (Window_ID, Item) loop
            if Item.Kind = A11y.Hosts.Activate_Request and then Window_Of (Window_ID) > 0 then
               declare
                  X : constant Float := Float (Guikit.Accessibility.Centre_X (Item));
                  Y : constant Float := Float (Guikit.Accessibility.Centre_Y (Item));
               begin
                  Enqueue (Handle_Of (Window_Of (Window_ID)), (Click => True, Framebuffer => True, X => X,
                                                               Start_X => X, Y => Y, Start_Y => Y, others => <>));
               end;
            end if;
         end loop;
         while AT_Session.Next_Text_Request (Window_ID, Text_Item) loop
            if Window_Of (Window_ID) /= Served and then Window_Of (Window_ID) > 0 then
               --  Answered in the window asked about.
               declare
                  Back : constant Positive := Served;
               begin
                  Serve (Window_Of (Window_ID));
                  Answer_Text (Text_Item);
                  Serve (Back);
               end;
            elsif Window_Of (Window_ID) > 0 then
               Answer_Text (Text_Item);
            end if;
         end loop;
      end Service_Accessibility;

      procedure Answer_Text (Text_Item : A11y.Hosts.Text_Request) is
      begin
            if Active /= null and then not Active.Loading
              and then Text_Item.Node in V.Access_Spans.First_Index .. V.Access_Spans.Last_Index
              and then V.Access_Spans (Text_Item.Node).Limit > V.Access_Spans (Text_Item.Node).First
            then
               --  A screen reader selects in a paragraph's text, counted in
               --  its characters: the selection is that run of the chapter,
               --  and its caret Books' reading caret.
               declare
                  Span : constant Books.Documents.Text_Span := V.Access_Spans (Text_Item.Node);
               begin
                  if A11y.Hosts."=" (Text_Item.Kind, A11y.Hosts.Set_Caret_Request) then
                     Reader.Set_Caret (Active.all, Rendering.Byte_At (Active.Doc.Visible, Span, Text_Item.First));
                  else
                     Reader.Select_Bytes
                       (Active.all,
                        Rendering.Byte_At (Active.Doc.Visible, Span, Text_Item.First),
                        Rendering.Byte_At (Active.Doc.Visible, Span, Text_Item.Last));
                  end if;
                  Win.Dirty := True;
               end;
            end if;
      end Answer_Text;

      --  Exercise the real event translation and command paths without a native handle.
      function Exercise return Boolean is
         Original : constant Tab := Active;
         Initial_Size : constant Positive := Original.Options.Base_Size;
         procedure Press (Key : K.Key; Primary, Shift, Alt : Boolean := False) is
         begin
            Key_Changed (Win, Key, 0, K.Press, (Shift, Primary, Alt, Primary));
         end Press;
         procedure Click (X, Y : Float; Start : Float := -1.0; Count : Positive := 1) is
         begin
            Enqueue (Win, (Click => True, X => X, Start_X => (if Start < 0.0 then X else Start),
                           Y => Y, Start_Y => Y, Framebuffer => True, Clicks => Count, others => <>));
         end Click;
         --  A step that went wrong, named by its line for the log.
         function Failed (Line : Positive) return Boolean is
         begin
            Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "smoke step failed at books-desktop.adb:"
                                  & Ada.Strings.Fixed.Trim (Line'Image, Ada.Strings.Left));
            return False;
         end Failed;
         procedure Drain is
         begin
            for I in 1 .. Win.Count loop
               Dispatch (Win.Input (I));
            end loop;
            Win.Count := 0;
            while Work /= null loop
               Pump (Wait => True);
            end loop;
            Reflow_If_Needed;
            while Work /= null loop
               Pump (Wait => True);
            end loop;
            Render;
         end Drain;
         --  Move the settings panel's focus down to the field Key.
         procedure Focus (Key : String) is
         begin
            Drain;
            for Step in 1 .. 12 loop
               exit when Guikit.Settings_Panel.Focused_Key (V.Form) = Key;
               Press (K.Down);
               Drain;
            end loop;
         end Focus;
      begin
         Win := new Window;
         --  As the chooser names folders (macOS's temporary folder ends with
         --  a separator).
         Scratch := To_Unbounded_String
           (Ada.Directories.Full_Name (Hostkit.Fs.Create_Temporary_Directory ("books-check")));
         Persistent := Files.Acquire (Store, To_String (Scratch));
         if not Persistent then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Settings.Remember (V.Preferences, To_String (Original.Path));
         V.Input := Confirm_Web;
         V.Buffer := To_Unbounded_String ("https://example.org");
         V.Web_Shown := False;
         Press (K.Enter, True);
         Drain;
         Press (K.Enter);
         Character_Entered (Win, 'x');
         Drain;
         if V.Input /= Confirm_Web or else V.Buffer /= "https://example.org" then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Drain;
         if V.Input /= Reading then
            return Failed (GNAT.Source_Info.Line);
         end if;
         if Original.Pub.Spine.Last_Index = 1 then
            Press (K.G, True);
            Drain;
            if V.Input /= Page_Number then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Character_Entered (Win, 'x');
            Character_Entered (Win, '0');
            Press (K.Enter);
            Drain;
            if not V.Miss then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Backspace);
            Character_Entered (Win, '1');
            Press (K.Enter);
            Drain;
            Press (K.G, True);
            Press (K.Escape);
            Drain;
         end if;
         --  The command palette: Alt+3 gives the command highlighted a
         --  shortcut, which runs it from the page; typing finds a command.
         Press (K.F1);
         Press (K.Down);
         Press (K.Key_3, Alt => True);
         Character_Entered (Win, '3');
         Drain;
         if V.Input /= Commands or else Guikit.Command_Palette.Query (V.Palette) /= "" then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Press (K.Key_3, Alt => True);
         Drain;
         if V.Input /= Recents then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Press (K.P, True);
         for C of String'("recent_b") loop
            Character_Entered (Win, Wide_Wide_Character'Val (Character'Pos (C)));
         end loop;
         Press (K.Backspace);
         Character_Entered (Win, 'b');
         Drain;
         if Guikit.Command_Palette.Query (V.Palette) /= "recent_b" or else Settings."/=" (Palette_Choice (V),
                                                                                          Settings.Recent_Books)
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Enter);
         Drain;
         if V.Input /= Recents then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Press (K.F1);
         Press (K.Down);
         Press (K.Backspace, Alt => True);
         Press (K.Key_End);
         Press (K.Up);
         Press (K.Up);
         Drain;
         Press (K.Enter);
         Press (K.L, True);
         Drain;
         if V.Preferences.Locale /= German then
            return Failed (GNAT.Source_Info.Line);
         end if;
         --  A video on the page: V plays it in place, its pictures drawn
         --  over its still; V again pauses it, and Esc stops it.
         if Reader.First_Video (Active.all) /= 0 then
            declare
               Node : constant Positive := Reader.First_Video (Active.all);
               Until_Time : constant Ada.Calendar.Time := Ada.Calendar.Clock + 10.0;
            begin
               Press (K.V);
               Drain;
               while V.Video_Width = 0 and then Movie_Tab /= null and then Ada.Calendar.Clock < Until_Time loop
                  Pump;
                  Follow_Video;
                  delay 0.01;
               end loop;
               if V.Video_Width = 0 or else Movie_Tab /= Active or else V.Video_Node /= Node or else V.Video_Paused
                 or else not Movie_Live or else Length (Movie_File) = 0
                 or else not Ada.Directories.Exists (To_String (Movie_File))
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               --  C: its subtitles off and on, where it has none, nothing.
               Press (K.C);
               Press (K.C);
               Drain;
               Render;
               Press (K.V);
               Drain;
               while not V.Video_Paused and then Ada.Calendar.Clock < Until_Time loop
                  Follow_Video;
                  delay 0.01;
               end loop;
               if not V.Video_Paused then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Render;
               declare
                  Copy : constant String := To_String (Movie_File);
               begin
                  Press (K.Escape);
                  Drain;
                  Follow_Video;
                  if Movie_Tab /= null or else V.Video_Node /= 0 or else Ada.Directories.Exists (Copy) then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
               end;
            end;
            --  The video with subtitles ("t"): its track shown, C off and on;
            --  a click on the middle of its seek bar goes half way; one on
            --  its button pauses it. Then the sound ("a"), with its length.
            declare
               S : constant Tab := Active;
               Subtitled : constant Natural := Documents.Anchor (S.Doc, "t");
               Sound : constant Natural := Documents.Anchor (S.Doc, "a");
               Until_Time : constant Ada.Calendar.Time := Ada.Calendar.Clock + 10.0;
               BX, BY, BW, BH : Float;
               Found : Boolean;
            begin
               if Subtitled /= 0 and then S.Doc.Videos.Contains (Subtitled) then
                  Play_Video (S, Subtitled);
                  while (Movie_Waiting or else V.Video_Width = 0) and then Movie_Tab /= null
                    and then Ada.Calendar.Clock < Until_Time
                  loop
                     Pump;
                     Follow_Video;
                     delay 0.01;
                  end loop;
                  if Movie_Tab /= S or else not Movie_Has_Script or else V.Video_Width = 0 then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
                  Press (K.C);
                  Drain;
                  Follow_Video;
                  Press (K.C);
                  Drain;
                  Movie_Serial := 0;
                  Follow_Video;
                  Render;
                  Reader.Box_Of (S.all, Subtitled, BX, BY, BW, BH, Found, S.Page);
                  if not Found then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
                  declare
                     Parts : constant Rendering.Control_Parts := Rendering.Controls_Of (V, BX, BY, BW, BH, False);
                  begin
                     if Movie_Duration > 0 then
                        Click_Video (S, Subtitled, Parts.Bar_X + Parts.Bar_Width / 2.0, Parts.Top + 1.0, S.Page);
                     end if;
                     Click_Video (S, Subtitled, BX + Parts.Button + 1.0, Parts.Top + 1.0, S.Page);
                     Click_Video (S, Subtitled, BX + 1.0, Parts.Top + 1.0, S.Page);
                  end;
                  while not V.Video_Paused and then Ada.Calendar.Clock < Until_Time loop
                     Follow_Video;
                     delay 0.01;
                  end loop;
                  if not V.Video_Paused then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
                  --  D: its descriptions spoken, and not (never while headless).
                  Press (K.D);
                  Drain;
                  if not Describe_On or else Videolib.Subtitles.Length (Movie_Description_Cues) = 0
                    or else V.Video_Marks.Is_Empty
                  then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
                  Describe_Now (S);
                  Press (K.D);
                  Drain;
                  Click_Video (S, Subtitled, BX + 1.0, BY + 1.0, S.Page);
                  Stop_Video;
               end if;
               --  The chapter's background sound: heard, with no picture.
               if S.Doc.Background_Node /= 0 then
                  Play_Video (S, S.Doc.Background_Node);
                  while Movie_Waiting and then Movie_Tab /= null and then Ada.Calendar.Clock < Until_Time loop
                     Pump;
                     Follow_Video;
                     delay 0.01;
                  end loop;
                  Follow_Video;
                  --  Without a sound output (a build machine) it cannot be
                  --  heard, and nothing is left playing.
                  if (if Audiolib.Playback.Output_Available then Movie_Tab /= S or else not Movie_Hidden
                      else Movie_Tab /= null and then not Movie_Hidden)
                  then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
                  Stop_Video;
               end if;
               if Sound /= 0 and then S.Doc.Videos.Contains (Sound) then
                  Play_Video (S, Sound);
                  while Movie_Waiting and then Movie_Tab /= null and then Ada.Calendar.Clock < Until_Time loop
                     Pump;
                     Follow_Video;
                     delay 0.01;
                  end loop;
                  Follow_Video;
                  Render;
                  if Movie_Tab = S then
                     Seek_Movie (100);
                     Toggle_Movie;
                     Toggle_Movie;
                     Follow_Video;
                     if Movie_Position > 60_000 then
                        return Failed (GNAT.Source_Info.Line);
                     end if;
                  end if;
                  Stop_Video;
               end if;
            end;
         end if;
         --  The picture viewer: Z opens the page's first picture, + zooms,
         --  a drag moves it, 0 fits it again and Esc closes it; with no
         --  picture on the page, Z does nothing.
         Press (K.Z);
         Drain;
         if Reader.First_Picture (Active.all) = 0 then
            if V.Input /= Reading then
               return Failed (GNAT.Source_Info.Line);
            end if;
         else
            if V.Input /= Viewing or else not Reader.Viewing (Active.all)
              or else not GPU."=" (Batch.Images, GPU.Image_Ready)
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Character_Entered (Win, '+');
            Drain;
            Enqueue (Win, (Click => True, Dragging => True, X => 0.0, Start_X => 400.0, Y => 0.0, Start_Y => 300.0,
                           Framebuffer => True, others => <>));
            Drain;
            --  Zoomed past the window one way at least, it moves that way.
            if V.Zoom <= 1.0 or else (V.Pan_X >= 0.0 and then V.Pan_Y >= 0.0) or else V.Input /= Viewing then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Character_Entered (Win, '0');
            Drain;
            if V.Zoom /= 1.0 or else V.Pan_X /= 0.0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  = zooms as + does, - back; the wheel zooms; the arrows move it.
            Character_Entered (Win, '=');
            Character_Entered (Win, '=');
            Character_Entered (Win, '-');
            Drain;
            if abs (V.Zoom - 1.25) > 0.001 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Enqueue (Win, (Wheel => 1.0, others => <>));
            Drain;
            if abs (V.Zoom - 1.5625) > 0.001 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            declare
               X : constant Float := V.Pan_X;
               Y : constant Float := V.Pan_Y;
            begin
               Press (K.Left);
               Drain;
               if V.Pan_X <= X then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Press (K.Right);
               Press (K.Up);
               Press (K.Down);
               Drain;
               if abs (V.Pan_X - X) > 0.01 or else abs (V.Pan_Y - Y) > 0.01 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end;
            Press (K.Escape);
            Drain;
            if V.Input /= Reading or else Reader.Viewing (Active.all) then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  Opened by a click on it, and closed by another.
            Press (K.Z);
            Drain;
            Enqueue (Win, (Click => True, X => 5.0, Start_X => 5.0, Y => 5.0, Start_Y => 5.0, Framebuffer => True,
                           others => <>));
            Drain;
            if V.Input /= Reading or else Reader.Viewing (Active.all) then
               return Failed (GNAT.Source_Info.Line);
            end if;
         end if;
         --  Reading aloud, the speech program stood in for so nothing is
         --  heard (Windows' voice is in process, so not there): with true,
         --  each sentence is spoken at once and the next follows; R again
         --  stops it; with false, it stops and says no speech service
         --  answered.
         --  A narrated chapter is read in its own narration instead: from
         --  clip to clip, each element highlighted, until R stops it; where
         --  there is no sound output to play it on it stops at once, saying
         --  so, and where the system has none at all the voice reads it.
         if Reader.Narration_Path (Active.all) /= "" then
            Hostkit.Speech.Use_Program ("true");
            Reader.Clear_Selection (Active.all);
            Press (K.R);
            Drain;
            if not Narrating then
               if Audiolib.Playback.Output_Available and then (Aloud or else Active.Notice /= No_Sound) then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            else
               for Tries in 1 .. 500 loop
                  exit when Active.Narrated >= 3 or else not Aloud;
                  delay 0.01;
                  Drain;
               end loop;
               --  E, in nothing to escape, goes on as it was.
               if Aloud then
                  declare
                     Before : constant Natural := Active.Narrated;
                  begin
                     Press (K.E);
                     Drain;
                     if not Narrating or else Active.Narrated < Before then
                        return Failed (GNAT.Source_Info.Line);
                     end if;
                  end;
               end if;
               if Aloud and then (Active.Narrated < 3 or else Active.Spoken_End = 0) then
                  return Failed (GNAT.Source_Info.Line);
               elsif not Aloud and then Active.Notice /= No_Sound then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end if;
            if Aloud then
               Press (K.R);
               Drain;
            end if;
            if Aloud or else Narrating or else Active.Spoken_End /= 0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Active.Notice := OK;
            Hostkit.Speech.Use_Program ("");
         elsif Hostkit.Host.Current /= Hostkit.Host.Windows then
            declare
               Started : Natural;
            begin
               Hostkit.Speech.Use_Program ("true");
               Reader.Clear_Selection (Active.all);
               Press (K.R);
               Drain;
               if not Aloud or else Active.Spoken_End = 0 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Started := Active.Spoken_End;
               for Tries in 1 .. 200 loop
                  exit when Active.Spoken > Started or else not Aloud;
                  delay 0.01;
                  Drain;
               end loop;
               if Active.Spoken <= Started and then Aloud then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               if Aloud then
                  Press (K.R);
               end if;
               Drain;
               if Aloud or else Active.Spoken_End /= 0 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Hostkit.Speech.Use_Program ("false");
               Press (K.R);
               Drain;
               for Tries in 1 .. 200 loop
                  exit when not Aloud;
                  delay 0.01;
                  Drain;
               end loop;
               if Aloud or else Active.Notice /= No_Speech then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Active.Notice := OK;
               Hostkit.Speech.Use_Program ("");
            end;
         end if;
         --  Looking a word up: with nothing selected, K says to select one;
         --  with a word selected, the dictionaries (none here) are asked
         --  away from the window; a key closes the box.
         Lookups.Use_Folders (Dictionaries.Folder_Lists.Empty_Vector);
         Reader.Clear_Selection (Active.all);
         Press (K.K);
         Drain;
         if V.Lookup.Status /= Lookups.Missing_Local or else V.Lookup.Text /= Text ("lookup.select") then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Drain;
         Reader.Select_Bytes (Active.all, 1, 4);
         Press (K.K);
         Drain;
         if Reader.Selected_Text (Active.all) /= "" and then V.Lookup.Status /= Lookups.Looking then
            return Failed (GNAT.Source_Info.Line);
         end if;
         for Tries in 1 .. 1_000 loop
            exit when not Lookups.Busy and then V.Lookup.Status /= Lookups.Looking;
            delay 0.01;
            Take_Lookup;
         end loop;
         Drain;
         if Reader.Selected_Text (Active.all) /= ""
           and then (V.Lookup.Status /= Lookups.Missing_Local or else Length (V.Lookup.Word) = 0)
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Drain;
         if V.Lookup.Status /= Lookups.Idle then
            return Failed (GNAT.Source_Info.Line);
         end if;
         --  The word looked up kept, with its book and place: the words panel
         --  (W) lists it, Ctrl+E writes the words for Anki, and Ctrl+Alt+K
         --  saves the selected passage as a picture.
         if Reader.Selected_Text (Active.all) /= "" then
            if V.Vocab.Words.Is_Empty or else Length (V.Vocab.Words.Last_Element.Spot) = 0
              or else V.Vocab.Words.Last_Element.Path /= Active.Path
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.W);
            Drain;
            if not V.Panel or else not V.Words or else V.Notes or else V.Info then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.E, True);
            Drain;
            if V.Input /= Save_Words then
               return Failed (GNAT.Source_Info.Line);
            end if;
            V.Buffer := Scratch & "/words.tsv";
            Press (K.Enter);
            Drain;
            if V.Input /= Reading or else Active.Notice /= OK
              or else Hostkit.Fs.Entry_Is_Absent (To_String (Scratch) & "/words.tsv")
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  Enter: the word's book shown where it was looked up.
            Press (K.Enter);
            Drain;
            if V.Panel then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.K, True, Alt => True);
            Drain;
            if V.Input /= Save_Card or else V.Card_Text = "" then
               return Failed (GNAT.Source_Info.Line);
            end if;
            V.Buffer := Scratch & "/card.png";
            Press (K.Enter);
            Drain;
            if V.Input /= Reading or else Active.Notice /= OK
              or else Hostkit.Fs.Entry_Is_Absent (To_String (Scratch) & "/card.png")
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  Again: asked first whether to replace it.
            Press (K.K, True, Alt => True);
            Drain;
            V.Buffer := Scratch & "/card.png";
            Press (K.Enter);
            Drain;
            if V.Input /= Confirm_Replace or else V.Replacing /= Save_Card then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Enter);
            Drain;
            if V.Input /= Reading or else Active.Notice /= OK then
               return Failed (GNAT.Source_Info.Line);
            end if;
         end if;
         Reader.Clear_Selection (Active.all);
         --  The settings panel: line spacing a step past 100 %, hyphenation
         --  on, the sepia appearance in its own section, each back as it was,
         --  and the panel closed by Escape and by a click outside it.
         Press (K.Y);
         Drain;
         if V.Input /= Settings_Form then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Focus ("SPACING");
         Press (K.Right);
         Press (K.Right);
         Drain;
         if V.Preferences.Spacing /= 110 or else Active.Options.Spacing /= 110 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Left);
         Press (K.Left);
         Focus ("HYPHENATE");
         --  Hyphenation on, restyling the book, then as the book has it.
         Press (K.Right);
         Drain;
         if Styles."/=" (V.Preferences.Hyphenate, Styles.Hyphenation_On)
           or else Styles."/=" (Active.Options.Hyphenate, Styles.Hyphenation_On)
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Left);
         Press (K.Tab, Primary => True);
         Focus ("LOOK");
         Press (K.Right);
         Press (K.Right);
         Drain;
         if Settings."/=" (V.Preferences.Look, Settings.Sepia_Look)
           or else Styles."/=" (Active.Options.Hyphenate, Styles.Book_Hyphenation)
           or else Guikit.Draw."/=" (V.Theme, Guikit.Draw.Theme_Light)
           or else Guikit.Draw."/=" (Guikit.Draw.Color_For (Guikit.Draw.Main_Color, V.Theme),
                                     Looks.Sepia (Guikit.Draw.Main_Color))
           or else Active.Options.Spacing /= Styles.Book_Line_Spacing
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Left);
         Press (K.Left);
         Press (K.Escape);
         Drain;
         if V.Input /= Reading or else Settings."/=" (V.Preferences.Look, Settings.System_Look) then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Comma, Primary => True);
         Click (2.0, Float (V.Height - 2));
         Drain;
         if V.Input /= Reading then
            return Failed (GNAT.Source_Info.Line);
         end if;
         --  The print panel, as Files' print dialog: Ctrl+Shift+P opens it,
         --  Right steps what is printed to this page, Enter prints it. The
         --  printers' lister and the spooler are a program that takes any
         --  job, so nothing reaches a real printer.
         Printing.Lister := To_Unbounded_String ("true");
         Printing.Spooler := To_Unbounded_String ("true");
         Press (K.P, Primary => True, Shift => True);
         Drain;
         if V.Input /= Print_Setup then
            return Failed (GNAT.Source_Info.Line);
         end if;
         for Step in 1 .. 12 loop
            exit when Guikit.Settings_Panel.Focused_Key (V.Print_Form) = "PAGES";
            Press (K.Down);
            Drain;
         end loop;
         Press (K.Right);
         Drain;
         if Printing."/=" (V.Print_Choice.Pages, Printing.This_Page) then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Enter);
         Drain;
         --  Printed with or without a Vulkan device: where none can be made
         --  without a window, the pages are painted on the CPU.
         if V.Input /= Reading or else not Printing_Now then
            return Failed (GNAT.Source_Info.Line);
         end if;
         for Step in 1 .. 4 loop
            exit when not Printing_Now;
            Print_Step;
         end loop;
         if Printing_Now or else not V.Print_Sent or else Active.Notice /= OK then
            return Failed (GNAT.Source_Info.Line);
         end if;
         --  The panel's buttons answer the keyboard: Down to the row of
         --  Print and Cancel, Right to Cancel, Enter presses it, closing
         --  the panel and printing nothing.
         Press (K.P, Primary => True, Shift => True);
         Drain;
         for Step in 1 .. 12 loop
            exit when Guikit.Settings_Panel.Focused_Key (V.Print_Form) = "ACTIONS";
            Press (K.Down);
            Drain;
         end loop;
         Press (K.Right);
         Drain;
         if V.Input /= Print_Setup or else Guikit.Settings_Panel.Focused_Button (V.Print_Form) /= 2 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Enter);
         Drain;
         Printing.Lister := To_Unbounded_String ("lpstat");
         Printing.Spooler := To_Unbounded_String ("lp");
         if V.Input /= Reading or else Printing_Now then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.L, True);
         Press (K.F1);
         Press (K.Home);
         Click (42.0, Float (Toolbar_Top (V)) + 80.0);
         Press (K.Escape);
         Press (K.I);
         Press (K.F9);
         Drain;
         if not V.Info or else Sidebar (V) /= 300 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Click (280.0, 130.0, 300.0);
         Press (K.Escape);
         Click (10.0, Float (Toolbar_Top (V)) + 10.0);
         Drain;
         if V.Input /= Opening or else V.Panel_Width /= 280 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Ada.Directories.Create_Directory (To_String (Scratch) & "/sample");
         Chooser.Browse (V.Picker, To_String (Scratch) & "/sample");
         Press (K.Down);
         Drain;
         if V.Picker.Selected /= 1 or else V.Picker.Names (1) /= "../" then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Up);
         Click (40.0, Float (Toolbar_Top (V)) + 116.0);
         Drain;
         if V.Picker.Folder /= Scratch or else V.Picker.Names.Find_Index ("sample/") = 0 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Character_Entered (Win, 's');
         Drain;
         if V.Buffer /= "s" or else V.Picker.Selected /= 0 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Press (K.R, True);
         Drain;
         Press (K.Delete);
         Press (K.Escape);
         Press (K.F6);
         Press (K.F7);
         Press (K.F8);
         Drain;
         Press (K.F6);
         Press (K.Down);
         Press (K.F6);
         Press (K.F10);
         Drain;
         Press (K.F10);
         Press (K.Equal, True);
         Drain;
         Press (K.B);
         Press (K.T);
         Press (K.Down);
         Press (K.Up);
         Click (32.0, Float (Toolbar_Top (V)) + 114.0);
         Drain;
         if not V.Panel or else Active.Options.Base_Size /= Initial_Size + 2
           or else Active.Marks.Last_Index /= 1 or else Batch.Glyph_Vertex_Count = 0
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Tab);
         Press (K.Escape);
         Press (K.Left, Alt => True);
         Press (K.Right, Alt => True);
         Press (K.Minus, True);
         Drain;
         Press (K.Key_0, True);
         Drain;
         Press (K.P);
         Drain;
         Press (K.F7);
         Press (K.B, Shift => True);
         Press (K.Home);
         Press (K.Right);
         Press (K.Left);
         Press (K.Space);
         Press (K.Key_End);
         Press (K.Page_Down, True);
         Drain;
         Press (K.Page_Up, True);
         Drain;
         Mouse_Scrolled (Win, 0.0, 1.0);
         Mouse_Position_Changed (Win, 2.0, 62.0);
         Mouse_Button_Changed (Win, Glfw.Input.Mouse.Left_Button, Glfw.Input.Pressed, (others => False));
         Mouse_Button_Changed (Win, Glfw.Input.Mouse.Left_Button, Glfw.Input.Released, (others => False));
         Drain;
         --  A drag from a glyph held below the text turns the page after a
         --  pause and carries the selection on; inside the text it waits.
         declare
            use type Types.Occurrence_ID;
            Now : constant Ada.Calendar.Time := Ada.Calendar.Clock;
            Spine : constant Types.Occurrence_ID := Active.Doc.Occurrence;
            Page : constant Positive := Active.Page;
            More : constant Boolean := Active.Page < Active.Flow.Pages
              or else (for some I in Positive (Spine) + 1 .. Active.Pub.Spine.Last_Index =>
                         Active.Pub.Spine (I).Linear);
            GX, GY : Float := -1.0;
         begin
            --  A page with no text (a fixed page of artwork) has no glyph to
            --  hold; the drag is then skipped.
            if Active.Flow.Rows.Is_Empty then
               goto Dragged;
            end if;
            Find :
            for Row in 0 .. Height (V) / 3 loop
               for Column in 0 .. Width (V) / 5 loop
                  declare
                     LX : Float := Pointer_X (V, Float (Left (V) + 5 * Column));
                     LY : Float := Float (Top (V) + 3 * Row);
                     WX : constant Float := LX;
                     WY : constant Float := LY;
                     On : Positive;
                  begin
                     Locate (V, Active.all, LX, LY, On);
                     if On = Active.Page and then Layout.Hit (Active.Flow, On, LX, LY) /= 0 then
                        GX := WX;
                        GY := WY;
                        exit Find;
                     end if;
                  end;
               end loop;
            end loop Find;
            if GY < 0.0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Mouse_Position_Changed (Win, Glfw.Input.Mouse.Coordinate (GX), Glfw.Input.Mouse.Coordinate (GY));
            Mouse_Button_Changed (Win, Glfw.Input.Mouse.Left_Button, Glfw.Input.Pressed, (others => False));
            Edge_Scroll (Now + 5.0);
            Mouse_Position_Changed (Win, Glfw.Input.Mouse.Coordinate (GX),
                                    Glfw.Input.Mouse.Coordinate (Top (V) + Height (V) + 4));
            Edge_Scroll (Now);
            if Win.Count /= 0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Edge_Scroll (Now + 0.31);
            if Win.Count /= 1 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Drain;
            --  On a chapter with no text the selection is the part carried
            --  from the one before (Completed).
            if (Active.Selection_End <= Active.Selection_Start and then Active.Completed.Is_Empty)
              or else (More and then Active.Doc.Occurrence = Spine and then Active.Page = Page)
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Mouse_Button_Changed (Win, Glfw.Input.Mouse.Left_Button, Glfw.Input.Released, (others => False));
            Drain;
            Edge_Scroll (Now + 10.0);
            if Win.Count /= 0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            <<Dragged>>
         end;
         --  A page turn within a chapter slides; the frames after draw it.
         if Display_Mode'Pos (V.Display) /= Display_Mode'Pos (Continuous) and then Active.Flow.Pages > 1 then
            declare
               use type Types.Occurrence_ID;
               From : constant Positive := Active.Page;
               Spine : constant Types.Occurrence_ID := Active.Doc.Occurrence;
            begin
               Press ((if Active.Page < Active.Flow.Pages then K.Page_Down else K.Page_Up));
               Drain;
               if Active.Doc.Occurrence = Spine and then Active.Page /= From
                 and then (V.Turn_From /= From or else V.Turn_Progress >= 1.0)
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end;
         end if;
         Press (K.F, True);
         Press (K.F4);
         Press (K.F5);
         Drain;
         if not Active.Search_Settings.Match_Case or else Active.Search_Settings.Match_Accents then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.F4);
         Press (K.F5);
         Character_Entered (Win, Wide_Wide_Character'Val (16#1F600#));
         Press (K.Left);
         Press (K.Right, Shift => True);
         Drain;
         if V.Origin /= 0 or else V.Caret /= 4 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Backspace);
         Character_Entered (Win, 'x');
         Press (K.Home);
         Press (K.Delete);
         Press (K.Key_End);
         Press (K.A, True);
         Character_Entered (Win, 'e');
         Press (K.Enter);
         Drain;
         Press (K.F3, Shift => True);
         Drain;
         --  Whole words and patterns while typing; the toolbar's search box,
         --  a click in it typing a search there, its chips turning options
         --  over both while typing and while reading.
         declare
            FX, FW, CX, CW : Natural;
            Mid : constant Float := Float (Toolbar_Top (V) + Px (V, 29));
         begin
            Press (K.F, True);
            Press (K.F6);
            Press (K.F7);
            Drain;
            if not Active.Search_Settings.Whole_Word or else not Active.Search_Settings.Regular then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.F6);
            Press (K.F7);
            Press (K.Escape);
            Drain;
            Search_Field (V, FX, FW);
            if FW = 0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Click (Float (FX + Px (V, 6)), Mid);
            Drain;
            if V.Input /= Searching or else V.Buffer /= Active.Query then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Search_Chip (V, 3, CX, CW);
            Click (Float (CX + CW / 2), Mid);
            Drain;
            if not Active.Search_Settings.Whole_Word or else V.Input /= Searching then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Escape);
            Drain;
            Click (Float (CX + CW / 2), Mid);
            Drain;
            if Active.Search_Settings.Whole_Word or else V.Input /= Reading then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  Files' regexp helper: F8 or the fifth chip opens it over the
            --  search box; typing builds a block, Escape or a click outside
            --  closes it, Apply puts the expression in the box, its pattern
            --  chip on.
            Press (K.F, True);
            Press (K.F8);
            Drain;
            if V.Input /= Regexp_Helper or else V.Regexp_Samples.Texts.Is_Empty then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Character_Entered (Win, 'e');
            Character_Entered (Win, Wide_Wide_Character'Val (16#E9#));
            Character_Entered (Win, 'x');
            Press (K.Left);
            Press (K.Left, Shift => True);
            Press (K.Right);
            Press (K.Home);
            Press (K.Key_End, Shift => True);
            Press (K.A, True);
            Press (K.Backspace);
            Character_Entered (Win, 'T');
            Character_Entered (Win, 'h');
            Press (K.Delete);
            Press (K.Tab);
            Press (K.Tab, Shift => True);
            V.Hover_X := V.Width / 2;
            V.Hover_Y := V.Height / 2;
            Enqueue (Win, (Key => K.Down, Wheel => -1.0, others => <>));
            Enqueue (Win, (Key => K.Up, Wheel => 1.0, others => <>));
            Drain;
            if V.Input /= Regexp_Helper or else V.Regexp_Draft.Expression = Null_Unbounded_String then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Guikit.Row_Form.Focus_On (V.Regexp_Form, "apply");
            Press (K.Enter);
            Drain;
            if V.Input /= Searching or else not Active.Search_Settings.Regular
              or else V.Buffer /= V.Regexp_Draft.Expression
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.F7);
            Search_Chip (V, 5, CX, CW);
            Click (Float (CX + CW / 2), Mid);
            Drain;
            if V.Input /= Regexp_Helper then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Escape);
            Drain;
            if V.Input /= Searching or else Active.Search_Settings.Regular then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.F8);
            Drain;
            Click (2.0, Float (V.Height - 2));
            Drain;
            if V.Input /= Searching then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Escape);
            Drain;
            Click (Float (CX + CW / 2), Mid);
            Drain;
            if V.Input /= Regexp_Helper then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Escape);
            Press (K.Escape);
            Drain;
         end;
         --  The bottom bar's zoom: a press on the slider's right end asks for
         --  the largest size, the wheel over it a step smaller; a press
         --  where the size was sets it back.
         declare
            TX, TW : Natural;
            Was : constant Positive := Active.Options.Base_Size;
            Bar : constant Float := Float (V.Height - Px (V, 19));
         begin
            Zoom_Track (V, TX, TW);
            if not Zoom_At (V, Active, TX + TW - 1, Integer (Bar)) then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Click (Float (TX + TW - 1), Bar);
            Drain;
            if Active.Options.Base_Size /= 72 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            V.Hover_X := TX + 1;
            V.Hover_Y := Integer (Bar);
            Enqueue (Win, (Key => K.Down, Wheel => -1.0, others => <>));
            Drain;
            if Active.Options.Base_Size /= 70 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            for X in TX .. TX + TW - 1 loop
               if Zoom_Size_At (V, X) = Was then
                  Click (Float (X), Bar);
                  exit;
               end if;
            end loop;
            Drain;
            V.Hover_X := -1;
            V.Hover_Y := -1;
            if Active.Options.Base_Size /= Was then
               return Failed (GNAT.Source_Info.Line);
            end if;
         end;
         Press (K.F, True);
         Character_Entered (Win, 'e');
         Press (K.Enter, True);
         Drain;
         if V.Input = Results_List then
            if not Results_Announced then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Down);
            Press (K.Up);
            Press (K.Enter);
            Drain;
         end if;
         Refresh (Win);
         Drain;
         if V.Panel or else V.Input /= Reading or else Active.Query /= "e" or else Active.Options.Publisher then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.M);
         Press (K.F2);
         Character_Entered (Win, 'x');
         Press (K.Enter);
         Drain;
         if Active.Marks.First_Element.Note /= "x" then
            return Failed (GNAT.Source_Info.Line);
         end if;
         --  The notes panel filtered as typed: "zz" hides the note, "x"
         --  shows it, and an empty filter shows all again.
         Press (K.F, True);
         Character_Entered (Win, 'z');
         Character_Entered (Win, 'z');
         Press (K.Enter);
         Press (K.Down);
         Press (K.Up);
         Drain;
         if V.Input /= Reading or else V.Note_Filter /= "zz" or else Note_Shown (V, Active.all, 1) then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.F, True);
         Press (K.A, True);
         Character_Entered (Win, 'x');
         Press (K.Enter);
         Drain;
         if V.Note_Filter /= "x" or else not Note_Shown (V, Active.all, 1) or else V.Selected /= 1 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.F, True);
         Press (K.A, True);
         Press (K.Backspace);
         Press (K.Enter);
         Drain;
         if V.Note_Filter /= "" or else not V.Panel or else not V.Notes then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Enter);
         Press (K.Escape);
         Drain;
         --  The text's menu: Shift+F10 opens it on the first row that can
         --  run (nothing selected: Select all), the arrows pass over those
         --  that cannot, Enter runs one; a right click on the text opens it
         --  at the pointer, a click outside closes it.
         Reader.Clear_Selection (Active.all);
         Press (K.F10, Shift => True);
         Drain;
         if V.Input /= Context_Menu or else V.Menu_Row /= 4 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Down);
         Drain;
         if V.Menu_Row /= 9 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Up);
         Press (K.Enter);
         Drain;
         if V.Input /= Reading or else Active.Selection_Start /= 0
           or else Active.Selection_End /= Length (Active.Doc.Visible)
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         declare
            X : constant Float := Float (Left (V) + Px (V, 12));
            Y : constant Float := Float (Top (V) + Px (V, 14));
            Word : Natural;
         begin
            --  Nothing selected, a right click selects the word under it.
            Reader.Clear_Selection (Active.all);
            Enqueue (Win, (Context => True, X => X, Y => Y, others => <>));
            Drain;
            if V.Input /= Context_Menu or else V.Menu_X /= Natural (X) or else V.Menu_Row /= 0
              or else Active.Selection_End <= Active.Selection_Start
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Key_End);
            Drain;
            if V.Menu_Row /= 9 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Home);
            Drain;
            if V.Menu_Row /= 1 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  Another right click moves it; a click on a row runs it.
            Enqueue (Win, (Context => True, X => X + 4.0, Y => Y, others => <>));
            Drain;
            if V.Input /= Context_Menu or else V.Menu_X /= Natural (X + 4.0) then
               return Failed (GNAT.Source_Info.Line);
            end if;
            declare
               MX, MY, MW, MH : Natural;
            begin
               Context_Region (V, MX, MY, MW, MH);
               Click (Float (MX + MW / 2), Float (MY + Px (V, 4) + 2 * Px (V, 28) + Px (V, 9) + Px (V, 14)));
               Drain;
               if V.Input /= Reading or else Active.Selection_End /= Length (Active.Doc.Visible) then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end;
            Enqueue (Win, (Context => True, X => X, Y => Y, others => <>));
            Drain;
            Click (1.0, Float (V.Height - 2));
            Drain;
            if V.Input /= Reading then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  A double click selects a word, a triple one its paragraph.
            Reader.Clear_Selection (Active.all);
            Click (X, Y, Count => 2);
            Drain;
            Word := Active.Selection_End - Active.Selection_Start;
            Click (X, Y, Count => 3);
            Drain;
            if Active.Selection_End - Active.Selection_Start < Word then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Reader.Clear_Selection (Active.all);
         end;
         --  A window on screen: the pointer over a toolbar button lights it,
         --  and leaving the window puts it out.
         if not Headless then
            declare
               Saved_X : constant Float := Win.X;
               Saved_Y : constant Float := Win.Y;
               WX, WY : Glfw.Size;
               Under : Tool;
            begin
               Win.Get_Size (WX, WY);
               Win.X := Float (Tool_X (V, Table_Of_Contents) + Tool_Width (V) / 2) * Float (WX) / Float (V.Width);
               Win.Y := Float (Toolbar_Top (V) + Px (V, 29)) * Float (WY) / Float (V.Height);
               Update_Pointer;
               if V.Hover_X < 0 or else not Hovered (V, Under) or else Under /= Table_Of_Contents then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Win.Mouse_Entered (Glfw.Input.Mouse.Leaving);
               Update_Pointer;
               if V.Hover_X /= -1 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Win.Mouse_Entered (Glfw.Input.Mouse.Entering);
               Win.X := Saved_X;
               Win.Y := Saved_Y;
            end;
         end if;
         if not Active.Flow.Items.Is_Empty then
            Active.Selection_Start := Active.Flow.Items.First_Element.First;
            Active.Selection_End := Active.Flow.Items.First_Element.Limit;
            Press (K.H, Shift => True);
            Press (K.H);
            Press (K.N, True);
            Character_Entered (Win, 'a');
            Press (K.Enter);
            Press (K.M);
            Press (K.Down);
            Press (K.Up);
            Drain;
            Press (K.Delete);
            Press (K.Escape);
            Drain;
         end if;
         Press (K.E, True, True);
         Drain;
         V.Buffer := Scratch & "/export.md";
         Press (K.Enter);
         Drain;
         if Hostkit.Fs.Entry_Is_Absent (To_String (V.Buffer)) then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.O, True);
         Press (K.Escape);
         Drain;
         declare
            Dropped : Paths.Path_Vectors.Vector;
         begin
            Dropped.Append (To_String (Original.Path));
            Receive (Win.Drops, Dropped);
            Drain_Drops;
         end;
         if Active /= Original then
            return Failed (GNAT.Source_Info.Line);
         end if;
         declare
            Before    : constant Natural := V.Count;
            Was       : constant Positive := V.Current;
            Requested : constant String := To_String (Scratch) & "/requested.epub";
         begin
            Glfw.Open_Requests.Add (Requested);
            Drain_Drops;
            if V.Count /= Before + 1 or else To_String (Active.Path) /= Requested then
               return Failed (GNAT.Source_Info.Line);
            end if;
            while Active.Loading loop
               Pump (Wait => True);
            end loop;
            Close;
            if V.Count /= Before then
               return Failed (GNAT.Source_Info.Line);
            end if;
            V.Current := Was;
         end;
         Add (To_String (Original.Path), Allow_Duplicate => True);
         Render;
         Close;
         Add (To_String (Original.Path), Allow_Duplicate => True);
         while Active.Loading loop
            Pump (Wait => True);
         end loop;
         if Active = Original or else Active.Status /= OK or else Active.Marks.Last_Index /= Original.Marks.Last_Index
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Render;
         --  Files' tab bar: a click on a tab's name shows it.
         declare
            function Name_Of (Index : Positive) return Float is
              (Float (Place_Of (Strip_Of (V), Index).Name_X + 2));
            Bar_Y : constant Float := Float (Tab_Bar (V) / 2);
            Copy : constant Tab := Tabs (V.Count);
         begin
            Click (Name_Of (V.Count - 1), Bar_Y);
            Drain;
            if Active /= Original or else Tab_Hit_At (V, Integer (Name_Of (V.Count)), Integer (Bar_Y)).Tab /= V.Count
            then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  Dragged onto the next tab, it takes that one's place; dragged
            --  back, it is where it was.
            for Step in 1 .. 2 loop
               declare
                  From : constant Positive := (if Step = 1 then V.Count - 1 else V.Count);
                  To : constant Positive := (if Step = 1 then V.Count else V.Count - 1);
               begin
                  Enqueue (Win, (Click => True, Dragging => True, First_Drag => True, X => Name_Of (To),
                                 Start_X => Name_Of (From), Y => Bar_Y, Start_Y => Bar_Y, Framebuffer => True,
                                 others => <>));
                  Drain;
                  if V.Tab_Drag /= From or else V.Tab_Drop /= To then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
                  Render;
                  Enqueue (Win, (Click => True, Dragging => True, Last_Drag => True, X => Name_Of (To),
                                 Start_X => Name_Of (From), Y => Bar_Y, Start_Y => Bar_Y, Framebuffer => True,
                                 others => <>));
                  Drain;
                  if V.Tab_Drag /= 0 or else V.Current /= To or else Active /= Original
                    or else Tabs (From) /= Copy
                  then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
               end;
            end loop;
            --  The new-tab button asks for a book to open.
            Click (Float (Strip_Of (V).New_X + Strip_Of (V).Button_W / 2), Bar_Y);
            Drain;
            if V.Input /= Opening then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Escape);
            Drain;
            --  A right click on a tab opens its menu; closing those to its
            --  right takes the copy, and Ctrl+Shift+T opens it again where
            --  it was.
            declare
               Path : constant Unbounded_String := Copy.Path;
               Count : constant Positive := V.Count;
            begin
               Enqueue (Win, (Context => True, X => Name_Of (Count - 1), Y => Bar_Y, Framebuffer => True,
                              others => <>));
               Drain;
               if V.Input /= Context_Menu or else V.Menu_Tab /= Count - 1 or else V.Reopenable = Closed.Is_Empty
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Press (K.Key_End);
               Drain;
               --  The last row that can run: reopening, or else moving the tab.
               if V.Menu_Row /= Tab_Items'Last - (if V.Reopenable then 0 else 1) then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               V.Menu_Row := 5;
               Press (K.Enter);
               Drain;
               if V.Input /= Reading or else V.Count /= Count - 1 or else Active /= Original or else Closed.Is_Empty
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Press (K.T, True, True);
               Drain;
               while Active.Loading loop
                  Pump (Wait => True);
               end loop;
               if V.Count /= Count or else V.Current /= Count or else Active.Path /= Path or else Active.Status /= OK
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end;
            --  A tab moved to a window of its own, as Files does: it leaves
            --  this window's bar and is the new window's only tab; that
            --  window's close button closes it alone, and Books goes on.
            declare
               Count : constant Positive := V.Count;
               Moved : constant Tab := Active;
               Path : constant String := To_String (Moved.Path);
               Row : Positive := 1;
            begin
               for I in Tab_Items'Range loop
                  if Settings."=" (Tab_Items (I), Settings.Tab_To_Window) then
                     Row := I;
                  end if;
               end loop;
               Enqueue (Win, (Context => True, X => Name_Of (V.Current), Y => Bar_Y, Framebuffer => True,
                              others => <>));
               Drain;
               if V.Input /= Context_Menu or else not Menu_Enabled (V, Active, Row) then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               V.Menu_Row := Row;
               Press (K.Enter);
               Drain;
               if Window_Count /= 2 or else V.Count /= Count - 1 or else Served /= 1
                 or else (for some I in 1 .. V.Count => Tabs (I) = Moved)
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Serve (2);
               Render;
               if Served /= 2 or else V.Count /= 1 or else Active /= Moved or else Window_Number = 1
                 or else Batch.Glyph_Vertex_Count = 0 or else Window_Of (Window_Number) /= 2
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Request_Close (True);
               if not Doomed or else Quit then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Remove_Window;
               if Window_Count /= 1 or else Served /= 1 or else V.Count /= Count - 1 or else Doomed then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               --  With one tab left there is none to move.
               Tab_To_Window;
               if Window_Count /= 1 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Add (Path, Allow_Duplicate => True);
               while Active.Loading loop
                  Pump (Wait => True);
               end loop;
            end;
            --  Dragged off the bar, below the toolbar, a tab gets a window of
            --  its own, as in Files; dragged out of that window over this
            --  one's toolbar, it comes back in last, and its window, left
            --  with none, goes.
            declare
               Before : constant Positive := V.Count;
               Moved : constant Tab := Tabs (V.Count);
               Below : constant Float := Float (Rendering.Top (V) + 20);
               Tools : constant Float := Float (Tab_Bar (V) + 5);
            begin
               Enqueue (Win, (Click => True, Dragging => True, First_Drag => True, X => 30.0, Y => Below,
                              Start_X => Name_Of (V.Count), Start_Y => Bar_Y, Framebuffer => True, others => <>));
               Drain;
               if not V.Tab_Out or else V.Tab_Drop /= 0 or else V.Tab_Drag /= V.Count then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Render;
               Enqueue (Win, (Click => True, Dragging => True, Last_Drag => True, X => 30.0, Y => Below,
                              Start_X => Name_Of (V.Count), Start_Y => Bar_Y, Framebuffer => True, others => <>));
               Drain;
               if not Tab_Off.Pending or else Tab_Off.Outside or else V.Tab_Out or else Window_Count /= 1 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Detach;
               if Window_Count /= 2 or else V.Count /= Before - 1 or else Tab_Off.Pending
                 or else Slots (2).Tabs (1) /= Moved
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Slots (1).Win.Inside := True;
               Slots (1).Win.Entered_At := Ada.Calendar.Clock + 60.0;
               Slots (1).Win.X := 10.0;
               Slots (1).Win.Y := Tools;
               Serve (2);
               Render;
               Enqueue (Win, (Click => True, Dragging => True, Last_Drag => True, X => -10.0, Y => Bar_Y,
                              Start_X => Name_Of (1), Start_Y => Bar_Y, Framebuffer => True, others => <>));
               Drain;
               if not Tab_Off.Pending or else not Tab_Off.Outside then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Mark_Join;
               Detach;
               if Served /= 2 or else V.Count /= 0 or else not Doomed or else Slots (1).V.Count /= Before
                 or else Slots (1).Tabs (Before) /= Moved or else Slots (1).V.Current /= Before
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Remove_Window;
               Slots (1).Win.Entered_At := Ada.Calendar.Clock - 60.0;
               if Window_Count /= 1 or else Served /= 1 or else V.Count /= Before or else Active /= Moved then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end;
            --  With windows side by side, a tab dragged out of one over the
            --  other's toolbar is marked where it would come in, and joins
            --  that window there when let go.
            declare
               Before : constant Positive := V.Count;
               Tools : constant Float := Float (Tab_Bar (V) + 5);
               Wide : constant Positive := V.Width;
            begin
               V.Current := V.Count;
               Tab_To_Window;
               if Window_Count /= 2 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Win.Left := 100;
               Win.Top := 100;
               Slots (2).Win.Left := 100 + Wide;
               Slots (2).Win.Top := 100;
               Serve (2);
               Render;
               V.Tab_Drag := 1;
               Win.Pressed := True;
               Win.Turned := True;
               Win.X := 10.0 - Float (Wide);
               Win.Y := Tools;
               Mark_Join;
               if Slots (1).V.Tab_Join /= Before then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Enqueue (Win, (Click => True, Dragging => True, Last_Drag => True, X => 10.0 - Float (Wide),
                              Y => Tools, Start_X => Name_Of (1), Start_Y => Bar_Y, Framebuffer => True,
                              others => <>));
               Drain;
               Win.Pressed := False;
               Win.Turned := False;
               Detach;
               if not Doomed or else Slots (1).V.Count /= Before then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Remove_Window;
               Mark_Join;
               if Window_Count /= 1 or else V.Count /= Before or else V.Tab_Join /= 0 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Win.Left := 0;
               Win.Top := 0;
            end;
            --  Held over a scroll button, a dragged tab scrolls the bar.
            declare
               Wide : constant Positive := V.Width;
               First : Positive;
            begin
               V.Width := 160;
               V.First_Tab := 1;
               Render;
               First := Strip_Of (V).First;
               V.Tab_Drag := 1;
               Win.Pressed := True;
               Win.X := Float (Strip_Of (V).Later_X + Strip_Of (V).Button_W / 2);
               Win.Y := Bar_Y;
               Drag_Scroll;
               Drag_Scroll_At := Ada.Calendar.Clock - 1.0;
               Drag_Scroll;
               if Strip_Of (V).Scrolls and then V.First_Tab <= First then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Win.Pressed := False;
               V.Tab_Drag := 0;
               Drag_Scroll;
               V.Width := Wide;
               V.First_Tab := 1;
               Render;
            end;
            --  Scrolled through in one long column, and back.
            declare
               Shown_As : constant Display_Mode := V.Display;
            begin
               V.Display := Continuous;
               for Step in 1 .. 12 loop
                  Press (K.Down);
               end loop;
               Drain;
               for Step in 1 .. 12 loop
                  Press (K.Up);
               end loop;
               Drain;
               V.Display := Shown_As;
               V.Scroll := 0;
            end;
            --  A note shown scrolls with the arrows, any other key closes it.
            V.Note := To_Unbounded_String ("a note");
            Press (K.Down);
            Press (K.Page_Down);
            Press (K.Up);
            Press (K.Page_Up);
            Drain;
            if Length (V.Note) = 0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            Press (K.Escape);
            Drain;
            if Length (V.Note) /= 0 then
               return Failed (GNAT.Source_Info.Line);
            end if;
            --  A closed tab whose book is gone is passed over, and not offered.
            declare
               Before : constant Positive := V.Count;
               Gone : constant Closed_Tab := (Kept => Sessions.Plain ("/nowhere/gone.epub"), Index => 1);
               Had : Sessions.Kept_Tab := Kept_Of (Active);
            begin
               --  It comes back with its history and what was selected.
               Had.Back.Clear;
               Had.Back.Append (Sessions.Place'(Chapter => Positive (Reader.Here (Active.all).Spine), Offset => 0));
               Had.Back.Append (Sessions.Place'(Chapter => 9_999, Offset => 0));
               Had.Forward.Append (Sessions.Place'(Chapter => Positive (Reader.Here (Active.all).Spine), Offset => 1));
               Had.Chapter := Positive (Reader.Here (Active.all).Spine);
               Had.First := 0;
               Had.Limit := 3;
               Closed.Clear;
               Closed.Append (Closed_Tab'(Kept => Had, Index => Positive'Last));
               Closed.Append (Gone);
               Press (K.T, True, True);
               Drain;
               while Active.Loading loop
                  Pump (Wait => True);
               end loop;
               if V.Count /= Before + 1 or else not Closed.Is_Empty or else Active.Past.Last_Index /= 1
                 or else Active.Future.Last_Index /= 1 or else Active.Selection_End /= 3
                 or else not Returning.Is_Empty
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               --  Closed again, it keeps them.
               if Kept_Of (Active).Back.Last_Index /= 1 or else Kept_Of (Active).Limit /= 3 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Press (K.W, True);
               Drain;
               Closed.Clear;
               Closed.Append (Gone);
               Enqueue (Win, (Context => True, X => Name_Of (V.Current), Y => Bar_Y, Framebuffer => True,
                              others => <>));
               Drain;
               if V.Input /= Context_Menu or else V.Reopenable or else V.Count /= Before then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Press (K.Escape);
               Drain;
               Closed.Clear;
            end;
            --  The windows kept for the next start, and opened again: the
            --  tabs, the one shown.
            declare
               Kept : Sessions.Window_Vectors.Vector;
            begin
               Keep_Session;
               Kept := Sessions.Take (Files.Folder (Store));
               if Kept.Last_Index /= 1 or else Natural (Kept (1).Tabs.Length) /= V.Count
                 or else Kept (1).Active /= V.Current
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Kept (1).Closed.Append
                 (Sessions.Closed_Book'(Tab => Sessions.Plain (To_String (Active.Path)), Place => 1));
               declare
                  First : constant Sessions.Saved_Window := Kept (1);
               begin
                  Kept.Append (First);
               end;
               Slots.Append (New_Window_State);
               Serve (2);
               Open_Session (Kept);
               for Window in reverse 2 .. Window_Count loop
                  Serve (Window);
                  while (for some I in 1 .. V.Count => Tabs (I).Loading) loop
                     Pump (Wait => True);
                  end loop;
                  if V.Count /= Natural (Kept (1).Tabs.Length) or else V.Current /= Kept (1).Active
                    or else Natural (Closed.Length) /= 1
                  then
                     return Failed (GNAT.Source_Info.Line);
                  end if;
               end loop;
               --  Closing, a window hands its tabs to the one used last.
               Serve (3);
               Remove_Window;
               if Served /= 2 or else Natural (Closed.Length) /= 1 + Kept (1).Tabs.Last_Index + 1 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Remove_Window;
               if Window_Count /= 1 or else Served /= 1 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Closed.Clear;
            end;
            --  A setting changed is written at once, as Files writes its own;
            --  one held, once it has rested.
            declare
               Margin : constant Natural := V.Preferences.Margin;
               Read_Back : Settings.Config;
            begin
               Written_Now;
               V.Preferences.Margin := Margin + 1;
               Tend_Preferences;
               if not Settings.Load (Store, Read_Back) or else Read_Back.Margin /= Margin + 1 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               V.Preferences.Margin := Margin;
               Held_Input := True;
               Tend_Preferences;
               if not Settings.Load (Store, Read_Back) or else Read_Back.Margin /= Margin + 1 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Prefs_Changed_At := Ada.Calendar.Clock - 1.0;
               Tend_Preferences;
               if not Settings.Load (Store, Read_Back) or else Read_Back.Margin /= Margin then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end;
            --  A setting changed in one window is in force in the others too,
            --  as each of Files' windows adopts another's.
            declare
               Had : constant Settings.Config := V.Preferences;
               Code : constant String := Localization.Locale_Code;
               Moved : constant String := To_String (Tabs (V.Count).Path);
               Before : constant Natural := V.Count;
            begin
               V.Current := V.Count;
               Tab_To_Window;
               if Window_Count /= 2 then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Serve (2);
               V.Preferences.Margin := Had.Margin + 2;
               V.Preferences.Column := Had.Column + 10;
               V.Preferences.Mode := (Had.Mode + 1) mod 3;
               V.Preferences.Look :=
                 (if Settings."=" (Had.Look, Settings.Sepia_Look) then Settings.Dark_Look else Settings.Sepia_Look);
               V.Preferences.Locale := (if Had.Locale = Danish then Swedish else Danish);
               Tend_Preferences;
               if V.Margin /= Had.Margin + 2 or else Localization.Locale_Code = Code then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Serve (1);
               if V.Margin /= Had.Margin + 2 or else V.Column /= Had.Column + 10
                 or else Display_Mode'Pos (V.Display) /= (Had.Mode + 1) mod 3
                 or else Localization.Locale_Code = Code
               then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               V.Preferences.Margin := Had.Margin;
               V.Preferences.Column := Had.Column;
               V.Preferences.Mode := Had.Mode;
               V.Preferences.Look := Had.Look;
               V.Preferences.Locale := Had.Locale;
               Tend_Preferences;
               if V.Margin /= Had.Margin or else Localization.Locale_Code /= Code then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Serve (2);
               if V.Margin /= Had.Margin or else Localization.Locale_Code /= Code then
                  return Failed (GNAT.Source_Info.Line);
               end if;
               Remove_Window;
               Add (Moved, Allow_Duplicate => True);
               while (for some I in 1 .. V.Count => Tabs (I).Loading) loop
                  Pump (Wait => True);
               end loop;
               if Window_Count /= 1 or else V.Count /= Before then
                  return Failed (GNAT.Source_Info.Line);
               end if;
            end;
            Click (Name_Of (V.Count), Bar_Y);
            Drain;
         end;
         Press (K.Delete, True, True);
         Press (K.Enter);
         Drain;
         if not Original.Marks.Is_Empty or else V.Save_Failed then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Tab, True, True);
         Drain;
         if Active /= Original then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Active.Writable := False;
         Changed;
         Press (K.W, True);
         Drain;
         if V.Input /= Unsaved_Close or else not V.Save_Failed then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Press (K.Q, True);
         Drain;
         if V.Input /= Unsaved_Quit or else Quit then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Drain;
         Active.Writable := True;
         --  The catalogue browser: O opens it on Books' own catalogues; an
         --  address that is no web address is refused, one is added and
         --  opened (a closed port on this machine, so nothing leaves it),
         --  its failure said, and it is removed; S searches a catalogue
         --  that can be searched; Escape closes a prompt, then the browser.
         Press (K.O);
         Drain;
         if V.Input /= Catalog or else Catalog_Rows (V) /= Catalogs.Presets or else not Catalog_Listing (V)
           or else V.Catalog_Owner = 0
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Key_End);
         Press (K.Up);
         Press (K.Down);
         Drain;
         if V.Selected /= Catalogs.Presets then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Home);
         Press (K.A);
         Drain;
         if V.Input /= Catalog_Address then
            return Failed (GNAT.Source_Info.Line);
         end if;
         V.Buffer := To_Unbounded_String ("ftp://example.org/opds.xml");
         Press (K.Enter);
         Drain;
         if V.Input /= Catalog_Address or else not V.Miss or else not V.Catalog_Failed then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Drain;
         if V.Input /= Catalog then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Insert);
         Drain;
         V.Buffer := To_Unbounded_String (" http://127.0.0.1:9/opds.xml ");
         Press (K.Enter);
         Drain;
         if V.Input /= Catalog or else Catalog_Rows (V) /= Catalogs.Presets + 1
           or else V.Selected /= Catalogs.Presets + 1
           or else Catalog_Caption (V, V.Selected) /= "http://127.0.0.1:9/opds.xml"
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         --  The same address again is not listed twice.
         Press (K.A);
         Drain;
         V.Buffer := To_Unbounded_String ("http://127.0.0.1:9/opds.xml");
         Press (K.Enter);
         Drain;
         if Catalog_Rows (V) /= Catalogs.Presets + 1 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Enter);
         Drain;
         for Step in 1 .. 800 loop
            exit when not Catalogs.Waiting (V.Catalog_Owner);
            delay 0.025;
         end loop;
         Take_Catalog;
         if not V.Catalog_Failed or else To_String (V.Catalog_Status) /= Text ("catalog.network")
           or else not Catalog_Listing (V)
         then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Delete);
         Drain;
         if Catalog_Rows (V) /= Catalogs.Presets or else not V.Preferences.Catalogs.Is_Empty then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Home);
         Press (K.S);
         Drain;
         if V.Input /= Catalog_Search or else To_String (V.Catalog_Template) /= Catalogs.Preset_Search (1) then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Press (K.Down);
         Press (K.S);
         Drain;
         if V.Input /= Catalog or else To_String (V.Catalog_Status) /= Text ("catalog.no_search") then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.Escape);
         Drain;
         if V.Input /= Reading then
            return Failed (GNAT.Source_Info.Line);
         end if;
         --  With two windows, a book loads for the other while this one is
         --  served, and Ctrl+Q asks in the one whose changes cannot be
         --  saved; given up there, every window closes.
         Add (To_String (Original.Path), Allow_Duplicate => True);
         while Active.Loading loop
            Pump (Wait => True);
         end loop;
         Tab_To_Window;
         if Window_Count /= 2 or else Served /= 1 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Serve (2);
         Add (To_String (Original.Path), Allow_Duplicate => True);
         Pump;
         Serve (1);
         while Work /= null loop
            Pump (Wait => True);
         end loop;
         Serve (2);
         if V.Count /= 2 or else Active.Loading or else Active.Status /= OK then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Active.Writable := False;
         Changed;
         Serve (1);
         Press (K.Q, True);
         Drain;
         if Quit or else Served /= 1 or else Slots (2).V.Input /= Unsaved_Quit or else not Quitting then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Serve (2);
         Press (K.D, True);
         Drain;
         if not Quit or else not Doomed then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Quit := False;
         Quitting := False;
         Remove_Window;
         if Window_Count /= 1 or else Served /= 1 then
            return Failed (GNAT.Source_Info.Line);
         end if;
         Press (K.W, True);
         Press (K.Q, True);
         Drain;
         return Quit and then Active /= null and then Active.Status = OK and then Batch.Glyph_Vertex_Count > 0;
      end Exercise;

      FW, FH : Glfw.Size;
      Deadline : constant Ada.Calendar.Time := Ada.Calendar.Clock + 20.0;
      --  Set when the loop is to end: a smoke run done or past its time, or
      --  a frame that could not be shown.
      Stopping : Boolean := False;
      --  Whether the live smoke has moved a tab to a new window.
      Moved_Once : Boolean := False;
      --  One pass of the event loop for the window served: its events, then
      --  its frame where it changed. Moving_Now: whether a page turn of it
      --  is sliding, asking for the next frame soon.
      procedure Serve_Window (Moving_Now : in out Boolean) is
      begin
         if W.Should_Close (Native) then
            W.Set_Should_Close (Native, False);
            Request_Close (True);
            return;
         end if;
         if Smoke and then Ada.Calendar.Clock >= Deadline then
            Success := False;
            Stopping := True;
            return;
         end if;
         Service_Accessibility;
         Service_Saves;
         Drain_Drops;
         Pump;
         --  Following the system's appearance: look again each time the
         --  window gains focus, as on coming back from the system settings.
         declare
            Now_Focused : constant Boolean := not Headless and then Win.Focused;
         begin
            if Now_Focused and then not Was_Focused
              and then Settings."=" (V.Preferences.Look, Settings.System_Look)
            then
               V.Theme := Looks.Apply (V.Preferences.Look);
            end if;
            if Now_Focused and then not Was_Focused
              and then Settings."=" (V.Preferences.Turns, Settings.System_Turn)
            then
               Reduced_Motion := Hostkit.Appearance.Reduced_Motion;
            end if;
            Was_Focused := Now_Focused;
            if Now_Focused then
               Focused_At := Ada.Calendar.Clock;
            end if;
         end;
         Edge_Scroll (Ada.Calendar.Clock);
         Update_Pointer;
         if Win.Overflow then
            V.Input := Reading;
            V.Overflow := True;
            Win.Overflow := False;
         elsif Win.Count > 0 then
            V.Overflow := False;
         end if;
         for I in 1 .. Win.Count loop
            Held_Input := Held_Input or else Win.Input (I).Repeated or else Win.Input (I).Wheel /= 0.0;
            Dispatch (Win.Input (I));
         end loop;
         Win.Count := 0;
         if Tab_Off.Pending and then Tab_Off.Window = Window_Number then
            Detach;
         end if;
         Drag_Scroll;
         Tend_Preferences;
         Prefetch;
         Count_Words;
         Take_Lookup;
         Take_Catalog;
         Follow_Video;
         W.Get_Framebuffer_Size (Native, FW, FH);
         if not Headless and then FW > 0 then
            declare
               X, Y : Glfw.Size;
               SX, SY : Float;
               Old : constant Float := V.Scale;
            begin
               Win.Get_Size (X, Y);
               W.Content_Scale.Get (W.Window_Reference (Win), SX, SY);
               V.Scale := Guikit.Display_Scale.Display_Scale
                 (Natural (FW), Natural'Max (0, Integer (X)), Float'Max (SX, SY), V.Scale);
               Win.Dirty := Win.Dirty or else V.Scale /= Old;
            end;
         end if;
         if FW > 0 and then FH > 0
           and then (Win.Dirty or else V.Width /= Natural (FW) or else V.Height /= Natural (FH))
         then
            V.Width := Positive (FW);
            V.Height := Positive (FH);
            if not W.Full_Screen.Is_Full_Screen (Native) then
               declare
                  X, Y : Glfw.Size;
               begin
                  Win.Get_Size (X, Y);
                  if X in 320 .. 16384 and then Y in 240 .. 16384 then
                     V.Preferences.Width := Positive (X);
                     V.Preferences.Height := Positive (Y);
                  end if;
               end;
            end if;
            Reflow_If_Needed;
            Render;
            AT_Session.Publish (1, V.Access_Tree, V.Access_Details);
            if Length (V.Announcement) > 0 then
               AT_Session.Announce (To_String (V.Announcement));
               V.Announcement := Null_Unbounded_String;
            end if;
            GPU.Ensure_Ready (Device, Native, V.Width, V.Height);
            Result := GPU.Present_Frame (Device, Batch, V.Width, V.Height);
            --  A page turn sliding asks for the next frame.
            Win.Dirty := Result = GPU.Vulkan_Present_Skipped or else Rendering.Moving (V);
            Success := Result = GPU.Vulkan_Presented;
            if Smoke and then Success and then Active /= null and then not Active.Loading
              and then Active.Status /= OK
            then
               Success := False;
            end if;
            if not Win.Dirty and then
              (not Success or else (Smoke and then (Active = null or else not Active.Loading)))
            then
               if Success and then Smoke and then not Headless and then not Moved_Once and then V.Count > 1 then
                  --  The live smoke moves a tab to a window of its own,
                  --  which must show it too before the run ends.
                  Moved_Once := True;
                  Tab_To_Window;
               elsif not Success or else Served = Window_Count then
                  Stopping := True;
                  return;
               end if;
            end if;
         end if;
         Moving_Now := Moving_Now or else Rendering.Moving (V) or else Movie_Live;
      end Serve_Window;

   begin
      V.Height := 768;
      if not Initialize (Font) or else (not Headless and then not Hostkit.Host.Has_Window_Server) then
         return (if Headless then Layout_Error else Window_Error);
      end if;
      if not Headless and then not Smoke then
         Persistent := Files.Acquire (Store, Files.Directory);
         V.Save_Failed := not Persistent or else not Settings.Load (Store, V.Preferences);
         Stats_Writable := Persistent and then Statistics.Load (Store, V.Stats);
         Words_Writable := Persistent and then Vocabulary.Load (Store, V.Vocab);
         Reduced_Motion := not Headless and then Hostkit.Appearance.Reduced_Motion;
         Select_Language (V.Preferences.Locale);
         V.Width := V.Preferences.Width;
         V.Height := V.Preferences.Height;
         V.Theme := Looks.Apply (V.Preferences.Look);
         V.Display := Display_Mode'Val (V.Preferences.Mode);
         V.Margin := V.Preferences.Margin;
         V.Column := V.Preferences.Column;
         Applied := (V.Preferences.Locale, V.Preferences.Look, V.Preferences.Mode, V.Preferences.Margin,
                     V.Preferences.Column);
         Written_Now;
         --  Started with no book named, the windows and tabs open when Books
         --  last ended, as Files opens its session.
         if Persistent and then First_Path > Ada.Command_Line.Argument_Count then
            Open_Session (Sessions.Take (Files.Folder (Store)));
         end if;
      end if;
      for I in First_Path .. Ada.Command_Line.Argument_Count loop
         Add (Ada.Command_Line.Argument (I));
         if Headless then
            while Active.Loading loop
               Pump (Wait => True);
            end loop;
            Render;
            if Active.Status /= OK or else Batch.Glyph_Vertex_Count = 0
              or else (Ada.Strings.Fixed.Index (Ada.Command_Line.Argument (I), "#epubcfi(") /= 0
                       and then Active.Notice /= OK)
            then
               declare
                  Error : constant Code :=
                    (if Active.Status /= OK then Active.Status elsif Batch.Glyph_Vertex_Count = 0 then Layout_Error
                     else Active.Notice);
               begin
                  Cleanup;
                  return Error;
               end;
            end if;
         end if;
      end loop;
      if Headless then
         if Active = null then
            Render;
            Success := Batch.Glyph_Vertex_Count > 0;
         else
            Success := not Smoke or else Exercise;
         end if;
         if Win /= null then
            Free_Window (Win);
         end if;
         Cleanup;
         return (if Success and then not V.Save_Failed then OK else Layout_Error);
      end if;
      declare
         --  On macOS the files Finder opens Books with arrive as an event,
         --  during Glfw.Init for the one it is launched with.
         Receiving : constant Boolean := Glfw.Open_Requests.Install with Unreferenced;
      begin
         Glfw.Init;
      end;
      Started := True;
      Guikit.Device_Memory.Set_Limit (Guikit.Device_Memory.Amount (Books.Limits.Device_Memory));
      Win := new Window;
      AT_Session.Start;
      Open_Native;
      --  The other windows a session opened again.
      for Window in 2 .. Window_Count loop
         Serve (Window);
         Open_Native;
      end loop;
      Serve (1);
      Serving :
      while not Quit loop
         declare
            Moving_Now : Boolean := False;
         begin
            Mark_Join;
            for Window in 1 .. Window_Count loop
               Serve (Window);
               Serve_Window (Moving_Now);
               exit Serving when Quit or else Stopping;
            end loop;
            Print_Step;
            Moving_Now := Moving_Now or else Printing_Now;
            --  Windows closed meanwhile.
            for Window in reverse 1 .. Window_Count loop
               Serve (Window);
               if Doomed and then Window_Count > 1 then
                  Remove_Window;
               elsif Doomed then
                  Quit := True;
               end if;
            end loop;
            --  Ctrl+Q given up in every window.
            if Quitting and then V.Input /= Unsaved_Quit
              and then (for all Window in 1 .. Window_Count =>
                          Window = Served or else Slots (Window).V.Input /= Unsaved_Quit)
            then
               Quitting := False;
            end if;
            GPU.Wait_For_Events (if Moving_Now then 0.008 else 0.05);
         end;
      end loop Serving;
      Cleanup;
      return (if Success then OK elsif Headless then Layout_Error else Window_Error);
   exception
      when others =>
         Cleanup;
         return (if Headless then Layout_Error else Window_Error);
   end Run;
end Books.Desktop;