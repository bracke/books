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
   type Sheet is record
      Reservation : Budgets.Lease;
      Items : Glyphs.Map;
      Used_Rows : Natural := 0;
      Pixels : Buffers.Holder;
   end record;
   Width : constant := 2048;
   Height : constant := 512;
   Size : constant := 32;
   function Key (Face, Point : Natural) return Natural is (Face * 16#110000# + Point);
   --  Add the requested characters to the chapter atlas. The font is released
   --  before returning. Missing entries use the application's regular renderer.
   procedure Add (Data, Text : String; Face : Positive; Stop : Jobs.Cancellation;
                  Output : in out Sheet; Valid : out Boolean);
end Books.Embedded;
