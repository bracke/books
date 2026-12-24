with Textrender;
--  The font of last resort for Old Hangul: Noto Sans CJK's Korean face, the
--  one face a Linux host usually has with the archaic jamo and the ljmo, vjmo
--  and tjmo features Old Hangul syllables are composed with. It is 19.5 MB,
--  so no renderer loads it until a chapter needs it: layout asks for it
--  (Want) when a chapter it lays out has an Old Hangul jamo, and each
--  renderer loads it at its next Sync, at the end of its fallback chain, so
--  that layout and drawing renderers, initialized alike, number it alike.
package Books.Last_Resort is
   --  The face's font path (file#face), or "" where the host has none.
   function Path return String;
   --  A Hangul jamo that does not compose into a precomposed syllable: an
   --  archaic letter, written only as Old Hangul.
   function Is_Old_Hangul (C : Natural) return Boolean;
   --  Whether Text (UTF-8) has an Old Hangul jamo.
   function Has_Old_Hangul (Text : String) return Boolean;
   --  Ask every renderer to load it from its next Sync on.
   procedure Want;
   function Wanted return Boolean;
   --  Load it at the end of Font's fallback chain when it is wanted and not
   --  yet there.
   procedure Sync (Font : in out Textrender.Renderer);
   --  Its index in Font's fallback chain, 0 while Font has not loaded it.
   function Index (Font : Textrender.Renderer) return Natural;
end Books.Last_Resort;
