with Ada.Command_Line;
with Ada.Directories;
with Ada.Text_IO;
with Ada.Strings.Fixed;
with Hostkit.Fs;
with Hostkit.Host;
with Project_Tools.Processes; use Project_Tools.Processes;
--  The disk-full probe of the test program on a real full filesystem: a
--  256 KiB tmpfs mounted on a fresh directory, which needs root (CI runs it
--  under sudo); elsewhere, and on hosts other than Linux, it is skipped
--  with status 77. Root is asked of id(1), so the tool builds everywhere.
procedure Check_Disk_Full is
   use type Hostkit.Host.Kind;
   procedure Skip (Why : String) is
   begin
      Ada.Text_IO.Put_Line ("SKIP disk-full: " & Why);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Exit_Status (77));
   end Skip;
   Status : Integer;
begin
   if Hostkit.Host.Current /= Hostkit.Host.Linux then
      Skip ("a tmpfs needs Linux");
      return;
   elsif Ada.Strings.Fixed.Trim (Command_Output (Locate_Command ("id"), Arguments ([Argument ("-u")])),
                                 Ada.Strings.Both) /= "0"
   then
      Skip ("mounting a tmpfs needs root");
      return;
   end if;
   declare
      Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("books-disk-full");
   begin
      if Dir = "" then
         raise Program_Error with "no scratch directory";
      end if;
      Run ("mount", ".", Locate_Command ("mount"),
           Arguments ([Argument ("-t"), Argument ("tmpfs"), Argument ("-o"), Argument ("size=256k,mode=0700"),
                       Argument ("books-disk-full"), Argument (Dir)]));
      Status := Run_Status ("disk-full probe", "tests", "./bin/books_tests",
                            Arguments ([Argument ("--probe-disk-full"), Argument (Dir)]));
      Run ("umount", ".", Locate_Command ("umount"), Arguments ([Argument (Dir)]));
      Ada.Directories.Delete_Directory (Dir);
      if Status /= 0 then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end;
end Check_Disk_Full;
