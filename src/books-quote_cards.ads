with Books.Errors;
with Books.Reader;
with Imagelib;
with Textrender;

--  A passage as a picture to share: a card of the passage in its
--  language's quotation marks over the book's author and title, laid out
--  by the reader's layout in the reader's font and drawn without the GPU,
--  each glyph's coverage taken from the font's atlas and blended over the
--  card's paper.
package Books.Quote_Cards is
   --  The card's width, in pixels; its height follows the passage.
   Card_Width : constant := 1080;
   --  The tallest card, in pixels: a passage longer than fits is cut.
   Most_Height : constant := 3240;
   --  The most of a passage a card shows, in bytes: a longer one is cut at a
   --  word, with an ellipsis.
   Most_Passage : constant := 1200;

   --  The card's document: the passage (cut to Most_Passage, its paragraphs
   --  kept) in Language's quotation marks, then "— Author, Title".
   function Markup (Passage, Author, Title, Language : String) return String;

   --  The card of Passage for S's book, drawn with Font (loaded at
   --  Layout.Raster_Size, as the reader's is).
   --  @param Picture Receives the card, four bytes a pixel (red, green,
   --  blue, alpha), top row first; empty unless Status is OK.
   --  @param Status OK; No_Selection for a passage of no text; Read_Error
   --  while the book is loading, or where the card cannot be laid out.
   procedure Draw
     (S : in out Reader.Session; Font : in out Textrender.Renderer; Passage, Author, Title, Language : String;
      Picture : out Imagelib.Image; Status : out Errors.Code);

   --  Picture as a PNG file's bytes.
   function PNG (Picture : Imagelib.Image) return String
     with Pre => Picture.Width > 0 and then Picture.Height > 0;
end Books.Quote_Cards;
