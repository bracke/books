with Hostkit.Appearance;

package body Books.Looks is

   use Guikit.Draw;

   --  Guikit's own light palette, taken before any is replaced.
   function Own_Light return Palette is
     [for Role in Render_Color => Color_For (Role, Theme_Light)];
   Light : constant Palette := Own_Light;

   function Sepia return Palette is
      --  Light's own colors for the roles not warmed here (accents, icons).
      Colors : Palette := Light;
      function RGB (R, G, B : Float) return Palette_Color is (R => R, G => G, B => B, A => 1.0);
   begin
      Colors (Canvas_Color) := RGB (0.91, 0.86, 0.76);
      Colors (Toolbar_Color) := RGB (0.89, 0.84, 0.73);
      Colors (Bottom_Bar_Color) := RGB (0.89, 0.84, 0.73);
      Colors (Main_Color) := RGB (0.97, 0.93, 0.84);
      Colors (Alternate_Row_Color) := RGB (0.94, 0.90, 0.80);
      Colors (Pane_Color) := RGB (0.93, 0.88, 0.78);
      Colors (Input_Color) := RGB (0.99, 0.96, 0.89);
      Colors (Selection_Color) := RGB (0.80, 0.70, 0.52);
      Colors (Selected_Item_Color) := RGB (0.87, 0.80, 0.66);
      Colors (Hover_Color) := RGB (0.88, 0.82, 0.70);
      Colors (Hovered_Item_Color) := RGB (0.91, 0.86, 0.75);
      Colors (Pressed_Color) := RGB (0.84, 0.77, 0.63);
      Colors (Border_Color) := RGB (0.72, 0.64, 0.50);
      Colors (Text_Color) := RGB (0.26, 0.19, 0.12);
      Colors (Muted_Text_Color) := RGB (0.45, 0.37, 0.28);
      Colors (Disabled_Text_Color) := RGB (0.62, 0.55, 0.45);
      return Colors;
   end Sepia;

   function Apply (Look : Settings.Appearance) return Theme_Kind is
      use type Hostkit.Appearance.Scheme;
      use type Settings.Appearance;
   begin
      if Look = Settings.Sepia_Look then
         Replace_Palette (Theme_Light, Sepia);
      else
         Restore_Palette (Theme_Light);
      end if;
      return Settings.Theme_For
        (Look, Look = Settings.System_Look and then Hostkit.Appearance.Preferred = Hostkit.Appearance.Dark);
   end Apply;

end Books.Looks;
