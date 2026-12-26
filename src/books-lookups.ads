with Ada.Strings.Unbounded;
with Books.Dictionaries;
with Books.Online;

--  Lookups run away from the window: the local dictionaries first, the web
--  only when the reader asks. One worker runs at a time and ends when no
--  lookup waits, so quitting waits at most for the lookup under way.
package Books.Lookups is
   type State is (Idle, Looking, Found_Local, Missing_Local, Found_Web, Missing_Web, Failed_Web);
   type Source is (Local, Web);

   type Answer is record
      Word : Ada.Strings.Unbounded.Unbounded_String;
      Status : State := Idle;
      Text : Ada.Strings.Unbounded.Unbounded_String;
      --  For a local answer, how many dictionaries there are; for one from
      --  the web, the site it came from.
      Dictionaries : Natural := 0;
      Site : Online.Site := Online.Wiktionary;
   end record;

   --  Where the local dictionaries are looked for; read on the next lookup.
   procedure Use_Folders (Folders : Books.Dictionaries.Folder_Lists.Vector);

   --  Look Word up, replacing any lookup asked for before: its answer is
   --  never given.
   procedure Ask (Word, Language : String; From : Source);

   --  The answer to the last Ask, once, when it has come.
   function Take (Result : out Answer) return Boolean;

   --  Whether a lookup is still under way.
   function Busy return Boolean;
end Books.Lookups;
