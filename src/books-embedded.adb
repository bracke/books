with Books.Limits;
with Ada.Streams;
with Ada.Containers.Ordered_Sets;
with Ada.Unchecked_Deallocation;
with Guikit.Utf8;
with Textrender.Fonts;
with Textrender.Atlases;
with Textrender.Rasterizer;

package body Books.Embedded is
   package F renames Textrender.Fonts;
   package A renames Textrender.Atlases;
   package Points is new Ada.Containers.Ordered_Sets (Natural);
   use type F.Load_Result, F.Glyph_Lookup_Result;
   use Ada.Streams;
   type Bytes is access Stream_Element_Array;
   type Bitmap is access Textrender.Alpha_Buffer;
   procedure Free is new Ada.Unchecked_Deallocation (Stream_Element_Array, Bytes);
   procedure Free is new Ada.Unchecked_Deallocation (Textrender.Alpha_Buffer, Bitmap);

   procedure Add (Data, Text : String; Face : Positive; Stop : Jobs.Cancellation;
                  Output : in out Sheet; Valid : out Boolean) is
      Font : F.Font;
      Atlas : A.Atlas;
      Raw : Bytes;
      Image : Bitmap;
      Scale : Float;
      I : Integer := Text'First;
      Point, Bottom : Natural := 0;
      Pending : Glyphs.Map;
      Placed : Pairs.Map;
      Seen : Points.Set;
      procedure Release is
      begin
         Free (Raw);
         Free (Image);
         A.Reset (Atlas);
         F.Reset (Font);
      end Release;

      procedure Record_Glyph is
         G : F.Glyph_Info;
         B : F.Glyph_Bounds renames G.Bounds;
         M : Textrender.Glyph_Metric := (X | Y | W | H => 0, others => 0.0);
         X, Y : Natural;
      begin
         if F.Lookup_Glyph (Font, Point, G) /= F.Glyph_Found then
            return;
         end if;
         M.Advance_X := Float (G.Advance_X) * Scale;
         if M.Advance_X > 256.0 then
            return;
         end if;
         if not G.Is_Empty then
            M.W := Natural (Float'Ceiling ((Float (B.X_Max) - Float (B.X_Min)) * Scale));
            M.H := Natural (Float'Ceiling ((Float (B.Y_Max) - Float (B.Y_Min)) * Scale));
            if M.W not in 1 .. 192 or else M.H not in 1 .. 192
              or else not A.Allocate_Rect (Atlas, M.W + 2, M.H + 2, X, Y)
              or else not Textrender.Rasterizer.Rasterize_Glyph
                (Font, Atlas, G.Glyph_Index, X + 1, Y + 1, M.W, M.H, B.X_Min, B.Y_Min, B.X_Max, B.Y_Max, Size)
            then
               return;
            end if;
            M.X := X + 1;
            M.Y := Output.Used_Rows + Y + 1;
            M.Bearing_X := Float (G.Left_Side_Bearing) * Scale;
            M.Bearing_Y := Float (B.Y_Max) * Scale;
            Bottom := Natural'Max (Bottom, Y + M.H + 2);
         end if;
         Pending.Insert (Key (Face, Point), (M, Float (F.Ascent (Font)) * Scale, Float (F.Descent (Font)) * Scale));
      end Record_Glyph;
      --  Kerning between neighbours, and marks on the base or mark before them,
      --  in the order Text stores them.
      procedure Record_Pairs is
         Previous, Base : Natural := 0;  --  Glyph indices; 0 for none.
         Previous_Point, Base_Point : Natural := 0;
         Previous_Is_Mark : Boolean := False;
         J : Integer := Text'First;
         C, Glyph : Natural;
         procedure Put (How : Placement; Left, Right : Natural; X, Y : Integer) is
            K : constant Long_Long_Integer := Pair_Key (Face, How, Left, Right);
         begin
            if Natural (Placed.Length) < Max_Pairs and then not Placed.Contains (K) then
               Placed.Insert (K, (Float (X) * Scale, Float (Y) * Scale));
            end if;
         end Put;
      begin
         while J <= Text'Last and then not Stop.Requested and then Natural (Placed.Length) < Max_Pairs loop
            Guikit.Utf8.Decode_Next_Codepoint (Text, J, C);
            if not F.Glyph_Index_Of (Font, C, Glyph) or else Glyph = 0 then
               Previous := 0;
               Base := 0;
            else
               declare
                  Found, On_Previous : Boolean := False;
                  X, Y : Integer := 0;
               begin
                  if Previous_Is_Mark and then Previous /= 0 then
                     F.Mark_Offset (Font, Previous, Glyph, Textrender.Mark_To_Mark, On_Previous, X, Y);
                     if On_Previous then
                        Put (On_Mark, Previous_Point, C, X, Y);
                     end if;
                  end if;
                  if Base /= 0 then
                     F.Mark_Offset (Font, Base, Glyph, Textrender.Mark_To_Base, Found, X, Y);
                     if Found then
                        Put (On_Base, Base_Point, C, X, Y);
                     end if;
                  end if;
                  Found := Found or else On_Previous;
                  if not Found and then Previous /= 0 then
                     X := F.Kerning (Font, Previous, Glyph);
                     if X /= 0 then
                        Put (Kerned, Previous_Point, C, X, 0);
                     end if;
                  end if;
                  if not Found then
                     Base := Glyph;
                     Base_Point := C;
                  end if;
                  Previous_Is_Mark := Found;
                  Previous := Glyph;
                  Previous_Point := C;
               end;
            end if;
         end loop;
      end Record_Pairs;
   begin
      Valid := False;
      if Data'Length < 12 or else Output.Used_Rows >= Height or else Text = "" then
         return;
      end if;
      Raw := new Stream_Element_Array (1 .. Data'Length);
      for J in Raw'Range loop
         Raw (J) := Character'Pos (Data (Data'First - 1 + Integer (J)));
      end loop;
      if F.Load_From_Memory (Font, Raw.all) = F.Loaded then
         Free (Raw);
         Scale := Float (Size) / Float (F.Units_Per_Em (Font));
         A.Init (Atlas, Width, Height - Output.Used_Rows);
         while I <= Text'Last and then not Stop.Requested and then Natural (Seen.Length) < 2048 loop
            Guikit.Utf8.Decode_Next_Codepoint (Text, I, Point);
            if Point >= 32 and then not Seen.Contains (Point) then
               Seen.Insert (Point);
               Record_Glyph;
            end if;
         end loop;
         if F.Has_Kerning (Font) or else F.Has_Mark_Attachment (Font) then
            Record_Pairs;
         end if;
         if Bottom > 0 and then not Stop.Requested then
            if Output.Pixels.Is_Empty then
               if not Budgets.Reserve (Output.Reservation, Budgets.Fonts, Limits.Size (Width * Height)) then
                  Release;
                  return;
               end if;
               Image := new Textrender.Alpha_Buffer'(0 .. Width * Height - 1 => 0);
               Output.Pixels.Replace_Element (Image.all);
               Free (Image);
            end if;
            Output.Pixels.Reference.Element.all
              (Width * Output.Used_Rows .. Width * (Output.Used_Rows + Bottom) - 1) :=
                A.Pixels (Atlas).all (0 .. Width * Bottom - 1);
            Output.Used_Rows := Output.Used_Rows + Bottom;
            for C in Pending.Iterate loop
               Output.Items.Insert (Glyphs.Key (C), Glyphs.Element (C));
            end loop;
            for C in Placed.Iterate loop
               Output.Positions.Include (Pairs.Key (C), Pairs.Element (C));
            end loop;
            Valid := True;
         end if;
      end if;
      Release;
   exception
      when Constraint_Error | Storage_Error =>
         Release;
         Valid := False;
      when others =>
         Release;
         raise;
   end Add;
end Books.Embedded;
