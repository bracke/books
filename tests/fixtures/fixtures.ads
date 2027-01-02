with Ada.Strings.Unbounded;
package Fixtures is
   type Variant is (Basic, Descriptor, Zip64, Bad_CRC, Truncated, Duplicate, Unsafe, Encrypted,
                    Bad_Offset, Oversized, Bad_Mime, Bad_Size, DRM, No_Container,
                    Wrong_Method, Many, Long_Mime, Deflated_Mime, Long_Names,
                    --  The book's files inside one <title>.epub/ folder, as a zipped
                    --  Apple Books package; then with a stray entry outside it,
                    --  and with the bookmarks file Calibre adds outside it.
                    Wrapped, Wrapped_Stray, Wrapped_Calibre);
   Chapter : constant String :=
     "<html xmlns=""http://www.w3.org/1999/xhtml""><head><title>One</title></head>"
     & "<body><h1 id=""one"">One</h1><p>Hello, reader.</p></body></html>";

   OPF : constant String :=
     "<package xmlns=""http://www.idpf.org/2007/opf"" version=""3.0"" unique-identifier=""id"">"
           & "<metadata xmlns:dc=""http://purl.org/dc/elements/1.1/""><dc:title>Fixture</dc:title>"
           & "<dc:identifier id=""id"">urn:example:books</dc:identifier><dc:language>en</dc:language>"
           & "<meta property=""dcterms:modified"">2026-01-01T00:00:00Z</meta></metadata><manifest>"
           & "<item id=""n"" href=""nav.xhtml"" media-type=""application/xhtml+xml"" properties=""nav""/>"
           & "<item id=""c"" href=""one.xhtml"" media-type=""application/xhtml+xml""/>"
           & "</manifest><spine><itemref idref=""c""/></spine></package>";

   --  Build an entire small synthetic EPUB in memory with fixed DOS timestamps.
   Nav : constant String :=
     "<html xmlns=""http://www.w3.org/1999/xhtml"" xmlns:epub=""http://www.idpf.org/2007/ops"">"
           & "<head><title>Contents</title></head><body><nav epub:type=""toc""><ol>"
           & "<li><a href=""one.xhtml#one"">One</a></li></ol></nav></body></html>";
   function Build
     (Kind : Variant := Basic; Package_XML : String := OPF; Navigation_XML : String := Nav;
      Chapter_XML : String := Chapter; CSS : String := ""; Picture : String := "";
      Encryption : String := ""; Container_XML : String := ""; Second_Package : String := "";
      Extra : String := ""; Binary_Name : String := ""; Binary : String := "";
      Store_Binary : Boolean := False; Second_Binary_Name : String := ""; Second_Binary : String := "")
      return String;
   --  Container_XML, when given, replaces META-INF/container.xml (which lists
   --  book.opf); Second_Package, when given, is written as two.opf. Extra
   --  holds more files, each its name and content after Separator, so none
   --  of them may hold a NUL; Binary, named Binary_Name where that is not
   --  "", is one more file that may, and Second_Binary (Second_Binary_Name)
   --  another, stored.
   Separator : constant Character := ASCII.NUL;
   --  A file of Extra.
   function File (Name, Content : String) return String is (Separator & Name & Separator & Content);

   --  META-INF/encryption.xml declaring Algorithm for the resource at URI.
   function Encryption_XML (URI, Algorithm : String) return String is
     ("<encryption xmlns=""urn:oasis:names:tc:opendocument:xmlns:container"" "
      & "xmlns:enc=""http://www.w3.org/2001/04/xmlenc#""><enc:EncryptedData>"
      & "<enc:EncryptionMethod Algorithm=""" & Algorithm & """/><enc:CipherData>"
      & "<enc:CipherReference URI=""" & URI & """/></enc:CipherData></enc:EncryptedData></encryption>");
   --  A plain ZIP of Inner as Name, deflated, and of Other as Other_Name
   --  where it is given: a book sent as the one EPUB in another archive.
   function Outer (Inner : String; Name : String := "Book.EPUB"; Other_Name, Other : String := "")
     return String;
   procedure Write (Path : String; Data : String);

   --  A plain ZIP of the members, in their order, deflated: a comic (.cbz)
   --  when they are pictures.
   type Member is record
      Name, Data : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   type Members is array (Positive range <>) of Member;
   function Plain_Zip (Items : Members) return String;
   --  A RAR 4 archive of Items, each stored.
   function Stored_Rar (Items : Members) return String;
   --  A ustar archive of Items, with a folder entry first.
   function Ustar (Items : Members) return String;

   --  A book of two renditions: book.opf ("Fixture", one.xhtml, paragraphs
   --  p1 .. p6 beginning "First" .. "Sixth") and two.opf ("Zweite",
   --  de.xhtml, q1 .. q6 beginning "Erste" .. "Sechste"), the second chosen
   --  by Selection. Its rendition mapping document map.xhtml pairs p3 with
   --  q3 by epub:rendition and p5 with q6 by CFIs into the packages, unless
   --  Mapping is False. Each has a second chapter, end.xhtml ("End") and
   --  ende.xhtml ("Ende").
   function Renditions (Selection : String := "rendition:media=""(min-width: 1000px)""";
                        Mapping : Boolean := True) return String;
end Fixtures;
