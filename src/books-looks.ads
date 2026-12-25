with Guikit.Draw;
with Books.Settings;

--  The colors the window is drawn in, for the appearance chosen.
package Books.Looks is

   --  The light theme's palette in warm, paper-like colors.
   function Sepia return Guikit.Draw.Palette;

   --  Draw with Look from now on: the light theme takes the sepia palette
   --  for Sepia_Look and its own otherwise, and System_Look follows the
   --  host's appearance as Hostkit.Appearance reads it (light when it
   --  cannot tell).
   --
   --  @param Look The appearance chosen.
   --  @return The theme to draw with.
   function Apply (Look : Settings.Appearance) return Guikit.Draw.Theme_Kind;

end Books.Looks;
