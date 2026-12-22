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
   Assert (Status = Encrypted, "encryption");
   Ada.Directories.Delete_File (Name);
end Test_Publications;
