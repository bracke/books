with Ada.Characters.Handling;
package body Books.Colors is
   use Guikit.Draw;
   use Ada.Strings.Unbounded;

   subtype Name_Text is String (1 .. 20);
   function N (S : String) return Name_Text is (S & [1 .. 20 - S'Length => ' ']);
   type Named is record
      Name : Name_Text;
      RGB : Natural;
   end record;
   --  CSS's named colors.
   Names : constant array (Positive range <>) of Named :=
     [(N ("aliceblue"), 16#f0f8ff#), (N ("antiquewhite"), 16#faebd7#), (N ("aqua"), 16#00ffff#),
      (N ("aquamarine"), 16#7fffd4#), (N ("azure"), 16#f0ffff#), (N ("beige"), 16#f5f5dc#),
      (N ("bisque"), 16#ffe4c4#), (N ("black"), 16#000000#), (N ("blanchedalmond"), 16#ffebcd#),
      (N ("blue"), 16#0000ff#), (N ("blueviolet"), 16#8a2be2#), (N ("brown"), 16#a52a2a#),
      (N ("burlywood"), 16#deb887#), (N ("cadetblue"), 16#5f9ea0#), (N ("chartreuse"), 16#7fff00#),
      (N ("chocolate"), 16#d2691e#), (N ("coral"), 16#ff7f50#), (N ("cornflowerblue"), 16#6495ed#),
      (N ("cornsilk"), 16#fff8dc#), (N ("crimson"), 16#dc143c#), (N ("cyan"), 16#00ffff#),
      (N ("darkblue"), 16#00008b#), (N ("darkcyan"), 16#008b8b#), (N ("darkgoldenrod"), 16#b8860b#),
      (N ("darkgray"), 16#a9a9a9#), (N ("darkgreen"), 16#006400#), (N ("darkgrey"), 16#a9a9a9#),
      (N ("darkkhaki"), 16#bdb76b#), (N ("darkmagenta"), 16#8b008b#), (N ("darkolivegreen"), 16#556b2f#),
      (N ("darkorange"), 16#ff8c00#), (N ("darkorchid"), 16#9932cc#), (N ("darkred"), 16#8b0000#),
      (N ("darksalmon"), 16#e9967a#), (N ("darkseagreen"), 16#8fbc8f#), (N ("darkslateblue"), 16#483d8b#),
      (N ("darkslategray"), 16#2f4f4f#), (N ("darkslategrey"), 16#2f4f4f#), (N ("darkturquoise"), 16#00ced1#),
      (N ("darkviolet"), 16#9400d3#), (N ("deeppink"), 16#ff1493#), (N ("deepskyblue"), 16#00bfff#),
      (N ("dimgray"), 16#696969#), (N ("dimgrey"), 16#696969#), (N ("dodgerblue"), 16#1e90ff#),
      (N ("firebrick"), 16#b22222#), (N ("floralwhite"), 16#fffaf0#), (N ("forestgreen"), 16#228b22#),
      (N ("fuchsia"), 16#ff00ff#), (N ("gainsboro"), 16#dcdcdc#), (N ("ghostwhite"), 16#f8f8ff#),
      (N ("gold"), 16#ffd700#), (N ("goldenrod"), 16#daa520#), (N ("gray"), 16#808080#), (N ("green"), 16#008000#),
      (N ("greenyellow"), 16#adff2f#), (N ("grey"), 16#808080#), (N ("honeydew"), 16#f0fff0#),
      (N ("hotpink"), 16#ff69b4#), (N ("indianred"), 16#cd5c5c#), (N ("indigo"), 16#4b0082#),
      (N ("ivory"), 16#fffff0#), (N ("khaki"), 16#f0e68c#), (N ("lavender"), 16#e6e6fa#),
      (N ("lavenderblush"), 16#fff0f5#), (N ("lawngreen"), 16#7cfc00#), (N ("lemonchiffon"), 16#fffacd#),
      (N ("lightblue"), 16#add8e6#), (N ("lightcoral"), 16#f08080#), (N ("lightcyan"), 16#e0ffff#),
      (N ("lightgoldenrodyellow"), 16#fafad2#), (N ("lightgray"), 16#d3d3d3#), (N ("lightgreen"), 16#90ee90#),
      (N ("lightgrey"), 16#d3d3d3#), (N ("lightpink"), 16#ffb6c1#), (N ("lightsalmon"), 16#ffa07a#),
      (N ("lightseagreen"), 16#20b2aa#), (N ("lightskyblue"), 16#87cefa#), (N ("lightslategray"), 16#778899#),
      (N ("lightslategrey"), 16#778899#), (N ("lightsteelblue"), 16#b0c4de#), (N ("lightyellow"), 16#ffffe0#),
      (N ("lime"), 16#00ff00#), (N ("limegreen"), 16#32cd32#), (N ("linen"), 16#faf0e6#),
      (N ("magenta"), 16#ff00ff#), (N ("maroon"), 16#800000#), (N ("mediumaquamarine"), 16#66cdaa#),
      (N ("mediumblue"), 16#0000cd#), (N ("mediumorchid"), 16#ba55d3#), (N ("mediumpurple"), 16#9370db#),
      (N ("mediumseagreen"), 16#3cb371#), (N ("mediumslateblue"), 16#7b68ee#),
      (N ("mediumspringgreen"), 16#00fa9a#), (N ("mediumturquoise"), 16#48d1cc#),
      (N ("mediumvioletred"), 16#c71585#), (N ("midnightblue"), 16#191970#), (N ("mintcream"), 16#f5fffa#),
      (N ("mistyrose"), 16#ffe4e1#), (N ("moccasin"), 16#ffe4b5#), (N ("navajowhite"), 16#ffdead#),
      (N ("navy"), 16#000080#), (N ("oldlace"), 16#fdf5e6#), (N ("olive"), 16#808000#),
      (N ("olivedrab"), 16#6b8e23#), (N ("orange"), 16#ffa500#), (N ("orangered"), 16#ff4500#),
      (N ("orchid"), 16#da70d6#), (N ("palegoldenrod"), 16#eee8aa#), (N ("palegreen"), 16#98fb98#),
      (N ("paleturquoise"), 16#afeeee#), (N ("palevioletred"), 16#db7093#), (N ("papayawhip"), 16#ffefd5#),
      (N ("peachpuff"), 16#ffdab9#), (N ("peru"), 16#cd853f#), (N ("pink"), 16#ffc0cb#), (N ("plum"), 16#dda0dd#),
      (N ("powderblue"), 16#b0e0e6#), (N ("purple"), 16#800080#), (N ("rebeccapurple"), 16#663399#),
      (N ("red"), 16#ff0000#), (N ("rosybrown"), 16#bc8f8f#), (N ("royalblue"), 16#4169e1#),
      (N ("saddlebrown"), 16#8b4513#), (N ("salmon"), 16#fa8072#), (N ("sandybrown"), 16#f4a460#),
      (N ("seagreen"), 16#2e8b57#), (N ("seashell"), 16#fff5ee#), (N ("sienna"), 16#a0522d#),
      (N ("silver"), 16#c0c0c0#), (N ("skyblue"), 16#87ceeb#), (N ("slateblue"), 16#6a5acd#),
      (N ("slategray"), 16#708090#), (N ("slategrey"), 16#708090#), (N ("snow"), 16#fffafa#),
      (N ("springgreen"), 16#00ff7f#), (N ("steelblue"), 16#4682b4#), (N ("tan"), 16#d2b48c#),
      (N ("teal"), 16#008080#), (N ("thistle"), 16#d8bfd8#), (N ("tomato"), 16#ff6347#),
      (N ("turquoise"), 16#40e0d0#), (N ("violet"), 16#ee82ee#), (N ("wheat"), 16#f5deb3#),
      (N ("white"), 16#ffffff#), (N ("whitesmoke"), 16#f5f5f5#), (N ("yellow"), 16#ffff00#),
      (N ("yellowgreen"), 16#9acd32#)];

   --  A CSS color as red, green and blue in 0 .. 1 and its alpha: hex of 3,
   --  4, 6 or 8 digits, rgb(), rgba(), hsl(), hsla() and the named colors.
   procedure Parse (S : String; R, G, B, Alpha : out Float; Valid : out Boolean) is
      function Hex (T : String) return Float is (Float (Natural'Value ("16#" & T & "#")) / 255.0);
      function Number (T : String; Percent_Of : Float) return Float is
      begin
         if T'Length > 1 and then T (T'Last) = '%' then
            return Float'Value (T (T'First .. T'Last - 1)) * Percent_Of / 100.0;
         end if;
         return Float'Value (T);
      end Number;
      function Clamp (V : Float) return Float is (Float'Max (0.0, Float'Min (1.0, V)));
      --  The arguments of a function, by commas, spaces and a slash.
      type Argument_List is array (1 .. 4) of Unbounded_String;
      Arguments : Argument_List;
      Count : Natural := 0;
      procedure Split (Inner : String) is
         Current : Unbounded_String;
         procedure Close is
         begin
            if Length (Current) > 0 then
               if Count = 4 then
                  raise Constraint_Error;
               end if;
               Count := Count + 1;
               Arguments (Count) := Current;
               Current := Null_Unbounded_String;
            end if;
         end Close;
      begin
         for C of Inner loop
            if C in ' ' | ',' | '/' | ASCII.HT then
               Close;
            else
               Append (Current, C);
            end if;
         end loop;
         Close;
      end Split;
      function Arg (I : Positive) return String is (To_String (Arguments (I)));
   begin
      Valid := False;
      R := 0.0;
      G := 0.0;
      B := 0.0;
      Alpha := 1.0;
      if S'Length in 4 | 5 | 7 | 9 and then S (S'First) = '#'
        and then (for all C of S (S'First + 1 .. S'Last) => Ada.Characters.Handling.Is_Hexadecimal_Digit (C))
      then
         if S'Length in 4 | 5 then
            R := Hex ([1 .. 2 => S (S'First + 1)]);
            G := Hex ([1 .. 2 => S (S'First + 2)]);
            B := Hex ([1 .. 2 => S (S'First + 3)]);
            Alpha := (if S'Length = 5 then Hex ([1 .. 2 => S (S'First + 4)]) else 1.0);
         else
            R := Hex (S (S'First + 1 .. S'First + 2));
            G := Hex (S (S'First + 3 .. S'First + 4));
            B := Hex (S (S'First + 5 .. S'First + 6));
            Alpha := (if S'Length = 9 then Hex (S (S'First + 7 .. S'First + 8)) else 1.0);
         end if;
         Valid := True;
      elsif S'Length > 5 and then S (S'Last) = ')' and then
        (S (S'First .. S'First + 3) in "rgb(" | "hsl("
         or else (S'Length > 6 and then S (S'First .. S'First + 4) in "rgba(" | "hsla("))
      then
         declare
            Open : constant Positive := (if S (S'First + 3) = '(' then S'First + 3 else S'First + 4);
         begin
            Split (S (Open + 1 .. S'Last - 1));
            if Count not in 3 .. 4 then
               return;
            end if;
            Alpha := (if Count = 4 then Clamp (Number (Arg (4), 1.0)) else 1.0);
            if S (S'First) = 'r' then
               R := Clamp (Number (Arg (1), 255.0) / 255.0);
               G := Clamp (Number (Arg (2), 255.0) / 255.0);
               B := Clamp (Number (Arg (3), 255.0) / 255.0);
            else
               declare
                  H_Text : constant String := Arg (1);
                  Hue : constant Float :=
                    (if H_Text'Length > 3 and then H_Text (H_Text'Last - 2 .. H_Text'Last) = "deg"
                     then Float'Value (H_Text (H_Text'First .. H_Text'Last - 3))
                     elsif H_Text'Length > 4 and then H_Text (H_Text'Last - 3 .. H_Text'Last) = "turn"
                     then Float'Value (H_Text (H_Text'First .. H_Text'Last - 4)) * 360.0
                     else Float'Value (H_Text));
                  Sat : constant Float := Clamp (Number (Arg (2), 1.0));
                  Lum : constant Float := Clamp (Number (Arg (3), 1.0));
                  --  CSS Color 4's hsl-to-rgb.
                  function F (K0 : Float) return Float is
                     H : constant Float := Hue - 360.0 * Float'Floor (Hue / 360.0);
                     K : constant Float := (K0 + H / 30.0) - 12.0 * Float'Floor ((K0 + H / 30.0) / 12.0);
                     A : constant Float := Sat * Float'Min (Lum, 1.0 - Lum);
                  begin
                     return Lum - A * Float'Max (-1.0, Float'Min (Float'Min (K - 3.0, 9.0 - K), 1.0));
                  end F;
               begin
                  R := F (0.0);
                  G := F (8.0);
                  B := F (4.0);
               end;
            end if;
            Valid := True;
         end;
      elsif S'Length <= 20 then
         for Item of Names loop
            if Item.Name = N (S) then
               R := Float (Item.RGB / 65_536) / 255.0;
               G := Float (Item.RGB / 256 mod 256) / 255.0;
               B := Float (Item.RGB mod 256) / 255.0;
               Valid := True;
               return;
            end if;
         end loop;
      end if;
   exception
      when Constraint_Error =>
         Valid := False;
   end Parse;

   function Resolve (Value : Unbounded_String; Theme : Theme_Kind;
                     Default : Render_Color; Paper : Boolean := False) return Render_Color is
      S : constant String := To_String (Value);
      Candidate : Render_Color := Default;
      function Light (C : Palette_Color) return Float is (0.213 * C.R + 0.715 * C.G + 0.072 * C.B);
      R, G, B, Alpha : Float;
      Valid : Boolean;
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
      else
         Parse (S, R, G, B, Alpha, Valid);
         --  Unknown, or too transparent to show: the default.
         if not Valid or else Alpha < 0.25 then
            return Default;
         end if;
         declare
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
