with Ada.Command_Line;
with Ada.Directories;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Payload;
with Project_Tools.Files;

procedure Books_Setup is
   package CLI renames Ada.Command_Line;
   package FS renames Hostkit.Fs;
   package Dir renames Ada.Directories;
   Source : constant String := FS.Own_Executable_Directory;
   procedure Apply (Prefix : String; Remove : Boolean) is
      use type Dir.File_Kind;
      Root : constant String := Dir.Full_Name (Prefix);

      procedure Check_File (Name : String) is
         Target : constant String := FS.Join (Root, Name);
      begin
         if FS.Canonical_Path (Target) /= Target or else Dir.Kind (Target) /= Dir.Ordinary_File
           or else not Payload.Same (FS.Join (Source, Name), Target)
         then
            raise Program_Error with "missing, linked or changed file " & Target;
         end if;
      end Check_File;
   begin
      if Root = "/" or else Root = Source or else FS.Is_Link (Root) then
         raise Program_Error with "unsafe destination";
      end if;
      if Remove then
         for File of Payload.Files loop
            Check_File (File.all);
         end loop;
         for File of Payload.Files loop
            declare
               Path : constant String := FS.Join (Root, File.all);
               Parent : constant String := Dir.Containing_Directory (Path);
               procedure Prune (Name : String) is
               begin
                  if Name /= Root and then FS.Delete_Empty_Directory (Name) then
                     Prune (Dir.Containing_Directory (Name));
                  end if;
               end Prune;
            begin
               if not FS.Delete_File (Path) then
                  raise Program_Error with "cannot remove " & Path;
               end if;
               Prune (Parent);
            end;
         end loop;
         if not FS.Delete_Empty_Directory (Root) then
            Ada.Text_IO.Put_Line ("Retained directory " & Root);
         end if;
      else
         if not FS.Entry_Is_Absent (Root)
           or else FS.Canonical_Path (Dir.Containing_Directory (Root)) /= Dir.Containing_Directory (Root)
           or else not FS.Create_Directory (Root)
         then
            raise Program_Error with "use a new directory under an existing canonical parent";
         end if;
         for File of Payload.Files loop
            declare
               Target : constant String := FS.Join (Root, File.all);
            begin
               Dir.Create_Path (Dir.Containing_Directory (Target));
               if not FS.Entry_Is_Absent (Target) then
                  raise Program_Error with "destination already exists";
               end if;
               Project_Tools.Files.Copy_File (FS.Join (Source, File.all), Target);
               Check_File (File.all);
            end;
         end loop;
         GNAT.OS_Lib.Set_Executable (FS.Join (Root, "bin/books"));
      end if;
   end Apply;
begin
   if CLI.Argument_Count /= 2 or else CLI.Argument (1) not in "--install" | "--uninstall"
     or else CLI.Argument (2) = ""
   then
      Ada.Text_IO.Put_Line ("Usage: books_setup --install|--uninstall PREFIX");
      CLI.Set_Exit_Status (CLI.Failure);
   else
      Apply (CLI.Argument (2), CLI.Argument (1) = "--uninstall");
   end if;
end Books_Setup;
