with Books.Errors;
with Books.Reader;

--  A book's marks in other readers' files, written out and taken in.
--
--  Calibre: the viewer's exported highlights (.calibre_highlights), JSON of
--  {"version": 1, "type": "calibre_highlights", "highlights": [...]}, each
--  with its spine_index (from 0), spine_name and CFIs of the content
--  document from its root ("/2" the html element). Highlights in one
--  chapter only: calibre has none across chapters.
--
--  KOReader: the sidecar metadata.epub.lua beside a book, in <book>.sdr,
--  a Lua table of "annotations", each with XPointers (Books.CFI) in pos0,
--  pos1 and page, its text, note, color, drawer and datetime (local time);
--  a bookmark has page alone and no drawer. Its older "bookmarks" list is
--  taken in too.
--
--  Readwise: a CSV of the highlights, with the columns Highlight, Title,
--  Author and Note, for note-taking apps that take Readwise's import.
--
--  Books: the JSON Books itself exports (Storage.Export), for this book.
package Books.Exchange is

   type Format is (Books_JSON, Markdown, Calibre, KOReader, Readwise);

   --  The format a path's extension names: .calibre_highlights, .lua, .csv,
   --  .md or .json; for another, Markdown where Markdown, else Books_JSON.
   function Format_Of (Path : String; Markdown : Boolean) return Format;

   --  The marks as each format writes them. Marks that do not resolve in
   --  their chapters, or that a format cannot hold, are left out.
   function Calibre_Text (S : in out Reader.Session) return String;
   function KOReader_Text (S : in out Reader.Session) return String;
   function Readwise_Text (S : Reader.Session) return String;

   --  Write S's marks to Path in format Kind (Books_JSON and Markdown as
   --  Storage.Export writes them). False where Path is the book or an EPUB,
   --  S is not open, or the file cannot be written. For KOReader, the
   --  folder Path is in is made where it is a missing <book>.sdr.
   function Export (S : in out Reader.Session; Path : String; Kind : Format; Replace : Boolean := False)
                    return Boolean;

   --  Take in the marks of a Calibre, KOReader or Books file at Path: each
   --  found where its position says, or where its text is in its chapter
   --  (the nearest place, where there are several), and added unless S has
   --  it already. Status is Marks_Imported where Added is not 0,
   --  Nothing_Imported where the file held none new, Too_Large where S
   --  would hold more than 256, Unreadable_Marks where it is none of these
   --  formats or none of its marks is found, Read_Error where it cannot be
   --  read.
   procedure Import (S : in out Reader.Session; Path : String; Added : out Natural; Status : out Errors.Code);

   --  Import, of a file's contents.
   procedure Import_Text (S : in out Reader.Session; Data : String; Added : out Natural; Status : out Errors.Code);

end Books.Exchange;
