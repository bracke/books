with Ada.Containers;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Books.Documents;
with Books.Jobs;
with Books.Layout;
with Books.Quotes;
with Books.Styles;
with Imagelib.Encoding;

package body Books.Quote_Cards is
   use type Errors.Code;
   use type Textrender.Status_Code;

   --  The card's margin, around its text, in pixels.
   Margin : constant := 84;
   --  The text's size before Scale, and Scale: the card is laid out at twice
   --  a page's density, as a phone's screen shows it.
   Base_Size : constant := 22;
   Scale : constant := 2.0;

   type Color is record
      R, G, B : Float;
   end record;
   Paper : constant Color := (250.0, 247.0, 240.0);
   Ink : constant Color := (36.0, 33.0, 30.0);
   Muted : constant Color := (112.0, 104.0, 96.0);
   Accent : constant Color := (176.0, 140.0, 82.0);

   function Escaped (Value : String) return String is
      Result : Unbounded_String;
   begin
      for C of Value loop
         case C is
            when '&' => Append (Result, "&amp;");
            when '<' => Append (Result, "&lt;");
            when '>' => Append (Result, "&gt;");
            when '"' => Append (Result, "&quot;");
            when ASCII.NUL .. ASCII.BS | ASCII.VT .. ASCII.FF | ASCII.SO .. ASCII.US => null;
            when others => Append (Result, C);
         end case;
      end loop;
      return To_String (Result);
   end Escaped;

   function Right_To_Left (Language : String) return Boolean is
      Last : Natural := Language'Last;
   begin
      for I in Language'Range loop
         if Language (I) in '-' | '_' then
            Last := I - 1;
            exit;
         end if;
      end loop;
      declare
         P : constant String := Language (Language'First .. Last);
      begin
         return P in "ar" | "he" | "fa" | "ur" | "yi" | "ps" | "sd" | "ug" | "dv" | "ckb" | "syr";
      end;
   end Right_To_Left;

   --  Passage without white space at its ends, at most Most_Passage bytes:
   --  cut at a space where it is longer, with an ellipsis.
   function Shortened (Passage : String) return String is
      First : Positive := Passage'First;
      Last : Natural := Passage'Last;
   begin
      while First <= Last and then Passage (First) in ' ' | ASCII.LF | ASCII.CR | ASCII.HT loop
         First := First + 1;
      end loop;
      while Last >= First and then Passage (Last) in ' ' | ASCII.LF | ASCII.CR | ASCII.HT loop
         Last := Last - 1;
      end loop;
      if Last - First + 1 <= Most_Passage then
         return Passage (First .. Last);
      end if;
      Last := First + Most_Passage - 1;
      while Last > First + Most_Passage / 2 and then Passage (Last) /= ' ' loop
         Last := Last - 1;
      end loop;
      while Last > First and then Character'Pos (Passage (Last + 1)) in 128 .. 191 loop
         Last := Last - 1;
      end loop;
      return Passage (First .. Last) & Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#);
   end Shortened;

   function Markup (Passage, Author, Title, Language : String) return String is
      Text : constant String := Shortened (Passage);
      Dash : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);
      RTL : constant Boolean := Right_To_Left (Language);
      Body_Text : Unbounded_String;
      Start : Positive := Text'First;
      Paragraphs : Natural := 0;
      procedure Paragraph (Value : String) is
      begin
         if Value /= "" then
            Paragraphs := Paragraphs + 1;
            Append (Body_Text, "<p>" & Escaped (Value) & "</p>");
         end if;
      end Paragraph;
   begin
      --  Each line of the passage a paragraph, the marks around them all.
      declare
         Marked : constant String := Quotes.Opening (Language) & Text & Quotes.Closing (Language);
      begin
         Start := Marked'First;
         for I in Marked'Range loop
            if Marked (I) = ASCII.LF then
               Paragraph (Marked (Start .. I - 1));
               Start := I + 1;
            end if;
         end loop;
         Paragraph (Marked (Start .. Marked'Last));
      end;
      return "<html xmlns=""http://www.w3.org/1999/xhtml"""
        & (if Language = "" then "" else " lang=""" & Escaped (Language)
        & """ xml:lang=""" & Escaped (Language) & """") & (if RTL then " dir=""rtl""" else "") & "><head><style>"
        & "body { margin: 0; padding: 0; }"
        & " blockquote { margin: 0; padding: 0; font-size: 1.45em; line-height: 1.45; }"
        & " p { margin: 0 0 0.55em 0; text-indent: 0; text-align: " & (if RTL then "right" else "left") & "; }"
        & " p.by { margin: 1.4em 0 0 0; font-size: 0.85em; line-height: 1.3; text-align: "
        & (if RTL then "left" else "right") & "; }"
        & "</style></head><body><blockquote>" & To_String (Body_Text) & "</blockquote>"
        & (if Author = "" and then Title = "" then ""
           else "<p class=""by"">" & Dash & " " & Escaped (Author)
                & (if Author /= "" and then Title /= "" then ", " else "")
                & (if Title = "" then "" else "<cite>" & Escaped (Title) & "</cite>") & "</p>")
        & "</body></html>";
   end Markup;

   procedure Draw
     (S : in out Reader.Session; Font : in out Textrender.Renderer; Passage, Author, Title, Language : String;
      Picture : out Imagelib.Image; Status : out Errors.Code)
   is
      Stop : Jobs.Cancellation;
      Doc : Documents.Chapter;
      Flow : Layout.Flow;
      Options : Styles.Preferences := S.Options;
      Inner : constant Positive := Card_Width - 2 * Margin;
   begin
      Picture := (others => <>);
      if Shortened (Passage) = "" then
         Status := Errors.No_Selection;
         return;
      elsif S.Loading or else S.Status /= Errors.OK or else S.Pub.Spine.Is_Empty then
         Status := Errors.Read_Error;
         return;
      end if;
      Options.Width := Inner;
      Options.Height := Most_Height;
      Options.Area := 0;
      Options.Base_Size := Base_Size;
      Options.Scale := Scale;
      Options.Publisher := True;
      Options.Narration := (others => <>);
      Documents.Load (S.Book, S.Pub, S.Doc.Occurrence, Stop, Doc, Status,
                      Options, Markup => Markup (Passage, Author, Title, Language));
      if Status /= Errors.OK then
         Status := Errors.Read_Error;
         return;
      end if;
      Layout.Reflow (Doc, Font, Inner, Most_Height - 2 * Margin, Stop, Flow, Status);
      if Status /= Errors.OK or else Flow.Rows.Is_Empty then
         Status := Errors.Read_Error;
         return;
      end if;
      declare
         --  The text of the first page: the card is one page tall at most.
         Bottom : Float := 0.0;
         By_Start : constant Natural :=
           Index (Doc.Visible, Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#) & " ",
                  Going => Ada.Strings.Backward);
      begin
         for Row of Flow.Rows loop
            if Row.Page = 1 then
               Bottom := Float'Max (Bottom, Row.Y + Row.Height);
            end if;
         end loop;
         declare
            Width : constant Positive := Card_Width;
            Height : constant Positive :=
              Positive'Min (Most_Height, Natural (Float'Ceiling (Bottom)) + 2 * Margin + 24);
            --  On the heap: a tall card is tens of megabytes.
            type Canvas is array (Natural range <>) of Color;
            type Canvas_Access is access Canvas;
            procedure Free is new Ada.Unchecked_Deallocation (Canvas, Canvas_Access);
            Pixels : Canvas_Access := new Canvas'(0 .. Width * Height - 1 => Paper);

            --  Coverage blended over the pixel at X, Y in Of_Color.
            procedure Blend (X, Y : Integer; Alpha : Float; Of_Color : Color) is
            begin
               if X in 0 .. Width - 1 and then Y in 0 .. Height - 1 and then Alpha > 0.0 then
                  declare
                     P : Color renames Pixels (Y * Width + X);
                     A : constant Float := Float'Min (1.0, Alpha);
                  begin
                     P := (P.R + (Of_Color.R - P.R) * A, P.G + (Of_Color.G - P.G) * A, P.B + (Of_Color.B - P.B) * A);
                  end;
               end if;
            end Blend;

            --  Glyph M of the atlas at X, Y (its origin on the baseline), scaled by Size.
            procedure Glyph (M : Textrender.Glyph_Metric; X, Y, Size : Float; Of_Color : Color) is
               Atlas : constant access constant Textrender.Alpha_Buffer := Font.Atlas_Pixels;
               Across : constant Positive := Font.Atlas_Width;
               X0 : constant Float := X + M.Bearing_X * Size;
               Y0 : constant Float := Y - M.Bearing_Y * Size;
               function Source (GX, GY : Integer) return Float is
                 (if GX in 0 .. M.W - 1 and then GY in 0 .. M.H - 1
                    and then Atlas'First + (M.Y + GY) * Across + M.X + GX in Atlas'Range
                  then Float (Atlas (Atlas'First + (M.Y + GY) * Across + M.X + GX)) / 255.0 else 0.0);
            begin
               if M.W = 0 or else M.H = 0 then
                  return;
               end if;
               for PY in Integer (Float'Floor (Y0)) .. Integer (Float'Ceiling (Y0 + Float (M.H) * Size)) loop
                  for PX in Integer (Float'Floor (X0)) .. Integer (Float'Ceiling (X0 + Float (M.W) * Size)) loop
                     declare
                        SX : constant Float := (Float (PX) + 0.5 - X0) / Size - 0.5;
                        SY : constant Float := (Float (PY) + 0.5 - Y0) / Size - 0.5;
                        IX : constant Integer := Integer (Float'Floor (SX));
                        IY : constant Integer := Integer (Float'Floor (SY));
                        FX : constant Float := SX - Float (IX);
                        FY : constant Float := SY - Float (IY);
                        Alpha : constant Float :=
                          (Source (IX, IY) * (1.0 - FX) + Source (IX + 1, IY) * FX) * (1.0 - FY)
                          + (Source (IX, IY + 1) * (1.0 - FX) + Source (IX + 1, IY + 1) * FX) * FY;
                     begin
                        Blend (PX, PY, Alpha, Of_Color);
                     end;
                  end loop;
               end loop;
            end Glyph;
            M : Textrender.Glyph_Metric;
         begin
            --  A rule of the accent along the card's leading edge.
            for Y in Margin - 8 .. Height - Margin + 8 loop
               for X in 0 .. 5 loop
                  Blend ((if Right_To_Left (Language) then Width - Margin / 2 - X else Margin / 2 + X), Y, 1.0, Accent);
               end loop;
            end loop;
            for Row of Flow.Rows loop
               exit when Row.Page > 1;
               for I in Row.Start_Glyph .. Row.End_Glyph loop
                  declare
                     G : Layout.Glyph renames Flow.Items (I);
                     Style : Styles.Computed renames Doc.Info (G.Node).Style;
                     Size : constant Float := Style.Size * G.Scale / Float (Layout.Raster_Size);
                     X : constant Float := Float (Margin) + Row.X + G.X;
                     Y : constant Float := Float (Margin) + Row.Baseline + Style.Baseline - G.Rise;
                     Look : constant Textrender.Font_Style :=
                       (if Style.Italic then Textrender.Italic else Textrender.Regular);
                     Of_Color : constant Color :=
                       (if By_Start > 0 and then G.First >= By_Start - 1 then Muted else Ink);
                  begin
                     if G.Codepoint > 32
                       and then (if G.Glyph_Index /= 0 or else G.Font_Index /= 0
                                 then Font.Get_Glyph_By_Index (G.Glyph_Index, M, G.Font_Index, Look)
                                        = Textrender.Success
                                 else Font.Get_Glyph (G.Codepoint, M, Look) = Textrender.Success)
                     then
                        Glyph (M, X, Y, Size, Of_Color);
                        if Style.Weight >= 600 then
                           Glyph (M, X + Style.Size / 28.0, Y, Size, Of_Color);
                        end if;
                     end if;
                  end;
               end loop;
            end loop;
            Picture := (Width => Width, Height => Height, Pixels => <>);
            Picture.Pixels.Reserve_Capacity (Ada.Containers.Count_Type (Width * Height * 4));
            for P of Pixels.all loop
               Picture.Pixels.Append (Imagelib.Byte (Integer (P.R)));
               Picture.Pixels.Append (Imagelib.Byte (Integer (P.G)));
               Picture.Pixels.Append (Imagelib.Byte (Integer (P.B)));
               Picture.Pixels.Append (255);
            end loop;
            Free (Pixels);
         end;
      end;
      Status := Errors.OK;
   end Draw;

   function PNG (Picture : Imagelib.Image) return String is
      Bytes : constant Imagelib.Byte_Array := Imagelib.Encoding.To_PNG (Picture);
      Result : String (1 .. Bytes'Length);
      K : Natural := 0;
   begin
      for B of Bytes loop
         K := K + 1;
         Result (K) := Character'Val (Integer (B));
      end loop;
      return Result;
   end PNG;
end Books.Quote_Cards;
