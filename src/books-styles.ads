with Ada.Strings.Unbounded;
with Ada.Containers.Vectors;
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
   --  How a border side is drawn: groove, ridge, inset and outset as solid.
   type Line_Kind is (Solid, Dotted, Dashed, Double);
   type Side_Kinds is array (Side) of Line_Kind;
   type Side_Inks is array (Side) of Ada.Strings.Unbounded.Unbounded_String;
   type Computed is record
      Display : Display_Mode := Inline_Box;
      Align : Alignment := Start;
      Flow : Direction := Auto;
      Spaces : White_Space := Collapse;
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
      Italic, Underline, Strike, Break_Before, Break_After, Avoid_Split : Boolean := False;
      --  break-before and break-after: avoid.
      Avoid_Before, Avoid_After : Boolean := False;
      Margin, Padding : Edges;
      Indent, Width, Height, Baseline : Pixels := 0.0;
      Family, Foreground, Background : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   type Preferences is record
      Width : Positive := 800;
      Base_Size : Positive range 8 .. 72 := 18;
      Publisher : Boolean := True;
      --  Device pixels per CSS pixel: absolute lengths, the base size and
      --  images' natural sizes are multiplied by it.
      Scale : Float range 1.0 .. 8.0 := 1.0;
   end record;

   --  A list item's marker for its counter's Value: a bullet, a number in
   --  the marker's style with a full stop, Marker_Text, or nothing.
   function Caption (C : Computed; Value : Integer) return String;

   --  Border's widths from Lines and Line_Width, at most 64 pixels each.
   procedure Settle_Border (C : in out Computed);

   --  Apply HTML defaults after inheriting the typographic properties of Parent.
   function Defaults (E : XML.Element; Parent : Computed) return Computed;
   package Table is new Ada.Containers.Vectors (Positive, Computed);
end Books.Styles;
