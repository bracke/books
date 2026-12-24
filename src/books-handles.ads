private with Ada.Finalization;
private with GNAT.OS_Lib;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Archive.Archives.Byte_Sources;
with Archive.Archives.Errors;
with Zlib;

--  Owns a read-only descriptor until Close or finalization, and is the byte
--  source Archive reads the book through: every read seeks and reads that
--  descriptor, on any host, and the file is never reopened by name. Where
--  the book is the one EPUB inside that file, Hold gives its bytes, read
--  from the file, and reads come from them; the descriptor stays open.
--  A caller serializes access, as Containers.Source requires.
private package Books.Handles is
   type Handle is limited new Archive.Archives.Byte_Sources.Byte_Source with private;
   procedure Close (File : in out Handle);
   procedure Move (From, Into : in out Handle);
   function Acquire (File : in out Handle; Path : String) return Boolean;
   function Is_Open (File : Handle) return Boolean;
   procedure Hold (File : in out Handle; Bytes : Ada.Strings.Unbounded.Unbounded_String)
     with Pre => Is_Open (File);

   --  The open file's length. Raises Ada.IO_Exceptions.Use_Error when no
   --  file is open or the host cannot tell.
   overriding function Size (Input : in out Handle) return Ada.Directories.File_Size;
   overriding procedure Read
     (Input  : in out Handle;
      Offset : Natural;
      Bytes  : out Zlib.Byte_Array;
      Status : out Archive.Archives.Errors.Error_Code);
private
   type Handle is limited new Ada.Finalization.Limited_Controlled and Archive.Archives.Byte_Sources.Byte_Source
     with record
      FD : GNAT.OS_Lib.File_Descriptor := GNAT.OS_Lib.Invalid_FD;
      Inner : Ada.Strings.Unbounded.Unbounded_String;
      Held : Boolean := False;
   end record;
   overriding procedure Finalize (File : in out Handle);
end Books.Handles;
