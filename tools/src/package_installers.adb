with Ada.Characters.Handling;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Books_Config;
with GNAT.OS_Lib;
with Imagelib.Encoding;
with Payload;
with Project_Tools.Files; use Project_Tools.Files;
with Project_Tools.Packaging;
with Project_Tools.Processes; use Project_Tools.Processes;

--  Books' macOS disk image and Windows installer, made from the release
--  build in bin/:
--
--    package_installers macos-arm64|macos-x86_64|windows-x86_64 OUT [VERSION]
--
--  VERSION defaults to the one alire.toml declares.
--
--  stages OUT/books-VERSION-PLATFORM (the program, stripped, with any
--  toolchain library it loads beside it, and share/ with the licences), then
--  writes books-VERSION-PLATFORM.dmg or books-VERSION-windows-x86_64-setup.exe
--  to OUT. Run it from the repository root under alr exec, so the
--  toolchain's strip and gcc are on PATH. The mechanics are
--  Project_Tools.Packaging's; what is here is what Books' packages say.
procedure Package_Installers is
   package Packaging renames Project_Tools.Packaging;
   function "+" (Item : String) return Ada.Strings.Unbounded.Unbounded_String
     renames Ada.Strings.Unbounded.To_Unbounded_String;

   SVG : constant String := "share/icons/hicolor/scalable/apps/books.svg";
   PNG : constant String := "share/icons/hicolor/256x256/apps/books.png";
   Desktop_Entry : constant String := "share/applications/books.desktop";
   Mac_Icon : constant String := "obj/package/icons/books.icns";
   Windows_Icon : constant String := "packaging/windows/books.ico";

   procedure Usage is
   begin
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error,
         "usage: package_installers macos-arm64|macos-x86_64|windows-x86_64 OUT [VERSION]");
      Ada.Command_Line.Set_Exit_Status (2);
   end Usage;

   procedure Ensure_Parent (Path : String) is
   begin
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Path));
   end Ensure_Parent;

   procedure Write_Bytes (Path : String; Bytes : Imagelib.Byte_Array) is
   begin
      Ensure_Parent (Path);
      Write_Raw_File (Path, String'[for B of Bytes => Character'Val (B)]);
   end Write_Bytes;

   --  Text without the white space around it, line ends included: a
   --  command's output ends with one.
   Blank : constant Ada.Strings.Maps.Character_Set := Ada.Strings.Maps.To_Set (" " & ASCII.HT & ASCII.LF & ASCII.CR);
   function Trimmed (Text : String) return String is
     (Ada.Strings.Fixed.Trim (Text, Blank, Blank));

   function Starts (Text, Prefix : String) return Boolean is
     (Text'Length >= Prefix'Length and then Text (Text'First .. Text'First + Prefix'Length - 1) = Prefix);

   --  The lines of Text, each without its line end.
   procedure For_Each_Line (Text : String; Process : not null access procedure (Line : String)) is
      First : Positive := Text'First;
   begin
      for I in Text'Range loop
         if Text (I) = ASCII.LF then
            Process (Trimmed (Ada.Strings.Fixed.Trim (Text (First .. I - 1), Ada.Strings.Right)));
            First := I + 1;
         end if;
      end loop;
      if First <= Text'Last then
         Process (Trimmed (Text (First .. Text'Last)));
      end if;
   end For_Each_Line;

   function Without_Return (Line : String) return String is
     (if Line'Length > 0 and then Line (Line'Last) = ASCII.CR then Line (Line'First .. Line'Last - 1) else Line);

   function First_Word (Line : String) return String is
      Space : constant Natural := Ada.Strings.Fixed.Index (Line, " ");
   begin
      return (if Space = 0 then Line else Line (Line'First .. Space - 1));
   end First_Word;

   --  The share/ files, the licences and README: the payload but its Linux
   --  program, desktop entry and drawn icon, which are made here.
   procedure Stage_Data (Root : String; Drawing : Imagelib.Byte_Array) is
      use type Imagelib.Outcome;
      Image : Imagelib.Image;
      Status : Imagelib.Outcome;
   begin
      for Member of Payload.Files loop
         declare
            Path : constant String := Member.all;
         begin
            if Path not in "bin/books" | Desktop_Entry | PNG | "share/applications/books-opds.desktop" then
               Ensure_Parent (Root & "/" & Path);
               Copy_File (Path, Root & "/" & Path);
            end if;
         end;
      end loop;
      Imagelib.Decode (Drawing, Image, Status, Max_Side => 256, Upscale => True);
      if Status /= Imagelib.Decoded or else Image.Width /= 256 then
         raise Packaging.Packaging_Error with "cannot draw the icon from " & SVG;
      end if;
      Write_Bytes (Root & "/" & PNG, Imagelib.Encoding.To_PNG (Image));
   end Stage_Data;

   --  macOS: the program, stripped, with each library it loads that is
   --  neither the system's nor Homebrew's beside it (the toolchain's
   --  libgcc_s), loaded through @executable_path; Build_Mac_Disk_Image then
   --  carries Homebrew's into the app. strip and install_name_tool void the
   --  linker's ad-hoc signature, without which Apple silicon will not run it.
   procedure Stage_Mac_Program (Root : String) is
      Program : constant String := Root & "/bin/books";
      Brew : constant String := Trimmed (Command_Output (Locate_Command ("brew"), Arguments ([Argument ("--prefix")])));
      procedure Sign (Path : String) is
      begin
         Run ("sign " & Path, ".", Locate_Command ("codesign"),
              Arguments ([Argument ("--force"), Argument ("--sign"), Argument ("-"), Argument (Path)]));
      end Sign;
      procedure Bundle (Line : String) is
         Library : constant String := First_Word (Line);
         Base : constant String := Ada.Directories.Simple_Name (Library);
         Target : constant String := Root & "/bin/" & Base;
      begin
         if Library = "" or else Starts (Library, "/usr/lib/") or else Starts (Library, "/System/")
           or else Starts (Library, Brew & "/") or else Starts (Line, Program)
         then
            return;
         end if;
         if not Ada.Directories.Exists (Target) then
            declare
               Source : constant String :=
                 (if Starts (Library, "@")
                  then Trimmed (Command_Output (Locate_Command ("gcc"),
                                                Arguments ([Argument ("-print-file-name=" & Base)])))
                  else Library);
            begin
               if not Ada.Directories.Exists (Source) then
                  raise Packaging.Packaging_Error with "books needs " & Library & ", which was not found";
               end if;
               Copy_File (Source, Target);
               GNAT.OS_Lib.Set_Writable (Target);
               Run ("name " & Base, ".", Locate_Command ("install_name_tool"),
                    Arguments ([Argument ("-id"), Argument ("@executable_path/" & Base), Argument (Target)]));
               Sign (Target);
               Ada.Text_IO.Put_Line ("bundled " & Base);
            end;
         end if;
         Run ("relink " & Base, ".", Locate_Command ("install_name_tool"),
              Arguments ([Argument ("-change"), Argument (Library), Argument ("@executable_path/" & Base),
                          Argument (Program)]));
      end Bundle;
   begin
      if not Ada.Directories.Exists ("bin/books") then
         raise Packaging.Packaging_Error with "bin/books is missing: build the release first";
      end if;
      Copy_File ("bin/books", Program);
      GNAT.OS_Lib.Set_Executable (Program);
      Run ("strip", ".", Locate_Command ("strip"), Arguments ([Argument (Program)]));
      For_Each_Line (Command_Output (Locate_Command ("otool"), Arguments ([Argument ("-L"), Argument (Program)])),
                     Bundle'Access);
      Sign (Program);
   end Stage_Mac_Program;

   --  An MSYS path such as /c/msys64/mingw64/bin/glfw3.dll as Windows names it.
   function Windows_Path (Path : String) return String is
     (if Path'Length >= 3 and then Path (Path'First) = '/' and then Path (Path'First + 2) = '/'
      then Ada.Characters.Handling.To_Upper (Path (Path'First + 1)) & ":" & Path (Path'First + 2 .. Path'Last)
      else Path);

   --  Windows: the program, stripped, with every DLL it loads that is not
   --  Windows' own (GLFW from MSYS2, the toolchain's runtime) beside it, but
   --  the Vulkan loader, which the graphics driver installs and must match.
   procedure Stage_Windows_Program (Root : String) is
      Program : constant String := Root & "/bin/books.exe";
      procedure Bundle (Raw : String) is
         Line : constant String := Without_Return (Raw);
         Arrow : constant Natural := Ada.Strings.Fixed.Index (Line, "=> ");
      begin
         if Arrow = 0 then
            return;
         end if;
         declare
            Library : constant String := First_Word (Trimmed (Line (Arrow + 3 .. Line'Last)));
            Lower : constant String := Ada.Characters.Handling.To_Lower (Library);
            Source : constant String := Windows_Path (Library);
         begin
            if Library = "" or else Starts (Lower, "/c/windows/")
              or else Ada.Strings.Fixed.Index (Lower, "vulkan-1.dll") /= 0
            then
               return;
            elsif not Ada.Directories.Exists (Source) then
               raise Packaging.Packaging_Error with "books.exe needs a DLL that was not found: " & Library;
            end if;
            Copy_File (Source, Root & "/bin/" & Ada.Directories.Simple_Name (Source));
            Ada.Text_IO.Put_Line ("bundled " & Ada.Directories.Simple_Name (Source));
         end;
      end Bundle;
   begin
      if not Ada.Directories.Exists ("bin/books.exe") then
         raise Packaging.Packaging_Error with "bin/books.exe is missing: build the release first";
      end if;
      Copy_File ("bin/books.exe", Program);
      Run ("strip", ".", Locate_Command ("strip"), Arguments ([Argument (Program)]));
      For_Each_Line (Command_Output (Locate_Command ("ldd"), Arguments ([Argument (Program)])), Bundle'Access);
   end Stage_Windows_Program;
begin
   if Ada.Command_Line.Argument_Count not in 2 .. 3
     or else Ada.Command_Line.Argument (1) not in "macos-arm64" | "macos-x86_64" | "windows-x86_64"
   then
      Usage;
      return;
   end if;
   declare
      Platform : constant String := Ada.Command_Line.Argument (1);
      Version : constant String :=
        (if Ada.Command_Line.Argument_Count = 3 then Ada.Command_Line.Argument (3) else Books_Config.Crate_Version);
      Output : constant String := Ada.Directories.Full_Name (Ada.Command_Line.Argument (2));
      Root : constant String := Output & "/books-" & Version & "-" & Platform;
      Source : constant String := Read_Raw_File (SVG);
      Drawing : constant Imagelib.Byte_Array := [for C of Source => Character'Pos (C)];
      Manifest : constant String := Read_Raw_File ("alire.toml");
      App : constant Packaging.Application :=
        (Program      => +"books",
         Display_Name => +"Books",
         Identifier   => +"dk.bracke.books",
         Summary      => +Packaging.Manifest_Value (Manifest, "description"),
         Description  =>
           +("Books opens local EPUB books in place and reads them in a window drawn" & ASCII.LF
             & "with Vulkan. It is written in Ada."),
         Maintainer   => +"",
         Homepage     => +Packaging.Manifest_Value (Manifest, "website"),
         License      => +Packaging.Manifest_Value (Manifest, "licenses"),
         Deb_Section  => +"text",
         Mac_Category => +"public.app-category.books",
         Mac_Icon     => +Mac_Icon);
   begin
      if Ada.Directories.Exists (Root) then
         Delete_Tree (Root);
      end if;
      Ada.Directories.Create_Path (Root & "/bin");
      Stage_Data (Root, Drawing);
      if Platform = "windows-x86_64" then
         Write_Bytes (Windows_Icon, Imagelib.Encoding.Windows_Icon (Drawing));
         Write_Bytes (Root & "/share/icons/books.ico", Imagelib.Encoding.Windows_Icon (Drawing));
         Stage_Windows_Program (Root);
         Run ("staged version", Root, Root & "/bin/books.exe", Arguments ([Argument ("--version")]));
         Packaging.Build_Windows_Installer
           (Script      => "packaging/windows/books.iss",
            Staged      => Root,
            Version     => Version,
            Output_Dir  => Output,
            Output_Name => "books-" & Version & "-" & Platform & "-setup");
      else
         Write_Bytes (Mac_Icon, Imagelib.Encoding.Mac_Icon (Drawing));
         Stage_Mac_Program (Root);
         Run ("staged version", Root, Root & "/bin/books", Arguments ([Argument ("--version")]));
         --  Finder offers Books for EPUB books and comics, never as their default, and
         --  hands it each one as an open-document event (Glfw.Open_Requests).
         Packaging.Build_Mac_Disk_Image
           (App, Root, Version, Output, Platform => Platform,
            Documents => [1 => (Name => +"EPUB book", Content_Type => +"org.idpf.epub-container",
                                Conforms_To => +"public.zip-archive", Extension => +"epub",
                                MIME_Type => +"application/epub+zip"),
                          2 => (Name => +"Comic book", Content_Type => +"dk.bracke.books.cbz",
                                Conforms_To => +"public.zip-archive", Extension => +"cbz",
                                MIME_Type => +"application/vnd.comicbook+zip"),
                          3 => (Name => +"Comic book (RAR)", Content_Type => +"dk.bracke.books.cbr",
                                Conforms_To => +"public.data", Extension => +"cbr",
                                MIME_Type => +"application/vnd.comicbook-rar"),
                          4 => (Name => +"Comic book (7z)", Content_Type => +"dk.bracke.books.cb7",
                                Conforms_To => +"public.data", Extension => +"cb7",
                                MIME_Type => +"application/x-cb7"),
                          5 => (Name => +"Comic book (tar)", Content_Type => +"dk.bracke.books.cbt",
                                Conforms_To => +"public.tar-archive", Extension => +"cbt",
                                MIME_Type => +"application/x-cbt")],
            --  A catalogue's sign-in in the browser answers with an opds: link.
            Schemes => [1 => +"opds"]);
      end if;
   end;
exception
   when Error : Packaging.Packaging_Error =>
      Ada.Text_IO.Put_Line
        (Ada.Text_IO.Standard_Error, "package_installers: " & Ada.Exceptions.Exception_Message (Error));
      Ada.Command_Line.Set_Exit_Status (1);
end Package_Installers;
