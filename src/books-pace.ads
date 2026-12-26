--  Reading time: words counted in a chapter's text, a reading speed learned
--  from the reader's own page turns, and the time left at that speed.
package Books.Pace is
   --  Words per minute before any page turn is learned from: a common adult
   --  speed for prose.
   Default_Speed : constant := 250;
   subtype Speed is Positive range 50 .. 2_000;
   --  Words in UTF-8 Text: runs of characters other than white space, with
   --  each Han ideograph, kana and other character of a script written
   --  without spaces counted as a word of its own; the mark that stands in
   --  for a picture is none.
   function Words (Text : String) return Natural;
   --  Current, moved a quarter of the way to the speed a page of Count words
   --  read in Seconds shows: unchanged where the page was too short to say
   --  (under 20 words), turned within 2 seconds (skimmed or skipped) or left
   --  open over 10 minutes (put down), or read at a speed outside Speed.
   function Learn (Current : Speed; Count : Natural; Seconds : Duration) return Speed;
   --  Minutes Count words take at Rate, rounded up.
   function Minutes (Count : Natural; Rate : Speed) return Natural is
     ((Count + Rate - 1) / Rate);
end Books.Pace;
