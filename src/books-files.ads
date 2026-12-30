with Ada.Finalization;
with Ada.Strings.Unbounded;
private with Hostkit.Locks;

--  Books' private folder of saved state. As Files does, several Books may
--  use it at once: none owns it for its session. Each rewrite of a file in
--  it takes the folder's lock only while it reads, merges and writes
--  (Hold), and writes a temporary file renamed over the old one, so a
--  reader never sees half a file.
package Books.Files is
   type Owner is limited private;
   function Directory return String;
   --  Use the folder Path, made private where it is not there; False, with
   --  none used, where it cannot be.
   function Acquire (Store : in out Owner; Path : String) return Boolean;
   --  The folder's lock, held while a file in it is read, merged and written.
   type Hold is limited private;
   --  Take the lock of the folder Folder (Folder of an Owner) for Item,
   --  waiting up to Patience for another Books writing meanwhile. True when held, or where the host has no locks over
   --  the folder (a network share without them); False where it stays busy
   --  or cannot be taken. It goes with Item.
   function Lock (Folder : String; Item : in out Hold; Patience : Duration := 2.0) return Boolean;
   function Folder (Store : Owner) return String;
   function Random_ID return String;
   function Read (Path : String; Maximum : Positive := 1_048_576) return Ada.Strings.Unbounded.Unbounded_String;
   --  Never replace an existing destination unless explicitly requested.
   function Write (Path, Data : String; Replace : Boolean := False) return Boolean;
   File_Error : exception;
private
   type Owner is new Ada.Finalization.Limited_Controlled with record
      Root : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   overriding procedure Finalize (Store : in out Owner);
   type Hold is new Ada.Finalization.Limited_Controlled with record
      Guard : Hostkit.Locks.Lock;
   end record;
   overriding procedure Finalize (Item : in out Hold);
end Books.Files;
