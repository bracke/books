--  How characters stand in vertical text (CSS Writing Modes, with
--  text-orientation: mixed), after the Unicode Vertical_Orientation
--  property (UAX #50), in outline: ideographs, kana, Hangul, Bopomofo, Yi,
--  fullwidth forms, CJK symbols and most pictographic symbols stand
--  upright; other letters, digits and punctuation lie on their side, turned
--  a quarter turn clockwise. Brackets, the long vowel mark, wave dashes and
--  the like (Tr) are turned too unless a vertical form of them is drawn
--  instead.
package Books.Vertical is
   --  Whether C is drawn upright in vertical text with mixed orientation.
   function Upright (C : Natural) return Boolean;

   --  The presentation form made for vertical text (U+FE10 .. U+FE48) that
   --  stands in for C there: for the ideographic comma and full stop, the
   --  fullwidth comma, colon, semicolon, exclamation and question marks,
   --  the ellipses, dashes and low line, and the CJK and fullwidth brackets;
   --  0 for any other.
   function Form (C : Natural) return Natural;
end Books.Vertical;
