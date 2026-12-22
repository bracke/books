with Books.Budgets;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Jobs;
with Textrender;

package Books.Embedded is
   type Descriptor is record
      Family, Path : Ada.Strings.Unbounded.Unbounded_String;
      Weight : Positive := 400;
      Italic : Boolean := False;
   end record;
   package Faces is new Ada.Containers.Vectors (Positive, Descriptor);
   package Buffers is new Ada.Containers.Indefinite_Holders
     (Textrender.Alpha_Buffer, Textrender."=");
   type Character_Metrics is record
      Metric : Textrender.Glyph_Metric;
      Ascent, Descent : Float;
   end record;
   package Glyphs is new Ada.Containers.Ordered_Maps (Natural, Character_Metrics);
   --  Pair positioning read while a face was loaded, in pixels at Size, y up:
   --  kerning for neighbouring codepoints, and where a mark goes on what it attaches to.
   type Offset is record
      DX, DY : Float := 0.0;
   end record;
   type Placement is (Kerned, On_Base, On_Mark);
   package Pairs is new Ada.Containers.Ordered_Maps (Long_Long_Integer, Offset);
   function Pair_Key (Face : Natural; How : Placement; Left, Right : Natural) return Long_Long_Integer is
     (((Long_Long_Integer (Face) * 3 + Placement'Pos (How)) * 16#200000# + Long_Long_Integer (Left)) * 16#200000#
      + Long_Long_Integer (Right));
   --  At most this many pairs a face records.
   Max_Pairs : constant := 8_192;
   type Sheet is record
      Reservation : Budgets.Lease;
      Items : Glyphs.Map;
      Positions : Pairs.Map;
      Used_Rows : Natural := 0;
      Pixels : Buffers.Holder;
   end record;
   Width : constant := 2048;
   Height : constant := 512;
   Size : constant := 32;
   function Key (Face, Point : Natural) return Natural is (Face * 16#110000# + Point);
   --  Add the requested characters to the chapter atlas, and the kerning and
   --  mark attachment between neighbours in Text. The font is released
   --  before returning. Missing entries use the application's regular renderer.
   procedure Add (Data, Text : String; Face : Positive; Stop : Jobs.Cancellation;
                  Output : in out Sheet; Valid : out Boolean);
end Books.Embedded;
