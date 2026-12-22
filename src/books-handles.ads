private with Ada.Finalization;
private with GNAT.OS_Lib;

--  Owns a read-only descriptor until Close or finalization.
private package Books.Handles is
   type Handle is limited private;
   procedure Close (File : in out Handle);
   procedure Move (From, Into : in out Handle);
   function Acquire (File : in out Handle; Path : String) return Boolean;
   --  Path for the upstream seek-based reader, valid only while File is open.
   function Reader_Path (File : Handle) return String;
private
   type Handle is new Ada.Finalization.Limited_Controlled with record
      FD : GNAT.OS_Lib.File_Descriptor := GNAT.OS_Lib.Invalid_FD;
   end record;
   overriding procedure Finalize (File : in out Handle);
end Books.Handles;
