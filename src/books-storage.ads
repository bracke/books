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
   --  Write Item, as Files saves: under the folder's lock, what another
   --  Books saved since the tab last read or wrote the file (Session.Kept)
   --  is taken in first. Each note or bookmark one side added stays, one
   --  side deleted goes unless the other changed it, one both kept takes
   --  the side that changed it, this one's where both did; the place, text
   --  size, publisher styles and reading speed are this tab's where it
   --  changed them, the other's otherwise. A reset writes Item as it is.
   function Commit (Store : Files.Owner; Item : in out Pending_Save) return Outcome;
   --  What Commit wrote, and whether another Books' state was taken in.
   function Written (Item : Pending_Save) return String;
   function Taken_In (Item : Pending_Save) return Boolean;
   --  The notes and bookmarks of what Commit wrote taken into S, once
   --  another Books' were taken in: its marks shown as they are kept.
   procedure Adopt (S : in out Reader.Session; Item : Pending_Save);
   --  Commit S's state; S keeps the text written and takes in the marks of
   --  another Books' (Adopt).
   function Save (Store : Files.Owner; S : in out Reader.Session; Reset : Boolean := False) return Outcome;
   function Load (Store : Files.Owner; S : in out Reader.Session; Font : in out Textrender.Renderer) return Outcome;
   function Export (S : Reader.Session; Path : String; Markdown : Boolean; Replace : Boolean := False) return Boolean;
   --  The marks of a file Export wrote as JSON for this book (its sha256
   --  this book's), of the rendition read; False where Data is not one.
   function Exported_Marks (S : Reader.Session; Data : String; Marks : out Reader.Annotations.Vector) return Boolean;
private
   type Pending_Save is record
      Data : Ada.Strings.Unbounded.Unbounded_String;
      Pub : Publications.Publication;
      Options : Styles.Preferences;
      Reset : Boolean := False;
      --  The tab's Kept when captured; what was written, and whether another
      --  Books' state was merged into it.
      Base, Written : Ada.Strings.Unbounded.Unbounded_String;
      Merged : Boolean := False;
   end record;
end Books.Storage;
