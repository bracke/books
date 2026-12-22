with Ada.Characters.Handling;
package body Books.Colors is
   use Guikit.Draw;
   use Ada.Strings.Unbounded;

   function Resolve (Value : Unbounded_String; Theme : Theme_Kind;
                     Default : Render_Color; Paper : Boolean := False) return Render_Color is
      S : constant String := To_String (Value);
      Candidate : Render_Color := Default;
      function Hex (I : Natural) return Float is
         A : constant Positive := 2 + I * (if S'Length = 4 then 1 else 2);
         B : constant Positive := A + Boolean'Pos (S'Length = 7);
      begin
         return Float (Natural'Value ("16#" & S (A) & S (B) & "#")) / 255.0;
      end Hex;
      function Light (C : Palette_Color) return Float is (0.213 * C.R + 0.715 * C.G + 0.072 * C.B);
   begin
      if Theme = Theme_High_Contrast or else S in "" | "transparent" | "currentcolor" then
         return Default;
      elsif S in "red" | "maroon" then
         Candidate := Accent_Red_Color;
      elsif S in "blue" | "navy" | "aqua" then
         Candidate := Accent_Blue_Color;
      elsif S in "green" | "lime" | "teal" then
         Candidate := Accent_Green_Color;
      elsif S in "purple" | "fuchsia" then
         Candidate := Accent_Purple_Color;
      elsif S = "orange" then
         Candidate := Accent_Orange_Color;
      elsif S in "yellow" | "gold" then
         Candidate := Accent_Yellow_Color;
      elsif S in "gray" | "grey" | "silver" then
         Candidate := Accent_Gray_Color;
      elsif S'Length in 4 | 7 and then S (1) = '#'
        and then (for all C of S (2 .. S'Last) => Ada.Characters.Handling.Is_Hexadecimal_Digit (C))
      then
         declare
            R : constant Float := Hex (0);
            G : constant Float := Hex (1);
            B : constant Float := Hex (2);
            Best : Float := 4.0;
         begin
            for Role in Accent_Red_Color .. Accent_Gray_Color loop
               declare
                  Color : constant Palette_Color := Color_For (Role, Theme);
                  Distance : constant Float := (R - Color.R) ** 2 + (G - Color.G) ** 2 + (B - Color.B) ** 2;
               begin
                  if Distance < Best then
                     Best := Distance;
                     Candidate := Role;
                  end if;
               end;
            end loop;
         end;
      else
         return Default;
      end if;
      if Paper then
         return (case Candidate is
                    when Accent_Red_Color | Accent_Orange_Color => Diff_Removed_Color,
                    when Accent_Green_Color => Diff_Added_Color,
                    when others => Alternate_Row_Color);
      end if;
      return (if abs (Light (Color_For (Candidate, Theme)) - Light (Color_For (Main_Color, Theme))) >= 0.35
              then Candidate else Default);
   end Resolve;
end Books.Colors;
