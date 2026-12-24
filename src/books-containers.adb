with Ada.Characters.Handling;
with Ada.Streams;
with Hostkit.Fs;
with Ada.Strings.Fixed;
with Books.URIs;
with Archive.Archives.Readers.Zip;
with Archive.Archives.Errors;
with Archive.Types;
with CryptoLib.Hashes;
with Interfaces;
with Zlib;

package body Books.Containers is
   procedure Move (From, Into : in out Source) is
   begin
      Into.Valid := False;
      Into.Path := From.Path;
      Into.ID := From.ID;
      Into.Work := From.Work;
      Into.Index.Move (From.Index);
      Into.Locked.Move (From.Locked);
      Into.Reservation := From.Reservation;
      Budgets.Release (From.Reservation);
      Into.Inner := From.Inner;
      Into.Seen := From.Seen;
      Budgets.Release (From.Inner);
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
   function Contains (Book : Source; Name : String) return Boolean is
     (Book.Valid and then Book.Index.Contains (Name));

   --  The SHA-256 of the whole open file, read through its handle.
   function Digest
     (File : in out Handles.Handle; Stop : Jobs.Cancellation; ID : out Types.Publication_ID) return Code
   is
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

   function Read
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation;
      Maximum : Size := Max_Resource) return Resource
   is
      Buffer : Unbounded_String;
      Expected : Size;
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
         if Expected > Maximum or else not Fits (Book.Work, Expected, Max_Work) then
            return (Status => Too_Large);
         end if;
         Status := Check (Book, Stop);
         if Status /= OK then
            return Failed (Status);
         end if;
         Book.Work := Book.Work + Expected;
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
      return (OK, Buffer);
   exception
      when Storage_Error => return (Status => Too_Large);
   end Read;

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
      end;
      Book.Index.Clear;
      Budgets.Release (Book.Reservation);
      return Build_Index (Book, Stop);
   end Open_Inner;

   procedure Open (Book : in out Source; Path : String; Stop : Jobs.Cancellation; Status : out Code) is
   begin
      Book.Valid := False;
      Book.Index.Clear;
      Book.Locked.Clear;
      Budgets.Release (Book.Reservation);
      Budgets.Release (Book.Inner);
      Book.Work := 0;
      Handles.Close (Book.File);
      if Stop.Requested then
         Status := Stopped;
      elsif not Handles.Acquire (Book.File, Path) then
         Status := Read_Error;
      else
         Book.Seen := Stamp_Of (Path);
         Status := Digest (Book.File, Stop, Book.ID);
         --  Changed while it was hashed: hashed again at the first read.
         if Stamp_Of (Path) /= Book.Seen then
            Book.Seen := (others => <>);
         end if;
      end if;
      if Status = OK then
         Book.Path := To_Unbounded_String (Ada.Directories.Full_Name (Path));
         Status := Build_Index (Book, Stop);
         if Status = Invalid_Mimetype and then Inner_Name (Book) /= "" then
            Status := Open_Inner (Book, Inner_Name (Book), Stop);
         end if;
      end if;
      if Status = OK then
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
