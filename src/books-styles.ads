with Ada.Strings.Unbounded;
with Ada.Containers.Vectors;
with Books.XML;

package Books.Styles is
   type Display_Mode is (Inline_Box, Block_Box, Hidden);
   type Alignment is (Start, Left, Right, Center, Justify);
   type Direction is (Auto, LTR, RTL);
   type White_Space is (Collapse, Preserve, Pre_Line, No_Wrap);
   type Marker_Kind is (Unspecified, Disc, Decimal, None);
   subtype Pixels is Float range -4_096.0 .. 4_096.0;
   type Edges is record
      Top, Right, Bottom, Left : Pixels := 0.0;
   end record;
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
      Border : Float range 0.0 .. 64.0 := 0.0;
      Italic, Underline, Strike, Break_Before, Break_After, Avoid_Split : Boolean := False;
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

   --  Apply HTML defaults after inheriting the typographic properties of Parent.
   function Defaults (E : XML.Element; Parent : Computed) return Computed;
   package Table is new Ada.Containers.Vectors (Positive, Computed);
end Books.Styles;
