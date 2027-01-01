with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

with Ada.Strings.Fixed;
with Ada.Wide_Wide_Characters.Handling;
with Guikit.Utf8;

package body Books.Styles is
   overriding function "=" (Left, Right : Narration_State) return Boolean is
      pragma Unreferenced (Left, Right);
   begin
      return True;
   end "=";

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

   --  Unicode 15's full case mappings longer than one codepoint
   --  (SpecialCasing's unconditional ones), padded with zeros.
   type Expansion is record
      From : Natural;
      To : Drawn_Points;
   end record;
   type Expansions is array (Positive range <>) of Expansion;
   Upper_Full : constant Expansions :=
     [(16#00DF#, [16#0053#, 16#0053#, 16#0000#]), (16#0149#, [16#02BC#, 16#004E#, 16#0000#]),
      (16#01F0#, [16#004A#, 16#030C#, 16#0000#]), (16#0390#, [16#0399#, 16#0308#, 16#0301#]),
      (16#03B0#, [16#03A5#, 16#0308#, 16#0301#]), (16#0587#, [16#0535#, 16#0552#, 16#0000#]),
      (16#1E96#, [16#0048#, 16#0331#, 16#0000#]), (16#1E97#, [16#0054#, 16#0308#, 16#0000#]),
      (16#1E98#, [16#0057#, 16#030A#, 16#0000#]), (16#1E99#, [16#0059#, 16#030A#, 16#0000#]),
      (16#1E9A#, [16#0041#, 16#02BE#, 16#0000#]), (16#1F50#, [16#03A5#, 16#0313#, 16#0000#]),
      (16#1F52#, [16#03A5#, 16#0313#, 16#0300#]), (16#1F54#, [16#03A5#, 16#0313#, 16#0301#]),
      (16#1F56#, [16#03A5#, 16#0313#, 16#0342#]), (16#1F80#, [16#1F08#, 16#0399#, 16#0000#]),
      (16#1F81#, [16#1F09#, 16#0399#, 16#0000#]), (16#1F82#, [16#1F0A#, 16#0399#, 16#0000#]),
      (16#1F83#, [16#1F0B#, 16#0399#, 16#0000#]), (16#1F84#, [16#1F0C#, 16#0399#, 16#0000#]),
      (16#1F85#, [16#1F0D#, 16#0399#, 16#0000#]), (16#1F86#, [16#1F0E#, 16#0399#, 16#0000#]),
      (16#1F87#, [16#1F0F#, 16#0399#, 16#0000#]), (16#1F88#, [16#1F08#, 16#0399#, 16#0000#]),
      (16#1F89#, [16#1F09#, 16#0399#, 16#0000#]), (16#1F8A#, [16#1F0A#, 16#0399#, 16#0000#]),
      (16#1F8B#, [16#1F0B#, 16#0399#, 16#0000#]), (16#1F8C#, [16#1F0C#, 16#0399#, 16#0000#]),
      (16#1F8D#, [16#1F0D#, 16#0399#, 16#0000#]), (16#1F8E#, [16#1F0E#, 16#0399#, 16#0000#]),
      (16#1F8F#, [16#1F0F#, 16#0399#, 16#0000#]), (16#1F90#, [16#1F28#, 16#0399#, 16#0000#]),
      (16#1F91#, [16#1F29#, 16#0399#, 16#0000#]), (16#1F92#, [16#1F2A#, 16#0399#, 16#0000#]),
      (16#1F93#, [16#1F2B#, 16#0399#, 16#0000#]), (16#1F94#, [16#1F2C#, 16#0399#, 16#0000#]),
      (16#1F95#, [16#1F2D#, 16#0399#, 16#0000#]), (16#1F96#, [16#1F2E#, 16#0399#, 16#0000#]),
      (16#1F97#, [16#1F2F#, 16#0399#, 16#0000#]), (16#1F98#, [16#1F28#, 16#0399#, 16#0000#]),
      (16#1F99#, [16#1F29#, 16#0399#, 16#0000#]), (16#1F9A#, [16#1F2A#, 16#0399#, 16#0000#]),
      (16#1F9B#, [16#1F2B#, 16#0399#, 16#0000#]), (16#1F9C#, [16#1F2C#, 16#0399#, 16#0000#]),
      (16#1F9D#, [16#1F2D#, 16#0399#, 16#0000#]), (16#1F9E#, [16#1F2E#, 16#0399#, 16#0000#]),
      (16#1F9F#, [16#1F2F#, 16#0399#, 16#0000#]), (16#1FA0#, [16#1F68#, 16#0399#, 16#0000#]),
      (16#1FA1#, [16#1F69#, 16#0399#, 16#0000#]), (16#1FA2#, [16#1F6A#, 16#0399#, 16#0000#]),
      (16#1FA3#, [16#1F6B#, 16#0399#, 16#0000#]), (16#1FA4#, [16#1F6C#, 16#0399#, 16#0000#]),
      (16#1FA5#, [16#1F6D#, 16#0399#, 16#0000#]), (16#1FA6#, [16#1F6E#, 16#0399#, 16#0000#]),
      (16#1FA7#, [16#1F6F#, 16#0399#, 16#0000#]), (16#1FA8#, [16#1F68#, 16#0399#, 16#0000#]),
      (16#1FA9#, [16#1F69#, 16#0399#, 16#0000#]), (16#1FAA#, [16#1F6A#, 16#0399#, 16#0000#]),
      (16#1FAB#, [16#1F6B#, 16#0399#, 16#0000#]), (16#1FAC#, [16#1F6C#, 16#0399#, 16#0000#]),
      (16#1FAD#, [16#1F6D#, 16#0399#, 16#0000#]), (16#1FAE#, [16#1F6E#, 16#0399#, 16#0000#]),
      (16#1FAF#, [16#1F6F#, 16#0399#, 16#0000#]), (16#1FB2#, [16#1FBA#, 16#0399#, 16#0000#]),
      (16#1FB3#, [16#0391#, 16#0399#, 16#0000#]), (16#1FB4#, [16#0386#, 16#0399#, 16#0000#]),
      (16#1FB6#, [16#0391#, 16#0342#, 16#0000#]), (16#1FB7#, [16#0391#, 16#0342#, 16#0399#]),
      (16#1FBC#, [16#0391#, 16#0399#, 16#0000#]), (16#1FC2#, [16#1FCA#, 16#0399#, 16#0000#]),
      (16#1FC3#, [16#0397#, 16#0399#, 16#0000#]), (16#1FC4#, [16#0389#, 16#0399#, 16#0000#]),
      (16#1FC6#, [16#0397#, 16#0342#, 16#0000#]), (16#1FC7#, [16#0397#, 16#0342#, 16#0399#]),
      (16#1FCC#, [16#0397#, 16#0399#, 16#0000#]), (16#1FD2#, [16#0399#, 16#0308#, 16#0300#]),
      (16#1FD3#, [16#0399#, 16#0308#, 16#0301#]), (16#1FD6#, [16#0399#, 16#0342#, 16#0000#]),
      (16#1FD7#, [16#0399#, 16#0308#, 16#0342#]), (16#1FE2#, [16#03A5#, 16#0308#, 16#0300#]),
      (16#1FE3#, [16#03A5#, 16#0308#, 16#0301#]), (16#1FE4#, [16#03A1#, 16#0313#, 16#0000#]),
      (16#1FE6#, [16#03A5#, 16#0342#, 16#0000#]), (16#1FE7#, [16#03A5#, 16#0308#, 16#0342#]),
      (16#1FF2#, [16#1FFA#, 16#0399#, 16#0000#]), (16#1FF3#, [16#03A9#, 16#0399#, 16#0000#]),
      (16#1FF4#, [16#038F#, 16#0399#, 16#0000#]), (16#1FF6#, [16#03A9#, 16#0342#, 16#0000#]),
      (16#1FF7#, [16#03A9#, 16#0342#, 16#0399#]), (16#1FFC#, [16#03A9#, 16#0399#, 16#0000#]),
      (16#FB00#, [16#0046#, 16#0046#, 16#0000#]), (16#FB01#, [16#0046#, 16#0049#, 16#0000#]),
      (16#FB02#, [16#0046#, 16#004C#, 16#0000#]), (16#FB03#, [16#0046#, 16#0046#, 16#0049#]),
      (16#FB04#, [16#0046#, 16#0046#, 16#004C#]), (16#FB05#, [16#0053#, 16#0054#, 16#0000#]),
      (16#FB06#, [16#0053#, 16#0054#, 16#0000#]), (16#FB13#, [16#0544#, 16#0546#, 16#0000#]),
      (16#FB14#, [16#0544#, 16#0535#, 16#0000#]), (16#FB15#, [16#0544#, 16#053B#, 16#0000#]),
      (16#FB16#, [16#054E#, 16#0546#, 16#0000#]), (16#FB17#, [16#0544#, 16#053D#, 16#0000#])];
   Title_Full : constant Expansions :=
     [(16#00DF#, [16#0053#, 16#0073#, 16#0000#]), (16#0149#, [16#02BC#, 16#004E#, 16#0000#]),
      (16#01F0#, [16#004A#, 16#030C#, 16#0000#]), (16#0390#, [16#0399#, 16#0308#, 16#0301#]),
      (16#03B0#, [16#03A5#, 16#0308#, 16#0301#]), (16#0587#, [16#0535#, 16#0582#, 16#0000#]),
      (16#1E96#, [16#0048#, 16#0331#, 16#0000#]), (16#1E97#, [16#0054#, 16#0308#, 16#0000#]),
      (16#1E98#, [16#0057#, 16#030A#, 16#0000#]), (16#1E99#, [16#0059#, 16#030A#, 16#0000#]),
      (16#1E9A#, [16#0041#, 16#02BE#, 16#0000#]), (16#1F50#, [16#03A5#, 16#0313#, 16#0000#]),
      (16#1F52#, [16#03A5#, 16#0313#, 16#0300#]), (16#1F54#, [16#03A5#, 16#0313#, 16#0301#]),
      (16#1F56#, [16#03A5#, 16#0313#, 16#0342#]), (16#1FB2#, [16#1FBA#, 16#0345#, 16#0000#]),
      (16#1FB4#, [16#0386#, 16#0345#, 16#0000#]), (16#1FB6#, [16#0391#, 16#0342#, 16#0000#]),
      (16#1FB7#, [16#0391#, 16#0342#, 16#0345#]), (16#1FC2#, [16#1FCA#, 16#0345#, 16#0000#]),
      (16#1FC4#, [16#0389#, 16#0345#, 16#0000#]), (16#1FC6#, [16#0397#, 16#0342#, 16#0000#]),
      (16#1FC7#, [16#0397#, 16#0342#, 16#0345#]), (16#1FD2#, [16#0399#, 16#0308#, 16#0300#]),
      (16#1FD3#, [16#0399#, 16#0308#, 16#0301#]), (16#1FD6#, [16#0399#, 16#0342#, 16#0000#]),
      (16#1FD7#, [16#0399#, 16#0308#, 16#0342#]), (16#1FE2#, [16#03A5#, 16#0308#, 16#0300#]),
      (16#1FE3#, [16#03A5#, 16#0308#, 16#0301#]), (16#1FE4#, [16#03A1#, 16#0313#, 16#0000#]),
      (16#1FE6#, [16#03A5#, 16#0342#, 16#0000#]), (16#1FE7#, [16#03A5#, 16#0308#, 16#0342#]),
      (16#1FF2#, [16#1FFA#, 16#0345#, 16#0000#]), (16#1FF4#, [16#038F#, 16#0345#, 16#0000#]),
      (16#1FF6#, [16#03A9#, 16#0342#, 16#0000#]), (16#1FF7#, [16#03A9#, 16#0342#, 16#0345#]),
      (16#FB00#, [16#0046#, 16#0066#, 16#0000#]), (16#FB01#, [16#0046#, 16#0069#, 16#0000#]),
      (16#FB02#, [16#0046#, 16#006C#, 16#0000#]), (16#FB03#, [16#0046#, 16#0066#, 16#0069#]),
      (16#FB04#, [16#0046#, 16#0066#, 16#006C#]), (16#FB05#, [16#0053#, 16#0074#, 16#0000#]),
      (16#FB06#, [16#0053#, 16#0074#, 16#0000#]), (16#FB13#, [16#0544#, 16#0576#, 16#0000#]),
      (16#FB14#, [16#0544#, 16#0565#, 16#0000#]), (16#FB15#, [16#0544#, 16#056B#, 16#0000#]),
      (16#FB16#, [16#054E#, 16#0576#, 16#0000#]), (16#FB17#, [16#0544#, 16#056D#, 16#0000#])];
   Lower_Full : constant Expansions :=
     [(16#0130#, [16#0069#, 16#0307#, 16#0000#])];

   procedure Shown (C : Computed; Point : Natural; Word_Start : Boolean; Drawn : out Drawn_Points;
                    Count : out Positive; Scale : out Float) is
      package W renames Ada.Wide_Wide_Characters.Handling;
      Item : constant Wide_Wide_Character :=
        (if Point <= 16#10FFFF# then Wide_Wide_Character'Val (Point) else ' ');
      Upper : constant Natural := Wide_Wide_Character'Pos (W.To_Upper (Item));
      Lower : constant Natural := Wide_Wide_Character'Pos (W.To_Lower (Item));
      --  Point mapped through Table, or to One.
      procedure Map (Table : Expansions; One : Natural) is
      begin
         for E of Table loop
            if E.From = Point then
               Drawn := E.To;
               Count := (if E.To (3) /= 0 then 3 else 2);
               return;
            end if;
         end loop;
         Drawn := [One, 0, 0];
         Count := 1;
      end Map;
      Small : constant Boolean := C.Caps /= Normal_Caps;
   begin
      Scale := 1.0;
      Drawn := [Point, 0, 0];
      Count := 1;
      if Point > 16#10FFFF# or else Point < 65 then
         return;
      end if;
      case C.Transform is
         when Uppercase => Map (Upper_Full, Upper);
         when Lowercase => Map (Lower_Full, Lower);
         when Capitalize =>
            if Word_Start then
               Map (Title_Full, Upper);
            end if;
         when No_Transform => null;
      end case;
      --  A small capital is a lowercase letter, or with all-small-caps any
      --  letter with a case, drawn as its capital (fully mapped) at a
      --  smaller size.
      if Small and then Count = 1 and then (Upper /= Lower or else (for some E of Upper_Full => E.From = Point))
        and then (Drawn (1) = Lower or else C.Caps = All_Small_Caps)
      then
         Map (Upper_Full, Upper);
         Scale := Small_Capital;
      end if;
   end Shown;

   function Counter_Text (Kind : Marker_Kind; Value : Integer) return String is
      Style : Computed;
   begin
      Style.Marker := (if Kind in Unspecified | Custom then Decimal else Kind);
      declare
         Text : constant String := Caption (Style, Value);
      begin
         return (if Style.Marker in Decimal .. Lower_Greek and then Text'Length > 0 and then Text (Text'Last) = '.'
                 then Text (Text'First .. Text'Last - 1) else Text);
      end;
   end Counter_Text;

   --  Where each logical edge of a vertical element comes from.
   function From (Mode : Writing_Mode; S : Side) return Side is
     (case S is
         when Top => (if Mode = Vertical_LR then Left else Right),
         when Bottom => (if Mode = Vertical_LR then Right else Left),
         when Left => Top,
         when Right => Bottom);

   function Get (E : Edges; S : Side) return Pixels is
     (case S is when Top => E.Top, when Right => E.Right, when Bottom => E.Bottom, when Left => E.Left);

   procedure Make_Logical (C : in out Computed) is
      Old : constant Computed := C;
      function Turn (E : Edges) return Edges is
        (Get (E, From (C.Writing, Top)), Get (E, From (C.Writing, Right)), Get (E, From (C.Writing, Bottom)),
         Get (E, From (C.Writing, Left)));
   begin
      if C.Writing = Horizontal_TB then
         return;
      end if;
      C.Margin := Turn (Old.Margin);
      C.Padding := Turn (Old.Padding);
      C.Border := Turn (Old.Border);
      C.Line_Width := Turn (Old.Line_Width);
      for S in Side loop
         C.Lines (S) := Old.Lines (From (C.Writing, S));
         C.Kinds (S) := Old.Kinds (From (C.Writing, S));
         C.Inks (S) := Old.Inks (From (C.Writing, S));
      end loop;
      C.Auto_Left := False;
      C.Auto_Right := False;
      C.Width := Old.Height;
      C.Height := Old.Width;
      C.Width_Share := 0.0;
      C.Min_Width := 0.0;
      C.Max_Width := 0.0;
      C.Min_Share := 0.0;
      C.Max_Share := 0.0;
   end Make_Logical;

   function Physical (C : Computed) return Computed is
      Result : Computed := C;
      procedure Put (E : in out Edges; S : Side; Value : Pixels) is
      begin
         case S is
            when Top => E.Top := Value;
            when Right => E.Right := Value;
            when Bottom => E.Bottom := Value;
            when Left => E.Left := Value;
         end case;
      end Put;
   begin
      if C.Writing = Horizontal_TB then
         return C;
      end if;
      for S in Side loop
         Put (Result.Margin, From (C.Writing, S), Get (C.Margin, S));
         Put (Result.Padding, From (C.Writing, S), Get (C.Padding, S));
         Put (Result.Border, From (C.Writing, S), Get (C.Border, S));
         Put (Result.Line_Width, From (C.Writing, S), Get (C.Line_Width, S));
         Result.Lines (From (C.Writing, S)) := C.Lines (S);
         Result.Kinds (From (C.Writing, S)) := C.Kinds (S);
         Result.Inks (From (C.Writing, S)) := C.Inks (S);
      end loop;
      return Result;
   end Physical;

   procedure Settle_Border (C : in out Computed) is
      function Width (S : Side; W : Pixels) return Pixels is
        (if C.Lines (S) then Float'Max (0.0, Float'Min (64.0, W)) else 0.0);
   begin
      C.Border := (Top => Width (Top, C.Line_Width.Top), Right => Width (Right, C.Line_Width.Right),
                   Bottom => Width (Bottom, C.Line_Width.Bottom), Left => Width (Left, C.Line_Width.Left));
   end Settle_Border;

   procedure Override (C : in out Computed; E : XML.Element; Options : Preferences) is
      --  Families are kept in lower case (Books.CSS).
      Family : constant String := To_String (C.Family);
   begin
      if E.Is_Text then
         return;
      end if;
      if Options.Spacing /= Book_Line_Spacing then
         C.Leading := Float'Max (0.5, Float (Options.Spacing) / 100.0);
      end if;
      if Options.Paragraphs /= Book_Paragraph_Spacing and then To_String (E.Name) = "p" then
         C.Margin.Top := 0.0;
         C.Margin.Bottom := Pixels'Min (Pixels'Last, C.Size * Float (Options.Paragraphs) / 10.0);
      end if;
      if Options.Align /= Book_Alignment and then C.Align in Start | Left | Justify then
         C.Align := (if Options.Align = Justified then Justify else Start);
      end if;
      if Options.Hyphenate = Hyphenation_On and then C.Hyphens = Manual_Hyphens then
         C.Hyphens := Auto_Hyphens;
      elsif Options.Hyphenate = Hyphenation_Off and then C.Hyphens = Auto_Hyphens then
         C.Hyphens := Manual_Hyphens;
      end if;
      if Length (Options.Font.Regular) > 0
        and then Ada.Strings.Fixed.Index (Family, "monospace") = 0
      then
         C.Family := To_Unbounded_String (Reader_Family);
      end if;
   end Override;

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
      Result.Clone := False;
      Result.Combine := False;
      Result.Floating := No_Float;
      Result.Clearing := No_Clear;
      Result.Position := Static_Position;
      Result.Offset := (others => 0.0);
      Result.Placed := [others => False];
      Result.Stacked := False;
      Result.Z_Index := 0;
      Result.Columns := 0;
      Result.Column_Width := 0.0;
      Result.Column_Gap := -1.0;
      Result.Rule_On := False;
      Result.Rule_Width := 3.0;
      Result.Rule_Ink := Null_Unbounded_String;
      Result.Span_All := False;
      Result.Fill_Auto := False;
      Result.Column_Before := False;
      Result.Column_After := False;
      Result.Flow_Into := Null_Unbounded_String;
      Result.Flow_From := Null_Unbounded_String;
      Result.Region_Before := False;
      Result.Region_After := False;
      Result.Background := Null_Unbounded_String;
      Result.Width := 0.0;
      Result.Height := 0.0;
      Result.Min_Width := 0.0;
      Result.Max_Width := 0.0;
      Result.Max_Height := 0.0;
      Result.Width_Share := 0.0;
      Result.Min_Share := 0.0;
      Result.Max_Share := 0.0;
      Result.Auto_Left := False;
      Result.Auto_Right := False;
      Result.Border_Box := False;
      Result.Border := (others => 0.0);
      Result.Line_Width := (others => 3.0);
      Result.Lines := [others => False];
      Result.Kinds := [others => Solid];
      Result.Inks := [others => Null_Unbounded_String];
      Result.Display := Inline_Box;
      Result.Count_Reset := No_Count;
      Result.Count_Increment := No_Count;
      Result.Count_Set := No_Count;
      Result.Content := Null_Unbounded_String;
      Result.Marker_Color := Null_Unbounded_String;
      Result.Marker_Content := Null_Unbounded_String;
      Result.Marker_Size := 0.0;
      Result.Marker_Set := False;
      Result.Counter_Ops := [others => Null_Unbounded_String];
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
      elsif Tag in "rt" | "rtc" then
         --  A ruby annotation, set over its base at half its size: an rt
         --  in an rtc at the rtc's.
         if not Parent.Annotation then
            Result.Size := Float'Max (4.0, Parent.Size * 0.5);
         end if;
         Result.Annotation := True;
      elsif Tag = "rp" then
         --  A ruby parenthesis, for readers that show no ruby.
         Result.Display := Hidden;
      elsif Tag in "sub" | "sup" then
         Result.Baseline := Parent.Baseline + (if Tag = "sup" then -Parent.Size * 0.35 else Parent.Size * 0.2);
         Result.Size := Float'Max (4.0, Parent.Size * 0.8);
      end if;
      return Result;
   end Defaults;
   function On_First_Line (Style, Block, Line : Computed) return Computed is
      Result : Computed := Style;
   begin
      if Style.Foreground = Block.Foreground then
         Result.Foreground := Line.Foreground;
      end if;
      if Style.Size = Block.Size then
         Result.Size := Line.Size;
      end if;
      if Style.Weight = Block.Weight then
         Result.Weight := Line.Weight;
      end if;
      if Style.Italic = Block.Italic then
         Result.Italic := Line.Italic;
      end if;
      if Style.Transform = Block.Transform then
         Result.Transform := Line.Transform;
      end if;
      if Style.Caps = Block.Caps then
         Result.Caps := Line.Caps;
      end if;
      if Style.Letter_Spacing = Block.Letter_Spacing then
         Result.Letter_Spacing := Line.Letter_Spacing;
      end if;
      if Style.Word_Spacing = Block.Word_Spacing then
         Result.Word_Spacing := Line.Word_Spacing;
      end if;
      if Style.Underline = Block.Underline and then Style.Strike = Block.Strike then
         Result.Underline := Line.Underline;
         Result.Strike := Line.Strike;
      end if;
      return Result;
   end On_First_Line;

end Books.Styles;
