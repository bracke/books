with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package body Books.Styles is
   procedure Settle_Border (C : in out Computed) is
      function Width (S : Side; W : Pixels) return Pixels is
        (if C.Lines (S) then Float'Max (0.0, Float'Min (64.0, W)) else 0.0);
   begin
      C.Border := (Top => Width (Top, C.Line_Width.Top), Right => Width (Right, C.Line_Width.Right),
                   Bottom => Width (Bottom, C.Line_Width.Bottom), Left => Width (Left, C.Line_Width.Left));
   end Settle_Border;

   function Defaults (E : XML.Element; Parent : Computed) return Computed is
      Tag : constant String := To_String (E.Name);
      Result : Computed := Parent;
      Dir : constant String := XML.Get (E, "dir");
   begin
      Result.Margin := (others => 0.0);
      Result.Padding := (others => 0.0);
      Result.Break_After := False;
      Result.Break_Before := False;
      Result.Avoid_Split := False;
      Result.Background := Null_Unbounded_String;
      Result.Width := 0.0;
      Result.Height := 0.0;
      Result.Border := (others => 0.0);
      Result.Line_Width := (others => 3.0);
      Result.Lines := [others => False];
      Result.Border_Ink := Null_Unbounded_String;
      Result.Display := Inline_Box;
      if Dir = "rtl" then
         Result.Flow := RTL;
      elsif Dir = "ltr" then
         Result.Flow := LTR;
      end if;
      if Tag in "body" | "html" | "p" | "div" | "aside" | "header" | "footer" | "main" | "article" | "section"
        | "nav" | "li" | "ol" | "ul" | "dl" | "dt" | "dd" | "blockquote" | "pre" | "figure" | "figcaption"
        | "table" | "tr" | "caption" | "hr" | "h1" | "h2" | "h3" | "h4" | "h5" | "h6"
      then
         Result.Display := Block_Box;
      end if;
      if Tag in "h1" | "h2" | "h3" | "h4" | "h5" | "h6" then
         Result.Weight := 700;
         Result.Size := Float'Min (256.0, Parent.Size * (2.1 - Float (Character'Pos (Tag (2)) - 48) * 0.18));
         Result.Margin.Bottom := Result.Size * 0.45;
         Result.Avoid_Split := True;
      elsif Tag in "ul" | "ol" then
         Result.Marker := (if Tag = "ol" then Decimal else Disc);
      elsif Tag in "b" | "strong" | "th" then
         Result.Weight := 700;
      elsif Tag in "em" | "i" | "cite" then
         Result.Italic := True;
      elsif Tag in "a" | "u" then
         Result.Underline := True;
      elsif Tag in "s" | "del" then
         Result.Strike := True;
      elsif Tag = "p" then
         Result.Margin.Bottom := Result.Size * 0.6;
      elsif Tag in "pre" | "code" | "samp" | "kbd" then
         Result.Family := To_Unbounded_String ("monospace");
         if Tag = "pre" then
            Result.Spaces := Preserve;
         end if;
      elsif Tag in "sub" | "sup" then
         Result.Baseline := Parent.Baseline + (if Tag = "sup" then -Parent.Size * 0.35 else Parent.Size * 0.2);
         Result.Size := Float'Max (4.0, Parent.Size * 0.8);
      end if;
      return Result;
   end Defaults;
end Books.Styles;
