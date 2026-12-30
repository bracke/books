with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

--  The windows and tabs open when Books last ended, as Files keeps its own
--  (Files.Session): written to session.conf in the state folder when the
--  last window goes, with every window going then, and taken once by a
--  start that names no book, which opens them again. For each window a line
--  "window", then a line a tab ("tab=" and its book), in order, and its shown
--  one ("active=" and its number). The tabs closed in it, which can still be
--  opened again, follow as "closed=", the place each had among the tabs, a
--  colon and its book, the last one closed last. What else a tab, open or
--  closed, opens again with comes after its line: "back=" and "forward=" a
--  place its history goes to, the chapter and offset with a colon between,
--  the oldest first, and "selected=" the chapter, start and end of what was
--  selected. Where each book was left is kept with the book
--  (Books.Storage), not here.
package Books.Sessions is

   use Ada.Strings.Unbounded;

   --  A place in a book: its chapter in the reading order and an offset in
   --  that chapter's text, as Reader.Location.
   type Place is record
      Chapter : Positive := 1;
      Offset : Natural := 0;
   end record;

   package Place_Vectors is new Ada.Containers.Vectors (Positive, Place);

   --  A tab as it opens again: its book, where Back and Forward go, and what
   --  was selected (Chapter 0 for nothing).
   type Kept_Tab is record
      Path : Unbounded_String;
      Back, Forward : Place_Vectors.Vector;
      Chapter : Natural := 0;
      First, Limit : Natural := 0;
   end record;

   package Tab_Vectors is new Ada.Containers.Vectors (Positive, Kept_Tab);

   --  A tab closed, and its place among the tabs.
   type Closed_Book is record
      Tab : Kept_Tab;
      Place : Positive := 1;
   end record;

   package Closed_Vectors is new Ada.Containers.Vectors (Positive, Closed_Book);

   --  One window's tabs, its shown one, and the tabs closed in it.
   type Saved_Window is record
      Tabs : Tab_Vectors.Vector;
      Active : Positive := 1;
      Closed : Closed_Vectors.Vector;
   end record;

   package Window_Vectors is new Ada.Containers.Vectors (Positive, Saved_Window);

   --  How much a session holds: as many windows as a start opens again, tabs
   --  as a window holds, closed tabs as a window keeps, places a history
   --  keeps (Reader's); and the text Take reads.
   Max_Windows : constant := 16;
   Max_Tabs : constant := 32;
   Max_Closed : constant := 25;
   Max_History : constant := 256;
   Max_Text : constant := 1_048_576;

   --  A tab of Path alone.
   function Plain (Path : String) return Kept_Tab;

   --  The file's text for Windows. A book whose name holds a line end is
   --  left out, with the shown tab's number following. What tabs open again
   --  with beside their books is written while the text stays within
   --  Max_Text, for the open ones first, then the last ones closed.
   function Text_Of (Windows : Window_Vectors.Vector) return String;

   --  The windows a session file's text names. Lines it does not know are
   --  passed over, a shown tab out of range is the first, and tabs before
   --  any "window" line are a first window's. A window naming no tab is left
   --  out, and what is past the limits above.
   function Parse (Text : String) return Window_Vectors.Vector;

   --  Keep Windows for the next start in Folder. A write that fails keeps
   --  the old file; it is not reported: nothing is lost but the tabs.
   procedure Save (Folder : String; Windows : Window_Vectors.Vector);

   --  The windows kept in Folder, with only the books still there (a shown
   --  tab whose book is gone gives way to the first, a window with none is
   --  left out), and the file removed: taken once, so a second Books
   --  started meanwhile opens as a plain start does.
   function Take (Folder : String) return Window_Vectors.Vector;

   --  Where the session is kept in Folder.
   function Path_For (Folder : String) return String;

end Books.Sessions;
