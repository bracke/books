with Ada.Strings.Unbounded;
with Ada.Containers.Vectors;
with Ada.Containers.Ordered_Maps;
with Books.XML;

package Books.Styles is
   type Display_Mode is (Inline_Box, Block_Box, Hidden);
   type Alignment is (Start, Left, Right, Center, Justify);
   type Direction is (Auto, LTR, RTL);
   type White_Space is (Collapse, Preserve, Pre_Line, No_Wrap);
   type Marker_Kind is (Unspecified, Disc, Circle, Square, Decimal, Decimal_Leading_Zero, Lower_Roman, Upper_Roman,
                        Lower_Alpha, Upper_Alpha, Lower_Greek, None, Custom);
   --  No counter-reset, counter-increment or counter-set of list-item.
   No_Count : constant Integer := Integer'First;
   subtype Pixels is Float range -4_096.0 .. 4_096.0;
   type Edges is record
      Top, Right, Bottom, Left : Pixels := 0.0;
   end record;
   type Side is (Top, Right, Bottom, Left);
   type Sides is array (Side) of Boolean;
   type Case_Transform is (No_Transform, Uppercase, Lowercase, Capitalize);
   type Caps_Kind is (Normal_Caps, Small_Caps, All_Small_Caps);
   --  CSS hyphens: only at soft hyphens, also where the language's patterns
   --  allow, or never.
   type Hyphen_Mode is (Manual_Hyphens, Auto_Hyphens, No_Hyphens);
   --  float, and the floats clear moves a box below.
   type Float_Kind is (No_Float, Float_Left, Float_Right);
   type Clear_Kind is (No_Clear, Clear_Left, Clear_Right, Clear_Both);
   --  position: fixed is laid out as absolute, sticky as static.
   type Position_Kind is (Static_Position, Relative_Position, Absolute_Position);
   --  How a border side is drawn.
   type Line_Kind is (Solid, Dotted, Dashed, Double, Groove, Ridge, Inset, Outset);
   type Side_Kinds is array (Side) of Line_Kind;
   type Side_Inks is array (Side) of Ada.Strings.Unbounded.Unbounded_String;
   type Counter_Op is (Reset_Op, Increment_Op, Set_Op);
   --  writing-mode: lines across the page, top to bottom; or down it, the
   --  lines right to left or left to right. text-orientation: how the
   --  letters of vertical text stand (Books.Vertical says for mixed).
   type Writing_Mode is (Horizontal_TB, Vertical_RL, Vertical_LR);
   type Orientation_Kind is (Mixed_Orientation, Upright_Orientation, Sideways_Orientation);
   --  ruby-position: the first annotation over and the second under
   --  (alternate), all over or all under, or inter-character (beside each
   --  base, down its right side, across the page); ruby-align.
   type Ruby_Position is (Alternate_Side, Over_Side, Under_Side, Inter_Character);
   type Ruby_Alignment is (Space_Around, Align_Start, Align_Center, Space_Between);
   type Counter_Texts is array (Counter_Op) of Ada.Strings.Unbounded.Unbounded_String;
   type Computed is record
      Display : Display_Mode := Inline_Box;
      Align : Alignment := Start;
      Flow : Direction := Auto;
      Spaces : White_Space := Collapse;
      --  text-transform, font-variant-caps, letter-spacing and word-spacing:
      --  they change what is drawn, never the text.
      Transform : Case_Transform := No_Transform;
      Caps : Caps_Kind := Normal_Caps;
      Hyphens : Hyphen_Mode := Manual_Hyphens;
      --  hyphenate-limit-lines: the most consecutive lines that end with a
      --  hyphen, 0 for no limit.
      Hyphen_Lines : Natural := 0;
      Letter_Spacing, Word_Spacing : Pixels := 0.0;
      Size : Float range 4.0 .. 256.0 := 18.0;
      Leading : Float range 0.5 .. 8.0 := 1.4;
      Weight : Integer range 100 .. 900 := 400;
      Widows, Orphans : Positive := 2;
      Marker : Marker_Kind := Unspecified;
      --  The string a Custom marker shows.
      Marker_Text : Ada.Strings.Unbounded.Unbounded_String;
      --  The list-item counter's reset, increment and set, or No_Count.
      Count_Reset, Count_Increment, Count_Set : Integer := No_Count;
      --  Each side's border as drawn: its width, or 0 when its style is none
      --  or hidden. Lines records the sides whose style draws one, Kinds how,
      --  Line_Width their declared widths (medium is 3 pixels), Inks their
      --  colors, empty for the text's.
      Border : Edges;
      Line_Width : Edges := (others => 3.0);
      Lines : Sides := [others => False];
      Kinds : Side_Kinds := [others => Solid];
      Inks : Side_Inks;
      --  opacity (0 to 1); the outline, drawn where its style is one, its
      --  width and colour ("" for the text's); the first text-shadow's
      --  offset and colour, where there is one. Only narration draws them.
      Opacity : Float range 0.0 .. 1.0 := 1.0;
      Outlined : Boolean := False;
      Outline_Width : Float range 0.0 .. 64.0 := 3.0;
      Outline_Ink : Ada.Strings.Unbounded.Unbounded_String;
      Shadowed : Boolean := False;
      Shadow_X, Shadow_Y : Float range -64.0 .. 64.0 := 0.0;
      Shadow_Blur : Float range 0.0 .. 64.0 := 0.0;
      Shadow_Ink : Ada.Strings.Unbounded.Unbounded_String;
      --  The first box-shadow (not inset): its offset, blur, spread and
      --  colour.
      Boxed_Shadow : Boolean := False;
      Box_X, Box_Y, Box_Spread : Float range -64.0 .. 64.0 := 0.0;
      Box_Blur : Float range 0.0 .. 64.0 := 0.0;
      Box_Ink : Ada.Strings.Unbounded.Unbounded_String;
      Italic, Underline, Strike, Break_Before, Break_After, Avoid_Split : Boolean := False;
      --  writing-mode and text-orientation, inherited, and
      --  text-combine-upright: all, which is not: its text set across in
      --  one upright cell of vertical text.
      Writing : Writing_Mode := Horizontal_TB;
      Orientation : Orientation_Kind := Mixed_Orientation;
      Combine : Boolean := False;
      --  ruby-position, ruby-align and ruby-merge: collapse (a ruby's bases
      --  and annotations each set as one), all inherited.
      Ruby_Side : Ruby_Position := Alternate_Side;
      Ruby_Align : Ruby_Alignment := Space_Around;
      Ruby_Collapse : Boolean := False;
      --  In a ruby annotation (rt, rtc), inherited.
      Annotation : Boolean := False;
      --  break-before and break-after: avoid.
      Avoid_Before, Avoid_After : Boolean := False;
      --  box-decoration-break: clone, each page's part of the box drawn
      --  whole, with its padding and borders; slice by default.
      Clone : Boolean := False;
      Floating : Float_Kind := No_Float;
      Clearing : Clear_Kind := No_Clear;
      --  position, and its top, right, bottom and left offsets: those
      --  Placed are set, the others auto.
      Position : Position_Kind := Static_Position;
      Offset : Edges;
      Placed : Sides := [others => False];
      --  z-index: Stacked False for auto.
      Stacked : Boolean := False;
      Z_Index : Integer := 0;
      --  Multi-column layout: column-count (0 for auto), column-width (0
      --  for auto), column-gap (negative for normal, 1em), column-rule,
      --  column-span: all, column-fill: auto, and breaks before and after
      --  for column.
      Columns : Natural := 0;
      Column_Width : Pixels := 0.0;
      Column_Gap : Pixels := -1.0;
      Rule_On : Boolean := False;
      Rule_Width : Pixels := 3.0;
      Rule_Ink : Ada.Strings.Unbounded.Unbounded_String;
      Span_All, Fill_Auto, Column_Before, Column_After : Boolean := False;
      --  CSS Regions: the named flow an element is taken into (flow-into)
      --  and the one a region shows (flow-from), empty for none, and
      --  breaks before and after for region.
      Flow_Into, Flow_From : Ada.Strings.Unbounded.Unbounded_String;
      Region_Before, Region_After : Boolean := False;
      Margin, Padding : Edges;
      Indent, Width, Height, Baseline : Pixels := 0.0;
      --  An in-flow block's min-width and max-width (zero for none), each of
      --  the three widths' share of the containing block where given as a
      --  percentage (Width and those then of the page), margin-left and
      --  margin-right auto, and box-sizing: border-box.
      Min_Width, Max_Width : Pixels := 0.0;
      --  max-height (zero for none): used by a CSS region, which holds no more.
      Max_Height : Pixels := 0.0;
      Width_Share, Min_Share, Max_Share : Float := 0.0;
      Auto_Left, Auto_Right, Border_Box : Boolean := False;
      Family, Foreground, Background : Ada.Strings.Unbounded.Unbounded_String;
      --  content and quotes as written, empty for normal and auto, and
      --  counter-reset, counter-increment and counter-set as written, for
      --  generated content and its counters.
      Content, Quotes : Ada.Strings.Unbounded.Unbounded_String;
      --  A list item's ::marker: its color and size where given, and its
      --  text when its content is set (empty for none).
      Marker_Color, Marker_Content : Ada.Strings.Unbounded.Unbounded_String;
      Marker_Size : Float := 0.0;
      Marker_Set : Boolean := False;
      Counter_Ops : Counter_Texts;
   end record;
   --  A pseudo-element's box: ::before or ::after with the text its content
   --  generates, or ::first-letter, which styles the element's first letter.
   type Pseudo_Part is (Before, After, First_Letter, First_Line);
   type Pseudo_Box is record
      Element : Positive := 1;
      Part : Pseudo_Part := Before;
      Style : Computed;
      Text : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Pseudo_Boxes is new Ada.Containers.Vectors (Positive, Pseudo_Box);
   --  How the reader aligns body text: as the book does, from the start, or
   --  justified. Centred and right-aligned text keeps the book's alignment.
   type Text_Alignment is (Book_Alignment, Start_Alignment, Justified);
   --  Whether the reader hyphenates: as the book says, wherever the book
   --  does not forbid it, or only at the book's soft hyphens.
   type Hyphenation_Choice is (Book_Hyphenation, Hyphenation_On, Hyphenation_Off);
   --  Line spacing the reader sets, in hundredths of the font size; 0 keeps
   --  the book's.
   subtype Line_Spacing is Natural range 0 .. 300;
   Book_Line_Spacing : constant Line_Spacing := 0;
   --  Space the reader puts after each paragraph, in tenths of its font
   --  size; Book_Paragraph_Spacing keeps the book's margins.
   subtype Paragraph_Spacing is Integer range -1 .. 30;
   Book_Paragraph_Spacing : constant Paragraph_Spacing := -1;
   --  The family the reader draws body text in, its face files and name;
   --  none set (an empty Regular) keeps the book's fonts.
   type Reader_Font is record
      Name, Regular, Bold, Italic, Bold_Italic : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   --  The family name reader faces are known by in a chapter's faces.
   Reader_Family : constant String := "-books-reader";
   --  Read aloud: the element of chapter In_Chapter the narration reads,
   --  which that chapter is styled as if it had the book's active class (0
   --  for none), and whether narration plays, the chapter styled as if its
   --  root had the playback class. Two are always equal, so that options
   --  differing only in them are the same options; Same compares them.
   type Narration_State is record
      In_Chapter, Element : Natural := 0;
      Playing : Boolean := False;
   end record;
   overriding function "=" (Left, Right : Narration_State) return Boolean;
   function Same (Left, Right : Narration_State) return Boolean is
     (Left.In_Chapter = Right.In_Chapter and then Left.Element = Right.Element and then Left.Playing = Right.Playing);
   No_Narration : constant Narration_State := (others => <>);

   type Preferences is record
      Width : Positive := 800;
      --  The page's height, in device pixels: a fixed page is scaled to fit
      --  Width and Height.
      Height : Positive := 600;
      --  The page slot's whole width, in device pixels, which a fixed page
      --  fits into: Width without the reading column's bound; zero for
      --  Width.
      Area : Natural := 0;
      Base_Size : Positive range 8 .. 72 := 18;
      Publisher : Boolean := True;
      --  The reader's overrides, applied after the book's styles.
      Font : Reader_Font;
      Spacing : Line_Spacing := Book_Line_Spacing;
      Paragraphs : Paragraph_Spacing := Book_Paragraph_Spacing;
      Align : Text_Alignment := Book_Alignment;
      Hyphenate : Hyphenation_Choice := Book_Hyphenation;
      --  Device pixels per CSS pixel: absolute lengths, the base size and
      --  images' natural sizes are multiplied by it.
      Scale : Float range 0.01 .. 8.0 := 1.0;
      Narration : Narration_State;
   end record;

   --  A list item's marker for its counter's Value: a bullet, a number in
   --  the marker's style with a full stop, Marker_Text, or nothing.
   function Caption (C : Computed; Value : Integer) return String;
   --  Value in a counter style, as counter() shows it: Caption without the
   --  full stop.
   function Counter_Text (Kind : Marker_Kind; Value : Integer) return String;

   --  The codepoints drawn for Point, a codepoint of the text, after
   --  text-transform and small caps: Count of them, more than one where
   --  Unicode's full case mapping expands it (ß to SS). Word_Start when it
   --  begins a word. Scale is the drawn size relative to the text's, below
   --  1 for a small capital.
   type Drawn_Points is array (1 .. 3) of Natural;
   procedure Shown (C : Computed; Point : Natural; Word_Start : Boolean; Drawn : out Drawn_Points;
                    Count : out Positive; Scale : out Float);
   --  Whether any of them changes C's drawing.
   --  Style as the first line of its block shows it: where Style has
   --  what Block has, inherited, it has what Line, the block's
   --  ::first-line, has instead.
   function On_First_Line (Style, Block, Line : Computed) return Computed;
   function Transforms (C : Computed) return Boolean is
     (C.Transform /= No_Transform or else C.Caps /= Normal_Caps or else C.Letter_Spacing /= 0.0
      or else C.Word_Spacing /= 0.0);
   Small_Capital : constant := 0.78;

   --  Border's widths from Lines and Line_Width, at most 64 pixels each.
   procedure Settle_Border (C : in out Computed);
   --  A vertical element's box edges in the order layout takes them: Top
   --  and Bottom its block start and end (right and left in vertical-rl,
   --  left and right in vertical-lr), Left and Right its inline start and
   --  end (its top and bottom); its width and height swapped, and margins
   --  no longer auto. Physical turns the edges back, for drawing. Both
   --  leave an element across the page as it is.
   procedure Make_Logical (C : in out Computed);
   function Physical (C : Computed) return Computed;

   --  Apply HTML defaults after inheriting the typographic properties of Parent.
   function Defaults (E : XML.Element; Parent : Computed) return Computed;

   --  The reader's overrides on E's computed style, after the book's own
   --  (Options): line spacing everywhere, the space after a paragraph (a p
   --  element), body text's alignment (start, left or justified text), and
   --  the family of all but monospaced text. Text keeps what its element
   --  gets, as it inherits everything.
   procedure Override (C : in out Computed; E : XML.Element; Options : Preferences);
   package Table is new Ada.Containers.Vectors (Positive, Computed);
   --  What a narration's class changes in how an element is drawn: its
   --  colour and background colour ("" for unchanged), its decoration,
   --  whether it is bold, whether italic, a border drawn round it (its
   --  width in pixels, 0 for none, and colour, "" for the text's), whether
   --  it is fainter, its outline and its text's shadow, where the class's
   --  rules set them.
   type Narration_Paint is record
      Ink, Paper : Ada.Strings.Unbounded.Unbounded_String;
      Decorated, Underline, Strike : Boolean := False;
      Weighted, Bold : Boolean := False;
      Slanted, Italic : Boolean := False;
      Bordered : Boolean := False;
      Border_Width : Natural := 0;
      Border_Ink : Ada.Strings.Unbounded.Unbounded_String;
      --  Its opacity, where set; an outline round it outside its border
      --  (width in pixels, 0 for none); a shadow under its text, offset and
      --  blurred in pixels; a shadow under its box, offset, blurred and
      --  spread in pixels.
      Faded_Set : Boolean := False;
      Opacity : Float range 0.0 .. 1.0 := 1.0;
      Outline_Width : Natural := 0;
      Outline_Ink : Ada.Strings.Unbounded.Unbounded_String;
      Shadow_Set, Shadowed : Boolean := False;
      Shadow_X, Shadow_Y : Integer := 0;
      Shadow_Blur : Natural := 0;
      Shadow_Ink : Ada.Strings.Unbounded.Unbounded_String;
      Box_Set, Box_Shadowed : Boolean := False;
      Box_X, Box_Y, Box_Spread : Integer := 0;
      Box_Blur : Natural := 0;
      Box_Ink : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   --  An element's paint, by its node.
   package Paints is new Ada.Containers.Ordered_Maps (Positive, Narration_Paint);
   --  The paints of the elements a narrated element's class reaches, by
   --  the node of the element given the class.
   package Paint_Sets is new Ada.Containers.Ordered_Maps (Positive, Paints.Map, "=" => Paints."=");
   --  The styles elements take while a narration class changes their size
   --  or spacing (which lays the chapter out again), by node; and those of
   --  each narrated element's class, by that element's node.
   package Shapes is new Ada.Containers.Ordered_Maps (Positive, Computed);
   package Shape_Sets is new Ada.Containers.Ordered_Maps (Positive, Shapes.Map, "=" => Shapes."=");
end Books.Styles;
