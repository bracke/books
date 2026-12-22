with Ada.Strings.Fixed;
with Hostkit.Regular_Files;
package body Books.Handles is
   package OS renames GNAT.OS_Lib;
   use type OS.File_Descriptor;

   procedure Close (File : in out Handle) is
   begin
      if File.FD /= OS.Invalid_FD then
         OS.Close (File.FD);
         File.FD := OS.Invalid_FD;
      end if;
   end Close;

   procedure Move (From, Into : in out Handle) is
   begin
      Close (Into);
      Into.FD := From.FD;
      From.FD := OS.Invalid_FD;
   end Move;

   overriding procedure Finalize (File : in out Handle) is
   begin
      Close (File);
   end Finalize;

   function Reader_Path (File : Handle) return String is
     ("/proc/self/fd/" & Ada.Strings.Fixed.Trim (File.FD'Image, Ada.Strings.Left));

   function Acquire (File : in out Handle; Path : String) return Boolean is
      Supported : Boolean;
   begin
      Close (File);
      if Path = "" or else (for some C of Path => C = ASCII.NUL) then
         return False;
      end if;
      File.FD := Hostkit.Regular_Files.Open_Read (Path, Follow_Links => True, Supported => Supported);
      if not Supported or else File.FD = OS.Invalid_FD or else not OS.Is_Regular_File (Reader_Path (File)) then
         Close (File);
         return False;
      end if;
      return True;
   end Acquire;
end Books.Handles;
