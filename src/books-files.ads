with Ada.Finalization;
with Ada.Strings.Unbounded;
private with Hostkit.Locks;

package Books.Files is
   type Owner is limited private;
   function Directory return String;
   function Acquire (Store : in out Owner; Path : String) return Boolean;
   function Folder (Store : Owner) return String;
   function Random_ID return String;
   function Read (Path : String; Maximum : Positive := 1_048_576) return Ada.Strings.Unbounded.Unbounded_String;
   --  Never replace an existing destination unless explicitly requested.
   function Write (Path, Data : String; Replace : Boolean := False) return Boolean;
   File_Error : exception;
private
   type Owner is new Ada.Finalization.Limited_Controlled with record
      Root : Ada.Strings.Unbounded.Unbounded_String;
      Guard : Hostkit.Locks.Lock;
   end record;
   overriding procedure Finalize (Store : in out Owner);
end Books.Files;
