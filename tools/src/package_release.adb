with Ada.Directories;
with Hostkit.Fs;
with Payload;
with Ada.Strings.Unbounded;
with Books_Config;
with GNAT.OS_Lib;
with Imagelib.Encoding;
with Project_Tools.Files; use Project_Tools.Files;
with Project_Tools.Processes; use Project_Tools.Processes;

procedure Package_Release is
   use type Imagelib.Outcome;
   Base : constant String := "obj/package/books-" & Books_Config.Crate_Version & "-linux/";
   SVG : constant String := "share/icons/hicolor/scalable/apps/books.svg";
   Desktop : constant String := "share/applications/books.desktop";
   --  Opens the opds: links a catalogue's sign-in in the browser answers with.
   Sign_In_Entry : constant String := "share/applications/books-opds.desktop";
   Source : constant String := Read_Raw_File (SVG);
   Drawing : constant Imagelib.Byte_Array := [for C of Source => Character'Pos (C)];
   Check : constant Boolean := Has_Argument ("--check");
   procedure Ensure_Parent (Path : String) is
   begin
      Ada.Directories.Create_Path (Ada.Directories.Containing_Directory (Path));
   end Ensure_Parent;
   procedure Stage (Path : String) is
   begin
      if not Check then
         Ensure_Parent (Base & Path);
         Copy_File (Path, Base & Path);
      end if;
      Require_File (Base & Path, "missing runtime file");
      if not Payload.Same (Base & Path, Path) then
         raise Program_Error with "stale " & Path;
      end if;
   end Stage;
   procedure Icon (Path : String; Bytes : Imagelib.Byte_Array) is
      Content : Ada.Strings.Unbounded.Unbounded_String;
      Buffer : String (1 .. 8192);
      Used : Natural := 0;
   begin
      for B of Bytes loop
         Used := Used + 1;
         Buffer (Used) := Character'Val (B);
         if Used = Buffer'Last then
            Ada.Strings.Unbounded.Append (Content, Buffer);
            Used := 0;
         end if;
      end loop;
      Ada.Strings.Unbounded.Append (Content, Buffer (1 .. Used));
      if not Check then
         Ensure_Parent (Path);
         Write_Raw_File (Path, Ada.Strings.Unbounded.To_String (Content));
      end if;
      if Read_Raw_File (Path) /= Ada.Strings.Unbounded.To_String (Content) then
         raise Program_Error with "stale generated icon";
      end if;
   end Icon;
   Image : Imagelib.Image;
   Status : Imagelib.Outcome;
begin
   if Books_Config.Alire_Host_OS /= "linux" or else not Has_Line (Desktop, "Exec=books %F")
     or else not Has_Line (Desktop, "MimeType=application/epub+zip;application/vnd.comicbook+zip;"
                           & "application/vnd.comicbook-rar;application/x-cb7;application/x-cbt;")
     or else not Has_Line (Desktop, "Icon=books")
     or else not Has_Line (Sign_In_Entry, "Exec=books %u")
     or else not Has_Line (Sign_In_Entry, "MimeType=x-scheme-handler/opds;")
     or else not Has_Line (Sign_In_Entry, "NoDisplay=true")
   then
      raise Program_Error with "invalid desktop entry or unsupported platform";
   end if;
   for I in Payload.Files'First .. Payload.Files'Last - 1 loop
      Stage (Payload.Files (I).all);
   end loop;
   if not Check then
      Copy_File ("tools/bin/books_setup", Base & "books_setup");
      GNAT.OS_Lib.Set_Executable (Base & "books_setup");
      GNAT.OS_Lib.Set_Executable (Base & "bin/books");
   end if;
   if not Payload.Same ("tools/bin/books_setup", Base & "books_setup") then
      raise Program_Error with "stale installer";
   end if;
   Imagelib.Decode (Drawing, Image, Status, Max_Side => 256, Upscale => True);
   if Status /= Imagelib.Decoded or else Image.Width /= 256 then
      raise Program_Error with "cannot draw icon";
   end if;
   Icon (Base & Payload.Files (Payload.Files'Last).all, Imagelib.Encoding.To_PNG (Image));
   Icon ("obj/package/icons/books.ico", Imagelib.Encoding.Windows_Icon (Drawing));
   Icon ("obj/package/icons/books.icns", Imagelib.Encoding.Mac_Icon (Drawing));
   Run ("packaged version", Base, "./bin/books", Arguments ([Argument ("--version")]));
   Run ("packaged catalogue", Base, "./bin/books", Arguments ([Argument ("--headless-smoke")]));
   Run ("packaged reader", Base, "./bin/books",
        Arguments ([Argument ("--headless-smoke"),
                    Argument (Ada.Directories.Full_Name ("tests/fixtures/basic.epub"))]));
   declare
      Temp : constant String := Hostkit.Fs.Create_Temporary_Directory ("books-install");
      Prefix : constant String := Temp & "/installed";
   begin
      if Temp = "" then
         raise Program_Error with "temporary directory unavailable";
      end if;
      Run ("install", Base, "./books_setup", Arguments ([Argument ("--install"), Argument (Prefix)]));
      Run ("installed reader", Prefix, "./bin/books",
           Arguments ([Argument ("--headless-gui"),
                       Argument (Ada.Directories.Full_Name ("tests/fixtures/basic.epub"))]));
      Run ("uninstall", Base, "./books_setup", Arguments ([Argument ("--uninstall"), Argument (Prefix)]));
      if not Hostkit.Fs.Delete_Empty_Directory (Temp) then
         raise Program_Error with "installation left files behind";
      end if;
   end;
end Package_Release;
