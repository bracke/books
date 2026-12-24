with Ada.IO_Exceptions;
with Hostkit.Fs;
with Hostkit.Regular_Files;
package body Books.Handles is
   package OS renames GNAT.OS_Lib;
   use type OS.File_Descriptor;
   use type OS.Large_File_Size;

   use Ada.Strings.Unbounded;

   --  Remove a file where it can be: one that is not is left for later.
   procedure Remove (Path : String) is
      Gone : constant Boolean := Hostkit.Fs.Delete_File (Path);
      pragma Unreferenced (Gone);
   begin
      null;
   end Remove;

   --  Close the descriptor, and remove a private copy left to remove.
   procedure Close_Descriptor (File : in out Handle) is
   begin
      if File.FD /= OS.Invalid_FD then
         OS.Close (File.FD);
         File.FD := OS.Invalid_FD;
      end if;
      if File.Copy /= Null_Unbounded_String then
         Remove (To_String (File.Copy));
         File.Copy := Null_Unbounded_String;
      end if;
   end Close_Descriptor;

   procedure Close (File : in out Handle) is
   begin
      Close_Descriptor (File);
      File.Inner := Null_Unbounded_String;
      File.Held := False;
      File.Owned := False;
   end Close;

   procedure Move (From, Into : in out Handle) is
   begin
      Close (Into);
      Into.FD := From.FD;
      Into.Inner := From.Inner;
      Into.Held := From.Held;
      Into.Owned := From.Owned;
      Into.Copy := From.Copy;
      From.FD := OS.Invalid_FD;
      From.Inner := Null_Unbounded_String;
      From.Held := False;
      From.Owned := False;
      From.Copy := Null_Unbounded_String;
   end Move;

   procedure Hold (File : in out Handle; Bytes : Unbounded_String) is
   begin
      File.Inner := Bytes;
      File.Held := True;
      File.Owned := False;
      Close_Descriptor (File);
   end Hold;

   function Is_Held (File : Handle) return Boolean is (File.Held);
   function Is_Private (File : Handle) return Boolean is (File.Held or else File.Owned);

   function Adopt (File : in out Handle; Copy : String) return Boolean is
      Supported : Boolean;
      FD : constant OS.File_Descriptor := Hostkit.Regular_Files.Open_Read (Copy, False, Supported);
   begin
      if not Supported or else FD = OS.Invalid_FD then
         if FD /= OS.Invalid_FD then
            OS.Close (FD);
         end if;
         return False;
      end if;
      Close (File);
      File.FD := FD;
      File.Owned := True;
      --  Where an open file can be removed, the copy is gone at once and
      --  read through its descriptor; elsewhere it goes when that closes.
      if not Hostkit.Fs.Delete_File (Copy) then
         File.Copy := To_Unbounded_String (Copy);
      end if;
      return True;
   end Adopt;

   overriding procedure Finalize (File : in out Handle) is
   begin
      Close (File);
   end Finalize;

   function Is_Open (File : Handle) return Boolean is (File.FD /= OS.Invalid_FD or else File.Held);

   --  Hostkit's open is itself the check that this is a regular file: it asks
   --  the descriptor it opened, never the path again.
   function Acquire (File : in out Handle; Path : String) return Boolean is
      Supported : Boolean;
   begin
      Close (File);
      if Path = "" or else (for some C of Path => C = ASCII.NUL) then
         return False;
      end if;
      File.FD := Hostkit.Regular_Files.Open_Read (Path, Follow_Links => True, Supported => Supported);
      if not Supported or else File.FD = OS.Invalid_FD then
         Close (File);
         return False;
      end if;
      return True;
   end Acquire;

   overriding function Size (Input : in out Handle) return Ada.Directories.File_Size is
      Length : OS.Large_File_Size;
   begin
      if Input.Held then
         return Ada.Directories.File_Size (Ada.Strings.Unbounded.Length (Input.Inner));
      elsif Input.FD = OS.Invalid_FD then
         raise Ada.IO_Exceptions.Use_Error with "no open book";
      end if;
      Length := OS.File_Length64 (Input.FD);
      if Length < 0 then
         raise Ada.IO_Exceptions.Use_Error with "book length unknown";
      end if;
      return Ada.Directories.File_Size (Length);
   end Size;

   overriding procedure Read
     (Input  : in out Handle;
      Offset : Natural;
      Bytes  : out Zlib.Byte_Array;
      Status : out Archive.Archives.Errors.Error_Code)
   is
      Done : Natural := 0;
      Got : Integer;
   begin
      Bytes := [others => 0];
      Status := Archive.Archives.Errors.Read_Failed;
      if Input.FD = OS.Invalid_FD and then not Input.Held then
         return;
      elsif Bytes'Length = 0 then
         Status := Archive.Archives.Errors.Ok;
         return;
      elsif Input.Held then
         if Offset <= Length (Input.Inner) and then Bytes'Length <= Length (Input.Inner) - Offset then
            declare
               Part : constant String := Slice (Input.Inner, Offset + 1, Offset + Bytes'Length);
            begin
               for I in Part'Range loop
                  Bytes (Bytes'First + (I - Part'First)) := Character'Pos (Part (I));
               end loop;
            end;
            Status := Archive.Archives.Errors.Ok;
         end if;
         return;
      end if;
      OS.Lseek (Input.FD, Long_Integer (Offset), OS.Seek_Set);
      while Done < Bytes'Length loop
         Got := OS.Read (Input.FD, Bytes (Bytes'First + Done)'Address, Bytes'Length - Done);
         exit when Got <= 0;
         Done := Done + Got;
      end loop;
      if Done = Bytes'Length then
         Status := Archive.Archives.Errors.Ok;
      end if;
   end Read;
end Books.Handles;
