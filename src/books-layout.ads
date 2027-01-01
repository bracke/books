with Books.Budgets;
with Ada.Containers.Vectors;
with Books.Documents;
with Books.Errors;
with Books.Jobs;
with Textrender;

--  Chapter-local geometry. All text ranges are zero-based, half-open UTF-8 byte ranges.
package Books.Layout is
   type Glyph is record
      Codepoint, Node : Natural;
      First, Limit : Natural;
      X, Advance : Float;
      Glyph_Index : Natural;  --  Zero selects nominal codepoint lookup.
      Rise : Float := 0.0;  --  How far above the baseline it is drawn: a mark the font attaches.
      Font_Index : Natural := 0;  --  The font of the reader's chain Glyph_Index is in.
      Scale : Float := 1.0;  --  Its size relative to its node's: below 1 for a small capital.
      --  On a block's first line, its node as ::first-line styles it, in Line_Nodes.
      Line_Style : Natural := 0;
      --  In vertical text, lying on its side (Flow.Vertical).
      Turned : Boolean := False;
   end record;
   package Glyphs is new Ada.Containers.Vectors (Positive, Glyph);
   type Line is record
      First, Limit : Natural;
      Start_Glyph, End_Glyph : Natural;
      Page : Positive;
      X, Y, Baseline, Height, Width : Float;
      --  The column or region it is laid out in (Flow.Fragments), 0 for the page.
      Fragment : Natural := 0;
      --  A cell of vertical text (see Flow.Vertical), not a line across.
      Vertical : Boolean := False;
   end record;
   package Lines is new Ada.Containers.Vectors (Positive, Line);
   --  A column of a multi-column box, or a region a named flow is laid out
   --  in: its left edge and width, the fragment the box or region is in,
   --  and whether it is a region the flow went on in from another. A box
   --  inside one that goes on in a sibling is drawn in each; one around
   --  them, across them, but not over the regions a flow went on in.
   type Area is record
      X, Width : Float := 0.0;
      Parent : Natural := 0;
      Jumped : Boolean := False;
   end record;
   package Areas is new Ada.Containers.Vectors (Positive, Area);
   --  A block box with a background or border: the rows inside it, where it
   --  stands across the page, and how far its edges reach above its first
   --  row and below its last (padding, border and the spacing of boxes inside
   --  it). A box over several pages reaches each page edge it crosses,
   --  less the padding and borders of the cloned boxes around it there:
   --  Edge_Top below a page's top, Edge_Bottom above its bottom.
   type Box is record
      Node : Positive;
      First_Row, Last_Row : Natural := 0;
      X, Width, Above, Below : Float := 0.0;
      Edge_Top, Edge_Bottom : Float := 0.0;
      Fragment : Natural := 0;  --  The fragment it was opened in.
   end record;
   package Boxes is new Ada.Containers.Vectors (Positive, Box);
   --  A column rule: the line between two columns of a multi-column box
   --  (Node) on a page, from Top to Bottom, centered on X.
   --  Turned, in vertical text, it runs across the page: X is where it is
   --  down the page and Top .. Bottom across it.
   type Rule is record
      Node : Positive;
      Page : Positive := 1;
      X, Width, Top, Bottom : Float := 0.0;
      Turned : Boolean := False;
   end record;
   package Rule_Vectors is new Ada.Containers.Vectors (Positive, Rule);
   --  A block box's background and border where it is set in vertical text,
   --  or in a flow of another writing mode than its chapter's: a slice of it
   --  on a page, where it is, and whether its block-start and block-end
   --  edges (those across its lines) are in the slice.
   type Panel is record
      Node : Positive;
      Page : Positive := 1;
      X, Y, Width, Height : Float := 0.0;
      Starts, Ends : Boolean := True;
   end record;
   package Panel_Vectors is new Ada.Containers.Vectors (Positive, Panel);
   type Flow is record
      Reservation : Budgets.Lease;
      Items : Glyphs.Vector;
      Rows : Lines.Vector;
      Decorations : Boxes.Vector;
      Rules : Rule_Vectors.Vector;
      Panels : Panel_Vectors.Vector;
      Fragments : Areas.Vector;
      Line_Nodes : Documents.Nodes.Vector;
      Pages : Positive := 1;
      --  Vertical text (writing-mode vertical-rl or -lr on the chapter's
      --  body, else its root): the chapter laid out in lines across a page
      --  as high as this one is wide, then turned, a line a column down the
      --  page, right to left or left to right. Each row is then one cell
      --  of a column: a character (with the marks on it), a run set across
      --  (text-combine-upright) or a picture, Width the column's width.
      --  A glyph of it stands upright at X across the cell, its baseline at
      --  the row's Baseline; one Turned lies on its side, a quarter turn
      --  clockwise, its origin X across the cell and at the row's Baseline
      --  down the page. Its block boxes' backgrounds and borders are Panels,
      --  its column rules Turned.
      Vertical : Boolean := False;
   end record;
   Raster_Size : constant := 32;
   --  Font must have been loaded at Raster_Size. Caller owns the font atlas.
   --  The glyph the font at Path draws codepoint C with in vertical text
   --  (its vert feature), 0 where it has no vertical form or cannot be read.
   function Vertical_Form_Of (Path : String; C : Natural) return Natural;

   procedure Reflow
     (Doc : Documents.Chapter; Font : in out Textrender.Renderer; Width, Height : Positive;
      Stop : Jobs.Cancellation; Result : out Flow; Status : out Errors.Code);
   function Page_At (Model : Flow; Offset : Natural) return Positive;
   function First_Byte (Model : Flow; Page : Positive) return Natural;
   function Hit (Model : Flow; Page : Positive; X, Y : Float) return Natural;
end Books.Layout;
