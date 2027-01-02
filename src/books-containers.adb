with Ada.Characters.Handling;
with Ada.Streams;
with GNAT.OS_Lib;
with Hostkit.Regular_Files;
with Hostkit.Fs;
with Ada.Strings.Fixed;
with Books.URIs;
with Archive.Archives.Readers.Zip;
with Archive.Archives.Errors;
with Archive.Types;
with CryptoLib.Hashes;
with Interfaces;
with Zlib;

with Books.Repack;

package body Books.Containers is
   procedure Move (From, Into : in out Source) is
   begin
      Into.Valid := False;
      Into.Path := From.Path;
      Into.ID := From.ID;
      Into.Work := From.Work;
      Into.Read_Whole.Move (From.Read_Whole);
      Into.Index.Move (From.Index);
      Into.Locked.Move (From.Locked);
      Into.Reservation := From.Reservation;
      Budgets.Release (From.Reservation);
      Into.Inner := From.Inner;
      Into.Snapshot := From.Snapshot;
      Into.Seen := From.Seen;
      Budgets.Release (From.Inner);
      Budgets.Release (From.Snapshot);
      Handles.Move (From.File, Into.File);
      Into.Valid := From.Valid;
      From.Valid := False;
   end Move;
   use Ada.Strings.Unbounded, Books.Errors, Books.Limits, Entries;
   use type Types.Publication_ID, Archive.Types.Uncompressed_Size, Archive.Types.Source_Offset;
   package Zip renames Archive.Archives.Readers.Zip;
   package Results renames Archive.Archives.Errors;
   subtype Failure is Code range Read_Error .. Layout_Error;
   function Failed (Status : Failure) return Resource is (Status => Status);
   use type Results.Error_Code;

   function Ready (Book : Source) return Boolean is (Book.Valid);
   function Fingerprint (Book : Source) return Types.Publication_ID is (Book.ID);
   function Held (Book : Source) return Boolean is (Handles.Is_Private (Book.File));

   --  Remove a file where it can be: one that is not is left for later.
   procedure Remove (Path : String) is
      Gone : constant Boolean := Hostkit.Fs.Delete_File (Path);
      pragma Unreferenced (Gone);
   begin
      null;
   end Remove;

   Folder : Unbounded_String;
   procedure Set_Snapshot_Folder (Path : String) is
   begin
      Folder := To_Unbounded_String (Path);
   end Set_Snapshot_Folder;

   --  Where snapshots go, or "" where the host names no cache folder.
   function Snapshot_Folder return String is
      Cache : constant String := Hostkit.Fs.Cache_Directory;
   begin
      return (if Folder /= Null_Unbounded_String then To_String (Folder)
              elsif Cache = "" then ""
              else Ada.Directories.Compose (Ada.Directories.Compose (Cache, "books"), "snapshots"));
   end Snapshot_Folder;

   procedure Remove_Leftover_Snapshots (Age : Duration := 600.0) is
      use type Ada.Calendar.Time;
      Where : constant String := Snapshot_Folder;
      Before : constant Ada.Calendar.Time := Ada.Calendar.Clock - Age;
      procedure Visit (Item : Ada.Directories.Directory_Entry_Type) is
         Name : constant String := Ada.Directories.Simple_Name (Item);
         Number : constant String :=
           (if Name'Length > 14 then Name (Name'First + 9 .. Name'Last - 5) else "");
      begin
         if Number /= "" and then (for all C of Number => C in '0' .. '9')
           and then Ada.Directories.Modification_Time (Item) < Before
         then
            Remove (Ada.Directories.Full_Name (Item));
         end if;
      exception
         when Ada.Directories.Name_Error | Ada.Directories.Use_Error | Ada.Calendar.Time_Error =>
            null;  --  Gone meanwhile, or no time to read: left.
      end Visit;
      procedure Visit_Media (Item : Ada.Directories.Directory_Entry_Type) is
      begin
         if Ada.Directories.Modification_Time (Item) < Before then
            Remove (Ada.Directories.Full_Name (Item));
         end if;
      exception
         when Ada.Directories.Name_Error | Ada.Directories.Use_Error | Ada.Calendar.Time_Error =>
            null;
      end Visit_Media;
   begin
      if Where /= "" then
         Ada.Directories.Search (Where, "snapshot-*.epub", [Ada.Directories.Ordinary_File => True, others => False],
                                 Visit'Access);
         Ada.Directories.Search (Where, "media-*", [Ada.Directories.Ordinary_File => True, others => False],
                                 Visit_Media'Access);
      end if;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         null;
   end Remove_Leftover_Snapshots;

   --  A new private file for a snapshot, open for writing, and its path; an
   --  invalid descriptor where none can be made.
   procedure New_Snapshot (Path : out Unbounded_String; Sink : out GNAT.OS_Lib.File_Descriptor) is
      use type GNAT.OS_Lib.File_Descriptor;
      Where : constant String := Snapshot_Folder;
   begin
      Sink := GNAT.OS_Lib.Invalid_FD;
      Path := Null_Unbounded_String;
      if Where = "" or else not (Ada.Directories.Exists (Where) or else Hostkit.Fs.Create_Path (Where)) then
         return;
      end if;
      for N in 1 .. 64 loop
         declare
            Number : constant String := Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left);
            Name : constant String := Ada.Directories.Compose (Where, "snapshot-" & Number & ".epub");
         begin
            Sink := Hostkit.Regular_Files.Create_New (Name, 8#600#);
            if Sink /= GNAT.OS_Lib.Invalid_FD then
               Path := To_Unbounded_String (Name);
               return;
            end if;
         end;
      end loop;
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         Sink := GNAT.OS_Lib.Invalid_FD;
         Path := Null_Unbounded_String;
   end New_Snapshot;
   function Contains (Book : Source; Name : String) return Boolean is
     (Book.Valid and then Book.Index.Contains (Name));

   --  The SHA-256 of the whole open file, read through its handle.
   --  The SHA-256 of the file's bytes, which Copy, where given, is set to,
   --  and Sink, where valid, written with: Sunk tells whether all of them.
   function Digest
     (File : in out Handles.Handle; Stop : Jobs.Cancellation; ID : out Types.Publication_ID;
      Copy : access Unbounded_String := null; Sink : GNAT.OS_Lib.File_Descriptor := GNAT.OS_Lib.Invalid_FD;
      Sunk : access Boolean := null) return Code
   is
      use type GNAT.OS_Lib.File_Descriptor;
      package Hash renames CryptoLib.Hashes;
      Context : Hash.SHA256_Context;
      Chunk : Zlib.Byte_Array (1 .. 65_536);
      Length, Offset : Size := 0;
      Status : Results.Error_Code;
   begin
      if Stop.Requested then
         return Stopped;
      end if;
      Length := Size (File.Size);
      if Length > Max_File then
         return Too_Large;
      end if;
      Hash.Initialize_SHA256 (Context);
      while Offset < Length loop
         if Stop.Requested then
            return Stopped;
         end if;
         declare
            Part : Zlib.Byte_Array renames Chunk (1 .. Natural (Size'Min (Chunk'Length, Length - Offset)));
         begin
            File.Read (Natural (Offset), Part, Status);
            if Status /= Results.Ok then
               return Read_Error;
            end if;
            Hash.Update (Context, Ada.Streams.Stream_Element_Array'
              [for B of Part => Ada.Streams.Stream_Element (B)]);
            if Copy /= null then
               Append (Copy.all, String'[for B of Part => Character'Val (B)]);
            end if;
            if Sink /= GNAT.OS_Lib.Invalid_FD and then Sunk /= null and then Sunk.all
              and then GNAT.OS_Lib.Write (Sink, Part'Address, Part'Length) /= Part'Length
            then
               Sunk.all := False;
            end if;
            Offset := Offset + Part'Length;
         end;
      end loop;
      ID := [for B of Hash.Finalize (Context) => Interfaces.Unsigned_8 (B)];
      return OK;
   exception
      when Ada.Directories.Use_Error | Ada.Directories.Name_Error => return Read_Error;
   end Digest;

   --  The path's size and modification time now; unknown where it is gone.
   function Stamp_Of (Path : String) return Stamp is
   begin
      return (Hostkit.Fs.Size_Of (Path), Hostkit.Fs.Modification_Time_Of (Path), True);
   exception
      when others => return (others => <>);
   end Stamp_Of;

   --  Whether the path still holds the book's bytes: where its size and
   --  modification time are those they had when its hash last matched, yes
   --  without hashing again (each entry's CRC-32 still checks what is read
   --  of it); otherwise only when a regular file there has the book's hash.
   function Check (Book : in out Source; Stop : Jobs.Cancellation) return Code is
      use type Ada.Calendar.Time;
      use type Ada.Directories.File_Size;
      Path : constant String := To_String (Book.Path);
      Now : constant Stamp := Stamp_Of (Path);
   begin
      if Stop.Requested then
         return Stopped;
      elsif Handles.Is_Private (Book.File) then
         --  Read from its snapshot: what the file holds now is not asked.
         return OK;
      elsif Now.Known and then Book.Seen.Known and then Now.Size = Book.Seen.Size and then Now.Time = Book.Seen.Time
      then
         return OK;
      end if;
      declare
         ID : Types.Publication_ID;
         Current : Handles.Handle;
         Status : constant Code := (if Handles.Acquire (Current, Path) then Digest (Current, Stop, ID)
                                    else Read_Error);
      begin
         if Status = Stopped then
            return Stopped;
         elsif Status /= OK or else Book.ID /= ID then
            Book.Valid := False;
            Book.Seen := (others => <>);
            Handles.Close (Book.File);
            return Source_Changed;
         end if;
         Book.Seen := Now;
         return OK;
      end;
   end Check;

   procedure Protect (Book : in out Source; Name : String) is
   begin
      Book.Locked.Include (Name);
   end Protect;

   function Work_Done (Book : Source) return Size is (Book.Work);

   function Read
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation;
      Maximum : Size := Max_Resource) return Resource
   is
      Buffer : Unbounded_String;
      Expected : Size;
      Again, Plain : Boolean;
      Status : Code := OK;
      Result : Zip.Stream_Result;
      procedure Collect (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
      begin
         if Stop.Requested then
            Status := Stopped;
         elsif not Fits (Size (Length (Buffer)), Bytes'Length, Expected) then
            Status := Integrity_Error;
         else
            Append (Buffer, String'[for B of Bytes => Character'Val (B)]);
         end if;
         Continue := Status = OK;
      end Collect;
   begin
      if Stop.Requested then
         return (Status => Stopped);
      elsif not Book.Valid then
         return (Status => Source_Changed);
      elsif not Book.Index.Contains (Name) then
         return (Status => Missing);
      elsif Book.Locked.Contains (Name) then
         return (Status => DRM_Protected);
      end if;
      declare
         Item : constant Archive_Entry := Book.Index.Element (Name);
      begin
         Expected := Size (Item.Uncompressed.Value);
         Again := Book.Read_Whole.Contains (Name);
         --  A member stored without compression cannot expand: its bytes
         --  are the file's own, so it is not counted against Max_Work.
         Plain := Item.Method = Entries.Zip_Stored;
         if Expected > Maximum
           or else (not Again and then not Plain and then not Fits (Book.Work, Expected, Max_Work))
         then
            return (Status => Too_Large);
         end if;
         Status := Check (Book, Stop);
         if Status /= OK then
            return Failed (Status);
         end if;
         if Again then
            --  Read whole before: if it fails now, it counts again.
            Book.Read_Whole.Exclude (Name);
         elsif not Plain then
            Book.Work := Book.Work + Expected;
         end if;
         Result := Zip.Stream_Payload_Source (Book.File, Item, Collect'Access);
      end;
      if Status = OK then
         Status := Check (Book, Stop);
      end if;
      if Status /= OK then
         return Failed (Status);
      elsif Result.Status = Results.Limit_Exceeded then
         return (Status => Too_Large);
      elsif Result.Status /= Results.Ok or else Result.Integrity /= Verified
        or else Size (Length (Buffer)) /= Expected
      then
         return (Status => Integrity_Error);
      end if;
      Book.Read_Whole.Include (Name);
      return (OK, Buffer);
   exception
      when Storage_Error => return (Status => Too_Large);
   end Read;

   function Read_Head
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation; Count : Size) return Resource
   is
      Buffer : Unbounded_String;
      Status : Code := OK;
      Result : Zip.Stream_Result;
      Expected : Size;
      procedure Collect (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
         Room : constant Size := Count - Size (Length (Buffer));
         Last : constant Integer :=
           (if Size (Bytes'Length) <= Room then Bytes'Last else Bytes'First + Natural (Room) - 1);
      begin
         if Stop.Requested then
            Status := Stopped;
         else
            Append (Buffer, String'[for B of Bytes (Bytes'First .. Last) => Character'Val (B)]);
         end if;
         Continue := Status = OK and then Size (Length (Buffer)) < Count;
      end Collect;
   begin
      if Stop.Requested then
         return (Status => Stopped);
      elsif not Book.Valid then
         return (Status => Source_Changed);
      elsif not Book.Index.Contains (Name) then
         return (Status => Missing);
      elsif Book.Locked.Contains (Name) then
         return (Status => DRM_Protected);
      end if;
      declare
         Item : constant Archive_Entry := Book.Index.Element (Name);
         Plain : constant Boolean := Item.Method = Entries.Zip_Stored;
         Taken : constant Size := Size'Min (Count, Size (Item.Uncompressed.Value));
      begin
         Expected := Size (Item.Uncompressed.Value);
         if not Plain and then not Fits (Book.Work, Taken, Max_Work) then
            return (Status => Too_Large);
         end if;
         Status := Check (Book, Stop);
         if Status /= OK then
            return Failed (Status);
         end if;
         if not Plain then
            Book.Work := Book.Work + Taken;
         end if;
         Result := Zip.Stream_Payload_Source (Book.File, Item, Collect'Access);
      end;
      if Status = OK then
         Status := Check (Book, Stop);
      end if;
      if Status /= OK then
         return Failed (Status);
      elsif Size (Length (Buffer)) >= Size'Min (Count, Expected) and then Length (Buffer) > 0 then
         --  Read whole, it was checked; cut short, as far as it went.
         if Size (Length (Buffer)) = Expected
           and then (Result.Status /= Results.Ok or else Result.Integrity /= Verified)
         then
            return (Status => Integrity_Error);
         end if;
         return (OK, Buffer);
      elsif Result.Status = Results.Limit_Exceeded then
         return (Status => Too_Large);
      end if;
      return (Status => Integrity_Error);
   exception
      when Storage_Error => return (Status => Too_Large);
   end Read_Head;

   procedure Copy_Out
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation; Path : out Unbounded_String;
      Status : out Code; Maximum : Size := Max_Media)
   is
      use type GNAT.OS_Lib.File_Descriptor;
      Where : constant String := Snapshot_Folder;
      Dot : constant Natural := Ada.Strings.Fixed.Index (Name, ".", Ada.Strings.Backward);
      Slash : constant Natural := Ada.Strings.Fixed.Index (Name, "/", Ada.Strings.Backward);
      Extension : constant String :=
        (if Dot > Slash and then Dot < Name'Last and then Name'Last - Dot <= 8
           and then (for all C of Name (Dot + 1 .. Name'Last) => C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9')
         then Name (Dot .. Name'Last) else "");
      Sink : GNAT.OS_Lib.File_Descriptor := GNAT.OS_Lib.Invalid_FD;
      Written, Expected : Size := 0;
      Result : Zip.Stream_Result;
      procedure Collect (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
      begin
         if Stop.Requested then
            Status := Stopped;
         elsif not Fits (Written, Bytes'Length, Expected) then
            Status := Integrity_Error;
         elsif Bytes'Length > 0
           and then GNAT.OS_Lib.Write (Sink, Bytes (Bytes'First)'Address, Integer (Bytes'Length))
             /= Integer (Bytes'Length)
         then
            Status := Read_Error;
         else
            Written := Written + Size (Bytes'Length);
         end if;
         Continue := Status = OK;
      end Collect;
      procedure Abandon is
      begin
         if Sink /= GNAT.OS_Lib.Invalid_FD then
            GNAT.OS_Lib.Close (Sink);
            Sink := GNAT.OS_Lib.Invalid_FD;
         end if;
         if Path /= Null_Unbounded_String then
            Remove (To_String (Path));
            Path := Null_Unbounded_String;
         end if;
      end Abandon;
   begin
      Path := Null_Unbounded_String;
      Status := OK;
      if Stop.Requested then
         Status := Stopped;
         return;
      elsif not Book.Valid then
         Status := Source_Changed;
         return;
      elsif not Book.Index.Contains (Name) then
         Status := Missing;
         return;
      elsif Book.Locked.Contains (Name) then
         Status := DRM_Protected;
         return;
      end if;
      declare
         Item : constant Archive_Entry := Book.Index.Element (Name);
         Plain : constant Boolean := Item.Method = Entries.Zip_Stored;
      begin
         Expected := Size (Item.Uncompressed.Value);
         if Expected > Maximum or else (not Plain and then not Fits (Book.Work, Expected, Max_Work)) then
            Status := Too_Large;
            return;
         end if;
         Status := Check (Book, Stop);
         if Status /= OK then
            return;
         end if;
         if Where = "" or else not (Ada.Directories.Exists (Where) or else Hostkit.Fs.Create_Path (Where)) then
            Status := Read_Error;
            return;
         end if;
         for N in 1 .. 256 loop
            declare
               Number : constant String := Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left);
               File_Name : constant String := Ada.Directories.Compose (Where, "media-" & Number & Extension);
            begin
               Sink := Hostkit.Regular_Files.Create_New (File_Name, 8#600#);
               if Sink /= GNAT.OS_Lib.Invalid_FD then
                  Path := To_Unbounded_String (File_Name);
                  exit;
               end if;
            end;
         end loop;
         if Sink = GNAT.OS_Lib.Invalid_FD then
            Status := Read_Error;
            return;
         end if;
         if not Plain then
            Book.Work := Book.Work + Expected;
         end if;
         Result := Zip.Stream_Payload_Source (Book.File, Item, Collect'Access);
      end;
      if Status = OK then
         Status := Check (Book, Stop);
      end if;
      if Status = OK and then Result.Status = Results.Limit_Exceeded then
         Status := Too_Large;
      elsif Status = OK and then (Result.Status /= Results.Ok or else Result.Integrity /= Verified
                                  or else Written /= Expected)
      then
         Status := Integrity_Error;
      end if;
      if Status /= OK then
         Abandon;
         return;
      end if;
      GNAT.OS_Lib.Close (Sink);
   exception
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         Abandon;
         Status := Read_Error;
   end Copy_Out;

   procedure Remove_Media (Path : String) is
   begin
      if Path /= "" then
         Remove (Path);
      end if;
   end Remove_Media;

   function Inside (Item : Archive_Entry; Folder : String) return Boolean is
     (Length (Item.Original_Path) >= Folder'Length
      and then Slice (Item.Original_Path, 1, Folder'Length) = Folder);

   function Build_Index (Book : in out Source; Stop : Jobs.Cancellation) return Code is
      function Cancelled return Boolean is (Stop.Requested);
      Total : Size := 0;
      Resident : Size := 0;
   begin
      if Stop.Requested then
         return Stopped;
      end if;
      declare
         Result : constant Zip.Zip_Index_Result :=
           Zip.Index_Source (Book.File, Max_Entries, Natural (Max_Directory), Max_Path, Cancelled'Access,
                             Max_Resident => Natural (Max_Index_Scan));
      begin
         if Result.Status = Results.Limit_Exceeded then
            return Too_Large;
         elsif Result.Status = Results.Cancelled then
            return Stopped;
         elsif Result.Status /= Results.Ok or else Result.Entries.Is_Empty then
            return Invalid_Zip;
         end if;
         declare
            --  A zipped Apple Books package holds the book's files in one
            --  <title>.epub/ folder, mimetype anywhere: with no mimetype at the
            --  root and every entry inside that folder, it is the root. Files a
            --  tool such as Calibre adds under a root META-INF/ are left out.
            First : constant String := To_String (Result.Entries.First_Element.Original_Path);
            Slash : constant Natural := Ada.Strings.Fixed.Index (First, "/");
            Top : constant String := (if Slash = 0 then "" else First (First'First .. Slash));
            Wrapped : constant Boolean := Top'Length > 6
              and then Top (Top'Last - 5 .. Top'Last) = ".epub/"
              and then not (for some Item of Result.Entries => Item.Original_Path = "mimetype")
              and then (for some Item of Result.Entries => Item.Original_Path = Top & "mimetype")
              and then (for all Item of Result.Entries => Inside (Item, Top) or else Inside (Item, "META-INF/"));
            Skip : constant Natural := (if Wrapped then Top'Length else 0);
         begin
            for Item of Result.Entries loop
               declare
                  Name : constant String :=
                    (if Wrapped and then not Inside (Item, Top) then ""
                     else Slice (Item.Original_Path, Skip + 1, Length (Item.Original_Path)));
                  Cost : constant Size := Index_Entry + 2 * Name'Length + Size (Length (Item.Format_Metadata));
               begin
                  if Name = "" or else (Wrapped and then not Inside (Item, Top)) then
                     --  The wrapping folder's own entry, or one outside it.
                     goto Next;
                  end if;
                  if Stop.Requested then
                     return Stopped;
                  elsif not URIs.Safe (Name) then
                     return Invalid_Path;
                  elsif Book.Index.Contains (Name) then
                     return Duplicate_Name;
                  elsif Item.Encryption /= Not_Encrypted then
                     return Encrypted;
                  elsif Item.Method not in Zip_Stored | Zip_Deflate then
                     return Unsupported_Method;
                  elsif not Item.Uncompressed.Present or else not Item.Compressed.Present
                    or else not Item.Data_Offset.Present or else not Item.CRC32.Present
                    or else (Item.Method = Zip_Stored and then Item.Compressed.Value /= Item.Uncompressed.Value)
                  then
                     return Invalid_Zip;
                  elsif Item.Uncompressed.Value > Archive.Types.Uncompressed_Size (Max_Resource)
                    or else not Fits (Total, Size (Item.Uncompressed.Value), Max_Expanded)
                    or else not Fits (Resident, Cost, Max_Index)
                  then
                     return Too_Large;
                  elsif Name = "mimetype" and then (Item.Method /= Zip_Stored
                                                    or else (not Wrapped and then Item.Data_Offset.Value /= 38))
                  then
                     return Invalid_Mimetype;
                  end if;
                  Total := Total + Size (Item.Uncompressed.Value);
                  Resident := Resident + Cost;
                  --  Keep only what reading needs; comments and display fields go.
                  Book.Index.Insert (Name, (Item with delta Display_Name | Comment | Owner_Name | Group_Name
                                            | Permissions | Modified_Time | Link_Target => Null_Unbounded_String));
               end;
               <<Next>>
            end loop;
         end;
      end;
      if not Budgets.Reserve (Book.Reservation, Budgets.Indexes, Resident) then
         return Too_Large;
      end if;
      return (if Book.Index.Contains ("mimetype") then OK else Invalid_Mimetype);
   end Build_Index;

   --  The one EPUB inside a ZIP that is not one itself: the name of the
   --  only entry ending in .epub (any case) outside a __MACOSX folder, or
   --  empty for none or more.
   function Inner_Name (Book : Source) return String is
      Found : Unbounded_String;
      Count : Natural := 0;
   begin
      for C in Book.Index.Iterate loop
         declare
            Name : constant String := Maps.Key (C);
            Lower : constant String := Ada.Characters.Handling.To_Lower (Name);
         begin
            if Lower'Length > 5 and then Lower (Lower'Last - 4 .. Lower'Last) = ".epub"
              and then not (Lower'Length >= 9 and then Lower (Lower'First .. Lower'First + 8) = "__macosx/")
            then
               Count := Count + 1;
               Found := To_Unbounded_String (Name);
            end if;
         end;
      end loop;
      return (if Count = 1 then To_String (Found) else "");
   end Inner_Name;

   --  Read the one EPUB inside Book's file into memory, within its limit
   --  and the memory budget, and index that instead.
   function Open_Inner (Book : in out Source; Name : String; Stop : Jobs.Cancellation) return Code is
   begin
      Book.Valid := True;
      declare
         Inner : constant Resource := Read (Book, Name, Stop, Max_Inner_Book);
      begin
         Book.Valid := False;
         if Inner.Status /= OK then
            return Inner.Status;
         elsif not Budgets.Reserve (Book.Inner, Budgets.Inner_Books, Size (Length (Inner.Data))) then
            return Too_Large;
         end if;
         Handles.Hold (Book.File, Inner.Data);
         --  The outer file's snapshot, if it had one, is gone with it.
         Budgets.Release (Book.Snapshot);
      end;
      Book.Index.Clear;
      Budgets.Release (Book.Reservation);
      return Build_Index (Book, Stop);
   end Open_Inner;

   function Is_Picture_Name (Name : String) return Boolean is
      Lower : constant String := Ada.Characters.Handling.To_Lower (Name);
      function Ends (Suffix : String) return Boolean is
        (Lower'Length > Suffix'Length and then Lower (Lower'Last - Suffix'Length + 1 .. Lower'Last) = Suffix);
   begin
      return Ends (".jpg") or else Ends (".jpeg") or else Ends (".png") or else Ends (".gif")
        or else Ends (".webp") or else Ends (".bmp") or else Ends (".tif") or else Ends (".tiff")
        or else Ends (".avif") or else Ends (".jxl");
   end Is_Picture_Name;

   function Is_Book_Name (Path : String) return Boolean is
      Dot : constant Natural := Ada.Strings.Fixed.Index (Path, ".", Ada.Strings.Backward);
   begin
      return Dot > 0 and then Ada.Strings.Fixed.Index (Path (Dot .. Path'Last), "/") = 0
        and then Ada.Characters.Handling.To_Lower (Path (Dot + 1 .. Path'Last))
          in "epub" | "cbz" | "cbr" | "cb7" | "cbt";
   end Is_Book_Name;

   function Is_Page (Name : String) return Boolean is
      Lower : constant String := Ada.Characters.Handling.To_Lower (Name);
      Slash : constant Natural := Ada.Strings.Fixed.Index (Name, "/", Ada.Strings.Backward);
   begin
      return Is_Picture_Name (Name)
        and then not (Lower'Length >= 9 and then Lower (Lower'First .. Lower'First + 8) = "__macosx/")
        and then Slash < Name'Last and then Name (Slash + 1) /= '.';
   end Is_Page;

   function Is_Comic (Book : Source) return Boolean is (Book.Comic);
   function File_Path (Book : Source) return String is (To_String (Book.Path));

   function Names (Book : Source) return Name_Lists.Vector is
      Result : Name_Lists.Vector;
   begin
      for C in Book.Index.Iterate loop
         Result.Append (Maps.Key (C));
      end loop;
      return Result;
   end Names;

   --  A comic packed as RAR, 7z or tar: its pages repacked into a private
   --  stored ZIP, read in place of the file. Anything else is left as it is.
   function Unpack (Book : in out Source; Path : String; Stop : Jobs.Cancellation) return Code is
      use type GNAT.OS_Lib.File_Descriptor;
      Head : Zlib.Byte_Array (0 .. 511);
      Got : Archive.Archives.Errors.Error_Code;
      Length : constant Size := Size (Book.File.Size);
   begin
      if Length < 8 then
         return OK;
      end if;
      declare
         Part : Zlib.Byte_Array (0 .. Natural (Size'Min (Length, 512)) - 1);
      begin
         Handles.Read (Book.File, 0, Part, Got);
         if Got /= Archive.Archives.Errors.Ok then
            return Read_Error;
         end if;
         Head := [others => 0];
         Head (Part'Range) := Part;
      end;
      declare
         Text : String (1 .. Head'Length);
         Kind : Repack.Format;
         use type Repack.Format;
      begin
         for I in Head'Range loop
            Text (I + 1) := Character'Val (Head (I));
         end loop;
         Kind := Repack.Detect (Text);
         if Kind = Repack.Not_Packed then
            return OK;
         end if;
         declare
            Copy : Unbounded_String;
            Sink : GNAT.OS_Lib.File_Descriptor;
            Status : Code;
         begin
            New_Snapshot (Copy, Sink);
            if Sink = GNAT.OS_Lib.Invalid_FD then
               return Save_Error;
            end if;
            Repack.To_Zip (Path, Kind, Sink, Snapshot_Folder, Stop, Status);
            GNAT.OS_Lib.Close (Sink);
            if Status = OK and then Handles.Adopt (Book.File, To_String (Copy)) then
               --  The file's own snapshot, if it had one, is gone with it.
               Budgets.Release (Book.Snapshot);
               return OK;
            end if;
            Remove (To_String (Copy));
            return (if Status = OK then Read_Error else Status);
         end;
      end;
   end Unpack;

   procedure Open (Book : in out Source; Path : String; Stop : Jobs.Cancellation; Status : out Code) is
   begin
      Book.Valid := False;
      Book.Comic := False;
      Book.Index.Clear;
      Book.Locked.Clear;
      Budgets.Release (Book.Reservation);
      Budgets.Release (Book.Inner);
      Budgets.Release (Book.Snapshot);
      Book.Work := 0;
      Book.Read_Whole.Clear;
      Handles.Close (Book.File);
      if Stop.Requested then
         Status := Stopped;
      elsif not Handles.Acquire (Book.File, Path) then
         Status := Read_Error;
      else
         Book.Seen := Stamp_Of (Path);
         declare
            Length : constant Size := Size (Book.File.Size);
            Bytes : aliased Unbounded_String;
         begin
            if Length <= Max_Snapshot and then Budgets.Reserve (Book.Snapshot, Budgets.Snapshots, Length) then
               --  Its snapshot, read as it is hashed: the bytes the fingerprint names.
               Status := Digest (Book.File, Stop, Book.ID, Bytes'Access);
               if Status = OK then
                  Handles.Hold (Book.File, Bytes);
               end if;
            else
               --  Too large for memory: a private copy on disk, written as it
               --  is hashed; without one, the file itself.
               Budgets.Release (Book.Snapshot);
               declare
                  use type GNAT.OS_Lib.File_Descriptor;
                  Copy : Unbounded_String;
                  Sink : GNAT.OS_Lib.File_Descriptor;
                  Whole : aliased Boolean := True;
               begin
                  New_Snapshot (Copy, Sink);
                  Status := Digest (Book.File, Stop, Book.ID, Sink => Sink, Sunk => Whole'Access);
                  if Sink /= GNAT.OS_Lib.Invalid_FD then
                     GNAT.OS_Lib.Close (Sink);
                     if not (Status = OK and then Whole and then Handles.Adopt (Book.File, To_String (Copy))) then
                        Remove (To_String (Copy));
                     end if;
                  end if;
               end;
            end if;
         end;
         --  Changed while it was hashed: hashed again at the first read.
         if Stamp_Of (Path) /= Book.Seen then
            Book.Seen := (others => <>);
         end if;
      end if;
      if Status = OK then
         Book.Path := To_Unbounded_String (Ada.Directories.Full_Name (Path));
         Status := Unpack (Book, Path, Stop);
      end if;
      if Status = OK then
         Status := Build_Index (Book, Stop);
         if Status = Invalid_Mimetype and then Inner_Name (Book) /= "" then
            Status := Open_Inner (Book, Inner_Name (Book), Stop);
         elsif Status = Invalid_Mimetype and then not Book.Index.Contains ("META-INF/container.xml")
           and then (for some C in Book.Index.Iterate => Is_Page (Maps.Key (C)))
         then
            --  No EPUB: a comic, its pictures its pages.
            Book.Comic := True;
            Status := OK;
         end if;
      end if;
      if Status = OK and then Book.Comic then
         Book.Valid := True;
      elsif Status = OK then
         Book.Valid := True;
         declare
            Mime : constant Resource := Read (Book, "mimetype", Stop, 20);
         begin
            if Mime.Status /= OK then
               Status := Mime.Status;
            elsif Mime.Data /= "application/epub+zip" then
               Status := Invalid_Mimetype;
            elsif not Contains (Book, "META-INF/container.xml") then
               Status := Missing;
            end if;
         end;
      end if;
      Book.Valid := Status = OK;
      if not Book.Valid then
         Handles.Close (Book.File);
         Book.Index.Clear;
         Budgets.Release (Book.Reservation);
         Budgets.Release (Book.Inner);
         Budgets.Release (Book.Snapshot);
      end if;
   exception
      when Storage_Error =>
         Book.Valid := False;
         Handles.Close (Book.File);
         Status := Too_Large;
      when Constraint_Error =>
         Book.Valid := False;
         Handles.Close (Book.File);
         Status := Invalid_Zip;
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error =>
         Book.Valid := False;
         Handles.Close (Book.File);
         Status := Read_Error;
   end Open;
end Books.Containers;
