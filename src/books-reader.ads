with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Budgets;
with Books.Containers;
with Books.Documents;
with Books.Errors;
with Books.Jobs;
with Books.Layout;
with Books.Locations;
with Books.Media;
with Books.Search;
with Books.Navigation;
with Books.Overlays;
with Books.Publications;
with Books.Styles;
with Books.Types;
with Textrender;

package Books.Reader is
   type Location is record
      Spine : Types.Occurrence_ID := 1;
      Offset : Natural := 0;
   end record;
   package Trail is new Ada.Containers.Vectors (Positive, Location);
   type Tint is (Gold, Green, Blue, Purple);
   type Annotation is record
      ID, Created, Modified, Note, Quote : Ada.Strings.Unbounded.Unbounded_String;
      First, Limit : Locations.Anchor;
      Color : Tint := Gold;
      Is_Bookmark : Boolean := False;
      Resolved : Boolean := True;
      --  For a mark across chapters, whose ends resolve one chapter at a
      --  time: whether each end failed to resolve when last tried. It is
      --  Resolved while neither did.
      First_Missed, Limit_Missed : Boolean := False;
      --  The package of the rendition it was made in, for one set aside
      --  (Session.Aside); "" for the rendition read.
      Rendition : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Annotations is new Ada.Containers.Vectors (Positive, Annotation);
   type Result_Item is record
      Position : Location;
      Limit : Natural;
      Snippet : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Results is new Ada.Containers.Vectors (Positive, Result_Item);
   package Spans is new Ada.Containers.Vectors (Positive, Search.Span, Search."=");
   type Segment is record
      First, Limit : Locations.Anchor;
      Content : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Segments is new Ada.Containers.Vectors (Positive, Segment);
   --  Look_Around lays out the chapter at Destination as a neighbouring Part.
   type Operation is (Idle, Paginate, Look_Up, List_Matches, Count_Pages, Turn, Restyle, Leap, Look_Around, Look_Note,
                      Look_Picture, Count_Words, Load_Media);
   --  What a move to another chapter does once that chapter is laid out.
   type Follow_Up is (Plain, Step_Back, Step_Forward, Show_Match, Show_Page, Show_Mark, Extend, Drag_Over);
   type Route is record
      Target : Location;
      Fragment : Ada.Strings.Unbounded.Unbounded_String;
      Logical : Locations.Anchor;
      Remember : Boolean := False;
      Then_Do : Follow_Up := Plain;
      --  The page in the chapter for Show_Page, the mark for Show_Mark, the match limit for Show_Match.
      Index : Natural := 0;
      Forward, Whole, Shrink : Boolean := False;
      Parts : Segments.Vector;
   end record;
   package Totals is new Ada.Containers.Vectors (Positive, Natural);
   package Word_Count_Vectors is new Ada.Containers.Vectors (Positive, Integer);
   --  A neighbouring chapter laid out ahead of time, so continuous scrolling
   --  runs on from one chapter into the next without waiting for it.
   type Part is record
      Doc : Documents.Chapter;
      Flow : Layout.Flow;
      Options : Styles.Preferences;
      Height : Positive := 1;
   end record;
   type Session is limited record
      Loading : Boolean := False;
      Request : Types.Generation := 1;
      Pending : Operation := Idle;
      --  Whether what is pending is a restyle narration asked for
      --  (Narration_Restyle), which the reader goes on reading through.
      Quiet_Work : Boolean := False;
      Origin : Location;
      Destination : Location;
      Way : Route;
      --  Set when a deferred move staged a Leap for the caller to start.
      Queued : Boolean := False;
      Target_Options : Styles.Preferences;
      Target_Width, Target_Height : Positive := 1;
      Target_Area : Natural := 0;
      Query : Ada.Strings.Unbounded.Unbounded_String;
      Backwards : Boolean := False;
      Search_Settings : Search.Options;
      Matches : Results.Vector;
      --  The results charged against the search pool (Budgets.Searches).
      Matches_Charge : Budgets.Lease;
      Truncated, Wrapped : Boolean := False;
      Book : Containers.Source;
      Stop : Jobs.Cancellation;
      Pub : Publications.Publication;
      Guide : Navigation.Guide;
      Doc : Documents.Chapter;
      Flow : Layout.Flow;
      Ahead, Behind : Part;  --  The next and previous linear chapters, when laid out.
      --  After a turn between spreads of fixed pages, the page the old
      --  spread showed beside the one kept in Ahead or Behind; after a jump
      --  to another chapter, the chapter left.
      Farther : Part;
      Page_Totals : Totals.Vector;
      --  The words of each chapter of the spine, by index, -1 where not yet
      --  counted (Count_Words); Words_Generation tells counts for another
      --  book or rendition from these.
      Word_Counts : Word_Count_Vectors.Vector;
      Words_Generation : Natural := 0;
      --  The words left from the shown page to the chapter's end, and on the
      --  page, for Pace_Chapter and Pace_Page (Update_Pace).
      Pace_Chapter, Pace_Page, Pace_Length : Natural := 0;
      Chapter_Left, Page_Words : Natural := 0;
      Options : Styles.Preferences;
      Page, Height : Positive := 1;
      Past, Future : Trail.Vector;
      Marks : Annotations.Vector;
      Current_Mark : Natural := 0;
      Writable : Boolean := True;
      --  Its saved state's text as this Books last read or wrote it: what
      --  another Books saved since is told from it (Storage.Commit).
      Kept : Ada.Strings.Unbounded.Unbounded_String;
      Revision : Types.Generation := 1;
      Dirty, Reset_Pending, Save_Error_Pending : Boolean := False;
      --  This book's reading speed in words a minute, learned from its own
      --  page turns and kept with it; 0 until then.
      Reading_Speed : Natural := 0;
      Status : Errors.Code := Errors.OK;
      Notice : Errors.Code := Errors.OK;
      Path : Ada.Strings.Unbounded.Unbounded_String;
      --  The book's size on disk in bytes (a folder's files together), -1
      --  when it cannot be read; found as it opens.
      Bytes : Long_Long_Integer := -1;
      --  An EPUB CFI to go to once the book is open (given with its path).
      Open_At : Ada.Strings.Unbounded.Unbounded_String;
      --  Audio or video a place gone to names a time in (a CFI's temporal
      --  offset, "~23.5"): its node in chapter occurrence Media_Start_Spine,
      --  to be played from Media_Start_Ms; the caller plays it and clears
      --  the node. 0 for none.
      Media_Start_Node, Media_Start_Ms : Natural := 0;
      Media_Start_Spine : Types.Occurrence_ID := 1;
      --  What the caller plays in this book now, a bookmark made meanwhile
      --  naming its time: the node in the chapter shown and how far in; 0
      --  when nothing plays.
      Playing_Node, Playing_Ms : Natural := 0;
      --  The reader's language (a BCP 47 tag, "" for none), which chooses
      --  among a book's renditions; set by the caller before Open, or with
      --  Set_Language.
      Language : Ada.Strings.Unbounded.Unbounded_String;
      --  What a chapter DRM locks shows, in the reader's language.
      Locked_Text : Ada.Strings.Unbounded.Unbounded_String :=
        Ada.Strings.Unbounded.To_Unbounded_String (Documents.Default_Locked_Text);
      --  The marks of the book's other renditions, kept as they are until
      --  their rendition is read again; Marks and Aside hold 256 at most.
      Aside : Annotations.Vector;
      Match, Match_End : Natural := 0;
      --  Every match of the query in the chapter shown, in order, painted
      --  while Show_Hits holds (Refresh_Hits finds them); For_Hits names
      --  the chapter, query and options they were found for.
      Hits : Spans.Vector;
      For_Hits : Ada.Strings.Unbounded.Unbounded_String;
      Show_Hits : Boolean := False;
      --  Read aloud: the sentence being spoken, bytes [Spoken, Spoken_End)
      --  of chapter Spoken_In's Visible; none while Spoken_End is 0.
      Spoken, Spoken_End : Natural := 0;
      Spoken_In : Types.Occurrence_ID := 1;
      --  The narration of chapter Narration_In (Media Overlays), loaded by
      --  Load_Narration, and the clip of it heard, 0 for none: its element
      --  is Spoken.
      Narration : Overlays.Clips.Vector;
      Narration_In : Types.Occurrence_ID := 1;
      Narrated : Natural := 0;
      --  The skippable structures the narration leaves out (the reader's
      --  settings).
      Skip : Overlays.Kind_Set := Overlays.No_Kinds;
      --  The video or sound file Load_Media copies out to play (Media_Wanted)
      --  and the text track it reads with it (Track_Wanted); the one it
      --  copied last (Media_For), the private file it copied to (Media_File,
      --  empty once taken; Containers.Remove_Media removes it), the track's
      --  bytes, or why it could not in Media_Status.
      Media_Wanted, Track_Wanted, Media_For, Media_File, Track_Data : Ada.Strings.Unbounded.Unbounded_String;
      --  Likewise its chapters and descriptions tracks.
      Chapters_Wanted, Descriptions_Wanted, Chapters_Data, Descriptions_Data : Ada.Strings.Unbounded.Unbounded_String;
      Media_Status : Errors.Code := Errors.OK;
      Selection_Start, Selection_End : Natural := 0;
      --  The reading caret, a byte offset in Caret_Chapter's visible text,
      --  which a screen reader moves and reads back; meant only while that
      --  chapter is shown (see Caret_At).
      Caret : Natural := 0;
      Caret_Chapter : Natural := 0;
      Extending_Left : Boolean := False;
      Completed : Segments.Vector;
      --  The other chapter whose notes were last shown (Notes_Path, "" for
      --  none), kept so that its notes show without loading it again.
      Notes : Documents.Chapter;
      Notes_Path : Ada.Strings.Unbounded.Unbounded_String;
      --  The file Look_Note loads notes from.
      Notes_Wanted : Ada.Strings.Unbounded.Unbounded_String;
      --  The picture in the viewer: its node in chapter Viewed_Chapter's
      --  Doc, 0 for none; Large, decoded again at Viewer_Side once
      --  Look_Picture has (Width 0 till then), from the file Large_Wanted.
      Viewed : Natural := 0;
      Viewed_Chapter : Natural := 0;
      Large : Media.Picture;
      Large_Wanted : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   type Command is (Next, Previous, Next_Chapter, Previous_Chapter, First, Last, Back, Forward,
                    Larger, Smaller, Reset, Toggle_Styles, Bookmark, Next_Mark);
   function Here (S : Session) return Location;
   --  Zero means no exact count for this layout or no linear page at the current location.
   function Book_Page (S : Session) return Natural;
   --  Whether the book's end is shown: the last page of its last linear
   --  chapter among the Shown pages from the current one.
   function At_Book_End (S : Session; Shown : Positive := 1) return Boolean;
   procedure Go_To_Page (S : in out Session; Font : in out Textrender.Renderer; Page : Natural;
                         Defer : Boolean := False);
   procedure Extend_Selection (S : in out Session; Forward : Boolean);
   --  Defer: a move to another chapter stages a Leap (Pending, Queued) instead of loading it here,
   --  and leaves the page as it is. Moves inside the chapter run at once.
   procedure Extend_Across (S : in out Session; Font : in out Textrender.Renderer;
                            Forward : Boolean; Whole : Boolean := False; Defer : Boolean := False);
   procedure Clear_Selection (S : in out Session);
   --  Read aloud from byte From of the chapter's Visible: the first sentence
   --  there (Books.Sentences) becomes the one spoken, and the page shown
   --  the one it starts on; False, with none spoken, past the last.
   function Speak_From (S : in out Session; From : Natural) return Boolean;
   --  Where reading aloud starts: the selection's start, else the start of
   --  the page shown.
   function Reading_Start (S : Session) return Natural;
   --  The sentence spoken; "" for none.
   function Spoken_Text (S : Session) return String;
   --  Find the query's matches in the chapter shown again where the
   --  chapter, the query or its options changed: at most Max_Hits.
   Max_Hits : constant := 5_000;
   procedure Refresh_Hits (S : in out Session);
   --  Whether bytes [First, Limit) of the chapter shown meet a match.
   function Hit_Over (S : Session; First, Limit : Natural) return Boolean;
   --  Whether bytes [First, Limit) of the chapter shown meet the sentence spoken.
   function Speaking_Over (S : Session; First, Limit : Natural) return Boolean is
     (S.Spoken_End > 0 and then Types."=" (S.Spoken_In, S.Doc.Occurrence)
      and then First < S.Spoken_End and then Limit > S.Spoken);
   --  How the book's narration classes paint node Node of the chapter
   --  shown while its narration plays: the paint of the nearest element at
   --  or above it that the active class of the element read reaches, over
   --  that of the playback class, each field set by the first that sets
   --  it. A colour is not inherited past an element with its own. Nothing
   --  set when no narration plays.
   function Narration_Paint (S : Session; Node : Natural) return Styles.Narration_Paint;
   --  The path of the SMIL document narrating the chapter shown (its
   --  manifest item's media-overlay, an application/smil+xml item), "" for
   --  none.
   function Narration_Path (S : Session) return String;
   --  Read the narration of the chapter shown into S.Narration, leaving out
   --  clips whose audio file the book does not hold: OK with at least one
   --  clip, Missing for a chapter without narration or none of whose clips
   --  Books can play, or why the SMIL could not be read.
   procedure Load_Narration (S : in out Session; Stop : Jobs.Cancellation; Status : out Errors.Code);
   --  Narrate clip Index of S.Narration: its element is the one spoken,
   --  highlighted, and its page shown; an element not found in the chapter
   --  is narrated with nothing highlighted, the page left as it is.
   procedure Narrate (S : in out Session; Index : Positive)
     with Pre => Index <= S.Narration.Last_Index;
   --  Narrate from byte From of the chapter shown: the clip whose element
   --  holds it, else the first one after it, else the last, or the first
   --  from there that S.Skip does not leave out; 0 where the chapter has no
   --  narration loaded, or Skip leaves out the rest.
   function Narrate_From (S : in out Session; From : Natural) return Natural;
   --  The first clip after After that S.Skip does not leave out, 0 for none.
   function Next_Clip (S : Session; After : Natural) return Natural;
   --  The first clip past the outermost escapable structure the clip heard
   --  is in, that S.Skip does not leave out; 0 past the last, and
   --  Natural'Last where the clip heard is in none.
   function Escape_Clip (S : Session) return Natural;
   --  Copy the book's video or sound file Path out to a private file in
   --  the background, a piece at a time, and read the text tracks Track,
   --  Chapters and Descriptions ("" for none, at most a megabyte each)
   --  with it: set Load_Media pending
   --  and return True; Media_For is Path once it is collected. False, and
   --  nothing pending, while another operation is pending or a chapter
   --  loads.
   function Ask_Media
     (S : in out Session; Path : String; Track : String := ""; Chapters : String := ""; Descriptions : String := "")
      return Boolean;
   --  Whether the reader has moved away from the sentence spoken, turning
   --  to a page or a chapter that does not hold it.
   function Moved_Away (S : Session) return Boolean;
   --  Reading aloud stops: no sentence is spoken.
   procedure Stop_Speaking (S : in out Session);
   --  Whether the chapter shown is to be styled again (a Restyle, with
   --  Target_Options, which this sets) because what narration reads now
   --  changes its layout through the book's classes (Active_Shapes,
   --  Playing_Shapes): styled as if the element read had the active class
   --  and the root the playback class while they hold, as the book has it
   --  once narration moves on or stops. Collect then shows what is read.
   function Narration_Restyle (S : in out Session) return Boolean;
   --  Select the bytes [First, Last) of the chapter's Visible, clamped to
   --  it: as a screen reader asks to. An empty run clears the selection.
   procedure Select_Bytes (S : in out Session; First, Last : Natural);
   type Drag_Origin is record
      Spine : Types.Occurrence_ID := 1;
      First, Limit : Natural := 0;
   end record;
   procedure Drag_Page (S : in out Session; Font : in out Textrender.Renderer;
                        Origin : Drag_Origin; Forward : Boolean; Defer : Boolean := False);
   procedure Drag_To (S : in out Session; Origin : Drag_Origin; X, Y : Float; Page : Positive);
   function Covers (S : Session; M : Annotation; First, Limit : Natural) return Boolean;
   procedure Go_To_Result (S : in out Session; Font : in out Textrender.Renderer; Index : Positive;
                           Defer : Boolean := False);
   --  The next (Forward) or previous linear spine occurrence, 0 past either end.
   function Neighbour (S : Session; Forward : Boolean) return Natural;
   --  The neighbour on that side is laid out for the current options and height.
   function Ready (S : Session; Forward : Boolean) return Boolean;
   --  Whether chapter Index is laid out at the session's options: its own
   --  chapter, or one kept in Ahead, Behind or Farther.
   function Holds (S : Session; Index : Natural) return Boolean;
   --  The page turn sliding from it is over: the chapter a jump left in
   --  Farther is let go, unless it is the previous or next chapter, which
   --  moves to Behind or Ahead where that holds none. Fixed pages kept for
   --  a spread stay.
   procedure Settle_Kept (S : in out Session);

   --  Spreads of fixed pages, when the window shows two pages. Landscape
   --  is whether the window is wider than tall (rendition:spread
   --  landscape). The linear spine item after (or before) Index, or 0.
   function Linear_After (S : Session; Index : Natural; Forward : Boolean) return Natural;
   --  Whether fixed page Index is shown in spreads.
   function In_Spreads (S : Session; Index : Natural; Landscape : Boolean) return Boolean;
   --  The spread a linear page is on: its first and second page (0 for
   --  an empty one), made in reading order from the first linear page. A
   --  page not shown in spreads, or centred, stands alone first (Paired
   --  False for one not in spreads); a page whose page-spread side is the
   --  one read second stands alone second; otherwise the next linear
   --  page faces it when that is in spreads and neither centred nor on
   --  the side read first.
   type Spread_Pages is record
      First, Second : Natural := 0;
      Paired : Boolean := False;
   end record;
   function Spread_Of (S : Session; Index : Natural; Landscape : Boolean) return Spread_Pages;
   --  Whether Index stands alone on its spread's second page.
   function Alone_Second (S : Session; Index : Natural; Landscape : Boolean) return Boolean;
   --  The page facing Index on its spread's second page, or 0.
   function Partner (S : Session; Index : Natural; Landscape : Boolean) return Natural;
   --  The page facing Index on its spread's first page, or 0.
   function Facing_Before (S : Session; Index : Natural; Landscape : Boolean) return Natural;
   --  The first page of Index's spread (Index when it stands alone second).
   function Spread_Start (S : Session; Index : Natural; Landscape : Boolean) return Natural;
   --  The linear spine item a chapter turn goes to, forward or back, or 0:
   --  with Two pages shown, past this spread and onto the first page of
   --  the target's spread.
   function Turn_To (S : Session; Forward, Two : Boolean; Landscape : Boolean) return Natural;
   --  Make that neighbour the current chapter, at its first page (Forward) or
   --  last; the chapter left becomes the neighbour on the other side.
   procedure Adopt (S : in out Session; Forward : Boolean) with Pre => Ready (S, Forward);
   --  Stage a Look_Around for the neighbour on that side, when it is not ready.
   procedure Look_Around (S : in out Session; Forward : Boolean);
   procedure Start_Work (S, Candidate : in out Session);
   procedure Process (Candidate : in out Session; Font : in out Textrender.Renderer);
   procedure Collect (S, Candidate : in out Session);
   function Mark_At_Page (S : Session) return Natural;
   procedure Resolve_Marks (S : in out Session);
   procedure Annotate (S : in out Session; Note : String; Color : Tint; Is_Bookmark : Boolean := False);
   procedure Edit (S : in out Session; Index : Positive; Note : String; Color : Tint);
   procedure Remove (S : in out Session; Index : Positive);
   --  Mark: the annotation jumped to, marked unresolved when its place cannot be found.
   procedure Jump_To (S : in out Session; Font : in out Textrender.Renderer; Value : Locations.Anchor;
                      Mark : Natural := 0; Defer : Boolean := False);
   procedure Restore (S : in out Session; Font : in out Textrender.Renderer; Value : Locations.Anchor);
   --  Worker phase. The caller owns S exclusively until the result is handed back.
   procedure Prepare (S : in out Session; Path : String; Width, Height : Positive;
                      Defaults : Styles.Preferences := (others => <>));
   procedure Apply_Defaults (S : in out Session; Font : in out Textrender.Renderer;
                             Size : Positive; Publisher : Boolean);
   procedure Finish (S : in out Session; Font : in out Textrender.Renderer);
   procedure Open (S : in out Session; Path : String; Font : in out Textrender.Renderer; Width, Height : Positive);
   --  Area is the page slot's whole width (Styles.Preferences.Area).
   --  Change the reader's language, and with it the rendition (Resize).
   procedure Set_Language (S : in out Session; Font : in out Textrender.Renderer; Value : String);
   --  Where the page area or language makes another of the book's renditions
   --  the one Multiple-Rendition selection chooses, read that one: at the
   --  place its rendition mapping document gives for the page shown, else at
   --  the start of the chapter at the same place in the reading order. The
   --  marks of the rendition left are set aside, those of the one read come
   --  back, and the history is cleared. Nothing changes where it does not
   --  load. Switched tells whether it did.
   procedure Reselect (S : in out Session; Font : in out Textrender.Renderer; Switched : out Boolean);
   --  Lay the page out again at a new size, choosing the rendition again.
   procedure Resize (S : in out Session; Font : in out Textrender.Renderer; Width, Height : Positive;
                     Area : Natural := 0);
   procedure Execute (S : in out Session; Font : in out Textrender.Renderer; Action : Command;
                      Defer : Boolean := False);
   procedure Follow (S : in out Session; Font : in out Textrender.Renderer; Target : Navigation.Link;
                     Defer : Boolean := False);
   --  Go to an EPUB CFI of the book ("epubcfi(/6/4[ch1]!/4/10/3:12)"), its
   --  start for a range; Notice is Invalid_URI where it names no place.
   procedure Go_To_CFI (S : in out Session; Font : in out Textrender.Renderer; Value : String;
                        Defer : Boolean := False);
   --  Forget the book's marks and history and go to the start of its first
   --  linear chapter, which the history does not record. Defer as for Follow.
   procedure Start_Over (S : in out Session; Font : in out Textrender.Renderer; Defer : Boolean := False);
   procedure Activate (S : in out Session; Font : in out Textrender.Renderer; X, Y : Float; Page : Natural := 0);
   --  The link (an element's, or one a drawing draws) at X, Y on the page
   --  (the current one for 0), as Activate would follow it.
   function Link_At (S : Session; X, Y : Float; Page : Natural := 0) return Boolean;
   --  The text of the note the link at X, Y leads to, for showing it without
   --  leaving the page: where the link is a note reference (epub:type
   --  noteref) or leads to a footnote or endnote, and the note has text --
   --  in this chapter, or in the other chapter Prepare_Note last loaded.
   --  "" otherwise, and Activate follows the link as any. At most Max_Note
   --  bytes, cut at a character and marked with an ellipsis.
   Max_Note : constant := 4_000;
   function Note_At (S : Session; X, Y : Float; Page : Natural := 0) return String;
   --  Where the link at X, Y leads into another chapter of the reading order,
   --  load that chapter, unless it is the one loaded last, so that Note_At
   --  can show a note there. Nothing while a chapter loads in the
   --  background, or when that chapter cannot be loaded.
   procedure Prepare_Note (S : in out Session; X, Y : Float; Page : Natural := 0);
   --  As Prepare_Note, but in the background: where that would load a
   --  chapter, set Look_Note pending for it and return True; the caller runs
   --  it as any operation, and Note_At shows the note once it is collected.
   --  False, and nothing pending, while another operation is pending or a
   --  chapter loads, or where Prepare_Note would load none.
   function Ask_Note (S : in out Session; X, Y : Float; Page : Natural := 0) return Boolean;

   --  Reading time. Whether some chapter of the reading order is not yet
   --  counted (and nothing is pending), for Count_Words, which counts them
   --  in the background and keeps those it counted where it is stopped.
   function Wants_Words (S : Session) return Boolean;
   --  Count the words left in the chapter from the page shown, and those on
   --  it, where the page or chapter changed since.
   procedure Update_Pace (S : in out Session);
   --  Whether every chapter of the reading order is counted, so that
   --  Book_Words_Left is known.
   function Words_Known (S : Session) return Boolean;
   --  The words left from the page shown to the end of the reading order:
   --  this chapter's (Chapter_Left, after Update_Pace) and the later ones'.
   function Book_Words_Left (S : Session) return Natural
     with Pre => Words_Known (S);

   --  The longest side a picture is decoded at for the viewer.
   Viewer_Side : constant := 2048;
   --  The picture under X, Y on Page (0: the session's) where nothing there
   --  is a link, the picture's own or one drawn in it: its node, else 0.
   function Picture_At (S : Session; X, Y : Float; Page : Natural := 0) return Natural;
   --  The video (its element, a key of Doc.Videos) at X, Y of the page
   --  shown (or Page), unless it is a link's; 0 for none.
   function Video_At (S : Session; X, Y : Float; Page : Natural := 0) return Natural;
   --  Whether the element Node has a glyph on a page from First to Last.
   function On_Pages (S : Session; Node : Positive; First, Last : Natural) return Boolean;
   --  Where the element Node is on Page (0: the session's), in the page's
   --  coordinates as Video_At takes them: its first glyph's place and its
   --  row's size. Found False where it is not on that page.
   procedure Box_Of
     (S : Session; Node : Positive; X, Y, Width, Height : out Float; Found : out Boolean; Page : Natural := 0);
   --  The first video on the page shown (or Page); 0 for none.
   function First_Video (S : Session; Page : Natural := 0) return Natural;
   --  The first picture on Page (0: the session's), for the keyboard: its
   --  node, else 0.
   function First_Picture (S : Session; Page : Natural := 0) return Natural;
   --  Show picture Node of the chapter shown in the viewer: at once at the
   --  size the page has it, and where it is a file of the book, decoded
   --  again at Viewer_Side in the background. True when that is pending
   --  (Look_Picture), for the caller to run as any operation; False while
   --  another operation is pending or a chapter loads, or for a drawing in
   --  the chapter itself, which keeps the page's size.
   function View_Picture (S : in out Session; Node : Positive) return Boolean;
   procedure Close_Picture (S : in out Session);
   --  Whether a picture of the chapter shown is in the viewer.
   function Viewing (S : Session) return Boolean;
   --  The picture in the viewer: Large once decoded, else the page's.
   function Viewed_Picture (S : Session) return Media.Picture
     with Pre => Viewing (S);
   --  Its alternative text, "" for none.
   function Picture_Name (S : Session) return String
     with Pre => Viewing (S);
   --  A drawing's link at X, Y over glyph G (a picture): its index in the
   --  picture's links, the last drawn there, 0 for none.
   function Drawn_Link (S : Session; G : Positive; X, Y : Float) return Natural;
   procedure Activate (S : in out Session; Font : in out Textrender.Renderer; X, Y : Float; Page : Natural;
                       Web_Address : out Ada.Strings.Unbounded.Unbounded_String; Defer : Boolean := False);
   procedure Drag (S : in out Session; X1, Y1, X2, Y2 : Float;
                   Page_1, Page_2 : Natural := 0);
   function Selected_Text (S : Session) return String;
   --  The same selection as an HTML fragment (Documents.Own_HTML); text
   --  selected in other chapters, kept as plain text, a paragraph a line.
   function Selected_HTML (S : Session) return String;
   --  Select what is under (X, Y) on Page (0: the page shown), as a double
   --  or triple click does: its word (UAX #29), or with Paragraph its whole
   --  paragraph (between line breaks). Off the text, nothing changes.
   procedure Select_Around (S : in out Session; X, Y : Float; Page : Natural := 0; Paragraph : Boolean := False);
   --  Put the reading caret at byte Offset of this chapter's visible text,
   --  at most its end, clearing the selection.
   procedure Set_Caret (S : in out Session; Offset : Natural);
   --  The caret's byte offset in this chapter, -1 where it is in no other
   --  or was never set.
   function Caret_At (S : Session) return Integer is
     (if S.Caret_Chapter /= 0 and then S.Caret_Chapter = Natural (S.Doc.Occurrence) then S.Caret else -1);
   function Find (S : in out Session; Font : in out Textrender.Renderer; Query : String;
                  Reverse_Order : Boolean := False) return Boolean;
end Books.Reader;
