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
with Hostkit.Limits;

procedure Test_Containers is
   use type Books.Types.Publication_ID;
   use type Hostkit.Host.Kind;
   use type Books.Limits.Size;
   Name : constant String := "obj/books-generated.epub";
   Book : Source;
   Stop : Books.Jobs.Cancellation;
   Status : Code;
   ID : Books.Types.Publication_ID;
   Full : Books.Budgets.Lease;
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
   --  A member read whole counts once against the work budget, however
   --  often it is read again; a failing read counts each time.
   declare
      Before : Books.Limits.Size;
      Chapter_Size : constant Books.Limits.Size := Books.Limits.Size (Fixtures.Chapter'Length);
   begin
      Open (Fixtures.Basic);
      Before := Work_Done (Book);
      for Turn in 1 .. 3 loop
         Assert (Read (Book, "one.xhtml", Stop).Status = OK, "read again");
      end loop;
      Assert (Work_Done (Book) = Before + Chapter_Size, "counted once:" & Work_Done (Book)'Image);
      Open (Fixtures.Bad_CRC);
      Before := Work_Done (Book);
      for Turn in 1 .. 3 loop
         Assert (Read (Book, "one.xhtml", Stop).Status = Integrity_Error, "fails again");
      end loop;
      Assert (Work_Done (Book) = Before + 3 * Chapter_Size, "each failure counted:" & Work_Done (Book)'Image);
      --  A member stored without compression cannot expand: it is not counted.
      for Stored in Boolean loop
         Fixtures.Write ("obj/stored.epub", Fixtures.Build
           (Binary_Name => "audio/a.wav", Binary => [1 .. 5_000 => 'x'], Store_Binary => Stored));
         Books.Containers.Open (Book, "obj/stored.epub", Stop, Status);
         Before := Work_Done (Book);
         Assert (Status = OK and then Read (Book, "audio/a.wav", Stop).Status = OK, "the member reads");
         Assert (Work_Done (Book) = Before + (if Stored then 0 else 5_000),
                 "stored " & Stored'Image & ":" & Work_Done (Book)'Image);
      end loop;
   end;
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
   Assert (Books.Budgets.Used (Books.Budgets.Snapshots) = 0, "a book refused gives its snapshot back");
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
      Before : constant Books.Limits.Size := Books.Budgets.Used (Books.Budgets.Inner_Books);
      Inner : constant String := Fixtures.Build;
   begin
      Fixtures.Write (Name, Fixtures.Outer (Inner, Other_Name => "readme.txt", Other => "notes"));
      Open (Book, Name, Stop, Status);
      Assert (Status = OK and then Contains (Book, "book.opf") and then not Contains (Book, "readme.txt")
              and then Read (Book, "one.xhtml", Stop).Data = Fixtures.Chapter, "the EPUB inside a ZIP" & Status'Image);
      Assert (Books.Budgets.Used (Books.Budgets.Inner_Books) = Before + Inner'Length
              and then Books.Budgets.Used (Books.Budgets.Snapshots) = 0, "its memory charged, the outer file's not");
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
   --  A book opened is read from its snapshot: changed, replaced or removed
   --  while it is open, it still reads as it was.
   Open (Fixtures.Basic);
   ID := Fingerprint (Book);
   declare
      First : constant Resource := Read (Book, "one.xhtml", Stop);
   begin
      --  Where the host lists them, its descriptor is closed once it is held.
      if Ada.Directories.Exists ("/proc/self/fd") then
         declare
            function Count return Natural is
               Result : Natural := 0;
               procedure Visit (Item : Ada.Directories.Directory_Entry_Type) is
                  pragma Unreferenced (Item);
               begin
                  Result := Result + 1;
               end Visit;
            begin
               Ada.Directories.Search ("/proc/self/fd", "", [others => True], Visit'Access);
               return Result;
            end Count;
            Open_Now : constant Natural := Count;
            Other : Source;
            Other_Status : Code;
         begin
            Open (Other, Name, Stop, Other_Status);
            Assert (Other_Status = OK and then Count = Open_Now, "no descriptor kept for a held book");
         end;
      end if;
      Assert (Held (Book) and then First.Status = OK
              and then Books.Budgets.Used (Books.Budgets.Snapshots)
                       = Books.Limits.Size (Ada.Directories.Size (Name)), "held, its snapshot charged");
      Fixtures.Write (Name, Fixtures.Build (Fixtures.Bad_CRC));
      Assert (Read (Book, "one.xhtml", Stop) = First and then Ready (Book), "changed: read as it was");
      Ada.Directories.Delete_File (Name);
      Assert (Read (Book, "one.xhtml", Stop) = First and then Fingerprint (Book) = ID, "removed: read as it was");
      Open (Book, "/dev/null", Stop, Status);
      Assert (Books.Budgets.Used (Books.Budgets.Snapshots) = 0, "closing releases the snapshot");
   end;
   --  One past the snapshots' budget is copied to a private file, which is
   --  removed at once where the host allows; it too reads as it was.
   Assert (Books.Budgets.Reserve (Full, Books.Budgets.Snapshots, Books.Limits.Snapshot_Cache), "budget taken");
   declare
      --  A folder not there yet, which a snapshot makes.
      Folder : constant String := Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "snapshots-new");
      --  The descriptors open now, as "|name|..." where the host lists them.
      function Descriptors return String is
         Result : Unbounded_String := To_Unbounded_String ("|");
         procedure Visit (Item : Ada.Directories.Directory_Entry_Type) is
         begin
            Append (Result, Ada.Directories.Simple_Name (Item) & "|");
         end Visit;
      begin
         if Ada.Directories.Exists ("/proc/self/fd") then
            Ada.Directories.Search ("/proc/self/fd", "", [others => True], Visit'Access);
         end if;
         return To_String (Result);
      end Descriptors;
      function Left return Natural is
         Result : Natural := 0;
         procedure Visit (Item : Ada.Directories.Directory_Entry_Type) is
            pragma Unreferenced (Item);
         begin
            Result := Result + 1;
         end Visit;
      begin
         Ada.Directories.Search (Folder, "snapshot-*", [Ada.Directories.Ordinary_File => True, others => False],
                                 Visit'Access);
         return Result;
      end Left;
      Before : Unbounded_String;
   begin
      if Ada.Directories.Exists (Folder) then
         Ada.Directories.Delete_Tree (Folder);
      end if;
      Set_Snapshot_Folder (Folder);
      Fixtures.Write (Name, Fixtures.Build);
      Before := To_Unbounded_String (Descriptors);
      Open (Book, Name, Stop, Status);
      declare
         First : constant Resource := Read (Book, "one.xhtml", Stop);
         Now : constant String := Descriptors;
         Start : Positive := Now'First + 1;
         Mode_Read : Boolean := False;
         Other : Source;
      begin
         Assert (Status = OK and then Held (Book) and then First.Status = OK and then ID = Fingerprint (Book)
                 and then Books.Budgets.Used (Books.Budgets.Snapshots) = Books.Limits.Snapshot_Cache
                 and then Ada.Directories.Exists (Folder), "past the budget, a private copy in a folder made for it");
         Assert (Hostkit.Host.Current = Hostkit.Host.Windows or else Left = 0, "the copy removed at once");
         --  Its one new descriptor, the copy removed or not, is the owner's
         --  alone.
         for I in Now'First + 1 .. Now'Last loop
            if Now (I) = '|' then
               if Index (Before, "|" & Now (Start .. I - 1) & "|") = 0 then
                  declare
                     Available : Boolean;
                     Bits : constant Natural :=
                       Hostkit.Metadata.File_Permission_Bits ("/proc/self/fd/" & Now (Start .. I - 1), Available);
                  begin
                     if Available and then not Mode_Read then
                        Assert (Bits = 8#600#, "the copy is private" & Bits'Image);
                        Mode_Read := True;
                     end if;
                  end;
               end if;
               Start := I + 1;
            end if;
         end loop;
         Assert (Mode_Read or else not Ada.Directories.Exists ("/proc/self/fd"), "the copy's descriptor found");
         Fixtures.Write (Name, Fixtures.Build (Fixtures.Bad_CRC));
         Assert (Read (Book, "one.xhtml", Stop) = First, "changed: the copy read as it was");
         Move (From => Book, Into => Other);
         Assert (Held (Other) and then Read (Other, "one.xhtml", Stop) = First, "moved: still the copy");
         Move (From => Other, Into => Book);
         Open (Book, "/dev/null", Stop, Status);
         Assert (Left = 0, "no copy left once closed");
      end;
      --  The disk full while the copy is written (here, the largest file
      --  this process may write cut to 100 bytes, where the host has such a
      --  limit): what was written is removed, and the book read from its
      --  file.
      declare
         use Hostkit.Limits;
         Was : Amount;
      begin
         Fixtures.Write (Name, Fixtures.Build);
         if Limit (File_Size, Soft, Was) and then Set_Limit (File_Size, Soft, 100) then
            begin
               Open (Book, Name, Stop, Status);
            exception
               when others =>
                  Assert (Set_Limit (File_Size, Soft, Was), "limit restored");
                  raise;
            end;
            Assert (Set_Limit (File_Size, Soft, Was), "limit restored");
            Assert (Status = OK and then not Held (Book) and then Left = 0
                    and then Read (Book, "one.xhtml", Stop).Data = Fixtures.Chapter,
                    "disk full: read from its file, no copy left");
         end if;
      end;
      Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "snapshots"));
   end;
   --  Copies a crash left behind are removed as Books starts: only those
   --  named as snapshots, and not one written lately.
   declare
      Folder : constant String := Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "snapshots-left");
      function Here (Simple : String) return String is (Ada.Directories.Compose (Folder, Simple));
      Old : constant Long_Long_Integer := 1_700_000_000;
      procedure Make (Simple : String; Aged : Boolean := True) is
      begin
         Fixtures.Write (Here (Simple), "x");
         Assert (not Aged or else Hostkit.Metadata.Set_File_Times (Here (Simple), Old, Old), "made old");
      end Make;
   begin
      if Ada.Directories.Exists (Folder) then
         Ada.Directories.Delete_Tree (Folder);
      end if;
      Ada.Directories.Create_Directory (Folder);
      Make ("snapshot-90.epub");
      Make ("snapshot-x.epub");
      Make ("snapshot-.epub");
      Make ("notes-1.epub");
      Make ("notes-123456.epub");
      Make ("snapshot-91.epub", Aged => False);
      Set_Snapshot_Folder (Folder);
      Remove_Leftover_Snapshots;
      Assert (not Ada.Directories.Exists (Here ("snapshot-90.epub")), "an old snapshot removed");
      Assert (Ada.Directories.Exists (Here ("snapshot-91.epub")), "a new one kept");
      Assert (Ada.Directories.Exists (Here ("snapshot-x.epub"))
              and then Ada.Directories.Exists (Here ("snapshot-.epub"))
              and then Ada.Directories.Exists (Here ("notes-1.epub"))
              and then Ada.Directories.Exists (Here ("notes-123456.epub")), "other files kept");
      Remove_Leftover_Snapshots (Age => 0.0);
      Assert (not Ada.Directories.Exists (Here ("snapshot-91.epub")), "any age, once past it");
      Set_Snapshot_Folder (Ada.Directories.Compose (Folder, "absent"));
      Remove_Leftover_Snapshots;
      Ada.Directories.Delete_Tree (Folder);
   end;
   --  Where no copy can be made either, it is read from its file, checked
   --  at each read.
   --  A folder under a regular file, which no host can make.
   Fixtures.Write ("obj/not-a-folder", "x");
   Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj/not-a-folder"), "snapshots"));
   Open (Fixtures.Basic);
   Assert (not Held (Book) and then ID = Fingerprint (Book), "no copy: read from the file");
   Fixtures.Write (Name, Fixtures.Build (Fixtures.Bad_CRC));
   --  The same size; a time set apart, as the write may fall in the open's clock tick (Windows).
   Assert (Hostkit.Metadata.Set_File_Times (Name, 1_600_000_000, 1_600_000_000), "a new time");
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
   Books.Budgets.Release (Full);
   Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "snapshots"));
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
