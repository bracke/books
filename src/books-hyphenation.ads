--  Where a word may be hyphenated: Liang's patterns, as TeX uses them, from
--  the hyph-utf8 collection in share/hyphenation, one language a file. A
--  language's patterns are read the first time a word of it is hyphenated
--  and kept for the rest of the run; tasks share them.
package Books.Hyphenation is
   --  Breaks (K): a hyphen may follow the word's Kth character.
   type Breaks is array (Positive range <>) of Boolean;

   --  The pattern file for a BCP 47 language tag ("en-GB" gives "en-gb"), or
   --  "" when Books has none for the language.
   function Patterns_For (Language : String) return String;

   --  Where Word, a word of Language, may take a hyphen: none when Books has
   --  no patterns for the language, the word is too short, longer than
   --  Max_Word characters, or its patterns cannot be read.
   Max_Word : constant := 64;
   function Hyphenate (Language : String; Word : Wide_Wide_String) return Breaks
     with Post => Hyphenate'Result'First = 1 and then Hyphenate'Result'Length = Word'Length;

   --  Read the pattern files from Path rather than beside the program.
   procedure Set_Directory (Path : String);
end Books.Hyphenation;
