with Ada.Strings.Unbounded;
with Guikit.Draw;

package Books.Colors is
   --  Match publisher colors to theme roles. Ignore unsuitable text contrast.
   function Resolve (Value : Ada.Strings.Unbounded.Unbounded_String; Theme : Guikit.Draw.Theme_Kind;
                     Default : Guikit.Draw.Render_Color; Paper : Boolean := False) return Guikit.Draw.Render_Color;
end Books.Colors;
