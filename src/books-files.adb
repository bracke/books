with Ada.Streams;
with Ada.Directories;
with CryptoLib.OS_Random;
with GNAT.OS_Lib;
with Hostkit.Fs;
with Hostkit.Private_Paths;
with Hostkit.Regular_Files;
with Hostkit.Durability;

package body Books.Files is
   use Ada.Strings.Unbounded;
   package FS renames Hostkit.Fs;
   package OS renames GNAT.OS_Lib;
   use type OS.File_Descriptor, Hostkit.Locks.Lock_Outcome, Hostkit.Durability.Outcome;

   function Directory return String is
      Base : constant String := FS.Config_Directory;
   begin
      return (if Base = "" then "" else Base & "/books");
   end Directory;

   overriding procedure Finalize (Store : in out Owner) is
   begin
      Store.Root := Null_Unbounded_String;
   end Finalize;

   overriding procedure Finalize (Item : in out Hold) is
   begin
      Hostkit.Locks.Release (Item.Guard);
   end Finalize;

   function Lock (Folder : String; Item : in out Hold; Patience : Duration := 2.0) return Boolean is
      Path : constant String := Folder & "writer.lock";
      Waited : Duration := 0.0;
      Outcome : Hostkit.Locks.Lock_Outcome;
   begin
      Hostkit.Locks.Release (Item.Guard);
      if Folder = "" or else FS.Is_Link (Path) then
         return False;
      end if;
      loop
         Outcome := Hostkit.Locks.Acquire (Path, Hostkit.Locks.Lock_Exclusive, False, Item.Guard);
         exit when Outcome /= Hostkit.Locks.Lock_Busy or else Waited >= Patience;
         delay 0.02;
         Waited := Waited + 0.02;
      end loop;
      return Outcome in Hostkit.Locks.Lock_Ok | Hostkit.Locks.Lock_Unsupported;
   exception
      when others => return False;
   end Lock;

   function Folder (Store : Owner) return String is (To_String (Store.Root));

   function Acquire (Store : in out Owner; Path : String) return Boolean is
   begin
      Finalize (Store);
      if Path = "" or else not Hostkit.Private_Paths.Ensure_Directory (Path)
        or else FS.Is_Link (Path & "/writer.lock")
      then
         return False;
      end if;
      Store.Root := To_Unbounded_String (Path & "/");
      return True;
   exception
      when others => return False;
   end Acquire;

   function Random_ID return String is
      Bytes : Ada.Streams.Stream_Element_Array (1 .. 16);
      OK : Boolean;
      Hex : constant String := "0123456789abcdef";
      Value : String (1 .. 32);
      J : Positive := 1;
   begin
      CryptoLib.OS_Random.Fill_OS (Bytes, OK);
      if not OK then
         raise File_Error;
      end if;
      for B of Bytes loop
         Value (J) := Hex (1 + Natural (B) / 16);
         Value (J + 1) := Hex (1 + Natural (B) mod 16);
         J := J + 2;
      end loop;
      return Value;
   end Random_ID;

   function Read (Path : String; Maximum : Positive := 1_048_576) return Unbounded_String is
      Supported : Boolean;
      FD : OS.File_Descriptor := Hostkit.Regular_Files.Open_Read (Path, False, Supported);
      Buffer : String (1 .. 8192);
      Count : Integer;
      Value : Unbounded_String;
   begin
      if FD = OS.Invalid_FD then
         raise File_Error;
      end if;
      loop
         Count := OS.Read (FD, Buffer'Address, Buffer'Length);
         exit when Count = 0;
         if Count < 0 or else Count > Maximum - Length (Value) then
            raise File_Error;
         end if;
         Append (Value, Buffer (1 .. Count));
      end loop;
      OS.Close (FD);
      FD := OS.Invalid_FD;
      return Value;
   exception
      when others =>
         if FD /= OS.Invalid_FD then
            OS.Close (FD);
         end if;
         raise File_Error;
   end Read;

   function Write (Path, Data : String; Replace : Boolean := False) return Boolean is
      Dir : constant String := Ada.Directories.Containing_Directory (Path);
      Temp : constant String := Dir & "/.books-" & Random_ID;
      FD : OS.File_Descriptor := Hostkit.Regular_Files.Create_New (Temp, 8#600#);
      Written, Closed : Boolean;
   begin
      if FD = OS.Invalid_FD then
         return False;
      end if;
      Written := OS.Write (FD, Data'Address, Data'Length) = Data'Length
        and then Hostkit.Durability.Sync_Descriptor (Integer (FD)) = Hostkit.Durability.Synced;
      OS.Close (FD, Closed);
      FD := OS.Invalid_FD;
      if Written and then Closed and then
        (if Replace then not FS.Is_Link (Path) and then FS.Replace_File (Temp, Path)
         else FS.Move_No_Replace (Temp, Path))
      then
         return Hostkit.Durability.Sync_Directory (Dir) /= Hostkit.Durability.Failed;
      end if;
      Written := FS.Delete_File (Temp);
      return False;
   exception
      when others =>
         if FD /= OS.Invalid_FD then
            OS.Close (FD);
         end if;
         Written := FS.Delete_File (Temp);
         return False;
   end Write;
end Books.Files;
