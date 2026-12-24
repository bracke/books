with Archive.Archives.Readers.Zip;
with Archive.Archives.Errors;
with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Budgets;
with Books.Containers; use Books.Containers;
with Books.Limits;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Types;
with Fixtures;
with Ada.Strings.Fixed;
with Hostkit.Fs;
with Hostkit.Metadata;
with Hostkit.Host;

procedure Test_Containers is
   use type Books.Types.Publication_ID;
   use type Hostkit.Host.Kind;
   Name : constant String := "obj/books-generated.epub";
   Book : Source;
   Stop : Books.Jobs.Cancellation;
   Status : Code;
   ID : Books.Types.Publication_ID;
   procedure Open (Kind : Fixtures.Variant; Expected : Code := OK) is
   begin
      Fixtures.Write (Name, Fixtures.Build (Kind));
      Open (Book, Name, Stop, Status);
      Assert (Status = Expected, Kind'Image & " expected " & Expected'Image & " got " & Status'Image);
      Assert (Ready (Book) = (Status = OK), "validity");
   end Open;
begin
   Assert (Fixtures.Build = Fixtures.Build, "determinism");
   for Kind in Fixtures.Basic .. Fixtures.Zip64 loop
      Open (Kind);
      Assert (Read (Book, "one.xhtml", Stop).Data = Fixtures.Chapter, "chapter " & Kind'Image);
      Assert (Read (Book, "absent", Stop).Status = Missing, "missing");
      Assert (Read (Book, "one.xhtml", Stop, 1).Status = Too_Large, "budget");
   end loop;
   declare
      package Zip renames Archive.Archives.Readers.Zip;
      package Errors renames Archive.Archives.Errors;
      use type Errors.Error_Code;
      Calls : Natural := 0;
      function Cancel return Boolean is
      begin
         Calls := Calls + 1;
         return Calls = 2;
      end Cancel;
      Cancelled : constant Zip.Zip_Index_Result := Zip.Index_File (Name, 100, 65_536, 256, Cancel'Access);
   begin
      Assert (Cancelled.Status = Errors.Cancelled and then Calls = 2 and then Cancelled.Entries.Is_Empty,
              "stop mid-directory without a partial index");
      Assert (Zip.Index_File (Name, 1, 65_536, 256, null).Status = Errors.Limit_Exceeded, "entry cap");
      Assert (Zip.Index_File (Name, 100, 64, 256, null).Status = Errors.Limit_Exceeded, "directory cap");
      Assert (Zip.Index_File (Name, 100, 65_536, 2, null).Status = Errors.Limit_Exceeded, "name cap");
      Assert (Zip.Index_File (Name).Status = Errors.Ok, "unbounded owner API");
   end;
   Open (Fixtures.Bad_CRC);
   Assert (Read (Book, "one.xhtml", Stop).Status = Integrity_Error, "corruption");
   Open (Fixtures.Bad_Size);
   Assert (Read (Book, "one.xhtml", Stop).Status = Integrity_Error, "size");
   Open (Fixtures.Truncated, Invalid_Zip);
   Open (Fixtures.Bad_Offset, Invalid_Zip);
   Open (Fixtures.Duplicate, Duplicate_Name);
   Open (Fixtures.Unsafe, Invalid_Path);
   Open (Fixtures.Encrypted, Encrypted);
   Open (Fixtures.Oversized, Too_Large);
   Open (Fixtures.Bad_Mime, Invalid_Mimetype);
   Assert (Read (Book, "x", Stop).Status = Source_Changed, "invalidated");
   Open (Fixtures.No_Container, Missing);
   Open (Fixtures.Wrong_Method, Unsupported_Method);
   Open (Fixtures.Many, Too_Large);
   Open (Fixtures.Long_Names, Too_Large);
   --  A zipped Apple Books package: everything inside one folder, mimetype
   --  after other entries. Its folder is the root; with a stray entry outside
   --  the folder it is no EPUB.
   Open (Fixtures.Wrapped);
   Assert (Contains (Book, "mimetype") and then Contains (Book, "book.opf")
           and then not Contains (Book, "A Book Title Longer Than Its Neighbours.epub/book.opf")
           and then Read (Book, "one.xhtml", Stop).Status = OK, "wrapped package read from its folder");
   Open (Fixtures.Wrapped_Stray, Invalid_Mimetype);
   --  A ZIP holding one EPUB, beside a note: that EPUB, read into memory and
   --  charged to its budget; with two, or with a non-EPUB alone, none.
   declare
      use type Books.Limits.Size;
      Before : constant Books.Limits.Size := Books.Budgets.Used (Books.Budgets.Inner_Books);
      Inner : constant String := Fixtures.Build;
   begin
      Fixtures.Write (Name, Fixtures.Outer (Inner, Other_Name => "readme.txt", Other => "notes"));
      Open (Book, Name, Stop, Status);
      Assert (Status = OK and then Contains (Book, "book.opf") and then not Contains (Book, "readme.txt")
              and then Read (Book, "one.xhtml", Stop).Data = Fixtures.Chapter, "the EPUB inside a ZIP" & Status'Image);
      Assert (Books.Budgets.Used (Books.Budgets.Inner_Books) = Before + Inner'Length, "its memory charged");
      Fixtures.Write (Name, Inner);
      Open (Book, Name, Stop, Status);
      Assert (Status = OK and then Books.Budgets.Used (Books.Budgets.Inner_Books) = Before,
              "released when another book opens");
      Fixtures.Write (Name, Fixtures.Outer (Inner, Other_Name => "readme.txt", Other => "notes"));
      Open (Book, Name, Stop, Status);
      Fixtures.Write (Name, Fixtures.Outer (Inner, Other_Name => "__MACOSX/._Book.epub", Other => "x"));
      Open (Book, Name, Stop, Status);
      Assert (Status = OK, "beside macOS's resource fork");
      Fixtures.Write (Name, Fixtures.Outer (Inner, Other_Name => "second.epub", Other => Inner));
      Open (Book, Name, Stop, Status);
      Assert (Status = Invalid_Mimetype, "two EPUBs: none chosen" & Status'Image);
      Assert (Books.Budgets.Used (Books.Budgets.Inner_Books) = Before, "released when closed");
      Fixtures.Write (Name, Fixtures.Outer ("not a zip", Name => "book.epub"));
      Open (Book, Name, Stop, Status);
      Assert (Status /= OK and then Books.Budgets.Used (Books.Budgets.Inner_Books) = Before,
              "an inner EPUB that is no ZIP" & Status'Image);
      Fixtures.Write (Name, Fixtures.Outer (Inner, Name => "book.txt"));
      Open (Book, Name, Stop, Status);
      Assert (Status = Invalid_Mimetype, "no EPUB inside");
      Fixtures.Write (Name, Fixtures.Outer (Fixtures.Outer (Inner)));
      Open (Book, Name, Stop, Status);
      Assert (Status = Invalid_Mimetype, "one level only" & Status'Image);
   end;
   Open (Fixtures.Wrapped_Calibre);
   Assert (Contains (Book, "book.opf") and then not Contains (Book, "META-INF/calibre_bookmarks.txt"),
           "files added beside the folder are left out");
   --  Every open book's index shares one budget: a book is refused when
   --  others hold the rest, and its share goes when it closes.
   declare
      use type Books.Limits.Size;
      Without, With_Book : Books.Limits.Size;
      Others_Books : Books.Budgets.Lease;
   begin
      Open (Book, "/dev/null", Stop, Status);
      Without := Books.Budgets.Used (Books.Budgets.Indexes);
      Open (Fixtures.Basic);
      With_Book := Books.Budgets.Used (Books.Budgets.Indexes);
      Assert (With_Book > Without, "an open book's index is charged");
      Open (Book, "/dev/null", Stop, Status);
      Assert (Books.Budgets.Used (Books.Budgets.Indexes) = Without, "closing releases it");
      Assert (Books.Budgets.Reserve (Others_Books, Books.Budgets.Indexes,
                                     Books.Limits.Index_Cache - With_Book + 1), "other books hold the rest");
      Open (Fixtures.Basic, Too_Large);
      Books.Budgets.Release (Others_Books);
      Open (Fixtures.Basic);
      Assert (Books.Budgets.Used (Books.Budgets.Indexes) = With_Book, "opened once the budget is free");
   end;
   Open (Fixtures.Deflated_Mime, Invalid_Mimetype);
   Open (Fixtures.Long_Mime, Too_Large);
   Open (Fixtures.Basic);
   ID := Fingerprint (Book);
   Fixtures.Write (Name, Fixtures.Build (Fixtures.Bad_CRC));
   Assert (Read (Book, "one.xhtml", Stop).Status = Source_Changed and then not Ready (Book), "changed");
   Open (Fixtures.Basic);
   Assert (ID = Fingerprint (Book), "identity");
   --  Touched, its bytes the same: still the book. Changed in place to the
   --  same size and modification time, which a read does not hash again
   --  for: the changed entry fails its CRC-32 rather than being read, the
   --  others still read.
   declare
      T : constant Long_Long_Integer := 1_700_000_000;
      Data : String := Fixtures.Build;
      Here : constant Natural := Ada.Strings.Fixed.Index (Data, "Contents");
   begin
      Fixtures.Write (Name, Data);
      Assert (Hostkit.Metadata.Set_File_Times (Name, T, T), "times set");
      Open (Book, Name, Stop, Status);
      Assert (Status = OK and then Hostkit.Metadata.Set_File_Times (Name, T + 60, T + 60), "touched");
      Assert (Read (Book, "one.xhtml", Stop).Status = OK, "touched, the same bytes");
      Data (Here + 7) := 'z';
      Fixtures.Write (Name, Data);
      Assert (Hostkit.Metadata.Set_File_Times (Name, T + 60, T + 60), "times kept");
      Assert (Read (Book, "nav.xhtml", Stop).Status = Integrity_Error, "changed in place: its CRC-32 fails");
      Assert (Read (Book, "one.xhtml", Stop).Status = OK, "the others still read");
   end;
   Ada.Directories.Delete_File (Name);
   Assert (Read (Book, "one.xhtml", Stop).Status = Source_Changed, "removed");
   Open (Book, Name, Stop, Status);
   Assert (Status = Read_Error, "missing book");
   Open (Book, "obj", Stop, Status);
   Assert (Status = Read_Error, "directory refused");
   Open (Book, "/dev/null", Stop, Status);
   Assert (Status = Read_Error, "device refused");
   --  A book replaced by a named pipe, which Windows has none of.
   if Hostkit.Host.Current /= Hostkit.Host.Windows then
      Open (Fixtures.Basic);
      Ada.Directories.Delete_File (Name);
      Assert (Hostkit.Fs.Create_FIFO (Name, 8#600#), "replacement pipe");
      Assert (Read (Book, "one.xhtml", Stop).Status = Source_Changed, "pipe replacement is nonblocking");
      Open (Book, Name, Stop, Status);
      Assert (Status = Read_Error and then Hostkit.Fs.Delete_File (Name), "pipe rejected on open");
   end if;
   Open (Fixtures.Basic);
   Open (Book, Name & ASCII.NUL & ".other", Stop, Status);
   Assert (Status = Read_Error, "no truncated path");
   Open (Fixtures.Basic);
   Stop.Cancel;
   Assert (Read (Book, "one.xhtml", Stop).Status = Stopped, "cancel read");
   Open (Book, Name, Stop, Status);
   Assert (Status = Stopped and then not Ready (Book), "cancel open");
   Ada.Directories.Delete_File (Name);
end Test_Containers;
