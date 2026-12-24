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
   function Contains (Book : Source; Name : String) return Boolean;

   --  Mark an entry as encrypted by DRM: a read of it is DRM_Protected from
   --  then on, until the book is opened again.
   procedure Protect (Book : in out Source; Name : String);

   --  Return owned bytes only after integrity checks. Name is a ZIP name, never a host path.
   function Read
     (Book : in out Source; Name : String; Stop : Jobs.Cancellation;
      Maximum : Limits.Size := Limits.Max_Resource) return Resource;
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
      --  The memory of a book that is the one EPUB inside the file.
      Inner : Budgets.Lease;
      Work : Limits.Size := 0;
      Valid : Boolean := False;
   end record;
end Books.Containers;
