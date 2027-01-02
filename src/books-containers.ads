with Ada.Containers.Indefinite_Vectors;
private with Ada.Calendar;
private with Ada.Directories;
private with Books.Budgets;
private with Books.Handles;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Strings.Unbounded;
with Archive.Archives.Entries;
with Books.Errors;
with Books.Jobs;
with Books.Limits;
with Books.Types;

--  Single-owner, read-only view. A caller serializes access to each instance.
package Books.Containers is
   type Source is limited private;
   type Resource (Status : Errors.Code := Errors.OK) is record
      case Status is
         when Errors.OK =>
            Data : Ada.Strings.Unbounded.Unbounded_String;
         when others =>
            null;
      end case;
   end record;

   --  Replaces any previous index. Only OK makes the source readable.
   procedure Open
     (Book : in out Source; Path : String; Stop : Jobs.Cancellation; Status : out Errors.Code);
   function Ready (Book : Source) return Boolean;
   --  Transfer the descriptor, index and cumulative work budget at a task handoff.
   procedure Move (From, Into : in out Source);
   function Fingerprint (Book : Source) return Types.Publication_ID with Pre => Ready (Book);
   --  Whether the book is read from the snapshot taken when it opened, not
   --  its file: then the file can change, be replaced or go while it is open.
   function Held (Book : Source) return Boolean;
   --  The bytes counted against Limits.Max_Work since the book opened: a
   --  member read whole counts once however often it is read again; a read
   --  that fails counts each time.
   function Work_Done (Book : Source) return Limits.Size;
   --  Where snapshots too large for memory are written: by default the
   --  host's cache folder (Hostkit.Fs.Cache_Directory) under books/snapshots.
   --  Each is a private copy, removed once it is open where the host allows,
   --  else when the book closes; with none to be made, the book is read from
   --  its file. For tests.
   procedure Set_Snapshot_Folder (Path : String);
   --  Remove the snapshots left in that folder, as a crash leaves them where
   --  an open file cannot be removed (Windows): each named snapshot-N.epub
   --  last written over Age ago. One still being written is newer; one a
   --  running Books still reads is not removed where the host refuses to,
   --  and is already gone where it does not. Books does this as it starts.
   --  Media copies (Copy_Out) left as old are removed too.
   procedure Remove_Leftover_Snapshots (Age : Duration := 600.0);
   function Contains (Book : Source; Name : String) return Boolean;

   --  Whether the book is a comic: a ZIP (a .cbz) with no mimetype and no
   --  EPUB inside, whose entries are pictures, each a page.
   function Is_Comic (Book : Source) return Boolean;
   --  The names of its entries, in the index's order.
   package Name_Lists is new Ada.Containers.Indefinite_Vectors (Positive, String);
   function Names (Book : Source) return Name_Lists.Vector;
   --  The full name of the file it was opened from.
   function File_Path (Book : Source) return String;
   --  Whether a name's extension is a picture's Books shows as a page:
   --  JPEG, PNG, GIF, WebP, BMP, TIFF, AVIF or JPEG XL.
   function Is_Picture_Name (Name : String) return Boolean;
   --  Whether a file's name says it is a book Books opens: .epub, or a
   --  comic's .cbz, .cbr, .cb7 or .cbt; case ignored.
   function Is_Book_Name (Path : String) return Boolean;
   --  Whether an entry is a comic's page: a picture, not in a __MACOSX
   --  folder nor hidden (its name starting with a dot).
   function Is_Page (Name : String) return Boolean;

   --  Mark an entry as encrypted by DRM: a read of it is DRM_Protected from
   --  then on, until the book is opened again.
   procedure Protect (Book : in out Source; Name : String);

   --  Return owned bytes only after integrity checks. Name is a ZIP name, never a host path.
   function Read
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation;
      Maximum : Limits.Size := Limits.Max_Resource) return Resource;
   --  The first Count bytes of an entry, or all of a shorter one: for a
   --  look at its start (a video's first picture). Its integrity is checked
   --  only where it is read whole.
   function Read_Head
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation; Count : Limits.Size) return Resource;
   --  Copy an entry of at most Maximum bytes to a new private file in the
   --  snapshot folder (Set_Snapshot_Folder), named media-N with Name's
   --  extension, streamed a piece at a time: for media played from a file.
   --  Path is the file when Status is OK; the caller removes it when done
   --  (Remove_Media). Read_Error where no file can be made or written.
   procedure Copy_Out
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation; Path : out Ada.Strings.Unbounded.Unbounded_String;
      Status : out Errors.Code; Maximum : Limits.Size := Limits.Max_Media);
   --  Remove a file Copy_Out made; one the host will not remove yet (still
   --  open, on Windows) is left to Remove_Leftover_Snapshots.
   procedure Remove_Media (Path : String);
private
   package Entries renames Archive.Archives.Entries;
   package Maps is new Ada.Containers.Indefinite_Ordered_Maps
     (String, Entries.Archive_Entry, "=" => Entries."=");
   --  The size and modification time the path had when its bytes were last
   --  found to be the book's: while they hold, a read needs no new hash.
   type Stamp is record
      Size : Ada.Directories.File_Size := 0;
      Time : Ada.Calendar.Time := Ada.Calendar.Time_Of (1901, 1, 1);
      Known : Boolean := False;
   end record;
   package Name_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
   type Source is limited record
      File : Handles.Handle;
      Locked : Name_Sets.Set;
      Seen : Stamp;
      Path : Ada.Strings.Unbounded.Unbounded_String;
      ID : Types.Publication_ID := [others => 0];
      Index : Maps.Map;
      --  The index's share of Budgets.Indexes, across every open book.
      Reservation : Budgets.Lease;
      --  The memory of a book that is the one EPUB inside the file, and of
      --  the file's snapshot (Limits.Max_Snapshot).
      Inner, Snapshot : Budgets.Lease;
      --  Bytes read against Limits.Max_Work since the book was opened: each
      --  member once when read whole, a failed read every time it happens.
      Work : Limits.Size := 0;
      Read_Whole : Name_Sets.Set;
      Valid : Boolean := False;
      Comic : Boolean := False;
   end record;
end Books.Containers;
