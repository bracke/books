with Books.Styles;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Containers;
with Books.Documents;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Metadata;
with Books.Publications; use Books.Publications;
with Books.Types;
with Fixtures;

procedure Test_Publications is
   use type Books.Types.Occurrence_ID;
   Name : constant String := "obj/package-test.epub";
   Book : Books.Containers.Source;
   Stop : Books.Jobs.Cancellation;
   P : Publication;
   Status : Code;

   --  The fixture package with From replaced by Into, and From_2 by Into_2.
   function Edited (From, Into, From_2, Into_2 : String) return String is
      Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, From);
      Once : constant String := Ada.Strings.Fixed.Replace_Slice (Fixtures.OPF, Start, Start + From'Length - 1, Into);
      Second : constant Natural := (if From_2 = "" then 0 else Ada.Strings.Fixed.Index (Once, From_2));
   begin
      return (if Second = 0 then Once else Ada.Strings.Fixed.Replace_Slice (Once, Second, Second + From_2'Length - 1,
                                                                             Into_2));
   end Edited;

   procedure Check (From, Into : String; Expected : Code := Invalid_Package; From_2, Into_2 : String := "") is
      OPF : constant String := Edited (From, Into, From_2, Into_2);
   begin
      Fixtures.Write (Name, Fixtures.Build (Package_XML => OPF));
      Books.Containers.Open (Book, Name, Stop, Status);
      Assert (Status = OK, "open");
      Load (Book, Stop, P, Status);
      Assert (Status = Expected, From & " " & Status'Image);
      Assert (P.Spine.Is_Empty = (Status /= OK), "no partial spine");
   end Check;
begin
   Check ("<spine>", "<spine page-progression-direction='rtl'><itemref idref='c' linear='no'/>", OK);
   Assert (P.Spine.Last_Index = 2 and then P.RTL and then not P.Spine (1).Linear and then P.Spine (2).Linear
           and then P.Spine (1).ID /= P.Spine (2).ID, "occurrences");
   Assert (P.Title = "Fixture" and then P.Navigation = "nav.xhtml" and then P.Identifier = "urn:example:books"
           and then P.Manifest (To_Unbounded_String ("c")).Path = "one.xhtml", "metadata");
   Check ("3.0", "2.0", OK);
   --  An earlier version is attempted, a later minor one read, a later major
   --  one or a version that is no number refused.
   Check ("3.0", "0", OK);
   Check ("3.0", "1.0", OK);
   Check ("3.0", "3.3", OK);
   Check ("3.0", "4.0", Unsupported_Content);
   Check ("3.0", "3.x", Unsupported_Content);
   Check ("3.0", "", Unsupported_Content);
   Check ("3.0", "3.", Unsupported_Content);
   Check ("<manifest>", "<manifest><item id='absent' href='absent.svg' media-type='image/svg+xml'/>");
   Load (Book, Stop, P, Status, Allow_Missing_Images => True);
   Assert (Status = OK and then P.Missing_Images = 1, "reader tolerates missing optional illustrations");
   Check ("http://www.idpf.org/2007/opf", "urn:wrong");
   Check ("<manifest>", "<manifest/><manifest>");
   Check ("<spine>", "<spine toc='n'>", OK);
   Assert (P.NCX = "nav.xhtml", "spine toc reference");
   Check ("<spine>", "<spine><itemref idref='absent'/>");
   Check ("<itemref ", "<itemref linear='no' ");
   Check ("<dc:title>", "<dc:creator>Author</dc:creator><dc:title>", OK);
   Assert (P.Creator = "Author", "creator");
   Check ("unique-identifier=""id""", "unique-identifier=''");
   --  A package without dc:language opens, the book of no language.
   Check ("<dc:language>en</dc:language>", "", OK);
   Assert (P.Language = "" and then P.Info.Languages.Is_Empty, "no language");
   Check ("properties=""nav""", "properties=' x nav y'", OK);
   Assert (P.Navigation = "nav.xhtml", "property tokens");
   Check ("id=""c""", "id='c' properties='nav'");
   --  An SVG content document is a chapter; another type needs a fallback.
   Check ("id=""c"" href=""one.xhtml"" media-type=""application/xhtml+xml""",
          "id='c' href='one.xhtml' media-type='image/svg+xml'", OK);
   Assert (P.Spine (1).Reference = "c", "an SVG chapter");
   Check ("id=""c"" href=""one.xhtml"" media-type=""application/xhtml+xml""",
          "id='c' href='one.xhtml' media-type='application/x-apple-diskimage'", Unsupported_Content);
   Check ("id=""c"" href=""one.xhtml"" media-type=""application/xhtml+xml""",
          "id='c' href='one.xhtml' media-type='application/x-apple-diskimage' fallback='n'", OK);
   Assert (P.Spine (1).Reference = "n", "fallback");
   Check ("Fixture", "M&#xFC;ller", OK);
   Assert (Length (P.Title) = 7, "Unicode title");
   Check ("3.0", "4.0", Unsupported_Content);
   Check ("id=""n""", "id='c'");
   Check ("id=""c""", "id='c' fallback='c'");
   Check ("id=""c""", "id='c' fallback='absent'");
   Check ("one.xhtml", "../outside");
   Check ("idref=""c""", "idref='absent'");
   Check ("<spine><itemref idref=""c""/></spine>", "");
   --  Fixed layout: the package's rendition:layout and viewport, each
   --  spine item's override, and viewport declarations.
   Check ("</metadata>", "<meta property='rendition:layout'>pre-paginated</meta>"
          & "<meta property='rendition:viewport'>width=1200, height=1600</meta></metadata>", OK);
   Assert (P.Fixed_Default and then P.Spine (1).Fixed and then P.Viewport_Width = 1200
           and then P.Viewport_Height = 1600, "a fixed-layout package");
   Check ("</metadata>", "<meta property='rendition:layout'>pre-paginated</meta></metadata>", OK,
          "<spine>", "<spine><itemref idref='c' properties='rendition:layout-reflowable'/>");
   Assert (P.Fixed_Default and then not P.Spine (1).Fixed and then P.Spine (2).Fixed,
           "a reflowable item in a fixed-layout package");
   Check ("<itemref ", "<itemref properties='rendition:layout-pre-paginated' ", OK);
   Assert (not P.Fixed_Default and then P.Spine (1).Fixed, "a fixed item in a reflowable package");
   Check ("</metadata>", "<meta refines='#x' property='rendition:layout'>pre-paginated</meta></metadata>", OK);
   Assert (not P.Fixed_Default and then not P.Spine (1).Fixed, "a refining rendition:layout is not the package's");
   declare
      W, H : Natural;
   begin
      Parse_Viewport ("height = 900 ; Width=600.5", W, H);
      Assert (W = 600 and then H = 900, "viewport" & W'Image & H'Image);
      Parse_Viewport ("width=device-width, initial-scale=1", W, H);
      Assert (W = 0 and then H = 0, "a viewport without numbers");
   end;
   Fixtures.Write (Name, Fixtures.Build (Fixtures.DRM));
   Books.Containers.Open (Book, Name, Stop, Status);
   Load (Book, Stop, P, Status);
   Assert (Status = DRM_Protected, "encryption");
   --  A DRM-protected book is told as one before its other files are read.
   Fixtures.Write (Name, Fixtures.Build (Fixtures.DRM, Package_XML => "<package"));
   Books.Containers.Open (Book, Name, Stop, Status);
   Assert (Status = OK, "open a DRM book with an unreadable package");
   Load (Book, Stop, P, Status);
   Assert (Status = DRM_Protected, "DRM told before the package " & Status'Image);
   --  Obfuscated fonts are read; any other encryption is not.
   declare
      Font_OPF : constant String := Ada.Strings.Fixed.Insert
        (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>"),
         "<item id='f' href='image' media-type='application/vnd.ms-opentype'/>");
      procedure Encrypt (Encryption : String; Expected : Code; Package_XML : String := Font_OPF) is
      begin
         Fixtures.Write (Name, Fixtures.Build (Package_XML => Package_XML, Picture => "x", Encryption => Encryption));
         Books.Containers.Open (Book, Name, Stop, Status);
         Load (Book, Stop, P, Status, Allow_Missing_Images => True);
         Assert (Status = Expected, "encryption " & Encryption & " " & Status'Image);
      end Encrypt;
   begin
      Encrypt ("<encryption xmlns='urn:oasis:names:tc:opendocument:xmlns:container'/>", OK, Fixtures.OPF);
      Encrypt (Fixtures.Encryption_XML ("one.xhtml", "http://www.idpf.org/2008/embedding"), Encrypted,
               Fixtures.OPF);
      Encrypt (Fixtures.Encryption_XML ("absent.otf", "http://ns.adobe.com/pdf/enc#RC"), OK, Fixtures.OPF);
      --  DRM on a resource the book can go without: it opens, the resource
      --  locked; a key alone locks nothing.
      Encrypt (Fixtures.Encryption_XML ("image", "http://www.w3.org/2001/04/xmlenc#aes256-cbc"), OK, Font_OPF);
      Assert (P.DRM = Unnamed_DRM and then P.Manifest (To_Unbounded_String ("f")).Locked
              and then not P.Manifest (To_Unbounded_String ("c")).Locked, "DRM on a font: locked");
      declare
         Read : constant Books.Containers.Resource := Books.Containers.Read (Book, "image", Stop);
      begin
         Assert (Read.Status = DRM_Protected, "a locked resource is not read " & Read.Status'Image);
      end;
      Encrypt ("<encryption xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
               & "xmlns:enc='http://www.w3.org/2001/04/xmlenc#'><enc:EncryptedKey/></encryption>", OK,
               Fixtures.OPF);
      Assert (P.DRM = Unnamed_DRM and then not (for some M of P.Manifest => M.Locked), "a key alone");
      Encrypt ("<other/>", Encrypted, Fixtures.OPF);
      Encrypt (Fixtures.Encryption_XML ("image", "http://www.idpf.org/2008/embedding"), OK);
      Assert (P.Manifest (To_Unbounded_String ("f")).Obfuscated = IDPF
              and then P.Manifest (To_Unbounded_String ("c")).Obfuscated = None, "IDPF font obfuscation");
      Encrypt (Fixtures.Encryption_XML ("image", "http://ns.adobe.com/pdf/enc#RC"), OK,
               Ada.Strings.Fixed.Replace_Slice
                 (Font_OPF, Ada.Strings.Fixed.Index (Font_OPF, "</metadata>"),
                  Ada.Strings.Fixed.Index (Font_OPF, "</metadata>") - 1,
                  "<dc:identifier>URN:UUID:01234567-89AB-cdef-0123-456789abcdef</dc:identifier>"));
      Assert (P.Manifest (To_Unbounded_String ("f")).Obfuscated = Adobe
              and then P.UUID = "urn:uuid:01234567-89ab-cdef-0123-456789abcdef", "Adobe font obfuscation");
      declare
         Data : String (1 .. 1100) := [others => 'A'];
         Valid : Boolean;
      begin
         Deobfuscate (P, To_Unbounded_String ("image"), Data, Valid);
         --  A (41) XOR the UUID's bytes 01 23 45 ... EF, cycled over the first 1024 bytes only.
         Assert (Valid and then Character'Pos (Data (1)) = 16#40#
                 and then Character'Pos (Data (2)) = 16#62#
                 and then Character'Pos (Data (17)) = 16#40#
                 and then Character'Pos (Data (1024)) = 16#AE#
                 and then Data (1025 .. 1100) = [1025 .. 1100 => 'A'], "Adobe key and span");
         Deobfuscate (P, To_Unbounded_String ("one.xhtml"), Data (1 .. 4), Valid);
         Assert (Valid and then Character'Pos (Data (1)) = 16#40#, "unobfuscated resources unchanged");
         P.UUID := To_Unbounded_String ("urn:uuid:not-hex");
         Deobfuscate (P, To_Unbounded_String ("image"), Data, Valid);
         Assert (not Valid, "an Adobe font needs a UUID");
      end;
   end;
   --  The DRM scheme is named by what it keeps in META-INF, so a book it
   --  refuses says which; a book with a chapter left to read opens, its
   --  locked chapters a notice.
   declare
      Locked_One : constant String :=
        Fixtures.Encryption_XML ("one.xhtml", "http://www.w3.org/2001/04/xmlenc#aes128-cbc");
      procedure Scheme (Extra : String; Expected : Code; Package_XML : String := Fixtures.OPF;
                        Encryption : String := Locked_One) is
      begin
         Fixtures.Write (Name, Fixtures.Build (Package_XML => Package_XML, Encryption => Encryption, Extra => Extra));
         Books.Containers.Open (Book, Name, Stop, Status);
         Load (Book, Stop, P, Status);
         Assert (Status = Expected, "scheme " & Expected'Image & " " & Status'Image);
      end Scheme;
      Two_OPF : constant String := Ada.Strings.Fixed.Insert
        (Ada.Strings.Fixed.Insert
           (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "</spine>"), "<itemref idref='t'/>"),
         Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>"),
         "<item id='t' href='two.xhtml' media-type='application/xhtml+xml'/>");
      Two : constant String := Fixtures.File
        ("two.xhtml", "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Second chapter</p></body></html>");
      Doc : Books.Documents.Chapter;
   begin
      Scheme ("", DRM_Protected);
      Scheme (Fixtures.File ("META-INF/rights.xml", "<rights/>"), DRM_Adobe);
      Scheme (Fixtures.File ("META-INF/license.lcpl", "{}"), DRM_LCP);
      Scheme (Fixtures.File ("META-INF/sinf.xml", "<sinf/>"), DRM_Apple);
      Scheme (Fixtures.File ("META-INF/sinf.xml", "<sinf/>") & Fixtures.File ("META-INF/license.lcpl", "{}"),
              DRM_LCP);
      Scheme (Fixtures.File ("META-INF/sinf.xml", "<sinf/>") & Fixtures.File ("META-INF/rights.xml", "<r/>"),
              DRM_Apple);
      Scheme ("", DRM_LCP, Encryption =>
                "<encryption xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
                & "xmlns:enc='http://www.w3.org/2001/04/xmlenc#' xmlns:ds='http://www.w3.org/2000/09/xmldsig#'>"
                & "<enc:EncryptedData><enc:EncryptionMethod Algorithm='http://www.w3.org/2001/04/xmlenc#aes256-cbc'/>"
                & "<ds:KeyInfo><ds:RetrievalMethod URI='license.lcpl#/encryption/content_key'/></ds:KeyInfo>"
                & "<enc:CipherData><enc:CipherReference URI='one.xhtml'/></enc:CipherData></enc:EncryptedData>"
                & "</encryption>");
      Scheme ("", DRM_Protected, Encryption =>
                "<encryption xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
                & "xmlns:enc='http://www.w3.org/2001/04/xmlenc#' xmlns:ds='http://www.w3.org/2000/09/xmldsig#'>"
                & "<enc:EncryptedData><enc:EncryptionMethod Algorithm='http://www.w3.org/2001/04/xmlenc#aes256-cbc'/>"
                & "<ds:KeyInfo><ds:RetrievalMethod URI='keys.xml#/license.lcpl#'/></ds:KeyInfo>"
                & "<enc:CipherData><enc:CipherReference URI='one.xhtml'/></enc:CipherData></enc:EncryptedData>"
                & "</encryption>");
      --  DRM data naming no resource locks nothing.
      Scheme (Fixtures.File ("META-INF/rights.xml", "<rights/>"), OK, Encryption =>
                "<encryption xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
                & "xmlns:enc='http://www.w3.org/2001/04/xmlenc#'><enc:EncryptedData>"
                & "<enc:EncryptionMethod Algorithm='http://www.w3.org/2001/04/xmlenc#aes256-cbc'/>"
                & "</enc:EncryptedData></encryption>");
      Assert (P.DRM = Adobe_ADEPT and then not (for some M of P.Manifest => M.Locked), "DRM naming no resource");
      --  Named where the package cannot be read either.
      Scheme (Fixtures.File ("META-INF/rights.xml", "<rights/>"), DRM_Adobe, Package_XML => "<package");
      --  One chapter locked, one to read.
      Scheme (Two & Fixtures.File ("META-INF/rights.xml", "<rights/>"), OK, Package_XML => Two_OPF);
      Assert (P.DRM = Adobe_ADEPT and then P.Spine.Last_Index = 2
              and then P.Manifest (P.Spine (1).Reference).Locked and then not P.Manifest (P.Spine (2).Reference).Locked,
              "a book with a chapter to read opens");
      Books.Documents.Load (Book, P, 1, Stop, Doc, Status);
      Assert (Status = OK and then Doc.Locked
              and then To_String (Doc.Visible) = Books.Documents.Default_Locked_Text & " (Adobe ADEPT)"
              and then Doc.Generated.Last_Index = 1 and then Doc.Generated (1).First = 0
              and then Doc.Generated (1).Limit = Length (Doc.Visible)
              and then Books.Documents.Is_Generated (Doc, Length (Doc.Visible) - 1),
              "a locked chapter is a notice: " & To_String (Doc.Visible));
      Books.Documents.Load (Book, P, 1, Stop, Doc, Status, Locked_Text => "Gesperrt <&>");
      Assert (Status = OK and then To_String (Doc.Visible) = "Gesperrt <&> (Adobe ADEPT)",
              "in the reader's words: " & To_String (Doc.Visible));
      Books.Documents.Load (Book, P, 2, Stop, Doc, Status);
      Assert (Status = OK and then not Doc.Locked
              and then Ada.Strings.Fixed.Index (To_String (Doc.Visible), "Second chapter") /= 0
              and then Doc.Generated.Is_Empty, "the open chapter is read");
      --  A locked fixed page is a notice laid out as a reflowable chapter.
      Scheme (Two & Fixtures.File ("META-INF/rights.xml", "<rights/>"), OK,
              Package_XML => Ada.Strings.Fixed.Replace_Slice
                (Two_OPF, Ada.Strings.Fixed.Index (Two_OPF, "<itemref idref=""c""/>"),
                 Ada.Strings.Fixed.Index (Two_OPF, "<itemref idref=""c""/>") + 19,
                 "<itemref idref='c' properties='rendition:layout-pre-paginated'/>"));
      Books.Documents.Load (Book, P, 1, Stop, Doc, Status);
      Assert (Status = OK and then P.Spine (1).Fixed and then Doc.Locked and then not Doc.Fixed,
              "a locked fixed page");
      --  Unnamed DRM is not named.
      Scheme (Two, OK, Package_XML => Two_OPF);
      Books.Documents.Load (Book, P, 1, Stop, Doc, Status);
      Assert (To_String (Doc.Visible) = Books.Documents.Default_Locked_Text, "unnamed: " & To_String (Doc.Visible));
      --  Every linear chapter locked: refused.
      Scheme (Two & Fixtures.File ("META-INF/rights.xml", "<rights/>"), DRM_Adobe,
              Package_XML => Two_OPF, Encryption => Ada.Strings.Fixed.Replace_Slice
                (Locked_One, Ada.Strings.Fixed.Index (Locked_One, "</encryption>"),
                 Ada.Strings.Fixed.Index (Locked_One, "</encryption>") - 1,
                 "<enc:EncryptedData><enc:EncryptionMethod Algorithm='x'/><enc:CipherData>"
                 & "<enc:CipherReference URI='two.xhtml'/></enc:CipherData></enc:EncryptedData>"));
      Scheme (Two, DRM_Protected, Package_XML => Ada.Strings.Fixed.Replace_Slice
                (Two_OPF, Ada.Strings.Fixed.Index (Two_OPF, "<itemref idref='t'/>"),
                 Ada.Strings.Fixed.Index (Two_OPF, "<itemref idref='t'/>") + 19, "<itemref idref='t' linear='no'/>"));
   end;
   --  Several renditions: the first package rootfile that loads is read, in
   --  the container's order, and the others are counted.
   declare
      function Container (Rootfiles : String) return String is
        ("<container version='1.0' xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
         & "xmlns:rendition='http://www.idpf.org/2013/rendition'><rootfiles>"
         & Rootfiles & "</rootfiles></container>");
      function Rootfile (Path : String; Kind : String := "application/oebps-package+xml"; Extra : String := "")
                         return String is
        ("<rootfile full-path='" & Path & "' media-type='" & Kind & "' " & Extra & "/>");
      Second : constant String := Edited ("Fixture", "Second", "", "");
      procedure Read (Rootfiles : String; Expected : Code := OK; Package_2 : String := Second;
                      Width : Positive := 800; Language : String := "") is
      begin
         Fixtures.Write (Name, Fixtures.Build (Container_XML => Container (Rootfiles), Second_Package => Package_2));
         Books.Containers.Open (Book, Name, Stop, Status);
         Assert (Status = OK, "open");
         Load (Book, Stop, P, Status, Viewport => (Books.Styles.Preferences'(others => <>) with delta Width => Width),
               Language => Language);
         Assert (Status = Expected, "renditions " & Status'Image);
      end Read;
      Many : Unbounded_String;
   begin
      Read (Rootfile ("two.opf") & Rootfile ("book.opf"));
      Assert (P.Title = "Second" and then P.Rendition = 1 and then P.Alternatives = 1, "the first listed");
      Read (Rootfile ("book.opf") & Rootfile ("two.opf"));
      Assert (P.Title = "Fixture" and then P.Rendition = 1 and then P.Alternatives = 1, "in the container's order");
      --  A missing package and one of an unsupported version are passed over.
      Read (Rootfile ("absent.opf") & Rootfile ("two.opf") & Rootfile ("book.opf"),
            Package_2 => Edited ("3.0", "4.0", "", ""));
      Assert (P.Title = "Fixture" and then P.Rendition = 3 and then P.Alternatives = 2,
              "the first that loads" & P.Rendition'Image);
      --  A rootfile of another media type is no rendition.
      Read (Rootfile ("book.pdf", "application/pdf") & Rootfile ("two.opf"));
      Assert (P.Title = "Second" and then P.Rendition = 1 and then P.Alternatives = 0, "only packages");
      --  Multiple-Rendition selection: from the last rootfile back, the first
      --  whose selection attributes all hold; else the first.
      declare
         Wide : constant String := Rootfile ("two.opf", Extra => "rendition:media='(min-width: 1000px)'");
         German : constant String := Rootfile ("two.opf", Extra => "rendition:language='de'");
         function Picked (Title : String; Rendition : Positive) return Boolean is
           (To_String (P.Title) = Title and then P.Rendition = Rendition);
      begin
         Read (Rootfile ("book.opf") & Wide);
         Assert (Picked ("Fixture", 1), "a media query that does not hold" & P.Rendition'Image);
         Read (Rootfile ("book.opf") & Wide, Width => 1200);
         Assert (Picked ("Second", 2) and then P.Alternatives = 1, "a media query that holds");
         Read (Rootfile ("book.opf") & Rootfile ("two.opf", Extra => "rendition:media='print'"), Width => 1200);
         Assert (Picked ("Fixture", 1), "print media");
         Read (Rootfile ("book.opf") & German, Language => "de");
         Assert (Picked ("Second", 2), "the reader's language");
         Read (Rootfile ("book.opf") & Rootfile ("two.opf", Extra => "rendition:language='DE-at'"), Language => "de");
         Assert (Picked ("Second", 2), "a language range matching a longer tag");
         Read (Rootfile ("book.opf") & German, Language => "en");
         Assert (Picked ("Fixture", 1), "another language");
         Read (Rootfile ("book.opf") & German);
         Assert (Picked ("Fixture", 1), "no language preference: nothing to hold");
         Read (Rootfile ("book.opf") & German & Rootfile ("book.opf", Extra => "rendition:language='de'"),
               Language => "de");
         Assert (Picked ("Fixture", 3), "the last that holds" & P.Rendition'Image);
         Read (Rootfile ("book.opf") & Rootfile ("two.opf", Extra => "rendition:language='de' "
               & "rendition:media='(min-width: 1000px)'"), Language => "de");
         Assert (Picked ("Fixture", 1), "all must hold");
         Read (Rootfile ("book.opf") & Rootfile ("two.opf", Extra => "rendition:layout='pre-paginated' "
               & "rendition:accessMode='visual' rendition:label='Big'"), Width => 1200, Language => "de");
         Assert (Picked ("Fixture", 1), "layout, accessMode and label are not evaluated");
         Read (Rootfile ("book.opf") & Rootfile ("two.opf", Extra => "rendition:flavour='x' "
               & "rendition:media='(min-width: 1000px)'"), Width => 1200);
         Assert (Picked ("Second", 2), "an unknown attribute is ignored");
         Read (Rootfile ("book.opf") & Rootfile ("two.opf", Extra => "rendition:language='de' "
               & "rendition:media='(min-width: 1000px)'"), Width => 1200);
         Assert (Picked ("Second", 2), "a language without a preference is left out, the rest holds");
         Read (Rootfile ("book.opf") & Rootfile ("two.opf", Extra => "media='all'")
               & Rootfile ("book.opf", Extra => "xmlns:x='urn:x' x:media='all'"), Width => 1200);
         Assert (Picked ("Fixture", 1), "media in no namespace or another is no condition" & P.Rendition'Image);
         Read (Rootfile ("book.opf") & Rootfile ("absent.opf", Extra => "rendition:language='de'"), Language => "de");
         Assert (Picked ("Fixture", 1), "the selected one missing: the first that loads");
         Assert (Books.Publications.Language_Matches ("de", "de")
                 and then not Books.Publications.Language_Matches ("del", "de")
                 and then not Books.Publications.Language_Matches ("de", "de-AT")
                 and then not Books.Publications.Language_Matches ("de", ""), "basic filtering");
      end;
      --  The rendition mapping document.
      declare
         Container_Head : constant String :=
           "<container version='1.0' xmlns='urn:oasis:names:tc:opendocument:xmlns:container'><rootfiles>"
           & "<rootfile full-path='book.opf' media-type='application/oebps-package+xml'/>"
           & "<rootfile full-path='two.opf' media-type='application/oebps-package+xml'/></rootfiles>";
         function Link (Href : String := "map.xhtml"; Rel : String := "mapping") return String is
           ("<link href='" & Href & "' rel='" & Rel & "' media-type='application/xhtml+xml'/>");
         function Map (Items : String; Kind : String := "resource-map") return String is
           ("<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><head/><body>"
            & "<nav epub:type='" & Kind & "'>" & Items & "</nav></body></html>");
         Two_Points : constant String :=
           "<ul><li><a href='one.xhtml#a' epub:rendition='book.opf'/></li>"
           & "<li><a href='one.xhtml#b' epub:rendition='two.opf'/></li></ul>"
           & "<ul><li><a href='book.opf#epubcfi(/6/2!/4)'/></li><li><a href='two.opf#epubcfi(/6/2!/4)'/></li>"
           & "<li><a href='other.opf#epubcfi(/6/2)'/></li><li><a href='x.xhtml' epub:rendition='other.opf'/></li>"
           & "<li><a href='one.xhtml'/></li></ul>";
         procedure Mapped (Links, Document : String) is
         begin
            Fixtures.Write (Name, Fixtures.Build
              (Container_XML => Container_Head & "<links>" & Links & "</links></container>", Second_Package => Second,
               Extra => Fixtures.File ("map.xhtml", Document)));
            Books.Containers.Open (Book, Name, Stop, Status);
            Load (Book, Stop, P, Status);
            Assert (Status = OK, "a mapped book opens " & Status'Image);
         end Mapped;
      begin
         Mapped (Link, Map (Two_Points));
         Assert (P.Mapping.Last_Index = 2 and then P.Mapping (1).Last_Index = 2 and then P.Mapping (2).Last_Index = 2,
                 "two points, other packages and unnamed locations left out" & P.Mapping.Last_Index'Image);
         Assert (To_String (P.Mapping (1) (2).Rendition) = "two.opf" and then To_String (P.Mapping (1) (2).Path)
                 = "one.xhtml" and then To_String (P.Mapping (1) (2).Fragment) = "b", "by epub:rendition");
         Assert (To_String (P.Mapping (2) (1).Rendition) = "book.opf" and then Length (P.Mapping (2) (1).Path) = 0
                 and then To_String (P.Mapping (2) (1).Fragment) = "epubcfi(/6/2!/4)", "by a CFI into a package");
         Mapped (Link & Link, Map (Two_Points));
         Assert (P.Mapping.Is_Empty, "two mapping documents: none");
         Mapped (Link (Rel => "other"), Map (Two_Points));
         Assert (P.Mapping.Is_Empty, "a link of another rel");
         Mapped (Link ("absent.xhtml"), Map (Two_Points));
         Assert (P.Mapping.Is_Empty, "a missing mapping document");
         Mapped (Link, Map (Two_Points, "toc"));
         Assert (P.Mapping.Is_Empty, "no resource map");
         Mapped (Link, Map ("<ul><li><a href='one.xhtml' epub:rendition='book.opf'/></li></ul>"));
         Assert (P.Mapping.Is_Empty, "a point of one location maps nothing");
         Mapped (Link, "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>not a map</p></body>");
         Assert (P.Mapping.Is_Empty, "a malformed mapping document is left out, not the book");
      end;
      Read (Rootfile ("absent.opf"), Missing);
      Read (Rootfile ("two.opf"), Unsupported_Content, Edited ("3.0", "4.0", "", ""));
      for I in 1 .. 17 loop
         Append (Many, Rootfile ("book.opf"));
      end loop;
      Read (To_String (Many), Invalid_Package);
      Read ("", Invalid_Package);
   end;
   --  Metadata as a reader shows it. EPUB 3: refinements before and after
   --  what they refine, title-type, display-seq, roles, file-as,
   --  alternate-script, a series, an ISBN, a description with markup.
   declare
      package M renames Books.Metadata;
      function Named (Who : M.Person) return String is (To_String (Who.Name) & "/" & To_String (Who.Role));
   begin
      Check ("<dc:title>Fixture</dc:title>",
             "<meta refines='#t2' property='title-type'>main</meta>"
             & "<dc:title id='t1'>The  Subtitle</dc:title><dc:title id='t2'>Main Title</dc:title>"
             & "<meta refines='#t1' property='title-type'>subtitle</meta>"
             & "<meta refines='#t2' property='alternate-script' xml:lang='de-DE'>Haupttitel</meta>"
             & "<dc:creator id='c1'>Second Author</dc:creator><dc:creator id='c2'>First Author</dc:creator>"
             & "<dc:creator id='c3'>An Editor</dc:creator><dc:creator>Last One</dc:creator>"
             & "<meta refines='#c1' property='display-seq'>2</meta><meta refines='#c2' property='display-seq'>1</meta>"
             & "<meta refines='#c3' property='role' scheme='marc:relators'>EDT</meta>"
             & "<meta refines='#c2' property='file-as'>Author, First</meta>"
             & "<dc:contributor id='k1'>A Translator</dc:contributor>"
             & "<meta refines='#k1' property='role'>trl</meta>"
             & "<meta property='belongs-to-collection' id='z'>A Set</meta>"
             & "<meta refines='#z' property='collection-type'>set</meta>"
             & "<meta property='belongs-to-collection' id='s'>The Series</meta>"
             & "<meta refines='#s' property='collection-type'>series</meta>"
             & "<meta refines='#s' property='group-position'>3</meta>"
             & "<dc:identifier id='isbn'>9780000000002</dc:identifier>"
             & "<meta refines='#isbn' property='identifier-type' scheme='onix:codelist5'>15</meta>"
             & "<dc:publisher>Pub &amp; Co</dc:publisher><dc:date>2020-05-17T10:00:00Z</dc:date>"
             & "<dc:subject>One</dc:subject><dc:subject>Two</dc:subject><dc:language>fr</dc:language>"
             & "<dc:description>&lt;p&gt;Para one&lt;/p&gt;&lt;p&gt;An &lt;em&gt;em&lt;/em&gt;.&amp;amp; "
             & "  two&lt;/p&gt;</dc:description><dc:rights>All rights</dc:rights>"
             & "<meta property='schema:accessibilitySummary'>Fully  accessible.</meta>", OK);
      Assert (P.Title = "Main Title" and then P.Info.Subtitle = "The Subtitle", "main title and subtitle");
      Assert (M.In_Language (P.Info.Title, P.Info.Title_Scripts, "de") = "Haupttitel"
              and then M.In_Language (P.Info.Title, P.Info.Title_Scripts, "en") = "Main Title"
              and then M.In_Language (P.Info.Title, P.Info.Title_Scripts, "de-DE") = "Haupttitel",
              "alternate script");
      Assert (P.Info.Creators.Last_Index = 4 and then Named (P.Info.Creators (1)) = "First Author/"
              and then Named (P.Info.Creators (2)) = "Second Author/"
              and then Named (P.Info.Creators (3)) = "An Editor/edt"
              and then Named (P.Info.Creators (4)) = "Last One/"
              and then P.Info.Creators (1).File_As = "Author, First", "creators by display-seq, roles");
      Assert (P.Creator = "First Author, Second Author, Last One", "the authors " & To_String (P.Creator));
      Assert (P.Info.Contributors.Last_Index = 1 and then Named (P.Info.Contributors (1)) = "A Translator/trl",
              "contributor");
      Assert (P.Info.Series = "The Series" and then P.Info.Series_Position = "3", "series");
      Assert (P.Info.ISBN = "9780000000002" and then P.Info.Publisher = "Pub & Co"
              and then P.Info.Date = "2020-05-17T10:00:00Z" and then P.Info.Rights = "All rights", "fields");
      Assert (P.Info.Subjects.Last_Index = 2 and then P.Info.Languages.Last_Index = 2
              and then P.Info.Languages (1) = "fr" and then P.Info.Languages (2) = "en" and then P.Language = "fr",
              "subjects and languages");
      Assert (P.Info.Description = "Para one An em.& two", "description " & To_String (P.Info.Description));
      Assert (P.Info.Accessibility_Summary = "Fully accessible.", "accessibility summary");
      --  EPUB 2: opf:role, opf:file-as, opf:scheme, opf:event; Calibre's series.
      Check ("<metadata xmlns:dc=""http://purl.org/dc/elements/1.1/"">",
             "<metadata xmlns:dc=""http://purl.org/dc/elements/1.1/"" xmlns:opf=""http://www.idpf.org/2007/opf"">"
             & "<dc:creator opf:role='ill' opf:file-as='Painter, A'>A Painter</dc:creator>"
             & "<dc:creator opf:role='aut'>The Writer</dc:creator>"
             & "<dc:identifier opf:scheme='ISBN'>0-00-000000-0</dc:identifier>"
             & "<dc:date opf:event='modification'>2021</dc:date><dc:date opf:event='publication'>1999</dc:date>"
             & "<meta name='calibre:series' content='Saga'/><meta name='calibre:series_index' content='2.0'/>",
             OK);
      Assert (Named (P.Info.Creators (1)) = "A Painter/ill" and then P.Info.Creators (1).File_As = "Painter, A"
              and then P.Creator = "The Writer", "EPUB 2 roles " & To_String (P.Creator));
      Assert (P.Info.ISBN = "0-00-000000-0" and then P.Info.Date = "1999", "EPUB 2 scheme and event");
      Assert (P.Info.Series = "Saga" and then P.Info.Series_Position = "2", "Calibre's series");
      --  A urn:isbn identifier; a series position without a series says
      --  nothing; a title in another script left as it is where no
      --  alternate matches; only illustrators: they are the authors shown.
      Check ("<dc:title>Fixture</dc:title>",
             "<dc:title>T &lt;i&gt; &amp;amp;</dc:title><dc:identifier>urn:isbn:9781111111113</dc:identifier>"
             & "<meta name='calibre:series_index' content='4'/>"
             & "<dc:creator id='x'>Drawer</dc:creator><meta refines='#x' property='role'>ill</meta>"
             & "<dc:creator id='y'>Painter</dc:creator><meta refines='#y' property='role'>ill</meta>", OK);
      Assert (P.Info.ISBN = "9781111111113" and then P.Info.Series = "" and then P.Info.Series_Position = "",
              "urn:isbn, no series");
      Assert (P.Title = "T <i> &amp;" and then P.Creator = "Drawer, Painter",
              "a title's text kept, no authors: the creators " & To_String (P.Title) & " " & To_String (P.Creator));
      Assert (P.Info.Modified = "2026-01-01T00:00:00Z", "dcterms:modified");
      Assert (M.Plain ("abc" & Character'Val (16#C3#) & Character'Val (16#A9#), 4) = "abc", "not inside a character");
      Assert (M.Plain ("<p>a</p><p>b</p>" & Character'Val (16#C3#) & Character'Val (16#A9#), 4) = "a b",
              "cut at a character's start " & M.Plain ("<p>a</p><p>b</p>" & Character'Val (16#C3#)
                                                       & Character'Val (16#A9#), 4));
   end;
   Ada.Directories.Delete_File (Name);
end Test_Publications;
