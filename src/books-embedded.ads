with Books.Budgets;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Jobs;
with Shaping;
with Textrender;

package Books.Embedded is
   type Code_Range is record
      First, Last : Natural := 0;
   end record;
   Max_Ranges : constant := 256;
   type Code_Ranges is array (1 .. Max_Ranges) of Code_Range;
   type Descriptor is record
      Family, Path : Ada.Strings.Unbounded.Unbounded_String;
      --  The weights the face covers, one unless it is variable.
      Weight, Heaviest : Positive := 400;
      Italic : Boolean := False;
      --  Its unicode-range; none covers every codepoint.
      Ranges : Code_Ranges;
      Range_Count : Natural := 0;
      --  An italic Books makes from an upright face, for a family without one.
      Synthetic : Boolean := False;
      --  A face of the font the reader chose (Styles.Reader_Font): Path is
      --  then a file of the host, not of the book.
      Reader : Boolean := False;
   end record;
   --  How far a synthesized italic slants, as textrender slants its own.
   Slant : constant := 0.21;
   function Covers (Face : Descriptor; Point : Natural) return Boolean is
     (Face.Range_Count = 0
      or else (for some K in 1 .. Face.Range_Count => Point in Face.Ranges (K).First .. Face.Ranges (K).Last));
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
   --  A face's bytes, kept when its text needs shaping: layout shapes Indic
   --  and Arabic runs with the book's own font.
   package Font_Bytes is new Ada.Containers.Indefinite_Holders (Shaping.Byte_Array, Shaping."=");
   package Font_Data is new Ada.Containers.Ordered_Maps (Positive, Font_Bytes.Holder, "=" => Font_Bytes."=");
   type Sheet is record
      Reservation : Budgets.Lease;
      Items : Glyphs.Map;
      --  Glyphs by glyph identifier, from shaping the face's text, under Glyph_Key.
      Shaped : Glyphs.Map;
      Data : Font_Data.Map;
      --  The memory Data holds, reserved together.
      Data_Reservation : Budgets.Lease;
      Data_Bytes : Natural := 0;
      Positions : Pairs.Map;
      Used_Rows : Natural := 0;
      Pixels : Buffers.Holder;
   end record;
   Width : constant := 2048;
   Height : constant := 512;
   Size : constant := 32;
   function Key (Face, Point : Natural) return Natural is (Face * 16#110000# + Point);
   function Glyph_Key (Face, ID : Natural) return Natural is (Face * 16#10000# + ID);
   --  The font index of a glyph shaped with its node's own face, kept in Shaped.
   Book_Font : constant Natural := Natural'Last;
   --  Whether a codepoint begins or continues a run shaped with a book font:
   --  a letter of a complex script (Books.Complex_Scripts), or a joiner or
   --  combining mark inside one.
   function Complex (Point : Natural) return Boolean;
   function Continues (Point : Natural) return Boolean;
   --  Add the requested characters to the chapter atlas, and the kerning and
   --  mark attachment between neighbours in Text. Where Text, its nodes'
   --  text separated by line feeds, has complex-script runs the font
   --  shapes, the face's bytes are kept and the glyphs shaping gives those
   --  runs are added too. The font is released before returning. Missing
   --  entries use the application's regular renderer.
   --  Slanted rasterizes every glyph sheared by Slant, for a synthetic italic.
   procedure Add (Data, Text : String; Face : Positive; Stop : Jobs.Cancellation;
                  Output : in out Sheet; Valid : out Boolean; Slanted : Boolean := False);
   --  The TrueType or OpenType font in Data: Data itself, or the font a WOFF
   --  or WOFF2 file packs, of at most 16 MiB. Valid is False, and the result
   --  empty, when a web font cannot be unpacked.
   function Unpack (Data : String; Valid : out Boolean) return String;
end Books.Embedded;
