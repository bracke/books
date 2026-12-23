with Guikit.Bidi;
with Shaping.Arabic;
with Shaping.Hangul;
with Shaping.Results;
with Shaping.USE_Engine;

package body Books.Complex_Scripts is
   use type Shaping.Scripts.Script_ID;
   use type Guikit.Bidi.Bidi_Class;

   --  A USE script's ID: USE_Base plus its tag's four characters, seven bits each.
   USE_Base : constant := 1_000;

   function USE_ID (Tag : String) return Shaping.Scripts.Script_ID is
     (Shaping.Scripts.Script_ID
        (USE_Base + Character'Pos (Tag (Tag'First)) * 128 ** 3 + Character'Pos (Tag (Tag'First + 1)) * 128 ** 2
         + Character'Pos (Tag (Tag'First + 2)) * 128 + Character'Pos (Tag (Tag'First + 3))))
     with Pre => Tag'Length = 4;

   function Is_USE (Script : Shaping.Scripts.Script_ID) return Boolean is (Script >= USE_Base);

   function Tag_Of (Script : Shaping.Scripts.Script_ID) return String is
     [for I in 1 .. 4 => Character'Val (Natural (Script - USE_Base) / 128 ** (4 - I) mod 128)]
     with Pre => Is_USE (Script);

   function Script_Of (Point : Natural) return Shaping.Scripts.Script_ID is
   begin
      if Point >= 16#110000# then
         return Shaping.Scripts.Unknown_Script;
      elsif Shaping.Arabic.Is_Arabic (Shaping.Code_Point (Point)) then
         return Shaping.Scripts.Arabic_Script;
      elsif Shaping.Hangul.Is_Hangul (Shaping.Code_Point (Point)) then
         return Shaping.Scripts.Hangul_Script;
      elsif Shaping.Indic.Supports (Shaping.Indic.Script_Of (Shaping.Code_Point (Point))) then
         return Shaping.Indic.Script_Of (Shaping.Code_Point (Point));
      end if;
      declare
         Tag : constant String := Shaping.USE_Engine.Script_Tag (Shaping.Code_Point (Point));
      begin
         return (if Tag'Length = 4 then USE_ID (Tag) else Shaping.Scripts.Unknown_Script);
      end;
   end Script_Of;

   function Continues (Point : Natural) return Boolean is
     (Point in 16#200C# | 16#200D# | 16#300# .. 16#36F# | 16#FE00# .. 16#FE0F# | 16#25CC# | 16#302E# | 16#302F#
      or else (Point < 16#110000# and then Shaping.USE_Engine.Continues (Shaping.Code_Point (Point))));

   function Right_To_Left (Script : Shaping.Scripts.Script_ID; First : Shaping.Code_Point) return Boolean is
     (Script = Shaping.Scripts.Arabic_Script
      or else (Is_USE (Script) and then Guikit.Bidi.Class_Of (Natural (First)) in Guikit.Bidi.R | Guikit.Bidi.AL));

   function Shape
     (Font   : Shaping.Fonts.Font;
      Text   : Shaping.Code_Point_Array;
      Script : Shaping.Scripts.Script_ID;
      Glyphs : out Shaping.Indic.Shaped_Glyph_Array;
      Total  : out Natural) return Boolean
   is
   begin
      Total := 0;
      if Script = Shaping.Scripts.Arabic_Script then
         declare
            Logical : Shaping.Arabic.Shaped_Glyph_Array (1 .. Shaping.Arabic.Max_Text);
            Good : constant Boolean := Shaping.Results.Is_Success (Shaping.Arabic.Shape (Font, Text, Logical, Total));
         begin
            if not Good or else Total > Glyphs'Length then
               Total := 0;
               return False;
            end if;
            for K in 1 .. Total loop
               Glyphs (Glyphs'First + K - 1) := (Logical (K).ID, Logical (K).Cluster, Logical (K).Part);
            end loop;
            return True;
         end;
      elsif Script = Shaping.Scripts.Hangul_Script then
         return Shaping.Results.Is_Success (Shaping.Hangul.Shape (Font, Text, Glyphs, Total));
      elsif Is_USE (Script) then
         return Shaping.Results.Is_Success (Shaping.USE_Engine.Shape (Font, Text, Tag_Of (Script), Glyphs, Total));
      else
         return Shaping.Results.Is_Success (Shaping.Indic.Shape (Font, Text, Script, Glyphs, Total));
      end if;
   end Shape;

   function Position
     (Font   : Shaping.Fonts.Font;
      Text   : Shaping.Code_Point_Array;
      Script : Shaping.Scripts.Script_ID;
      Glyphs : Shaping.Indic.Shaped_Glyph_Array;
      Placed : out Shaping.Positioning.Positioned_Glyph_Array) return Boolean
   is
      Positioned : Boolean;
      Backward : constant Boolean := Right_To_Left (Script, Text (Text'First));
   begin
      for K in Glyphs'Range loop
         Placed (K) := (ID => Glyphs (K).ID, Part => Glyphs (K).Part, others => 0);
      end loop;
      if Script = Shaping.Scripts.Arabic_Script then
         return Shaping.Results.Is_Success
           (Shaping.Positioning.Position (Font, Shaping.Arabic.Script_Tag (Text), Backward,
                                         Shaping.Positioning.Zeroed_Last, Placed, Positioned));
      elsif Script = Shaping.Scripts.Hangul_Script then
         return Shaping.Results.Is_Success
           (Shaping.Positioning.Position (Font, "hang", Backward, Shaping.Positioning.Kept, Placed, Positioned));
      elsif Is_USE (Script) then
         return Shaping.Results.Is_Success
           (Shaping.Positioning.Position (Font, (if Tag_Of (Script) = "mym2" then "mym2mymr" else Tag_Of (Script)),
                                         Backward,
                                         Shaping.USE_Engine.Marks (Font, Tag_Of (Script)), Placed, Positioned));
      else
         return Shaping.Results.Is_Success
           (Shaping.Positioning.Position (Font, Shaping.Indic.Script_Tags (Script), Backward,
                                         Shaping.Positioning.Kept, Placed, Positioned));
      end if;
   end Position;
end Books.Complex_Scripts;
