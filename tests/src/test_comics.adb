with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Containers;
with Books.Documents;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Metadata;
with Books.Publications;
with Books.Quote_Cards;
with Books.Print_Jobs;
with Books.Printing;
with Books.Rendering;
with Ada.Streams;
with Books.Reader; use Books.Reader;
with Imagelib;
with Textrender;
with Fixtures;
with Ada.Directories;
with Zlib;

--  Comics (.cbz): a ZIP of pictures, each a page, in the order of their
--  names, with what ComicInfo.xml says of it.
procedure Test_Comics is
   Font : Textrender.Renderer;
   S : Session;
   Stop : Books.Jobs.Cancellation;
   function "+" (Value : String) return Unbounded_String renames To_Unbounded_String;
   --  A picture of a blue field in a red frame, 4 pixels wide.
   function Picture (Width, Height : Positive) return Unbounded_String is
      Result : Imagelib.Image := Imagelib.Blank (Width, Height);
   begin
      for Y in 0 .. Height - 1 loop
         for X in 0 .. Width - 1 loop
            declare
               Frame : constant Boolean := X < 4 or else Y < 4 or else X >= Width - 4 or else Y >= Height - 4;
               At_Pixel : constant Natural := 4 * (Y * Width + X);
            begin
               Result.Pixels (At_Pixel) := (if Frame then 220 else 30);
               Result.Pixels (At_Pixel + 1) := (if Frame then 30 else 60);
               Result.Pixels (At_Pixel + 2) := (if Frame then 30 else 200);
               Result.Pixels (At_Pixel + 3) := 255;
            end;
         end loop;
      end loop;
      return +Books.Quote_Cards.PNG (Result);
   end Picture;
   Info : constant String :=
     "<?xml version='1.0'?><ComicInfo><Title>The Lighthouse</Title><Series>Harbour</Series><Number>3</Number>"
     & "<Writer>Ana Writer, Bo Writer</Writer><Penciller>Cy Artist</Penciller><LanguageISO>ja</LanguageISO>"
     & "<Manga>YesAndRightToLeft</Manga><Summary>A keeper and a storm.</Summary></ComicInfo>";
   function Path_Of (Index : Positive) return String is
     (To_String (S.Pub.Manifest (S.Pub.Spine (Index).Reference).Path));
begin
   --  Names in the order people number pages.
   Assert (Books.Publications.Before ("page2.png", "page10.png") and then not Books.Publications.Before
             ("page10.png", "page2.png"), "2 before 10");
   Assert (Books.Publications.Before ("Page1.png", "page01.png") and then Books.Publications.Before
             ("a/page9.png", "B/page1.png"), "leading zeros, then case ignored");
   Assert (not Books.Publications.Before ("x", "x"), "a name not before itself");
   Assert (Books.Containers.Is_Book_Name ("a.epub") and then Books.Containers.Is_Book_Name ("b.CBZ")
           and then Books.Containers.Is_Book_Name ("c.cbr") and then Books.Containers.Is_Book_Name ("d/e.Cb7")
           and then Books.Containers.Is_Book_Name ("f.cbt") and then not Books.Containers.Is_Book_Name ("g.zip")
           and then not Books.Containers.Is_Book_Name ("h.cbr/i") and then not Books.Containers.Is_Book_Name ("cbz"),
           "books and comics known by their names");

   Fixtures.Write ("obj/harbour.cbz", Fixtures.Plain_Zip
     ([(+"pages/page10.png", Picture (80, 160)), (+"pages/page2.png", Picture (120, 160)),
       (+"pages/page1.png", Picture (100, 150)), (+"__MACOSX/pages/page0.png", Picture (10, 10)),
       (+"pages/.hidden.png", Picture (10, 10)), (+"ComicInfo.xml", +Info), (+"notes.txt", +"not a page")]));
   Open (S, "obj/harbour.cbz", Font, 400, 300);
   Assert (S.Status = OK, "the comic opens: " & S.Status'Image);
   Assert (Books.Containers.Is_Comic (S.Book) and then Natural (S.Pub.Spine.Length) = 3,
           "its three pages, none of the hidden or metadata files:" & S.Pub.Spine.Length'Image);
   Assert (Path_Of (1) = "pages/page1.png" and then Path_Of (2) = "pages/page2.png"
           and then Path_Of (3) = "pages/page10.png", "in page order: " & Path_Of (1) & Path_Of (2) & Path_Of (3));
   Assert ((for all C of S.Pub.Spine => C.Fixed and then C.Linear), "each a fixed page");
   Assert (To_String (S.Pub.Manifest (S.Pub.Spine (1).Reference).Media_Type) = "image/png", "a PNG");
   Assert (To_String (S.Pub.Title) = "The Lighthouse" and then To_String (S.Pub.Info.Series) = "Harbour"
           and then To_String (S.Pub.Info.Series_Position) = "3", "its title and series");
   Assert (Books.Metadata.Authors (S.Pub.Info) = "Ana Writer, Bo Writer"
           and then To_String (S.Pub.Info.Contributors.First_Element.Role) = "art", "its writers and artist");
   Assert (To_String (S.Pub.Language) = "ja" and then S.Pub.RTL, "Japanese, read right to left");
   Assert (To_String (S.Pub.Info.Description) = "A keeper and a storm.", "its summary");
   --  The first page: the picture alone, filling the page, as tall as it
   --  can be at its proportions.
   Assert (S.Doc.Fixed and then Natural (S.Doc.Pictures.Length) = 1, "the page its picture");
   Assert (abs (Float (S.Doc.Page_Width) / Float (S.Doc.Page_Height) - 100.0 / 150.0) < 0.02
           and then S.Doc.Page_Height = 300, "the page at the picture's proportions, the window's height:"
           & S.Doc.Page_Width'Image & S.Doc.Page_Height'Image);
   Assert (Natural (S.Flow.Rows.Length) = 1 and then S.Flow.Items (1).Codepoint = 16#FFFC#
           and then abs (S.Flow.Rows (1).Width - Float (S.Doc.Page_Width)) < 1.5
           and then abs (S.Flow.Rows (1).Height - Float (S.Doc.Page_Height)) < 1.5, "the picture fills it:"
           & S.Flow.Rows (1).Width'Image & S.Flow.Rows (1).Height'Image & S.Flow.Rows.Length'Image);
   --  Drawn, on the CPU as a page is printed: the frame's red at the
   --  page's edges; kept in obj/comic-page.png to be looked at.
   declare
      Work : Books.Print_Jobs.Job;
      Result : Books.Print_Jobs.Outcome;
      Look : Books.Rendering.View;
      Page : Imagelib.Image;
      Red, Blue : Natural := 0;
      use type Books.Print_Jobs.Outcome;
      use type Ada.Streams.Stream_Element;
   begin
      Books.Print_Jobs.Open (Work, S, Look, (Pages => Books.Printing.This_Page, others => <>), Result,
                             Books.Print_Jobs.CPU_Only);
      Assert (Result = Books.Print_Jobs.Ready and then Books.Print_Jobs.Next (Work, Page), "the page painted");
      Books.Print_Jobs.Close (Work);
      Fixtures.Write ("obj/comic-page.png", Books.Quote_Cards.PNG (Page));
      for I in 0 .. Page.Width * Page.Height - 1 loop
         declare
            R : constant Ada.Streams.Stream_Element := Page.Pixels (4 * I);
            B : constant Ada.Streams.Stream_Element := Page.Pixels (4 * I + 2);
         begin
            if R > 180 and then B < 80 then
               Red := Red + 1;
            elsif B > 160 and then R < 80 then
               Blue := Blue + 1;
            end if;
         end;
      end loop;
      Assert (Blue > Page.Width * Page.Height / 6 and then Red > 50_000 and then Red < Blue / 2,
              "its picture drawn, the frame round the field:" & Blue'Image & Red'Image);
   end;
   --  The third page, a picture of another shape.
   declare
      Third : Books.Documents.Chapter;
      Status : Code;
   begin
      Books.Documents.Load (S.Book, S.Pub, 3, Stop, Third, Status, (Width => 400, Height => 300, others => <>),
                            Load_Images => True);
      Assert (Status = OK and then Third.Fixed and then Natural (Third.Pictures.Length) = 1
              and then abs (Float (Third.Page_Width) / Float (Third.Page_Height) - 0.5) < 0.02,
              "the third page at its own proportions");
   end;

   --  Without ComicInfo.xml: titled by its file name; names with spaces.
   Fixtures.Write ("obj/Night Ferry.cbz", Fixtures.Plain_Zip
     ([(+"b 2.jpg.png", Picture (60, 90)), (+"a #1%.png", Picture (60, 90))]));
   Open (S, "obj/Night Ferry.cbz", Font, 400, 300);
   Assert (S.Status = OK and then To_String (S.Pub.Title) = "Night Ferry" and then not S.Pub.RTL
           and then Path_Of (1) = "a #1%.png", "titled by its file name, left to right");
   Assert (Natural (S.Doc.Pictures.Length) = 1, "a page whose name has a space, # and % shows its picture");

   --  A ZIP of no pictures is no comic, nor a book.
   Fixtures.Write ("obj/notes.cbz", Fixtures.Plain_Zip ([1 => (+"notes.txt", +"text")]));
   Open (S, "obj/notes.cbz", Font, 400, 300);
   Assert (S.Status = Invalid_Mimetype, "a ZIP without pictures: " & S.Status'Image);

   --  Packed as RAR, 7z or tar: the pages the same, read from a private ZIP
   --  written as the comic opens; the file itself left as it was.
   Books.Containers.Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "snapshots"));
   declare
      Pages : constant Fixtures.Members :=
        [(+"pages/page10.png", Picture (80, 160)), (+"pages/page2.png", Picture (120, 160)),
         (+"pages/page1.png", Picture (100, 150)), (+"ComicInfo.xml", +Info), (+"notes.txt", +"not a page")];
      procedure Check (Path, Kind : String) is
         Before : constant Ada.Directories.File_Size := Ada.Directories.Size (Path);
         use type Ada.Directories.File_Size;
      begin
         Open (S, Path, Font, 400, 300);
         Assert (S.Status = OK, Kind & " opens: " & S.Status'Image);
         Assert (Books.Containers.Is_Comic (S.Book) and then Natural (S.Pub.Spine.Length) = 3
                 and then Path_Of (1) = "pages/page1.png" and then Path_Of (3) = "pages/page10.png",
                 Kind & ": its three pages in order");
         Assert (To_String (S.Pub.Title) = "The Lighthouse" and then S.Pub.RTL, Kind & ": its ComicInfo.xml");
         Assert (S.Doc.Fixed and then Natural (S.Doc.Pictures.Length) = 1, Kind & ": the page its picture");
         Assert (Ada.Directories.Size (Path) = Before, Kind & ": the file left as it was");
      end Check;
   begin
      Fixtures.Write ("obj/harbour.cbr", Fixtures.Stored_Rar (Pages));
      Check ("obj/harbour.cbr", "RAR");
      Fixtures.Write ("obj/harbour.cbt", Fixtures.Ustar (Pages));
      Check ("obj/harbour.cbt", "tar");
      --  7z, LZMA2-packed, from files.
      if not Ada.Directories.Exists ("obj/cb7") then
         Ada.Directories.Create_Path ("obj/cb7/pages");
      end if;
      declare
         Inputs, Names : Zlib.Text_Array (Pages'Range);
         Status : Zlib.Status_Code;
         use type Zlib.Status_Code;
      begin
         for I in Pages'Range loop
            Names (I) := Pages (I).Name;
            Inputs (I) := +("obj/cb7/" & To_String (Pages (I).Name));
            Fixtures.Write (To_String (Inputs (I)), To_String (Pages (I).Data));
         end loop;
         Zlib.Seven_Zip_Files (Inputs, "obj/harbour.cb7", Names, Zlib.Seven_Zip_Codec_LZMA2, Status);
         Assert (Status = Zlib.Ok, "the 7z written: " & Status'Image);
      end;
      if Ada.Directories.Exists ("obj/snapshots/unpack-1") then
         Ada.Directories.Delete_Tree ("obj/snapshots/unpack-1");
      end if;
      Check ("obj/harbour.cb7", "7z");
      Assert (not Ada.Directories.Exists ("obj/snapshots/unpack-1"), "7z: the unpacked files removed");
   end;

   --  Packed, but no pictures in it; and a RAR broken off.
   Fixtures.Write ("obj/notes.cbt", Fixtures.Ustar ([1 => (+"notes.txt", +"text")]));
   Open (S, "obj/notes.cbt", Font, 400, 300);
   Assert (S.Status = Missing, "a tar without pictures: " & S.Status'Image);
   declare
      Whole : constant String := Fixtures.Stored_Rar ([1 => (+"page1.png", Picture (40, 40))]);
      function Left return Natural is
         Search : Ada.Directories.Search_Type;
         Item : Ada.Directories.Directory_Entry_Type;
         Count : Natural := 0;
      begin
         Ada.Directories.Start_Search (Search, "obj/snapshots", "snapshot-*");
         while Ada.Directories.More_Entries (Search) loop
            Ada.Directories.Get_Next_Entry (Search, Item);
            Count := Count + 1;
         end loop;
         Ada.Directories.End_Search (Search);
         return Count;
      end Left;
      Before : constant Natural := Left;
   begin
      Fixtures.Write ("obj/broken.cbr", Whole (Whole'First .. Whole'First + 60));
      Open (S, "obj/broken.cbr", Font, 400, 300);
      Assert (S.Status /= OK, "a RAR broken off refused");
      Assert (Left = Before, "its private copy removed");
   end;
end Test_Comics;
