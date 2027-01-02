with GNAT.OS_Lib;
with Books.Errors;
with Books.Jobs;

--  Comics packed as RAR (.cbr), 7z (.cb7) or tar (.cbt): their pages and
--  ComicInfo.xml written into a stored ZIP, which Books then reads as it
--  reads a .cbz. RAR is read with Zlib (RAR 4 LZ and PPMd, RAR5, the
--  standard filters), 7z with Zlib too (extracted into a private folder and
--  read from there, a solid folder decoded once) and tar with Tarlib.
package Books.Repack is
   type Format is (Not_Packed, RAR, Seven_Zip, Tar);

   --  The format a file's first bytes (at least 262 of them for tar) say it
   --  is: RAR 4 or RAR5's marker, 7z's signature, or ustar at byte 257.
   function Detect (Head : String) return Format;

   --  Write the pages of the comic at Path (pictures, as Containers.Is_Page
   --  says, and ComicInfo.xml) into Sink as a stored ZIP, in the archive's
   --  order, names in UTF-8. Folder is where 7z is unpacked to, in a
   --  folder of its own removed afterwards. Too_Large past 10,000 pages, a
   --  page over 64 MiB or 4 GiB in all; Encrypted for an encrypted archive
   --  or page; Unsupported_Method for a layout the readers do not decode;
   --  Missing when it holds no picture; Stopped when Stop is requested.
   procedure To_Zip
     (Path : String; Kind : Format; Sink : GNAT.OS_Lib.File_Descriptor; Folder : String;
      Stop : Jobs.Cancellation; Status : out Errors.Code)
     with Pre => Kind /= Not_Packed;
end Books.Repack;
