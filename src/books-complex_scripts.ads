with Shaping;
with Shaping.Fonts;
with Shaping.Indic;
with Shaping.Positioning;
with Shaping.Scripts;

--  Which shaper of the shaping library a complex-script run takes, and the
--  run shaped and positioned with it: Arabic (with Syriac, N'Ko and
--  Mandaic), Hangul, the Indic scripts with Sinhala, and the scripts of
--  Shaping.USE_Engine, among them Tibetan, Khmer, Myanmar and the scripts
--  of Indonesia. A USE script's ID carries its OpenType tag.
package Books.Complex_Scripts is

   --  The most scalars a run takes.
   Max_Text : constant := Shaping.Indic.Max_Text;

   --  The script a codepoint's run is shaped as, or Unknown_Script.
   function Script_Of (Point : Natural) return Shaping.Scripts.Script_ID;

   --  Whether a codepoint continues a run of any of these scripts though it
   --  starts none: a joiner, a variation selector, a combining mark without
   --  a script of its own, or the dotted circle.
   function Continues (Point : Natural) return Boolean;

   --  Whether a run of the script is right to left: Arabic, and USE scripts
   --  such as Kharoshthi and Adlam, whose first letter First is.
   function Right_To_Left (Script : Shaping.Scripts.Script_ID; First : Shaping.Code_Point) return Boolean;

   --  Shape a run of one script with Font: glyphs in the text's order, each
   --  with the index in Text of the first scalar of its syllable, grapheme
   --  or ligature. False when shaping fails.
   function Shape
     (Font   : Shaping.Fonts.Font;
      Text   : Shaping.Code_Point_Array;
      Script : Shaping.Scripts.Script_ID;
      Glyphs : out Shaping.Indic.Shaped_Glyph_Array;
      Total  : out Natural) return Boolean
     with Pre => Shaping.Scripts."/=" (Script, Shaping.Scripts.Unknown_Script) and then Text'Length in 1 .. Max_Text;

   --  Position the glyphs Shape gave for Text with the font's GPOS, as
   --  HarfBuzz does for the script, in design units; False on failure.
   function Position
     (Font   : Shaping.Fonts.Font;
      Text   : Shaping.Code_Point_Array;
      Script : Shaping.Scripts.Script_ID;
      Glyphs : Shaping.Indic.Shaped_Glyph_Array;
      Placed : out Shaping.Positioning.Positioned_Glyph_Array) return Boolean
     with Pre => Placed'First = Glyphs'First and then Placed'Length = Glyphs'Length and then Text'Length > 0;

end Books.Complex_Scripts;
