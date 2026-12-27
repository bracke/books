--  The sentences of a chapter's text, for reading it aloud a sentence at a
--  time. A sentence ends after a full stop, question or exclamation mark or
--  ellipsis that whitespace or the text's end follows, closing quotation
--  marks and brackets after it included; at a line break, as between
--  paragraphs and headings; or, where none comes, at the last space before
--  Max_Length bytes. A full stop after an initial ("J."), after a common
--  abbreviation ("Dr.", "e.g.", "z.B.") or before a word in lower case ends
--  no sentence.
package Books.Sentences is
   Max_Length : constant := 2_000;

   --  The first sentence of Text at or after byte offset From (0 for its
   --  first byte), as the offsets [First, Limit) with the whitespace before
   --  it left out; False when only whitespace is left.
   function Next (Text : String; From : Natural; First, Limit : out Natural) return Boolean;
end Books.Sentences;
