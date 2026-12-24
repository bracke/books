with Ada.Command_Line;
with Ada.Directories;
with Ada.Text_IO;
with Interfaces.C;
with Hostkit.Fs;
with Project_Tools.Processes; use Project_Tools.Processes;
--  The disk-full probe of the test program on a real full filesystem: a
--  256 KiB tmpfs mounted on a fresh directory, which needs root (CI runs it
--  under sudo); elsewhere it is skipped with status 77.
procedure Check_Disk_Full is
   function Effective_User return Interfaces.C.int with Import, Convention => C, External_Name => "geteuid";
   use type Interfaces.C.int;
   Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("books-disk-full");
   Status : Integer;
begin
   if Dir = "" then
      raise Program_Error with "no scratch directory";
   elsif Effective_User /= 0 then
      Ada.Text_IO.Put_Line ("SKIP disk-full: mounting a tmpfs needs root");
      Ada.Directories.Delete_Directory (Dir);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Exit_Status (77));
      return;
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
end Check_Disk_Full;
