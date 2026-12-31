--  A passage copied as a quote: in the quotation marks its language uses,
--  with the book's author and title after it.
package Books.Quotes is

   --  The quotation marks that open and close a quote in Language (a BCP 47
   --  tag; its primary subtag decides): “ ” where none is known.
   function Opening (Language : String) return String;
   function Closing (Language : String) return String;

   --  The quote as text: the passage, its white space at either end left
   --  out, in Language's quotation marks, then a line "— Author, Title"
   --  (the author left out where empty, the line where both are).
   function Plain (Passage, Author, Title, Language : String) return String;

   --  The quote as HTML: a blockquote of the passage's paragraphs (its
   --  lines), in Language, then the line with the title as a cite element.
   function HTML (Passage, Author, Title, Language : String) return String;

end Books.Quotes;
