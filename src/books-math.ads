with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Books.Documents;
with Textrender.Fonts;

--  MathML presentation markup, typeset into a box of glyphs and rules that
--  layout places in a line as one piece. Each glyph keeps the text node its
--  character is from, so a formula is selected, searched and copied as the
--  text of its tokens; what MathML draws without text (fences of mfenced,
--  the quotes of ms) covers no text.
package Books.Math is
   Namespace : constant String := "http://www.w3.org/1998/Math/MathML";
   --  The codepoint of a rule: a horizontal line Advance wide, centred Rise
   --  above the baseline, Scale pixels thick (fraction bars, the line over a
   --  root, an overline).
   Bar : constant := 16#110000#;
   --  The codepoint of a picture (mglyph): the image of its Node, Advance
   --  wide and Scale pixels tall, its bottom Rise above the baseline.
   Picture : constant := 16#110001#;
   --  A glyph or a rule of a formula, from the left edge of its box: X across,
   --  Rise above its baseline, Scale times its node's size (for a rule, its
   --  thickness in pixels). Node, First and Limit are its text node and that
   --  character's bytes in the chapter's Visible; equal where it draws no
   --  text, with Node then the element that draws it. Glyph is the glyph
   --  of the maths face drawn for it (a larger form or a part of one), 0
   --  for Codepoint as the reader's fonts draw it.
   type Piece is record
      Codepoint : Natural := 0;
      Glyph : Natural := 0;
      Node : Positive := 1;
      First, Limit : Natural := 0;
      X, Rise, Advance : Float := 0.0;
      Scale : Float := 1.0;
   end record;
   package Piece_Vectors is new Ada.Containers.Vectors (Positive, Piece);
   --  A typeset formula: its width, how far it reaches above its baseline
   --  (Height) and below it (Depth), in pixels.
   type Box is record
      Width, Height, Depth : Float := 0.0;
      Pieces : Piece_Vectors.Vector;
   end record;
   package Box_Maps is new Ada.Containers.Ordered_Maps (Positive, Box);

   --  Whether element Node of Doc's tree is a MathML element named Name.
   function Named (Doc : Documents.Chapter; Node : Positive; Name : String) return Boolean;
   --  The formula for a screen reader: its alttext, else a linear form
   --  ("x^2+1", "(a)/(b)", "√(x)").
   function Spoken (Doc : Documents.Chapter; Root : Positive) return String;

   --  A maths font: one with an OpenType MATH table.
   type Face_Access is access constant Textrender.Fonts.Font;
   --  The file of the maths font Books ships in share/fonts.
   Face_File : constant String := "DejaVuMathTeXGyre.ttf";
   --  That font, read once; null where it cannot be read or has no MATH table.
   function Bundled return Face_Access;

   --  Where a character reaches above and below the baseline, in em, as a
   --  table of common shapes gives it: for typesetting without the fonts.
   procedure Table_Extent (Codepoint : Natural; Node : Positive; Up, Down : out Float);

   --  Typeset the math element Root at its computed font size. Advance is a
   --  codepoint's advance at the size of Node's style, Extent how far its
   --  glyph reaches above and below the baseline in em. Wider than Width (if
   --  above 0), it is broken into lines before the relations and operators
   --  of its top row, the lines after the first indented. With a Face, its
   --  operators, fences, radicals and stretched accents are drawn from it,
   --  in its larger forms or assembled from its parts, and placed by its
   --  constants; letters and numbers stay in the reader's fonts.
   generic
      with function Advance (Codepoint : Natural; Node : Positive) return Float;
      with procedure Extent (Codepoint : Natural; Node : Positive; Up, Down : out Float) is Table_Extent;
   function Typeset
     (Doc : Documents.Chapter; Root : Positive; Width : Float := 0.0; Face : Face_Access := Bundled) return Box;
end Books.Math;
