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

   --  The fewest characters a word of Language keeps before and after a
   --  hyphen, as its patterns' authors give them; 2 and 2 for a language
   --  without patterns.
   procedure Minima (Language : String; Left, Right : out Positive);
   --  Whether Language's patterns mark where a line may break between words
   --  written without spaces, drawn with no hyphen and taken whatever the
   --  hyphens property says: Thai.
   function Breaks_Words (Language : String) return Boolean;

   --  Calls Mark (K) for each K where a hyphen may follow the Kth of the
   --  Length characters of a word of Language, which Letter (K) gives in
   --  order. A word of any length is taken, a window of it at a time. None
   --  is marked when Books has no patterns for the language, the word is
   --  shorter than its minima allow, or its patterns cannot be read.
   procedure Hyphenate
     (Language : String;
      Length   : Natural;
      Letter   : not null access function (K : Positive) return Wide_Wide_Character;
      Mark     : not null access procedure (K : Positive));

   --  Where Word, a word of Language, may take a hyphen, as the procedure
   --  marks them.
   function Hyphenate (Language : String; Word : Wide_Wide_String) return Breaks
     with Post => Hyphenate'Result'First = 1 and then Hyphenate'Result'Length = Word'Length;

   --  Read the pattern files from Path rather than beside the program.
   procedure Set_Directory (Path : String);
end Books.Hyphenation;
