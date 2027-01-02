with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Directories;
with Ada.Streams;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Interfaces;
with CryptoLib.Checksums;
with Hostkit.Fs;
with Tarlib.Entries;
with Tarlib.Errors;
with Tarlib.Files;
with Tarlib.Readers;
with Zlib;
with Books.Containers;
with Books.Limits;

package body Books.Repack is
   use Books.Errors;
   use type Ada.Directories.File_Size;
   use type Interfaces.Unsigned_64;
   use type Zlib.Status_Code;
   use type GNAT.OS_Lib.File_Descriptor;
   use type Ada.Streams.Stream_Element_Offset;

   Max_Page : constant := 64 * 1_048_576;
   Max_Total : constant Interfaces.Unsigned_64 := 4_000_000_000;

   function Detect (Head : String) return Format is
      function At_Start (Magic : String) return Boolean is
        (Head'Length >= Magic'Length and then Head (Head'First .. Head'First + Magic'Length - 1) = Magic);
   begin
      if At_Start ("Rar!" & Character'Val (16#1A#) & Character'Val (7) & Character'Val (0))
        or else At_Start ("Rar!" & Character'Val (16#1A#) & Character'Val (7) & Character'Val (1) & Character'Val (0))
      then
         return RAR;
      elsif At_Start ("7z" & Character'Val (16#BC#) & Character'Val (16#AF#) & Character'Val (16#27#)
                      & Character'Val (16#1C#))
      then
         return Seven_Zip;
      elsif Head'Length >= 262 and then Head (Head'First + 257 .. Head'First + 261) = "ustar" then
         return Tar;
      end if;
      return Not_Packed;
   end Detect;

   --  Whether an entry goes into the ZIP: a page, or ComicInfo.xml.
   function Wanted (Name : String) return Boolean is
      Lower : constant String := Ada.Characters.Handling.To_Lower (Name);
   begin
      return Containers.Is_Page (Name) or else Lower = "comicinfo.xml"
        or else (Lower'Length > 14 and then Lower (Lower'Last - 13 .. Lower'Last) = "/comicinfo.xml");
   end Wanted;

   function Of_Zlib (Status : Zlib.Status_Code) return Code is
     (case Status is
         when Zlib.Ok => OK,
         when Zlib.Password_Required | Zlib.Invalid_Password => Encrypted,
         when Zlib.Unsupported_Method => Unsupported_Method,
         when Zlib.Insufficient_Memory => Too_Large,
         when Zlib.Cancelled => Stopped,
         when Zlib.Invalid_Checksum => Integrity_Error,
         when Zlib.Input_File_Error => Read_Error,
         when others => Invalid_Zip);

   procedure To_Zip
     (Path : String; Kind : Format; Sink : GNAT.OS_Lib.File_Descriptor; Folder : String;
      Stop : Jobs.Cancellation; Status : out Code)
   is
      Directory : Unbounded_String;
      Written : Interfaces.Unsigned_64 := 0;
      Count : Natural := 0;
      Pages : Natural := 0;
      Failed : exception;

      procedure Fail (Why : Code) is
      begin
         Status := Why;
         raise Failed;
      end Fail;

      function LE (Value : Interfaces.Unsigned_64; Width : Positive := 2) return String is
         Result : String (1 .. Width);
         V : Interfaces.Unsigned_64 := Value;
      begin
         for C of Result loop
            C := Character'Val (Natural (V mod 256));
            V := V / 256;
         end loop;
         return Result;
      end LE;

      procedure Put (Bytes : String) is
      begin
         if Bytes'Length > 0
           and then GNAT.OS_Lib.Write (Sink, Bytes (Bytes'First)'Address, Bytes'Length) /= Bytes'Length
         then
            Fail (Save_Error);
         end if;
         Written := Written + Interfaces.Unsigned_64 (Bytes'Length);
      end Put;

      --  One member, stored: its local header and data now, its central
      --  record kept for the end.
      procedure Add (Name : String; Data : String) is
         State : CryptoLib.Checksums.CRC32_State;
         Offset : constant Interfaces.Unsigned_64 := Written;
      begin
         if Stop.Requested then
            Fail (Stopped);
         elsif Name'Length = 0 or else Name'Length > 4_096 then
            return;
         elsif Count >= Limits.Max_Comic_Pages + 1 or else Written + Interfaces.Unsigned_64 (Data'Length) > Max_Total
         then
            Fail (Too_Large);
         end if;
         CryptoLib.Checksums.CRC32_Reset (State);
         for C of Data loop
            CryptoLib.Checksums.CRC32_Update (State, Ada.Streams.Stream_Element (Character'Pos (C)));
         end loop;
         declare
            CRC : constant Interfaces.Unsigned_64 :=
              Interfaces.Unsigned_64 (CryptoLib.Checksums.CRC32_Value (State));
            Size : constant Interfaces.Unsigned_64 := Interfaces.Unsigned_64 (Data'Length);
            --  Version 2.0, UTF-8 names, stored, 1980-01-01 00:00.
            Common : constant String := LE (20) & LE (16#0800#) & LE (0) & LE (0) & LE (16#21#)
              & LE (CRC, 4) & LE (Size, 4) & LE (Size, 4) & LE (Interfaces.Unsigned_64 (Name'Length)) & LE (0);
         begin
            Put ("PK" & LE (16#0403#) & Common & Name);
            Put (Data);
            Append (Directory, "PK" & LE (16#0201#) & LE (20) & Common & LE (0) & LE (0) & LE (0) & LE (0, 4)
                    & LE (Offset, 4) & Name);
         end;
         Count := Count + 1;
         if Containers.Is_Page (Name) then
            Pages := Pages + 1;
         end if;
      end Add;

      procedure Finish is
         Start : constant Interfaces.Unsigned_64 := Written;
      begin
         if Pages = 0 then
            Fail (Missing);
         end if;
         Put (To_String (Directory));
         Put ("PK" & LE (16#0605#) & LE (0) & LE (0) & LE (Interfaces.Unsigned_64 (Count))
              & LE (Interfaces.Unsigned_64 (Count)) & LE (Written - Start, 4) & LE (Start, 4) & LE (0));
      end Finish;

      procedure From_RAR is
         Listed : Zlib.Status_Code;
         Items : constant Zlib.Archive_Entry_Array := Zlib.List_Rar_File_Entries (Path, Listed);
      begin
         if Listed /= Zlib.Ok then
            Fail (Of_Zlib (Listed));
         end if;
         for Item of Items loop
            declare
               Name : constant String := To_String (Item.Name);
               Data : Unbounded_String;
               Got : Zlib.Status_Code;
               procedure Take (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
               begin
                  if Length (Data) + Bytes'Length > Max_Page then
                     Continue := False;
                     return;
                  end if;
                  for B of Bytes loop
                     Append (Data, Character'Val (B));
                  end loop;
                  Continue := not Stop.Requested;
               end Take;
            begin
               if not Item.Is_Directory and then Wanted (Name) then
                  if Item.Uncompressed_Size > Max_Page then
                     Fail (Too_Large);
                  elsif Ada.Strings.Fixed.Index (To_String (Item.Metadata), "rar.encrypted=1") > 0 then
                     Fail (Encrypted);
                  end if;
                  Zlib.Extract_Rar_File_Entry (Path, Name, Take'Access, Got);
                  if Stop.Requested then
                     Fail (Stopped);
                  elsif Length (Data) >= Max_Page then
                     Fail (Too_Large);
                  elsif Got /= Zlib.Ok then
                     Fail (Of_Zlib (Got));
                  end if;
                  Add (Name, To_String (Data));
               end if;
            end;
         end loop;
      end From_RAR;

      package Name_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);

      --  Unpacked into a private folder: its files, by their names below it.
      procedure From_Seven_Zip is
         Place : Unbounded_String;
         Found : Name_Sets.Set;
         function Cancel return Boolean is (Stop.Requested);
         procedure Walk (Dir, Prefix : String) is
            use Ada.Directories;
            Search : Search_Type;
            Item : Directory_Entry_Type;
         begin
            Start_Search (Search, Dir, "", [Ada.Directories.Directory => True, Ordinary_File => True, others => False]);
            while More_Entries (Search) loop
               Get_Next_Entry (Search, Item);
               declare
                  Name : constant String := Simple_Name (Item);
               begin
                  if Name /= "." and then Name /= ".." and then not Hostkit.Fs.Is_Link (Full_Name (Item)) then
                     if Ada.Directories.Kind (Item) = Ada.Directories.Directory then
                        Walk (Full_Name (Item), Prefix & Name & "/");
                     elsif Natural (Found.Length) <= Limits.Max_Comic_Pages then
                        Found.Include (Prefix & Name);
                     end if;
                  end if;
               end;
            end loop;
            End_Search (Search);
         end Walk;
         Got : Zlib.Status_Code;
      begin
         if Folder = "" or else not (Ada.Directories.Exists (Folder) or else Hostkit.Fs.Create_Path (Folder)) then
            Fail (Save_Error);
         end if;
         for N in 1 .. 64 loop
            declare
               Candidate : constant String :=
                 Ada.Directories.Compose (Folder, "unpack-" & Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));
            begin
               if not Ada.Directories.Exists (Candidate) then
                  Ada.Directories.Create_Directory (Candidate);
                  Place := To_Unbounded_String (Candidate);
                  exit;
               end if;
            end;
         end loop;
         if Length (Place) = 0 then
            Fail (Save_Error);
         end if;
         begin
            Zlib.Extract_Archive_File_To_Directory (Path, To_String (Place), "", Cancel'Access, Got);
            if Got /= Zlib.Ok then
               Fail (Of_Zlib (Got));
            end if;
            Walk (To_String (Place), "");
            for Name of Found loop
               if Wanted (Name) then
                  declare
                     File : constant String := To_String (Place) & "/" & Name;
                  begin
                     if Ada.Directories.Size (File) > Max_Page then
                        Fail (Too_Large);
                     end if;
                     declare
                        Data : String (1 .. Natural (Ada.Directories.Size (File)));
                        FD : constant GNAT.OS_Lib.File_Descriptor :=
                          GNAT.OS_Lib.Open_Read (File, GNAT.OS_Lib.Binary);
                        Read : Integer := 0;
                     begin
                        if FD = GNAT.OS_Lib.Invalid_FD then
                           Fail (Read_Error);
                        end if;
                        if Data'Length > 0 then
                           Read := GNAT.OS_Lib.Read (FD, Data (1)'Address, Data'Length);
                        end if;
                        GNAT.OS_Lib.Close (FD);
                        if Read /= Data'Length then
                           Fail (Read_Error);
                        end if;
                        Add (Name, Data);
                     end;
                  end;
               end if;
            end loop;
            Ada.Directories.Delete_Tree (To_String (Place));
         exception
            when others =>
               begin
                  Ada.Directories.Delete_Tree (To_String (Place));
               exception
                  when others => null;
               end;
               raise;
         end;
      end From_Seven_Zip;

      procedure From_Tar is
         Source : aliased Tarlib.Files.File_Input_Source;
         Reader : Tarlib.Readers.Reader;
         Result : Tarlib.Errors.Status;
         Info : Tarlib.Readers.Entry_Info;
         Has : Boolean;
         use type Tarlib.Entries.Entry_Kind;
      begin
         Tarlib.Files.Open_Read (Source, Path, Result);
         if not Tarlib.Errors.Is_Success (Result) then
            Fail (Read_Error);
         end if;
         begin
            Tarlib.Readers.Initialize (Reader, Source, Result);
            loop
               if Stop.Requested then
                  Fail (Stopped);
               end if;
               Tarlib.Readers.Next_Entry (Reader, Info, Has, Result);
               if not Tarlib.Errors.Is_Success (Result) then
                  Fail (Invalid_Zip);
               end if;
               exit when not Has;
               declare
                  Name : constant String := Tarlib.Readers.Path (Info);
               begin
                  if Tarlib.Readers.Kind (Info) = Tarlib.Entries.Regular_File and then Wanted (Name) then
                     if Tarlib.Readers.Size (Info) > Max_Page then
                        Fail (Too_Large);
                     end if;
                     declare
                        Data : Unbounded_String;
                        Buffer : Ada.Streams.Stream_Element_Array (1 .. 65_536);
                        Last : Ada.Streams.Stream_Element_Offset;
                     begin
                        loop
                           Tarlib.Readers.Read (Reader, Buffer, Last, Result);
                           if not Tarlib.Errors.Is_Success (Result) then
                              Fail (Invalid_Zip);
                           end if;
                           exit when Last < Buffer'First;
                           for I in Buffer'First .. Last loop
                              Append (Data, Character'Val (Buffer (I)));
                           end loop;
                        end loop;
                        Add (Name, To_String (Data));
                     end;
                  else
                     Tarlib.Readers.Skip_Entry (Reader, Result);
                     if not Tarlib.Errors.Is_Success (Result) then
                        Fail (Invalid_Zip);
                     end if;
                  end if;
               end;
            end loop;
            Tarlib.Files.Close (Source, Result);
         exception
            when others =>
               Tarlib.Files.Close (Source, Result);
               raise;
         end;
      end From_Tar;
   begin
      Status := OK;
      case Kind is
         when RAR => From_RAR;
         when Seven_Zip => From_Seven_Zip;
         when Tar => From_Tar;
         when Not_Packed => null;
      end case;
      Finish;
   exception
      when Failed => null;
      when Storage_Error => Status := Too_Large;
      when Ada.Directories.Name_Error | Ada.Directories.Use_Error => Status := Read_Error;
   end To_Zip;
end Books.Repack;
