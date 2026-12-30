with Ada.Calendar;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Ordered_Maps;
with Ada.Strings.Unbounded;
with Books.Files;

--  Reading statistics: how long the reader reads each day and each book,
--  and which books they finished. Time counts between two reading actions
--  (a page turn or a scroll) up to Max_Gap apart; a longer pause counts
--  nothing. Kept in statistics.json beside the settings, schema 1.
package Books.Statistics is
   --  A local calendar day, as days since 1970-01-01, up to the year 2200;
   --  No_Day for none.
   subtype Day is Integer range -1 .. 84_371;
   No_Day : constant Day := Day'First;
   Max_Gap : constant Duration := 600.0;
   --  The days kept, back from the latest, and the books kept, the ones
   --  read longest ago dropped first.
   Keep_Days : constant := 400;
   Max_Books : constant := 2_000;
   Max_Seconds : constant := 86_400;  --  A day holds no more.

   type Book_Record is record
      Seconds : Natural := 0;
      Finished, Last : Day := No_Day;
   end record;
   package Day_Maps is new Ada.Containers.Ordered_Maps (Day, Natural);
   package Book_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, Book_Record);
   type Log is record
      Days : Day_Maps.Map;
      Books : Book_Maps.Map;
      Dirty : Boolean := False;
      --  The file's text as this Books last read or wrote it: what another
      --  Books counted since is told from it.
      Kept : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  The local day of Moment.
   function Day_Of (Moment : Ada.Calendar.Time) return Day;
   --  The first day of the year Today is in.
   function Year_Start (Today : Day) return Day;
   --  Today as ISO 8601: 2026-12-26.
   function Image (Of_Day : Day) return String;
   --  The seconds a gap between two reading actions counts.
   function Counted (Gap : Duration) return Natural;

   --  Count Seconds of reading book Book (its storage key) on day On.
   procedure Add (L : in out Log; Book : String; On : Day; Seconds : Natural);
   --  Book was finished on day On; the first such day is kept.
   procedure Finish (L : in out Log; Book : String; On : Day);

   --  The seconds read from day From to day To, both included.
   function Between (L : Log; From, To : Day) return Natural;
   function Total (L : Log) return Natural;
   --  The days read in a row up to Today, or up to yesterday if Today has none.
   function Streak (L : Log; Today : Day) return Natural;
   --  The books finished from day From to day To, both included.
   function Finished_Between (L : Log; From, To : Day) return Natural;
   function Book (L : Log; Key : String) return Book_Record;

   --  Where the reader was at the last reading action, and when.
   type Tracker is record
      Key : Ada.Strings.Unbounded.Unbounded_String;
      Chapter, Page, Scroll : Natural := 0;
      Since : Ada.Calendar.Time;
   end record;
   --  The reading tracked by T stops at Now, as when the book closes or
   --  Books quits: the time since its last action counts for its book.
   procedure Stop (T : in out Tracker; L : in out Log; Now : Ada.Calendar.Time);
   --  Book Key is closed at Now: where T tracks it, its reading stops.
   procedure Close (T : in out Tracker; L : in out Log; Key : String; Now : Ada.Calendar.Time);
   --  The reader shows page Page of chapter Chapter of book Key, scrolled to
   --  Scroll, at Now: where that moved, the time since the last action
   --  counts for the book it was in, this one or another. At_End: the book's end is shown, which
   --  finishes it once a minute of it has been read.
   procedure Note (T : in out Tracker; L : in out Log; Key : String; Chapter, Page, Scroll : Natural;
                   Now : Ada.Calendar.Time; At_End : Boolean);

   function Encode (L : Log) return String;
   --  False, with L empty, for data that is not a statistics file of schema 1.
   function Decode (Data : String; L : out Log) return Boolean;
   --  Read statistics.json, or its .bak where it is damaged; an empty log
   --  where there is none. False where neither can be read.
   function Load (Store : Files.Owner; L : out Log) return Boolean;
   --  Write L where it changed, the file before it kept as .bak. What
   --  another Books counted since this one last read or wrote the file is
   --  taken in first (Merge).
   function Save (Store : Files.Owner; L : in out Log) return Boolean;
   --  Base, Mine and Theirs merged: the time Mine counted since Base added to
   --  Theirs', each day and each book; a book's last day the later, the day
   --  it was first finished the earlier.
   function Merge (Base, Mine, Theirs : Log) return Log;
end Books.Statistics;
