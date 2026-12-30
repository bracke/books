with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Errors;
with Books.Jobs;

--  EPUB Media Overlays: a chapter's narration, as its SMIL document lists it.
--  Each par pairs an element of the chapter (text src="chapter.xhtml#id")
--  with a stretch of an audio file (audio src clipBegin clipEnd); played in
--  order they read the chapter aloud, each element highlighted while heard.
package Books.Overlays is

   --  The kinds of skippable structure (EPUB Media Overlays 3.3, §3.5.1) a
   --  reader may choose not to hear, by the epub:type of a par or of the
   --  seq or par around it: page numbers (pagebreak); notes (note,
   --  footnote, endnote, rearnote, annotation and noteref); sidebars
   --  (sidebar, practice, marginalia and help); and tables and lists
   --  (table, table-row, table-cell, list and list-item).
   type Skippable is (Page_Numbers, Notes, Sidebars, Tables_Lists);
   type Kind_Set is array (Skippable) of Boolean;
   No_Kinds : constant Kind_Set := [others => False];

   --  An element and the stretch of audio that reads it.
   type Clip is record
      --  The element's id in the chapter, "" for the chapter as a whole.
      Fragment : Ada.Strings.Unbounded.Unbounded_String;
      --  The audio file's path in the publication.
      Audio : Ada.Strings.Unbounded.Unbounded_String;
      --  Milliseconds into the file it starts and ends at; Natural'Last for
      --  to the file's end.
      First_Ms : Natural := 0;
      Last_Ms : Natural := Natural'Last;
      --  The skippable structures it is part of.
      Kinds : Kind_Set := No_Kinds;
      --  Its par's place among the SMIL document's elements, and the last
      --  place of the outermost escapable structure (§3.5.2: a seq or par
      --  whose epub:type is table, table-row, table-cell, list, list-item,
      --  figure or aside) it is in, 0 for none: escaping it goes on with
      --  the first clip past that place.
      Par, Escape_End : Natural := 0;
   end record;
   package Clips is new Ada.Containers.Vectors (Positive, Clip);


   --  A SMIL clock value as milliseconds: a full clock (h:mm:ss.fff, the
   --  hours any number of digits), a partial one (mm:ss.fff) or a count with
   --  h, min, s or ms after it, or none for seconds ("1.5", "1500ms").
   --  False for anything else, or past Natural'Last - 1.
   function Clock (Value : String; Ms : out Natural) return Boolean;

   --  The clips of a SMIL document for the chapter at Chapter_Path, in
   --  document order, whatever seq nesting holds its pars. A par with no
   --  audio, or whose text is in another document, is left out; so is one
   --  whose clock does not read, or that ends before it starts. Paths are
   --  resolved inside the publication, as every reference is.
   --
   --  @param Bytes The SMIL document.
   --  @param Smil_Path Its path in the publication, which src is relative to.
   --  @param Chapter_Path The chapter's path in the publication.
   --  @param Status OK, or a parse failure: Too_Large past what Books.XML
   --  reads of one document (20,000 elements), so at most 6,666 pars.
   procedure Parse
     (Bytes, Smil_Path, Chapter_Path : String; Stop : Jobs.Cancellation; Result : out Clips.Vector;
      Status : out Errors.Code);

   --  Whether B plays on from where A ends, in the same file, with no gap or
   --  overlap a listener would hear (within 50 ms): then the sound need not
   --  be moved to go from A to B.
   function Follows (A, B : Clip) return Boolean;

   --  The skippable kinds an epub:type value (Kind, its words) names, and
   --  whether it names an escapable structure.
   function Kinds_Of (Kind : String) return Kind_Set;
   function Escapable (Kind : String) return Boolean;

   --  The kinds a chapter's element is, by its epub:type, its role (ARIA's
   --  doc-pagebreak, doc-footnote, doc-endnote, doc-endnotes, doc-noteref,
   --  doc-note and complementary) and its name (a table or list, or one of
   --  their rows, cells or items; an aside with no epub:type is a sidebar),
   --  and whether it is escapable (those, a figure, or an aside).
   procedure Element_Kinds
     (Name, Kind, Role : String; Kinds : out Kind_Set; Escapes : out Boolean);

   --  Whether a clip is part of a structure Skip leaves out.
   function Skipped (Item : Clip; Skip : Kind_Set) return Boolean is
     (for some K in Skippable => Skip (K) and then Item.Kinds (K));

end Books.Overlays;
