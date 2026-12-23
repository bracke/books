with Archive.Archives.Readers.Zip;
with Archive.Archives.Errors;
with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Containers; use Books.Containers;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Types;
with Fixtures;
with Hostkit.Fs;

procedure Test_Containers is
   use type Books.Types.Publication_ID;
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
   Open (Fixtures.Deflated_Mime, Invalid_Mimetype);
   Open (Fixtures.Long_Mime, Too_Large);
   Open (Fixtures.Basic);
   ID := Fingerprint (Book);
   Fixtures.Write (Name, Fixtures.Build (Fixtures.Bad_CRC));
   Assert (Read (Book, "one.xhtml", Stop).Status = Source_Changed and then not Ready (Book), "changed");
   Open (Fixtures.Basic);
   Assert (ID = Fingerprint (Book), "identity");
   Ada.Directories.Delete_File (Name);
   Assert (Read (Book, "one.xhtml", Stop).Status = Source_Changed, "removed");
   Open (Book, Name, Stop, Status);
   Assert (Status = Read_Error, "missing book");
   Open (Book, "obj", Stop, Status);
   Assert (Status = Read_Error, "directory refused");
   Open (Book, "/dev/null", Stop, Status);
   Assert (Status = Read_Error, "device refused");
   Open (Fixtures.Basic);
   Ada.Directories.Delete_File (Name);
   Assert (Hostkit.Fs.Create_FIFO (Name, 8#600#), "replacement pipe");
   Assert (Read (Book, "one.xhtml", Stop).Status = Source_Changed, "pipe replacement is nonblocking");
   Open (Book, Name, Stop, Status);
   Assert (Status = Read_Error and then Hostkit.Fs.Delete_File (Name), "pipe rejected on open");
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
