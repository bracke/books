with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Containers;
with Books.Errors; use Books.Errors;
with Books.Jobs;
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

   procedure Check (From, Into : String; Expected : Code := Invalid_Package) is
      Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, From);
      OPF : constant String := Ada.Strings.Fixed.Replace_Slice
        (Fixtures.OPF, Start, Start + From'Length - 1, Into);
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
   Check ("properties=""nav""", "properties=' x nav y'", OK);
   Assert (P.Navigation = "nav.xhtml", "property tokens");
   Check ("id=""c""", "id='c' properties='nav'");
   Check ("id=""c"" href=""one.xhtml"" media-type=""application/xhtml+xml""",
          "id='c' href='one.xhtml' media-type='image/svg+xml'", Unsupported_Content);
   Check ("id=""c"" href=""one.xhtml"" media-type=""application/xhtml+xml""",
          "id='c' href='one.xhtml' media-type='image/svg+xml' fallback='n'", OK);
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
   Check ("</metadata>", "<meta property='rendition:layout'>pre-paginated</meta></metadata>", Fixed_Layout);
   Check ("<itemref ", "<itemref properties='rendition:layout-pre-paginated' ", Fixed_Layout);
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
      Encrypt (Fixtures.Encryption_XML ("image", "http://www.w3.org/2001/04/xmlenc#aes256-cbc"), DRM_Protected,
               Fixtures.OPF);
      Encrypt ("<encryption xmlns='urn:oasis:names:tc:opendocument:xmlns:container' "
               & "xmlns:enc='http://www.w3.org/2001/04/xmlenc#'><enc:EncryptedKey/></encryption>", DRM_Protected,
               Fixtures.OPF);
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
   Ada.Directories.Delete_File (Name);
end Test_Publications;
