with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

with Ada.Strings.Fixed;
with Ada.Wide_Wide_Characters.Handling;
with Guikit.Utf8;

package body Books.Styles is
   function Caption (C : Computed; Value : Integer) return String is
      function Number return String is (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left) & ".");
      --  Bijective base Letters'Length: a .. z, aa .. az, and so on.
      function Letters (First : Natural; Count : Positive; Skip : Natural := 0) return String is
         Result : Ada.Strings.Unbounded.Unbounded_String;
         N : Natural := Value;
      begin
         while N > 0 loop
            declare
               Digit : constant Natural := (N - 1) mod Count;
            begin
               Result := Guikit.Utf8.Encode
                 (First + Digit + (if Skip /= 0 and then First + Digit >= Skip then 1 else 0)) & Result;
               N := (N - 1) / Count;
            end;
         end loop;
         return Ada.Strings.Unbounded.To_String (Result) & ".";
      end Letters;
      function Roman (Upper : Boolean) return String is
         type Pair is record
            Worth : Positive;
            Text : String (1 .. 2);
         end record;
         Table : constant array (1 .. 13) of Pair :=
           [(1000, "m "), (900, "cm"), (500, "d "), (400, "cd"), (100, "c "), (90, "xc"), (50, "l "), (40, "xl"),
            (10, "x "), (9, "ix"), (5, "v "), (4, "iv"), (1, "i ")];
         Result : Ada.Strings.Unbounded.Unbounded_String;
         N : Natural := Value;
      begin
         for P of Table loop
            while N >= P.Worth loop
               Ada.Strings.Unbounded.Append (Result, Ada.Strings.Fixed.Trim (P.Text, Ada.Strings.Right));
               N := N - P.Worth;
            end loop;
         end loop;
         declare
            Text : String := Ada.Strings.Unbounded.To_String (Result);
         begin
            if Upper then
               for Ch of Text loop
                  Ch := Character'Val (Character'Pos (Ch) - 32);
               end loop;
            end if;
            return Text & ".";
         end;
      end Roman;
   begin
      case C.Marker is
         when None => return "";
         when Custom => return Ada.Strings.Unbounded.To_String (C.Marker_Text);
         when Unspecified | Disc => return Guikit.Utf8.Encode (16#2022#);
         when Circle => return Guikit.Utf8.Encode (16#25E6#);
         when Square => return Guikit.Utf8.Encode (16#25AA#);
         when Decimal => return Number;
         when Decimal_Leading_Zero =>
            return (if Value in 0 .. 9 then "0" & Number else Number);
         when Lower_Roman | Upper_Roman =>
            return (if Value in 1 .. 3_999 then Roman (C.Marker = Upper_Roman) else Number);
         when Lower_Alpha => return (if Value > 0 then Letters (Character'Pos ('a'), 26) else Number);
         when Upper_Alpha => return (if Value > 0 then Letters (Character'Pos ('A'), 26) else Number);
         --  Alpha to omega, without the final sigma.
         when Lower_Greek => return (if Value > 0 then Letters (16#3B1#, 24, 16#3C2#) else Number);
      end case;
   end Caption;

   procedure Shown (C : Computed; Point : Natural; Word_Start : Boolean; Drawn : out Natural; Scale : out Float) is
      package W renames Ada.Wide_Wide_Characters.Handling;
      Item : constant Wide_Wide_Character :=
        (if Point <= 16#10FFFF# then Wide_Wide_Character'Val (Point) else ' ');
      Upper : constant Natural := Wide_Wide_Character'Pos (W.To_Upper (Item));
      Lower : constant Natural := Wide_Wide_Character'Pos (W.To_Lower (Item));
   begin
      Scale := 1.0;
      Drawn := Point;
      if Point > 16#10FFFF# or else Point < 65 then
         return;
      end if;
      case C.Transform is
         when Uppercase => Drawn := Upper;
         when Lowercase => Drawn := Lower;
         when Capitalize =>
            if Word_Start then
               Drawn := Upper;
            end if;
         when No_Transform => null;
      end case;
      --  A small capital is a lowercase letter, or with all-small-caps any
      --  letter with a case, drawn as its capital at a smaller size.
      if C.Caps /= Normal_Caps and then Upper /= Lower then
         if Drawn = Lower or else C.Caps = All_Small_Caps then
            Drawn := Upper;
            Scale := Small_Capital;
         end if;
      end if;
   end Shown;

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
      Result.Avoid_Before := False;
      Result.Avoid_After := False;
      Result.Avoid_Split := False;
      Result.Background := Null_Unbounded_String;
      Result.Width := 0.0;
      Result.Height := 0.0;
      Result.Border := (others => 0.0);
      Result.Line_Width := (others => 3.0);
      Result.Lines := [others => False];
      Result.Kinds := [others => Solid];
      Result.Inks := [others => Null_Unbounded_String];
      Result.Display := Inline_Box;
      Result.Count_Reset := No_Count;
      Result.Count_Increment := No_Count;
      Result.Count_Set := No_Count;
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
         Result.Avoid_After := True;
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
