with Guikit.Draw;

--  The toolbar's icons, one per tool: shapes on a 64-unit grid in the icon
--  format Files' toolbar icons use (Guikit.Draw.Parse_Icon_Asset), drawn in
--  one colour like Files'.
package Books.Rendering.Icons is

   --  The definition of Action's icon.
   function Definition (Action : Tool) return String;

   --  Action's icon, parsed.
   function Shape (Action : Tool) return Guikit.Draw.Icon_Asset;

end Books.Rendering.Icons;
