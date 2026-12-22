with Books.Files;
with Books.Reader;
with Books.Types;
private with Ada.Strings.Unbounded;
private with Books.Publications;
private with Books.Styles;
with Textrender;

package Books.Storage is
   type Outcome is (Saved, Absent, Recovered, Invalid, Newer_Schema, Unavailable);
   function Key (ID : Types.Publication_ID) return String;
   function Snapshot (S : Reader.Session; Exporting : Boolean := False) return String;
   type Pending_Save is private;
   --  Freeze the validated model on the UI thread. Commit never reads a live tab.
   function Capture (S : Reader.Session; Reset : Boolean := False) return Pending_Save;
   function Commit (Store : Files.Owner; Item : Pending_Save) return Outcome;
   function Save (Store : Files.Owner; S : Reader.Session; Reset : Boolean := False) return Outcome;
   function Load (Store : Files.Owner; S : in out Reader.Session; Font : in out Textrender.Renderer) return Outcome;
   function Export (S : Reader.Session; Path : String; Markdown : Boolean; Replace : Boolean := False) return Boolean;
private
   type Pending_Save is record
      Data : Ada.Strings.Unbounded.Unbounded_String;
      Pub : Publications.Publication;
      Options : Styles.Preferences;
      Reset : Boolean := False;
   end record;
end Books.Storage;
