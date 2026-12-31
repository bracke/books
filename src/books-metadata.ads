with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.XML;

--  A package document's metadata as a reader shows it: EPUB 3's refining
--  metas (title-type, display-seq, role, file-as, alternate-script,
--  identifier-type, collection-type and group-position) and EPUB 2's opf:role,
--  opf:file-as, opf:scheme and opf:event attributes, with Calibre's series
--  metas, which many EPUB 2 books carry.
package Books.Metadata is
   subtype Text is Ada.Strings.Unbounded.Unbounded_String;

   --  A value in another script or language: alternate-script's xml:lang
   --  and text.
   type Alternate is record
      Language, Value : Text;
   end record;
   package Alternates is new Ada.Containers.Vectors (Positive, Alternate);

   --  A creator or contributor: Role is a MARC relator code in lower case,
   --  "" when none is given.
   type Person is record
      Name, File_As, Role : Text;
      Scripts : Alternates.Vector;
   end record;
   package People is new Ada.Containers.Vectors (Positive, Person);
   package Texts is new Ada.Containers.Vectors (Positive, Text, Ada.Strings.Unbounded."=");

   --  At most this many creators, contributors, titles, languages and
   --  subjects are kept, and at most Max_Value bytes of each value, at most
   --  Max_Description of a description or accessibility summary.
   Max_Entries : constant := 64;
   Max_Value : constant := 1_024;
   Max_Description : constant := 8_192;

   type Book_Metadata is record
      --  The main title (title-type main, else the first title) and the
      --  first subtitle.
      Title, Subtitle : Text;
      Title_Scripts : Alternates.Vector;
      --  In display-seq order where it is given, else as the package lists
      --  them.
      Creators, Contributors : People.Vector;
      Languages, Subjects : Texts.Vector;
      Publisher, Date, Modified, Rights, Source : Text;
      --  ISBN, from identifier-type, opf:scheme or a urn:isbn: value.
      ISBN : Text;
      --  The series and the book's place in it (belongs-to-collection of
      --  collection-type series, or calibre:series and calibre:series_index).
      Series, Series_Position : Text;
      --  As plain text: markup in it is removed, its white space collapsed.
      Description, Accessibility_Summary : Text;
   end record;

   --  The metadata of the package Tree, whose metadata element is Tree
   --  (Metadata); empty for 0.
   function Read (Tree : XML.Elements.Vector; Metadata : Natural) return Book_Metadata;

   --  The creators who are authors (role aut, or none given), else all the
   --  creators, their names joined by ", ".
   function Authors (Item : Book_Metadata) return String;

   --  Value, or its alternate in Language (a BCP 47 tag; its primary
   --  subtag matching an alternate's is enough) where one is given.
   function In_Language (Value : Text; Scripts : Alternates.Vector; Language : String) return String;

   --  Text with its markup removed: tags dropped, the entities of HTML's
   --  escaping decoded, white space collapsed, at most Limit bytes cut at a
   --  character's start.
   function Plain (Raw : String; Limit : Positive) return String;
end Books.Metadata;
