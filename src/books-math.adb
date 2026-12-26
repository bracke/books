with Ada.Numerics;
with Ada.Numerics.Elementary_Functions; use Ada.Numerics.Elementary_Functions;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Books.Styles;
with Books.XML;
with Guikit.Utf8;
with Hostkit.Resources;
with Textrender.Fonts.Math;

package body Books.Math is
   use type Books.Styles.Display_Mode;
   use type Textrender.Fonts.Glyph_Lookup_Result;
   use type Textrender.Fonts.Load_Result;

   --  The bundled maths font, read once when the program starts; it is only
   --  read after, by any number of layouts at once.
   Face_Data : aliased Textrender.Fonts.Font;
   function Load_Face return Boolean is
      Path : constant String := Hostkit.Resources.Beside_Executable ("share/fonts/" & Face_File);
   begin
      return Path /= "" and then Textrender.Fonts.Load (Face_Data, Path) = Textrender.Fonts.Loaded
        and then Textrender.Fonts.Math.Has_Math (Face_Data);
   end Load_Face;
   Face_Loaded : constant Boolean := Load_Face;
   function Bundled return Face_Access is (if Face_Loaded then Face_Data'Access else null);

   function Named (Doc : Documents.Chapter; Node : Positive; Name : String) return Boolean is
     (Node <= Doc.Tree.Last_Index and then not Doc.Tree (Node).Is_Text
      and then To_String (Doc.Tree (Node).URI) = Namespace and then To_String (Doc.Tree (Node).Name) = Name);

   function Name_Of (Doc : Documents.Chapter; Node : Positive) return String is
     (if Doc.Tree (Node).Is_Text or else To_String (Doc.Tree (Node).URI) /= Namespace then ""
      else To_String (Doc.Tree (Node).Name));

   Blank : constant Ada.Strings.Maps.Character_Set :=
     Ada.Strings.Maps.To_Set (' ' & ASCII.HT & ASCII.LF & ASCII.CR);

   type Index_List is array (Positive range <>) of Positive;

   --  The element children of Node, in order: text between them is none.
   function Children (Doc : Documents.Chapter; Node : Positive) return Index_List is
      Count : Natural := 0;
      Last : constant Natural := Natural'Min (Doc.Tree (Node).Last, Doc.Tree.Last_Index);
   begin
      for J in Node + 1 .. Last loop
         if Doc.Tree (J).Parent = Node and then not Doc.Tree (J).Is_Text then
            Count := Count + 1;
         end if;
      end loop;
      declare
         Result : Index_List (1 .. Count);
         K : Natural := 0;
      begin
         for J in Node + 1 .. Last loop
            if Doc.Tree (J).Parent = Node and then not Doc.Tree (J).Is_Text then
               K := K + 1;
               Result (K) := J;
            end if;
         end loop;
         return Result;
      end;
   end Children;

   --  The text of token Node as the chapter shows it, trimmed.
   function Token_Text (Doc : Documents.Chapter; Node : Positive) return String is
      Text : Unbounded_String;
      Last : constant Natural := Natural'Min (Doc.Tree (Node).Last, Doc.Tree.Last_Index);
   begin
      for J in Node + 1 .. Last loop
         if Doc.Tree (J).Is_Text and then J <= Doc.Info.Last_Index and then not Doc.Info (J).Suppressed
           and then Doc.Info (J).Limit > Doc.Info (J).First
         then
            Append (Text, Slice (Doc.Visible, Doc.Info (J).First + 1, Doc.Info (J).Limit));
         end if;
      end loop;
      return Ada.Strings.Fixed.Trim (To_String (Text), Blank, Blank);
   end Token_Text;

   --  Whether S holds one codepoint.
   function Single (S : String) return Boolean is
      I : Integer := S'First;
      C : Natural;
   begin
      Guikit.Utf8.Decode_Next_Codepoint (S, I, C);
      return I > S'Last;
   end Single;

   function Spoken (Doc : Documents.Chapter; Root : Positive) return String is
      Root_Sign : constant String := Guikit.Utf8.Encode (16#221A#);
      Alt : constant String := XML.Get (Doc.Tree (Root), "alttext");
      --  Grouped: in parentheses where more than one character.
      function Group (S : String) return String is
        (if S'Length = 0 or else Single (S) then S else "(" & S & ")");
      function Form (Node : Positive) return String is
         Name : constant String := Name_Of (Doc, Node);
         Kids : constant Index_List := Children (Doc, Node);
         function Kid (I : Positive) return String is (if I <= Kids'Last then Form (Kids (I)) else "");
         function All_Kids (Between : String := "") return String is
            Text : Unbounded_String;
         begin
            for I in Kids'Range loop
               if I > Kids'First then
                  Append (Text, Between);
               end if;
               Append (Text, Form (Kids (I)));
            end loop;
            return To_String (Text);
         end All_Kids;
      begin
         if Name in "mi" | "mn" | "mo" | "mtext" | "ms" then
            return Token_Text (Doc, Node);
         elsif Name in "annotation" | "annotation-xml" | "none" | "mprescripts" then
            return "";
         elsif Name in "semantics" | "maction" then
            return Kid (1);
         elsif Name = "mfrac" then
            return Group (Kid (1)) & "/" & Group (Kid (2));
         elsif Name = "msup" then
            return Kid (1) & "^" & Group (Kid (2));
         elsif Name = "msub" then
            return Kid (1) & "_" & Group (Kid (2));
         elsif Name = "msubsup" then
            return Kid (1) & "_" & Group (Kid (2)) & "^" & Group (Kid (3));
         elsif Name = "munder" then
            return Kid (1) & "_" & Group (Kid (2));
         elsif Name = "mover" then
            return Kid (1) & "^" & Group (Kid (2));
         elsif Name = "munderover" then
            return Kid (1) & "_" & Group (Kid (2)) & "^" & Group (Kid (3));
         elsif Name = "msqrt" then
            return Root_Sign & "(" & All_Kids & ")";
         elsif Name = "mroot" then
            return "root " & Group (Kid (2)) & " of (" & Kid (1) & ")";
         elsif Name = "mtable" then
            return "[" & All_Kids ("; ") & "]";
         elsif Name in "mtr" | "mlabeledtr" then
            return All_Kids (", ");
         elsif Name = "mfenced" then
            declare
               Open : constant String :=
                 (if XML.Get (Doc.Tree (Node), "open") /= "" then XML.Get (Doc.Tree (Node), "open") else "(");
               Close : constant String :=
                 (if XML.Get (Doc.Tree (Node), "close") /= "" then XML.Get (Doc.Tree (Node), "close") else ")");
            begin
               return Open & All_Kids (",") & Close;
            end;
         elsif Name = "mphantom" then
            return "";
         elsif Name = "mlongdiv" then
            return Group (Kid (3)) & Guikit.Utf8.Encode (16#F7#) & Group (Kid (1)) & "=" & Group (Kid (2));
         elsif Name in "mstack" | "msgroup" then
            return All_Kids ("; ");
         elsif Name = "msline" then
            return "";
         elsif Name = "mglyph" then
            return XML.Get (Doc.Tree (Node), "alt");
         else
            return All_Kids;
         end if;
      end Form;
   begin
      return (if Alt /= "" then Alt else Form (Root));
   end Spoken;

   procedure Table_Extent (Codepoint : Natural; Node : Positive; Up, Down : out Float) is
      pragma Unreferenced (Node);
      C : constant Natural := Codepoint;
   begin
      Up := 0.73;
      Down := 0.0;
      case C is
         when Character'Pos ('a') | Character'Pos ('c') | Character'Pos ('e') | Character'Pos ('m')
            | Character'Pos ('n') | Character'Pos ('o') | Character'Pos ('r') | Character'Pos ('s')
            | Character'Pos ('u') | Character'Pos ('v') | Character'Pos ('w') | Character'Pos ('x')
            | Character'Pos ('z') =>
            Up := 0.55;
         when Character'Pos ('g') | Character'Pos ('p') | Character'Pos ('q') | Character'Pos ('y') =>
            Up := 0.55;
            Down := 0.21;
         when Character'Pos ('j') =>
            Down := 0.21;
         when Character'Pos ('b') | Character'Pos ('d') | Character'Pos ('f') | Character'Pos ('h')
            | Character'Pos ('i') | Character'Pos ('k') | Character'Pos ('l') | Character'Pos ('t') =>
            Up := 0.76;
         when Character'Pos ('(') | Character'Pos (')') | Character'Pos ('[') | Character'Pos (']')
            | Character'Pos ('{') | Character'Pos ('}') | Character'Pos ('|') | 16#2016# | 16#27E8# | 16#27E9#
            | 16#2308# .. 16#230B# =>
            Up := 0.76;
            Down := 0.13;
         when Character'Pos ('+') | Character'Pos ('=') | 16#2212# | 16#00B1# | 16#00D7# | 16#00F7#
            | Character'Pos ('<') | Character'Pos ('>') | 16#2264# | 16#2265# | 16#2260# | 16#2248# | 16#2261# =>
            Up := 0.6;
            Down := 0.0;
         when Character'Pos ('-') | 16#00B7# | 16#22C5# | Character'Pos ('*') =>
            Up := 0.45;
         when Character'Pos (',') | Character'Pos (';') =>
            Up := 0.15;
            Down := 0.12;
         when 16#03B1# .. 16#03C9# =>
            Up := 0.76;
            Down := 0.21;
         when 16#2211# | 16#220F# | 16#2210# | 16#22C0# .. 16#22C3# =>
            Up := 0.76;
            Down := 0.0;
         when 16#222B# .. 16#2233# =>
            Up := 0.8;
            Down := 0.2;
         when others =>
            null;
      end case;
   end Table_Extent;

   --  An operator's spacing in eighteenths of an em, by its form.
   type Form_Kind is (Prefix, Infix, Postfix);
   procedure Spacing (C : Natural; Form : Form_Kind; Left, Right : out Natural) is
   begin
      Left := 0;
      Right := 0;
      case C is
         when Character'Pos ('=') | Character'Pos ('<') | Character'Pos ('>') | 16#2264# | 16#2265#
            | 16#2260# | 16#2248# | 16#2261# | 16#223C# | 16#2243# | 16#2245# | 16#221D# | 16#2208# | 16#2209#
            | 16#220B# | 16#2282# .. 16#2287# | 16#2190# .. 16#21FF# | 16#27F5# .. 16#27FA# | 16#226A# | 16#226B#
            | 16#22A2# | 16#22A8# | 16#2223# | 16#2225# | Character'Pos (':') =>
            if Form = Infix then
               Left := 5;
               Right := 5;
            end if;
         when Character'Pos ('+') | Character'Pos ('-') | 16#2212# | 16#00B1# | 16#2213# | 16#00D7# | 16#00F7#
            | 16#00B7# | 16#22C5# | 16#2217# | 16#2218# | 16#2219# | 16#222A# | 16#2229# | 16#2227# | 16#2228#
            | 16#2295# .. 16#2299# | Character'Pos ('*') | Character'Pos ('/') =>
            if Form = Infix and then C /= Character'Pos ('/') then
               Left := 4;
               Right := 4;
            end if;
         when Character'Pos (',') | Character'Pos (';') =>
            Right := 3;
         when 16#2211# | 16#220F# | 16#2210# | 16#222B# .. 16#2233# | 16#22C0# .. 16#22C3# | 16#2A00# .. 16#2A06# =>
            Left := (if Form = Prefix then 0 else 1);
            Right := 3;
         when others =>
            null;
      end case;
   end Spacing;

   function Is_Fence (C : Natural) return Boolean is
     (C in Character'Pos ('(') | Character'Pos (')') | Character'Pos ('[') | Character'Pos (']')
        | Character'Pos ('{') | Character'Pos ('}') | Character'Pos ('|') | 16#2016# | 16#27E8# | 16#27E9#
        | 16#2308# .. 16#230B# | 16#2329# | 16#232A#);
   function Is_Large (C : Natural) return Boolean is
     (C in 16#2211# | 16#220F# | 16#2210# | 16#222B# .. 16#2233# | 16#22C0# .. 16#22C3# | 16#2A00# .. 16#2A06#);

   --  The first codepoint of S, 0 for none; and whether S is that one alone.
   function First_Of (S : String) return Natural is
      I : Integer := S'First;
      C : Natural := 0;
   begin
      if S'Length > 0 then
         Guikit.Utf8.Decode_Next_Codepoint (S, I, C);
      end if;
      return C;
   end First_Of;

   function Typeset
     (Doc : Documents.Chapter; Root : Positive; Width : Float := 0.0; Face : Face_Access := Bundled) return Box
   is
      use Textrender.Fonts.Math;
      Em : constant Float := (if Root <= Doc.Info.Last_Index then Doc.Info (Root).Style.Size else 18.0);
      Has_Face : constant Boolean := Face /= null and then Has_Math (Face.all);
      Units : constant Float := (if Has_Face then Float (Textrender.Fonts.Units_Per_Em (Face.all)) else 1000.0);
      --  One of the face's constants in em; Default without the face.
      function K (Name : Constant_Name; Default : Float) return Float is
        (if Has_Face then Float (Math_Constant (Face.all, Name)) / Units else Default);
      --  One of its percentages as a fraction; Default without the face or a sensible value.
      function Percent (Name : Constant_Name; Default : Float) return Float is
        (if Has_Face and then Math_Constant (Face.all, Name) in 1 .. 100
         then Float (Math_Constant (Face.all, Name)) / 100.0 else Default);
      Axis : constant Float := K (Axis_Height, 0.25);  --  The math axis above the baseline, in em.
      Script_Scale : constant Float := Percent (Script_Percent_Scale_Down, 0.71);
      Script_Script_Scale : constant Float := Percent (Script_Script_Percent_Scale_Down, 0.5);

      --  The size in pixels of node Node's em.
      function Size_Of (Node : Positive) return Float is
        (if Node <= Doc.Info.Last_Index and then Doc.Info (Node).Style.Size > 0.0 then Doc.Info (Node).Style.Size
         else Em);

      --  The face's glyph for a codepoint, 0 for none.
      function Face_Glyph (C : Natural) return Natural is
         G : Natural := 0;
      begin
         if Has_Face and then C in 1 .. 16#10FFFF# and then Textrender.Fonts.Glyph_Index_Of (Face.all, C, G) then
            return G;
         end if;
         return 0;
      end Face_Glyph;

      --  A glyph of the face: its advance and its ink, in font units.
      type Ink is record
         Advance, X_Min, X_Max, Y_Min, Y_Max : Float := 0.0;
      end record;
      function Ink_Of (G : Natural) return Ink is
         Info : Textrender.Fonts.Glyph_Info;
      begin
         if not Has_Face
           or else Textrender.Fonts.Lookup_Glyph_By_Index (Face.all, G, Info) = Textrender.Fonts.Glyph_Not_Found
         then
            return (others => <>);
         end if;
         return (Float (Info.Advance_X), Float (Info.Bounds.X_Min), Float (Info.Bounds.X_Max),
                 Float (Info.Bounds.Y_Min), Float (Info.Bounds.Y_Max));
      end Ink_Of;

      --  Glyph G of the face for codepoint C of Node (bytes First .. Limit) at
      --  scale S: as wide as its advance, as high and deep as its ink.
      function Face_Box (G, C : Natural; Node : Positive; First, Limit : Natural; S : Float) return Box is
         I : constant Ink := Ink_Of (G);
         Px : constant Float := Size_Of (Node) * S / Units;
      begin
         return (Width => I.Advance * Px, Height => Float'Max (0.0, I.Y_Max * Px),
                 Depth => Float'Max (0.0, -I.Y_Min * Px),
                 Pieces => Piece_Vectors.To_Vector
                   ((Codepoint => C, Glyph => G, Node => Node, First => First, Limit => Limit, X => 0.0,
                     Rise => 0.0, Advance => I.Advance * Px, Scale => S), 1));
      end Face_Box;

      --  Whether a box is one glyph of the face, its glyph then in G.
      function One_Glyph (B : Box; G : out Natural) return Boolean is
      begin
         G := (if Natural (B.Pieces.Length) = 1 then B.Pieces.First_Element.Glyph else 0);
         return G /= 0;
      end One_Glyph;

      --  How far past its advance a box's last glyph of the face leans, in pixels.
      function Italic_Of (B : Box) return Float is
      begin
         if not Has_Face or else B.Pieces.Is_Empty or else B.Pieces.Last_Element.Glyph = 0 then
            return 0.0;
         end if;
         declare
            P : Piece renames B.Pieces.Last_Element;
         begin
            return Float (Italic_Correction (Face.all, P.Glyph)) * Size_Of (P.Node) * P.Scale / Units;
         end;
      end Italic_Of;

      --  The first of G's larger forms in one direction as large as Target
      --  (font units), else the largest; G where it has none.
      function Form_For (G : Natural; Vertical : Boolean; Target : Float; Large_Enough : out Boolean)
                         return Natural is
         Form, Size : Natural;
         Best : Natural := G;
      begin
         Large_Enough := False;
         for N in 1 .. Variant_Count (Face.all, G, Vertical) loop
            Variant (Face.all, G, Vertical, N, Form, Size);
            if Form /= 0 then
               Best := Form;
               if Float (Size) >= Target then
                  Large_Enough := True;
                  return Best;
               end if;
            end if;
         end loop;
         return Best;
      end Form_For;

      --  G's parts in one direction, its extenders repeated as often as
      --  Target (font units) needs, overlapping as far as the parts allow to
      --  come to Target: a box from its baseline up (Vertical), else from its
      --  left. Found is False where G has no parts.
      function Assembled (G, C : Natural; Node : Positive; First, Limit : Natural; S : Float; Vertical : Boolean;
                          Target : Float; Found : out Boolean) return Box is
         Count : constant Natural := Part_Count (Face.all, G, Vertical);
         Overlap : constant Float := Float (Min_Connector_Overlap (Face.all));
         Px : constant Float := Size_Of (Node) * S / Units;
         Fixed, Extended : Float := 0.0;
         Fixed_N, Extended_N : Natural := 0;
         Repeat : Natural := 0;
         Result : Box;
      begin
         Found := Count > 0;
         if not Found then
            return Result;
         end if;
         for N in 1 .. Count loop
            declare
               P : constant Part := Part_At (Face.all, G, Vertical, N);
            begin
               if P.Extender then
                  Extended := Extended + Float (P.Full_Advance);
                  Extended_N := Extended_N + 1;
               else
                  Fixed := Fixed + Float (P.Full_Advance);
                  Fixed_N := Fixed_N + 1;
               end if;
            end;
         end loop;
         --  The fewest repeats that reach Target with the least overlap.
         if Extended_N > 0 and then Extended - Overlap * Float (Extended_N) > 0.0 then
            while Repeat < 100 and then Fixed_N + Repeat * Extended_N < 400
              and then Fixed + Float (Repeat) * Extended
                - Overlap * Float (Integer'Max (0, Fixed_N + Repeat * Extended_N - 1)) < Target
            loop
               Repeat := Repeat + 1;
            end loop;
         end if;
         declare
            type Part_List is array (Positive range <>) of Part;
            Placed : Part_List (1 .. Natural'Max (1, Fixed_N + Repeat * Extended_N));
            Used : Natural := 0;
            Full : Float := 0.0;
            Most : Float := Float'Last;  --  The most the parts' connectors let them overlap.
            Shared : Float;
            Offset : Float := 0.0;
         begin
            for N in 1 .. Count loop
               declare
                  P : constant Part := Part_At (Face.all, G, Vertical, N);
               begin
                  for Times in 1 .. (if P.Extender then Repeat else 1) loop
                     Used := Used + 1;
                     Placed (Used) := P;
                     Full := Full + Float (P.Full_Advance);
                     if Used > 1 then
                        Most := Float'Min (Most, Float (Natural'Min (Placed (Used - 1).End_Connector,
                                                                     P.Start_Connector)));
                     end if;
                  end loop;
               end;
            end loop;
            Shared := (if Used > 1 then (Full - Target) / Float (Used - 1) else 0.0);
            Shared := Float'Max (Overlap, Float'Min (Shared, Float'Max (Overlap, Most)));
            if Used <= 1 then
               Shared := 0.0;
            end if;
            for N in 1 .. Used loop
               declare
                  I : constant Ink := Ink_Of (Placed (N).Glyph);
                  At_Byte : constant Natural := (if N = 1 then First else First);
               begin
                  Result.Pieces.Append
                    (Piece'(Codepoint => C, Glyph => Placed (N).Glyph, Node => Node, First => At_Byte,
                      Limit => (if N = 1 then Limit else First),
                      X => (if Vertical then 0.0 else (Offset - I.X_Min) * Px),
                      Rise => (if Vertical then (Offset - I.Y_Min) * Px else 0.0),
                      Advance => (if Vertical then I.Advance * Px else Float (Placed (N).Full_Advance) * Px),
                      Scale => S));
                  if Vertical then
                     Result.Width := Float'Max (Result.Width, I.Advance * Px);
                  else
                     Result.Height := Float'Max (Result.Height, I.Y_Max * Px);
                     Result.Depth := Float'Max (Result.Depth, -I.Y_Min * Px);
                  end if;
                  Offset := Offset + Float (Placed (N).Full_Advance) - (if N < Used then Shared else 0.0);
               end;
            end loop;
            if Vertical then
               Result.Height := Offset * Px;
            else
               Result.Width := Offset * Px;
            end if;
         end;
         return Result;
      end Assembled;

      --  Box B, one glyph of the face, grown in one direction to Target
      --  pixels: its first larger form as large, else assembled, else its
      --  largest form. Vertically it is then centred on the axis (Around), or
      --  left on its baseline. False where it needed nothing or the face has
      --  nothing larger.
      function Grown (B : in out Box; Vertical : Boolean; Target : Float; Around : Boolean) return Boolean is
         G : Natural;
      begin
         if not Has_Face or else not One_Glyph (B, G) then
            return False;
         end if;
         declare
            P : constant Piece := B.Pieces.First_Element;
            Px : constant Float := Size_Of (P.Node) * P.Scale / Units;
            Natural_Size : constant Ink := Ink_Of (G);
            Have : constant Float :=
              (if Vertical then Natural_Size.Y_Max - Natural_Size.Y_Min else Natural_Size.Advance) * Px;
            Large_Enough, Found : Boolean;
            Form : Natural;
            Result : Box;
         begin
            if Target <= Have or else Px <= 0.0 then
               return False;
            end if;
            Form := Form_For (G, Vertical, Target / Px, Large_Enough);
            if not Large_Enough then
               Result := Assembled (G, P.Codepoint, P.Node, P.First, P.Limit, P.Scale, Vertical, Target / Px, Found);
            else
               Found := False;
            end if;
            if not Found then
               if Form = G then
                  return False;
               end if;
               Result := Face_Box (Form, P.Codepoint, P.Node, P.First, P.Limit, P.Scale);
               if Vertical then
                  --  As a box from the bottom of its ink.
                  declare
                     I : constant Ink := Ink_Of (Form);
                  begin
                     for Q of Result.Pieces loop
                        Q.Rise := -I.Y_Min * Px;
                     end loop;
                     Result.Height := (I.Y_Max - I.Y_Min) * Px;
                     Result.Depth := 0.0;
                  end;
               end if;
            end if;
            if Vertical then
               declare
                  Tall : constant Float := Result.Height;
                  Lift : constant Float := (if Around then Axis * Size_Of (P.Node) * P.Scale - Tall / 2.0 else 0.0);
               begin
                  for Q of Result.Pieces loop
                     Q.Rise := Q.Rise + Lift;
                  end loop;
                  Result.Height := Tall + Lift;
                  Result.Depth := -Lift;
               end;
            end if;
            B := Result;
            return True;
         end;
      end Grown;

      --  Grown, where it does not matter whether anything changed.
      procedure Grow (B : in out Box; Vertical : Boolean; Target : Float; Around : Boolean) is
         Changed : constant Boolean := Grown (B, Vertical, Target, Around);
         pragma Unreferenced (Changed);
      begin
         null;
      end Grow;

      type Context is record
         Level : Natural := 0;  --  The script level: 0, 1 for scripts, 2 for theirs.
         Display : Boolean := False;  --  Display style: limits above and below, larger operators.
      end record;
      function Scale_Of (C : Context) return Float is
        (case C.Level is when 0 => 1.0, when 1 => Script_Scale, when others => Script_Script_Scale);
      function Script (C : Context) return Context is ((Level => C.Level + 1, Display => False));

      --  A length attribute in pixels at scale S: em, ex, px, pt, a named
      --  math space or a bare number of em; Default where none or unreadable.
      function Length (Text : String; S : Float; Default : Float) return Float is
         T : constant String := Ada.Strings.Fixed.Trim (Text, Ada.Strings.Both);
         E : constant Float := Em * S;
         function Number (N : String) return Float is
         begin
            return Float'Value ((if N'Length > 0 and then N (N'First) = '.' then "0" else "") & N);
         exception
            when Constraint_Error => return Float'First;
         end Number;
         function Unit (Suffix : String; Factor : Float) return Float is
            V : constant Float := Number (T (T'First .. T'Last - Suffix'Length));
         begin
            return (if V = Float'First then Default else V * Factor);
         end Unit;
         function Ends (Suffix : String) return Boolean is
           (T'Length > Suffix'Length and then T (T'Last - Suffix'Length + 1 .. T'Last) = Suffix);
      begin
         if T = "" then
            return Default;
         elsif T = "veryverythinmathspace" then
            return E / 18.0;
         elsif T = "verythinmathspace" then
            return 2.0 * E / 18.0;
         elsif T = "thinmathspace" then
            return 3.0 * E / 18.0;
         elsif T = "mediummathspace" then
            return 4.0 * E / 18.0;
         elsif T = "thickmathspace" then
            return 5.0 * E / 18.0;
         elsif T = "verythickmathspace" then
            return 6.0 * E / 18.0;
         elsif T = "veryverythickmathspace" then
            return 7.0 * E / 18.0;
         elsif Ends ("em") then
            return Unit ("em", E);
         elsif Ends ("ex") then
            return Unit ("ex", E * 0.5);
         elsif Ends ("px") then
            return Unit ("px", Doc.Scale);
         elsif Ends ("pt") then
            return Unit ("pt", Doc.Scale * 4.0 / 3.0);
         else
            declare
               V : constant Float := Number (T);
            begin
               return (if V = Float'First then Default else V * E);
            end;
         end if;
      end Length;

      procedure Place (Into : in out Box; Part : Box; DX, Rise : Float) is
      begin
         for P of Part.Pieces loop
            Into.Pieces.Append ((P with delta X => P.X + DX, Rise => P.Rise + Rise));
         end loop;
      end Place;

      function Rule (Node : Positive; X, Width, Rise, Thickness : Float) return Piece is
        ((Codepoint => Bar, Glyph => 0, Node => Node,
          First => (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0),
          Limit => (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0),
          X => X, Rise => Rise, Advance => Width, Scale => Thickness));

      --  A vertical rule: Height high from Bottom above the baseline.
      function Post (Node : Positive; X, Bottom, Height, Thickness : Float) return Piece is
        ((Rule (Node, X, Thickness, Bottom + Height / 2.0, Height)));

      --  A character MathML draws with no text of its own, of element Node.
      function Drawn (C : Natural; Node : Positive; S : Float) return Box is
         Up, Down : Float;
         At_Byte : constant Natural := (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0);
         G : constant Natural := Face_Glyph (C);
      begin
         if G /= 0 then
            return Face_Box (G, C, Node, At_Byte, At_Byte, S);
         end if;
         Extent (C, Node, Up, Down);
         declare
            Width : constant Float := Advance (C, Node) * S;
         begin
            return (Width => Width, Height => Up * Em * S, Depth => Down * Em * S,
                    Pieces => Piece_Vectors.To_Vector
                      ((Codepoint => C, Glyph => 0, Node => Node, First => At_Byte, Limit => At_Byte, X => 0.0,
                        Rise => 0.0, Advance => Width, Scale => S), 1));
         end;
      end Drawn;

      --  Whether a character is a symbol rather than a letter or a digit:
      --  what an operator draws from the maths face.
      function Symbolic (C : Natural) return Boolean is
        (C in 16#21# .. 16#2F# | 16#3A# .. 16#40# | 16#5B# .. 16#60# | 16#7B# .. 16#7E# | 16#A0# .. 16#BF#
            | 16#D7# | 16#F7# | 16#2000# .. 16#2BFF# | 16#2E00# .. 16#2E7F# | 16#1D400# .. 16#1D7FF#
            | 16#300# .. 16#36F#);

      --  The glyphs of token Node's text, each its character's bytes.
      function Token (Node : Positive; C : Context) return Box is
         S : constant Float := Scale_Of (C);
         Result : Box;
         Last : constant Natural := Natural'Min (Doc.Tree (Node).Last, Doc.Tree.Last_Index);
         Operator : constant Boolean := Named (Doc, Node, "mo");
         Large : Boolean := False;
         Started : Boolean := False;
         Spaces : Natural := 0;  --  Spaces held back inside the text, drawn once more follows.
      begin
         for J in Node + 1 .. Last loop
            if Doc.Tree (J).Is_Text and then J <= Doc.Info.Last_Index and then not Doc.Info (J).Suppressed
              and then Doc.Info (J).Limit > Doc.Info (J).First
            then
               declare
                  From : constant Natural := Doc.Info (J).First;
                  Text : constant String := Slice (Doc.Visible, From + 1, Doc.Info (J).Limit);
                  I : Integer := Text'First;
                  Code : Natural;
               begin
                  while I <= Text'Last loop
                     declare
                        At_Byte : constant Natural := From + (I - Text'First);
                        Up, Down : Float;
                        Size : Float := S;
                        Shown : Natural;
                        Glyph : Natural;
                     begin
                        Guikit.Utf8.Decode_Next_Codepoint (Text, I, Code);
                        if Code in 16#20# | 16#09# | 16#0A# | 16#A0# then
                           if Started then
                              Spaces := Spaces + 1;
                           end if;
                        else
                           for K in 1 .. Spaces loop
                              Result.Width := Result.Width + Advance (32, J) * S;
                           end loop;
                           Spaces := 0;
                           Started := True;
                           --  A minus sign for a hyphen-minus in an operator.
                           Shown := (if Operator and then Code = Character'Pos ('-') then 16#2212# else Code);
                           Glyph := (if Operator and then Symbolic (Shown) then Face_Glyph (Shown) else 0);
                           if Operator and then Is_Large (Shown) and then C.Display then
                              Large := True;
                              if Glyph /= 0 then
                                 --  The face's display form, as tall as it asks.
                                 declare
                                    Enough : Boolean;
                                 begin
                                    Glyph := Form_For (Glyph, True, K (Display_Operator_Min_Height, 1.4) * Units,
                                                       Enough);
                                 end;
                              else
                                 Size := S * 1.4;
                              end if;
                           end if;
                           if Glyph /= 0 then
                              declare
                                 Set : constant Box := Face_Box (Glyph, Shown, J, At_Byte, From + (I - Text'First),
                                                                 Size);
                              begin
                                 Place (Result, Set, Result.Width, 0.0);
                                 Result.Width := Result.Width + Set.Width;
                                 Result.Height := Float'Max (Result.Height, Set.Height);
                                 Result.Depth := Float'Max (Result.Depth, Set.Depth);
                              end;
                           else
                              Extent (Shown, J, Up, Down);
                              --  A token sized apart from the formula (mathsize) reaches as far as its size.
                              if Doc.Info (J).Style.Size > 0.0 and then Em > 0.0 then
                                 Up := Up * Doc.Info (J).Style.Size / Em;
                                 Down := Down * Doc.Info (J).Style.Size / Em;
                              end if;
                              Result.Pieces.Append
                                (Piece'(Codepoint => Shown, Glyph => 0, Node => J, First => At_Byte,
                                  Limit => From + (I - Text'First), X => Result.Width, Rise => 0.0,
                                  Advance => Advance (Shown, J) * Size, Scale => Size));
                              Result.Width := Result.Width + Advance (Shown, J) * Size;
                              Result.Height := Float'Max (Result.Height, Up * Em * Size);
                              Result.Depth := Float'Max (Result.Depth, Down * Em * Size);
                           end if;
                        end if;
                     end;
                  end loop;
               end;
            end if;
         end loop;
         --  A large operator in display style is centred on the axis.
         if Large then
            declare
               Shift : constant Float := Axis * Em * S - (Result.Height - Result.Depth) / 2.0;
            begin
               for P of Result.Pieces loop
                  P.Rise := P.Rise + Shift;
               end loop;
               Result.Height := Result.Height + Shift;
               Result.Depth := Result.Depth - Shift;
            end;
         end if;
         --  ms: its text between quotes.
         if Named (Doc, Node, "ms") then
            declare
               Open : constant Box := Drawn (Character'Pos ('"'), Node, S);
               Quoted : Box := (Width => Result.Width + 2.0 * Open.Width, Height => Float'Max (Result.Height,
                                Open.Height), Depth => Result.Depth, Pieces => <>);
            begin
               Place (Quoted, Open, 0.0, 0.0);
               Place (Quoted, Result, Open.Width, 0.0);
               Place (Quoted, Open, Open.Width + Result.Width, 0.0);
               return Quoted;
            end;
         end if;
         return Result;
      end Token;

      function Lay (Node : Positive; C : Context) return Box;

      --  A fence grown to cover Height and Depth: drawn larger, centred
      --  on what it encloses.
      procedure Stretch (Fence : in out Box; Height, Depth : Float; S : Float) is
         Natural_Size : constant Float := 0.89 * Em * S;
         Wanted : constant Float := Height + Depth;
         G : Natural;
      begin
         if One_Glyph (Fence, G) then
            --  From the face: as tall as the content reaches either side of the axis.
            Grow (Fence, True, 2.0 * Float'Max (Height - Axis * Em * S, Depth + Axis * Em * S), True);
            return;
         end if;
         if Wanted > Natural_Size * 1.15 then
            declare
               F : constant Float := Float'Min (6.0, Wanted / Natural_Size);
               Middle : constant Float := (Height - Depth) / 2.0;
               Old_Middle : constant Float := (0.76 - 0.13) / 2.0 * Em * S * F;
            begin
               for P of Fence.Pieces loop
                  P.Scale := P.Scale * F;
                  P.X := P.X * F;
                  P.Advance := P.Advance * F;
                  P.Rise := P.Rise * F + (Middle - Old_Middle);
               end loop;
               Fence.Width := Fence.Width * F;
               Fence.Height := Float'Max (Height, 0.76 * Em * S * F + (Middle - Old_Middle));
               Fence.Depth := Float'Max (Depth, 0.13 * Em * S * F - (Middle - Old_Middle));
            end;
         end if;
      end Stretch;

      --  Boxes side by side, operators spaced by their form, fences grown
      --  to what is between them.
      --  Infix_First: its first operator spaced as between operands (a
      --  line of a broken formula, starting with the operator it broke at).
      function Row (Kids : Index_List; C : Context; Node : Positive; Infix_First : Boolean := False) return Box is
         S : constant Float := Scale_Of (C);
         Parts : array (Kids'Range) of Box;
         Fence : array (Kids'Range) of Boolean := [others => False];
         Result : Box;
         Height, Depth : Float := 0.0;
         pragma Unreferenced (Node);
      begin
         for I in Kids'Range loop
            Parts (I) := Lay (Kids (I), C);
            if Named (Doc, Kids (I), "mo") and then Natural (Parts (I).Pieces.Length) = 1
              and then Is_Fence (Parts (I).Pieces.First_Element.Codepoint)
              and then XML.Get (Doc.Tree (Kids (I)), "stretchy") /= "false"
            then
               Fence (I) := True;
            else
               Height := Float'Max (Height, Parts (I).Height);
               Depth := Float'Max (Depth, Parts (I).Depth);
            end if;
         end loop;
         for I in Kids'Range loop
            if Fence (I) then
               Stretch (Parts (I), Height, Depth, S);
            end if;
            declare
               Left, Right : Natural := 0;
               E : XML.Element renames Doc.Tree (Kids (I));
            begin
               if Named (Doc, Kids (I), "mo") and then not Parts (I).Pieces.Is_Empty then
                  declare
                     After_Operator : constant Boolean := I > Kids'First and then Named (Doc, Kids (I - 1), "mo")
                       and then not Fence (I - 1);
                     Form : constant Form_Kind :=
                       (if XML.Get (E, "form") = "prefix" then Prefix
                        elsif XML.Get (E, "form") = "postfix" then Postfix
                        elsif XML.Get (E, "form") = "infix" then Infix
                        elsif Kids'Length = 1 or else (Infix_First and then I = Kids'First) then Infix
                        elsif I = Kids'First or else After_Operator then Prefix
                        elsif I = Kids'Last then Postfix
                        else Infix);
                  begin
                     if C.Level = 0 then
                        Spacing (Parts (I).Pieces.First_Element.Codepoint, Form, Left, Right);
                     end if;
                     declare
                        L : constant Float := Length (XML.Get (E, "lspace"), S, Float (Left) * Em * S / 18.0);
                        R : constant Float := Length (XML.Get (E, "rspace"), S, Float (Right) * Em * S / 18.0);
                     begin
                        Place (Result, Parts (I), Result.Width + L, 0.0);
                        Result.Width := Result.Width + L + Parts (I).Width + R;
                     end;
                  end;
               else
                  Place (Result, Parts (I), Result.Width, 0.0);
                  Result.Width := Result.Width + Parts (I).Width;
               end if;
            end;
            Result.Height := Float'Max (Result.Height, Parts (I).Height);
            Result.Depth := Float'Max (Result.Depth, Parts (I).Depth);
         end loop;
         return Result;
      end Row;

      function Fraction (Node : Positive; C : Context) return Box is
         Kids : constant Index_List := Children (Doc, Node);
         S : constant Float := Scale_Of (C);
         E : constant Float := Em * S;
         Inner : constant Context := (if C.Display then (Level => C.Level, Display => False) else Script (C));
         Num : constant Box := (if Kids'Length >= 1 then Lay (Kids (1), Inner) else (others => <>));
         Den : constant Box := (if Kids'Length >= 2 then Lay (Kids (2), Inner) else (others => <>));
         Thick : constant String := XML.Get (Doc.Tree (Node), "linethickness");
         Rule_T : constant Float := Float'Max (1.0, E * K (Fraction_Rule_Thickness, 0.06));
         T : constant Float :=
           (if Thick = "thin" then Float'Max (1.0, Rule_T / 2.0)
            elsif Thick = "thick" then Float'Max (2.0, 2.0 * Rule_T)
            elsif Thick in "" | "medium" then Rule_T
            else Float'Max (0.0, Length (Thick, S, Rule_T)));
         Gap : constant Float := (if C.Display then 0.15 else 0.1) * E;
         Width : constant Float := Float'Max (Num.Width, Den.Width) + 0.2 * E;
         Up : Float := Axis * E + T / 2.0 + Gap + Num.Depth;
         Down : Float := Den.Height + Gap + T / 2.0 - Axis * E;
         Result : Box;
      begin
         if Has_Face and then T > 0.0 then
            --  The face's shifts, kept clear of the bar by its gaps.
            Up := Float'Max
              (K ((if C.Display then Fraction_Numerator_Display_Style_Shift_Up else Fraction_Numerator_Shift_Up),
                  0.0) * E,
               Axis * E + T / 2.0 + K ((if C.Display then Fraction_Num_Display_Style_Gap_Min
                                        else Fraction_Numerator_Gap_Min), 0.0) * E + Num.Depth);
            Down := Float'Max
              (K ((if C.Display then Fraction_Denominator_Display_Style_Shift_Down
                   else Fraction_Denominator_Shift_Down), 0.0) * E,
               Den.Height + K ((if C.Display then Fraction_Denom_Display_Style_Gap_Min
                                else Fraction_Denominator_Gap_Min), 0.0) * E + T / 2.0 - Axis * E);
         elsif Has_Face then
            --  A stack: no bar, the two kept apart by the stack gap.
            Up := K ((if C.Display then Stack_Top_Display_Style_Shift_Up else Stack_Top_Shift_Up), 0.0) * E;
            Down := K ((if C.Display then Stack_Bottom_Display_Style_Shift_Down else Stack_Bottom_Shift_Down),
                       0.0) * E;
            declare
               Short : constant Float := K ((if C.Display then Stack_Display_Style_Gap_Min else Stack_Gap_Min), 0.0)
                 * E - ((Up - Num.Depth) - (Den.Height - Down));
            begin
               if Short > 0.0 then
                  Up := Up + Short / 2.0;
                  Down := Down + Short / 2.0;
               end if;
            end;
         end if;
         Result := (Width => Width, Height => Up + Num.Height, Depth => Down + Den.Depth, Pieces => <>);
         Place (Result, Num, (Width - Num.Width) / 2.0, Up);
         Place (Result, Den, (Width - Den.Width) / 2.0, -Down);
         if T > 0.0 then
            Result.Pieces.Append (Rule (Node, 0.05 * E, Width - 0.1 * E, Axis * E, T));
         end if;
         return Result;
      end Fraction;

      --  A base with a subscript and a superscript, either absent (0).
      function Scripts (Base : Box; Sub, Sup : Natural; C : Context; Large : Boolean := False) return Box is
         E : constant Float := Em * Scale_Of (C);
         Lower : constant Box := (if Sub = 0 then (others => <>) else Lay (Sub, Script (C)));
         Upper : constant Box := (if Sup = 0 then (others => <>) else Lay (Sup, Script (C)));
         U : Float := Float'Max (0.38 * E, Base.Height - 0.3 * E);
         D : Float := Float'Max (0.2 * E, Base.Depth + 0.05 * E);
         Result : Box := Base;
         Kern : constant Float := (if Has_Face then 0.0 else 0.05 * E);
         --  A slanted base takes its superscript further out, and a large
         --  operator its subscript further in.
         Lean : constant Float := Italic_Of (Base);
         Sub_X : constant Float := Base.Width - (if Large then Lean else 0.0);
         Sup_X : constant Float := Base.Width + (if Large then 0.0 else Lean) + Kern;
      begin
         if Has_Face then
            U := Float'Max (K (Superscript_Shift_Up, 0.0) * E,
                            Base.Height - K (Superscript_Baseline_Drop_Max, 0.0) * E);
            D := Float'Max (K (Subscript_Shift_Down, 0.0) * E,
                            Base.Depth + K (Subscript_Baseline_Drop_Min, 0.0) * E);
            if Sup /= 0 then
               U := Float'Max (U, Upper.Depth + K (Superscript_Bottom_Min, 0.0) * E);
            end if;
            if Sub /= 0 then
               D := Float'Max (D, Lower.Height - K (Subscript_Top_Max, 0.0) * E);
            end if;
            if Sub /= 0 and then Sup /= 0 then
               declare
                  Short : constant Float := K (Sub_Superscript_Gap_Min, 0.0) * E
                    - ((U - Upper.Depth) - (Lower.Height - D));
               begin
                  if Short > 0.0 then
                     D := D + Short;
                     --  The superscript's bottom up to its limit, the subscript following.
                     declare
                        Lift : constant Float := Float'Max
                          (0.0, Float'Min (Short, K (Superscript_Bottom_Max_With_Subscript, 0.0) * E
                                           - (U - Upper.Depth)));
                     begin
                        U := U + Lift;
                        D := D - Lift;
                     end;
                  end if;
               end;
            end if;
         else
            if Sup /= 0 then
               U := Float'Max (U, Upper.Depth + 0.25 * E);
            end if;
            if Sub /= 0 then
               D := Float'Max (D, Lower.Height - 0.4 * E);
            end if;
            --  Room between them.
            if Sub /= 0 and then Sup /= 0 and then (U - Upper.Depth) - (Lower.Height - D) < 0.2 * E then
               D := D + 0.2 * E - ((U - Upper.Depth) - (Lower.Height - D));
            end if;
         end if;
         if Sup /= 0 then
            Place (Result, Upper, Sup_X, U);
            Result.Height := Float'Max (Result.Height, U + Upper.Height);
         end if;
         if Sub /= 0 then
            Place (Result, Lower, Sub_X, -D);
            Result.Depth := Float'Max (Result.Depth, D + Lower.Depth);
         end if;
         Result.Width := Float'Max (Base.Width, Float'Max ((if Sup = 0 then 0.0 else Sup_X + Upper.Width),
                                                           (if Sub = 0 then 0.0 else Sub_X + Lower.Width)))
           + (if Has_Face then K (Space_After_Script, 0.04) else 0.04) * E;
         return Result;
      end Scripts;

      --  Whether element Node is a large operator, or an operator in an mrow alone.
      function Large_Operator (Node : Positive) return Boolean is
      begin
         if Named (Doc, Node, "mo") then
            return Is_Large (First_Of (Token_Text (Doc, Node)));
         elsif Named (Doc, Node, "mrow") or else Named (Doc, Node, "mstyle") then
            declare
               Kids : constant Index_List := Children (Doc, Node);
            begin
               return Kids'Length = 1 and then Large_Operator (Kids (1));
            end;
         end if;
         return False;
      end Large_Operator;

      --  The lowest ink of a box above its baseline: its glyphs of the face
      --  as they are drawn, else its depth below it.
      function Ink_Bottom (B : Box) return Float is
         Low : Float := Float'Last;
      begin
         for P of B.Pieces loop
            if P.Glyph /= 0 then
               Low := Float'Min (Low, P.Rise + Ink_Of (P.Glyph).Y_Min * Size_Of (P.Node) * P.Scale / Units);
            elsif P.Codepoint = Bar then
               Low := Float'Min (Low, P.Rise - P.Scale / 2.0);
            else
               Low := Float'Min (Low, P.Rise - B.Depth);
            end if;
         end loop;
         return (if Low = Float'Last then -B.Depth else Low);
      end Ink_Bottom;

      --  Where over a box an accent is centred, from its left: a glyph of
      --  the face's own attachment point, else its middle, leant over by a
      --  slanted letter.
      function Attachment (B : Box) return Float is
         G : Natural;
         X : Integer;
         Found : Boolean;
      begin
         if One_Glyph (B, G) then
            Top_Accent_Attachment (Face.all, G, X, Found);
            if Found then
               return B.Pieces.First_Element.X
                 + Float (X) * Size_Of (B.Pieces.First_Element.Node) * B.Pieces.First_Element.Scale / Units;
            end if;
         elsif Natural (B.Pieces.Length) = 1 and then B.Pieces.First_Element.Node <= Doc.Info.Last_Index
           and then Doc.Info (B.Pieces.First_Element.Node).Style.Italic
         then
            return B.Width / 2.0 + 0.1 * B.Height;
         end if;
         return B.Width / 2.0;
      end Attachment;

      --  A base with what goes under and over it, either absent (0).
      function Limits (Node : Positive; Under, Over : Natural; C : Context) return Box is
         Kids : constant Index_List := Children (Doc, Node);
         E : constant Float := Em * Scale_Of (C);
         Base : constant Box := (if Kids'Length >= 1 then Lay (Kids (1), C) else (others => <>));
         Accent_Over : constant Boolean := XML.Get (Doc.Tree (Node), "accent") = "true"
           or else (Over /= 0 and then Named (Doc, Over, "mo")
                    and then First_Of (Token_Text (Doc, Over)) in 16#5E# | 16#7E# | 16#AF# | 16#2C6# | 16#2DC#
                      | 16#2D9# | 16#A8# | 16#2192# | 16#20D7# | 16#203E# | 16#300# .. 16#36F# | 16#2C7# | 16#2D8#
                      | 16#B4# | 16#60#);
         Accent_Under : constant Boolean := XML.Get (Doc.Tree (Node), "accentunder") = "true";
         Large : constant Boolean := Kids'Length >= 1 and then Large_Operator (Kids (1));
         Movable : constant Boolean := Large and then XML.Get (Doc.Tree (Node), "movablelimits") /= "false";
      begin
         --  Inline, a large operator takes its limits as scripts.
         if Movable and then not C.Display then
            return Scripts (Base, Under, Over, C, Large => True);
         end if;
         declare
            Line_Over : constant Boolean := Over /= 0 and then Named (Doc, Over, "mo")
              and then First_Of (Token_Text (Doc, Over)) in 16#AF# | 16#203E# | 16#5F# | 16#2015# | 16#2014#;
            Line_Under : constant Boolean := Under /= 0 and then Named (Doc, Under, "mo")
              and then First_Of (Token_Text (Doc, Under)) in 16#5F# | 16#AF# | 16#203E# | 16#2015# | 16#2014#;
            Low : Box :=
              (if Under = 0 or else Line_Under then (others => <>)
               else Lay (Under, (if Accent_Under then C else Script (C))));
            High : Box :=
              (if Over = 0 or else Line_Over then (others => <>)
               else Lay (Over, (if Accent_Over then C else Script (C))));
            Lean : constant Float := (if Large then Italic_Of (Base) else 0.0);
            T_Over : constant Float := Float'Max (1.0, E * K (Overbar_Rule_Thickness, 0.06));
            T_Under : constant Float := Float'Max (1.0, E * K (Underbar_Rule_Thickness, 0.06));
            Width : Float;
            Result : Box;
            Base_X : Float;
         begin
            --  A stretchy operator over or under the base grows to its width.
            if Over /= 0 and then not Line_Over and then Named (Doc, Over, "mo")
              and then XML.Get (Doc.Tree (Over), "stretchy") /= "false"
            then
               Grow (High, False, Base.Width, False);
            end if;
            if Under /= 0 and then not Line_Under and then Named (Doc, Under, "mo")
              and then XML.Get (Doc.Tree (Under), "stretchy") /= "false"
            then
               Grow (Low, False, Base.Width, False);
            end if;
            Width := Float'Max (Base.Width, Float'Max (Low.Width + Lean / 2.0, High.Width + Lean / 2.0));
            Base_X := (Width - Base.Width) / 2.0;
            Result := (Width => Width, Height => Base.Height, Depth => Base.Depth, Pieces => <>);
            Place (Result, Base, Base_X, 0.0);
            if Line_Over then
               declare
                  Gap : constant Float := K (Overbar_Vertical_Gap, 0.1) * E;
               begin
                  Result.Pieces.Append (Rule (Over, Base_X, Base.Width, Base.Height + Gap + T_Over / 2.0, T_Over));
                  Result.Height := Base.Height + Gap + T_Over + K (Overbar_Extra_Ascender, 0.05) * E;
               end;
            elsif Over /= 0 then
               declare
                  Gap : constant Float := (if Accent_Over then 0.05 else 0.12) * E;
                  --  An accent's ink is drawn above a lowercase letter, an
                  --  arrow's about the math axis: either set on the base.
                  Mark : constant Natural := (if Accent_Over then First_Of (Token_Text (Doc, Over)) else 0);
                  Bottom : constant Float :=
                    (if Mark in 16#2190# .. 16#21FF# | 16#20D7# | 16#27F5# .. 16#27FA# then 0.15 else 0.55);
                  Rise : constant Float :=
                    (if Has_Face and then Accent_Over then Float'Max (0.0, Base.Height + Gap - Ink_Bottom (High))
                     elsif Accent_Over then Float'Max (0.0, Base.Height + Gap - Bottom * E)
                     elsif Has_Face and then Large then
                       Base.Height + Float'Max (K (Upper_Limit_Gap_Min, 0.0) * E + High.Depth,
                                                K (Upper_Limit_Baseline_Rise_Min, 0.0) * E)
                     elsif Has_Face then Base.Height + K (Stretch_Stack_Gap_Below_Min, 0.0) * E + High.Depth
                     else Base.Height + Gap + High.Depth);
                  X : constant Float :=
                    (if Accent_Over and then Has_Face then Base_X + Attachment (Base) - Attachment (High)
                     else (Width - High.Width) / 2.0 + Lean / 2.0);
               begin
                  Place (Result, High, X, Rise);
                  Result.Height := Float'Max (Result.Height, Rise + High.Height);
               end;
            end if;
            if Line_Under then
               declare
                  Gap : constant Float := K (Underbar_Vertical_Gap, 0.1) * E;
               begin
                  Result.Pieces.Append (Rule (Under, Base_X, Base.Width, -(Base.Depth + Gap + T_Under / 2.0),
                                              T_Under));
                  Result.Depth := Base.Depth + Gap + T_Under + K (Underbar_Extra_Descender, 0.05) * E;
               end;
            elsif Under /= 0 then
               declare
                  Drop : constant Float :=
                    (if Has_Face and then Large then
                        Base.Depth + Float'Max (K (Lower_Limit_Gap_Min, 0.0) * E + Low.Height,
                                                K (Lower_Limit_Baseline_Drop_Min, 0.0) * E)
                     elsif Has_Face and then not Accent_Under then
                        Base.Depth + K (Stretch_Stack_Gap_Above_Min, 0.0) * E + Low.Height
                     else Base.Depth + (if Accent_Under then 0.02 else 0.12) * E + Low.Height);
               begin
                  Place (Result, Low, (Width - Low.Width) / 2.0 - Lean / 2.0, -Drop);
                  Result.Depth := Float'Max (Result.Depth, Drop + Low.Depth);
               end;
            end if;
            return Result;
         end;
      end Limits;

      --  A root: the radical sign grown to its radicand, a line over that,
      --  and an index (0 for none) above the sign's left.
      function Face_Radical (Node : Positive; Inner : Box; Index : Natural; C : Context) return Box is
         S : constant Float := Scale_Of (C);
         E : constant Float := Em * S;
         T : constant Float := Float'Max (1.0, E * K (Radical_Rule_Thickness, 0.06));
         Gap : constant Float :=
           E * K ((if C.Display then Radical_Display_Style_Vertical_Gap else Radical_Vertical_Gap), 0.1);
         At_Byte : constant Natural := (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0);
         Sign : Box := Face_Box (Face_Glyph (16#221A#), 16#221A#, Node, At_Byte, At_Byte, S);
         Top : constant Float := Inner.Height + Gap + T;  --  The rule's top, where the sign ends.
         Raised : constant Box := (if Index = 0 then (others => <>)
                                   else Lay (Index, (Level => C.Level + 2, Display => False)));
         Result : Box;
      begin
         --  As tall as the radicand, the gap and the rule; from its bottom up.
         if not Grown (Sign, True, Inner.Height + Inner.Depth + Gap + T, False) then
            declare
               I : constant Ink := Ink_Of (Sign.Pieces.First_Element.Glyph);
               Px : constant Float := Size_Of (Node) * S / Units;
            begin
               Sign.Pieces (1).Rise := -I.Y_Min * Px;
               Sign.Height := (I.Y_Max - I.Y_Min) * Px;
               Sign.Depth := 0.0;
            end;
         end if;
         declare
            Lift : constant Float := Top - Sign.Height;  --  The sign's bottom.
            Before : constant Float := (if Index = 0 then 0.0 else K (Radical_Kern_Before_Degree, 0.0) * E);
            After : constant Float := (if Index = 0 then 0.0 else K (Radical_Kern_After_Degree, 0.0) * E);
            Sign_X : constant Float := Float'Max (0.0, Before + Raised.Width + After);
            Body_X : constant Float := Sign_X + Sign.Width;
         begin
            if Index /= 0 then
               declare
                  Bottom : constant Float := Lift + Sign.Height
                    * Float (Math_Constant (Face.all, Radical_Degree_Bottom_Raise_Percent)) / 100.0;
                  Index_Rise : constant Float := Bottom + Raised.Depth;
               begin
                  Place (Result, Raised, Float'Max (0.0, Before), Index_Rise);
                  Result.Height := Float'Max (Result.Height, Index_Rise + Raised.Height);
               end;
            end if;
            Place (Result, Sign, Sign_X, Lift);
            Place (Result, Inner, Body_X, 0.0);
            Result.Pieces.Append (Rule (Node, Body_X - 0.02 * E, Inner.Width + 0.02 * E, Top - T / 2.0, T));
            Result.Width := Float'Max (Body_X + Inner.Width, Float'Max (0.0, Before) + Raised.Width);
            Result.Height := Float'Max (Result.Height, Top + K (Radical_Extra_Ascender, 0.05) * E);
            Result.Depth := Float'Max (Inner.Depth, -Lift);
         end;
         return Result;
      end Face_Radical;

      function Plain_Radical (Node : Positive; Inner : Box; Index : Natural; C : Context) return Box is
         S : constant Float := Scale_Of (C);
         E : constant Float := Em * S;
         T : constant Float := Float'Max (1.0, E * 0.06);
         Gap : constant Float := (if C.Display then 0.15 else 0.1) * E;
         Needed : constant Float := Inner.Height + Gap + T + Inner.Depth;
         F : constant Float := Float'Min (6.0, Float'Max (1.0, Needed / (0.95 * E)));
         Sign_Width : constant Float := Advance (16#221A#, Node) * S * F;
         --  The sign's top, 0.8 of its size above its baseline, meets the line.
         Sign_Rise : constant Float := Inner.Height + Gap + T - 0.8 * E * F;
         Raised : constant Box := (if Index = 0 then (others => <>)
                                   else Lay (Index, (Level => C.Level + 2, Display => False)));
         Offset : constant Float := (if Index = 0 then 0.0 else Float'Max (0.0, Raised.Width - 0.5 * Sign_Width));
         Result : Box :=
           (Width => Offset + Sign_Width + Inner.Width + 0.08 * E, Height => Inner.Height + Gap + T + 0.05 * E,
            Depth => Float'Max (Inner.Depth, 0.15 * E * F - Sign_Rise), Pieces => <>);
         At_Byte : constant Natural := (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0);
      begin
         if Index /= 0 then
            declare
               Index_Rise : constant Float := Sign_Rise + 0.45 * E * F + Raised.Depth;
            begin
               Place (Result, Raised, Float'Max (0.0, 0.5 * Sign_Width - Raised.Width), Index_Rise);
               Result.Height := Float'Max (Result.Height, Index_Rise + Raised.Height);
            end;
         end if;
         Result.Pieces.Append (Piece'(Codepoint => 16#221A#, Glyph => 0, Node => Node, First => At_Byte,
                                      Limit => At_Byte,
                                X => Offset, Rise => Sign_Rise, Advance => Sign_Width, Scale => S * F));
         Place (Result, Inner, Offset + Sign_Width, 0.0);
         Result.Pieces.Append (Rule (Node, Offset + Sign_Width - 0.02 * E, Inner.Width + 0.1 * E,
                                     Inner.Height + Gap + T / 2.0, T));
         return Result;
      end Plain_Radical;

      function Radical (Node : Positive; Inner : Box; Index : Natural; C : Context) return Box is
        (if Face_Glyph (16#221A#) /= 0 then Face_Radical (Node, Inner, Index, C)
         else Plain_Radical (Node, Inner, Index, C));

      --  The Index'th word of a space-separated list, its last for any after it; "" for none.
      function Word_Of (List : String; Index : Positive) return String is
         Words : Natural := 0;
         I : Natural := List'First;
         Last_Start, Last_End : Natural := 0;
      begin
         while I <= List'Last loop
            if List (I) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR then
               I := I + 1;
            else
               declare
                  Start : constant Positive := I;
               begin
                  while I <= List'Last and then List (I) not in ' ' | ASCII.HT | ASCII.LF | ASCII.CR loop
                     I := I + 1;
                  end loop;
                  Words := Words + 1;
                  Last_Start := Start;
                  Last_End := I - 1;
                  if Words = Index then
                     return List (Start .. I - 1);
                  end if;
               end;
            end if;
         end loop;
         return (if Words = 0 then "" else List (Last_Start .. Last_End));
      end Word_Of;

      --  A line along or around a table: solid, dashed or none, each a rule.
      procedure Line (Into : in out Box; Node : Positive; Kind : String; X, Rise, Long, T : Float;
                      Across : Boolean) is
         Dash : constant Float := 3.0 * T + 2.0;
         Gap : constant Float := 2.0 * T + 2.0;
         At_Offset : Float := 0.0;
      begin
         if Kind = "solid" then
            Into.Pieces.Append (if Across then Rule (Node, X, Long, Rise, T) else Post (Node, X, Rise, Long, T));
         elsif Kind = "dashed" then
            while At_Offset < Long loop
               declare
                  Piece_Long : constant Float := Float'Min (Dash, Long - At_Offset);
               begin
                  Into.Pieces.Append
                    (if Across then Rule (Node, X + At_Offset, Piece_Long, Rise, T)
                     else Post (Node, X, Rise + At_Offset, Piece_Long, T));
               end;
               At_Offset := At_Offset + Dash + Gap;
               exit when Natural (Into.Pieces.Length) > 20_000;
            end loop;
         end if;
      end Line;

      --  A table: its cells in columns as wide as their widest, rows as
      --  tall as their tallest, centred on the axis. columnalign, rowalign
      --  (of the table, a row, a cell), columnspacing, rowspacing,
      --  columnlines, rowlines, frame, framespacing, equalrows, equalcolumns
      --  and align as MathML gives them.
      function Table (Node : Positive; C : Context) return Box is
         Rows : constant Index_List := Children (Doc, Node);
         S : constant Float := Scale_Of (C);
         E : constant Float := Em * S;
         T : constant Float := Float'Max (1.0, E * K (Fraction_Rule_Thickness, 0.06));
         function Attribute (Element : Positive; Name : String) return String is (XML.Get (Doc.Tree (Element), Name));
         Frame : constant String := Attribute (Node, "frame");
         Framed : constant Boolean := Frame in "solid" | "dashed";
         Frame_X : constant Float :=
           (if Framed then Length (Word_Of (Attribute (Node, "framespacing"), 1), S, 0.4 * E) else 0.0);
         Frame_Y : constant Float :=
           (if Framed then Length (Word_Of (Attribute (Node, "framespacing"), 2), S, 0.25 * E) else 0.0);
         Columns : Natural := 0;
         Result : Box;
      begin
         for R of Rows loop
            Columns := Natural'Max (Columns, Children (Doc, R)'Length
                                      - (if Named (Doc, R, "mlabeledtr") then 1 else 0));
         end loop;
         declare
            type Grid is array (Rows'Range, 1 .. Natural'Max (1, Columns)) of Box;
            type Kinds is array (Rows'Range, 1 .. Natural'Max (1, Columns)) of Natural;
            Cells : Grid;
            Cell_Node : Kinds := [others => [others => 0]];
            Widths : array (1 .. Natural'Max (1, Columns)) of Float := [others => 0.0];
            Ups, Downs : array (Rows'Range) of Float := [others => 0.0];
            Total, Top, X : Float := 0.0;
            --  A cell's alignment: its own, else its row's, else the table's, word by column or row.
            function Align (Row, Column : Positive; Name : String; Default : String) return String is
               Own : constant String := (if Cell_Node (Row, Column) = 0 then ""
                                         else Attribute (Cell_Node (Row, Column), Name));
               Of_Row : constant String := Attribute (Rows (Row), Name);
               Of_Table : constant String := Attribute (Node, Name);
            begin
               if Own /= "" then
                  return Word_Of (Own, 1);
               elsif Of_Row /= "" then
                  return Word_Of (Of_Row, (if Name = "columnalign" then Column else 1));
               elsif Of_Table /= "" then
                  return Word_Of (Of_Table, (if Name = "columnalign" then Column else Row - Rows'First + 1));
               end if;
               return Default;
            end Align;
            function Column_Gap (After : Positive) return Float is
              (Length (Word_Of (Attribute (Node, "columnspacing"), After), S, 0.8 * E));
            function Row_Gap (After : Positive) return Float is
              (Length (Word_Of (Attribute (Node, "rowspacing"), After), S, 0.5 * E));
            Axis_Up : constant Float := Axis * E;
         begin
            for I in Rows'Range loop
               declare
                  Kids : constant Index_List := Children (Doc, Rows (I));
                  --  An mlabeledtr's label is its first cell: not drawn.
                  First : constant Positive := Kids'First + (if Named (Doc, Rows (I), "mlabeledtr") then 1 else 0);
               begin
                  for J in First .. Kids'Last loop
                     declare
                        Column : constant Positive := J - First + 1;
                        Cell_Kids : constant Index_List :=
                          (if Named (Doc, Kids (J), "mtd") then Children (Doc, Kids (J)) else [1 => Kids (J)]);
                     begin
                        exit when Column > Columns;
                        Cells (I, Column) := Row (Cell_Kids, C, Kids (J));
                        Cell_Node (I, Column) := (if Named (Doc, Kids (J), "mtd") then Kids (J) else 0);
                        Widths (Column) := Float'Max (Widths (Column), Cells (I, Column).Width);
                        Ups (I) := Float'Max (Ups (I), Cells (I, Column).Height);
                        Downs (I) := Float'Max (Downs (I), Cells (I, Column).Depth);
                     end;
                  end loop;
               end;
            end loop;
            if Attribute (Node, "equalcolumns") = "true" then
               declare
                  Widest : Float := 0.0;
               begin
                  for W of Widths loop
                     Widest := Float'Max (Widest, W);
                  end loop;
                  Widths := [others => Widest];
               end;
            end if;
            if Attribute (Node, "equalrows") = "true" then
               declare
                  Tallest : Float := 0.0;
               begin
                  for I in Rows'Range loop
                     Tallest := Float'Max (Tallest, Ups (I) + Downs (I));
                  end loop;
                  for I in Rows'Range loop
                     Ups (I) := Ups (I) + (Tallest - Ups (I) - Downs (I)) / 2.0;
                     Downs (I) := Tallest - Ups (I);
                  end loop;
               end;
            end if;
            for I in Rows'Range loop
               Total := Total + Ups (I) + Downs (I) + (if I > Rows'First then Row_Gap (I - Rows'First) else 0.0);
            end loop;
            Total := Total + 2.0 * Frame_Y;
            --  Where the table's baseline is: the axis at its middle, else as align says.
            declare
               How : constant String := Word_Of (Attribute (Node, "align"), 1);
               Row_Number : constant String := Word_Of (Attribute (Node, "align"), 2);
               Chosen : Integer := 0;
               Base_Top : Float := Axis_Up + Total / 2.0;  --  The table's top above the baseline.
            begin
               if Row_Number /= "" then
                  begin
                     Chosen := Integer'Value (Row_Number);
                  exception
                     when Constraint_Error => Chosen := 0;
                  end;
                  if Chosen < 0 then
                     Chosen := Rows'Length + 1 + Chosen;
                  end if;
                  if Chosen not in 1 .. Rows'Length then
                     Chosen := 0;
                  end if;
               end if;
               if Chosen /= 0 then
                  --  Relative to that row.
                  declare
                     Above : Float := Frame_Y;
                  begin
                     for I in Rows'First .. Rows'First + Chosen - 2 loop
                        Above := Above + Ups (I) + Downs (I) + Row_Gap (I - Rows'First + 1);
                     end loop;
                     declare
                        R : constant Positive := Rows'First + Chosen - 1;
                     begin
                        Base_Top := (if How = "top" then Above
                                     elsif How = "bottom" then Above + Ups (R) + Downs (R)
                                     elsif How = "center" then Above + (Ups (R) + Downs (R)) / 2.0 + Axis_Up
                                     else Above + Ups (R));
                     end;
                  end;
               elsif How = "top" then
                  Base_Top := 0.0;
               elsif How = "bottom" then
                  Base_Top := Total;
               elsif How = "center" then
                  Base_Top := Total / 2.0;
               elsif How = "baseline" then
                  Base_Top := Total / 2.0;
               end if;
               Top := Base_Top - Frame_Y;
               Result.Height := Base_Top;
               Result.Depth := Total - Base_Top;
            end;
            declare
               Table_Top : constant Float := Result.Height;
               Inner_Width : Float := 0.0;
               Rule_Rises : array (Rows'Range) of Float := [others => 0.0];
               Column_Xs : array (Widths'Range) of Float := [others => 0.0];
            begin
               for J in Widths'Range loop
                  Inner_Width := Inner_Width + Widths (J) + (if J > Widths'First then Column_Gap (J - 1) else 0.0);
               end loop;
               for I in Rows'Range loop
                  Top := Top - Ups (I);
                  X := Frame_X;
                  for J in Widths'Range loop
                     Column_Xs (J) := X;
                     declare
                        Horizontal : constant String := Align (I, J, "columnalign", "center");
                        Vertical : constant String := Align (I, J, "rowalign", "baseline");
                        Cell : Box renames Cells (I, J);
                        Cell_X : constant Float :=
                          (if Horizontal = "left" then X elsif Horizontal = "right" then X + Widths (J) - Cell.Width
                           else X + (Widths (J) - Cell.Width) / 2.0);
                        Cell_Rise : constant Float :=
                          (if Vertical = "top" then Top + Ups (I) - Cell.Height
                           elsif Vertical = "bottom" then Top - Downs (I) + Cell.Depth
                           elsif Vertical = "center" then
                             Top + (Ups (I) - Downs (I)) / 2.0 - (Cell.Height - Cell.Depth) / 2.0
                           elsif Vertical = "axis" then Top + (Ups (I) - Downs (I)) / 2.0 - Axis_Up
                           else Top);
                     begin
                        Place (Result, Cell, Cell_X, Cell_Rise);
                     end;
                     X := X + Widths (J) + (if J < Widths'Last then Column_Gap (J) else 0.0);
                  end loop;
                  Top := Top - Downs (I);
                  if I < Rows'Last then
                     Rule_Rises (I) := Top - Row_Gap (I - Rows'First + 1) / 2.0;
                     Top := Top - Row_Gap (I - Rows'First + 1);
                  end if;
               end loop;
               Result.Width := Inner_Width + 2.0 * Frame_X;
               --  Lines between rows and between columns, and the frame.
               if Attribute (Node, "rowlines") /= "" then
                  for I in Rows'First .. Rows'Last - 1 loop
                     Line (Result, Node, Word_Of (Attribute (Node, "rowlines"), I - Rows'First + 1), 0.0,
                           Rule_Rises (I), Result.Width, T, True);
                  end loop;
               end if;
               if Attribute (Node, "columnlines") /= "" then
                  for J in Widths'First .. Widths'Last - 1 loop
                     Line (Result, Node, Word_Of (Attribute (Node, "columnlines"), J),
                           Column_Xs (J) + Widths (J) + Column_Gap (J) / 2.0 - T / 2.0,
                           -Result.Depth, Result.Height + Result.Depth, T, False);
                  end loop;
               end if;
               if Framed then
                  Line (Result, Node, Frame, 0.0, Table_Top - T / 2.0, Result.Width, T, True);
                  Line (Result, Node, Frame, 0.0, -Result.Depth + T / 2.0, Result.Width, T, True);
                  Line (Result, Node, Frame, 0.0, -Result.Depth, Result.Height + Result.Depth, T, False);
                  Line (Result, Node, Frame, Result.Width - T, -Result.Depth, Result.Height + Result.Depth, T,
                        False);
               end if;
            end;
         end;
         return Result;
      end Table;

      function Fenced (Node : Positive; C : Context) return Box is
         S : constant Float := Scale_Of (C);
         E : XML.Element renames Doc.Tree (Node);
         Open : constant String := (if XML.Get (E, "open") /= "" then XML.Get (E, "open") else "(");
         Close : constant String := (if XML.Get (E, "close") /= "" then XML.Get (E, "close") else ")");
         Separators : constant String :=
           Ada.Strings.Fixed.Trim ((if (for some F of E.Fields => F.URI = "" and then F.Name = "separators")
                                    then XML.Get (E, "separators") else ","), Ada.Strings.Both);
         Kids : constant Index_List := Children (Doc, Node);
         Inner : Box;
      begin
         for I in Kids'Range loop
            declare
               Part : constant Box := Lay (Kids (I), C);
            begin
               Place (Inner, Part, Inner.Width, 0.0);
               Inner.Width := Inner.Width + Part.Width;
               Inner.Height := Float'Max (Inner.Height, Part.Height);
               Inner.Depth := Float'Max (Inner.Depth, Part.Depth);
            end;
            if I < Kids'Last and then Separators /= "" then
               declare
                  Sep : constant Box := Drawn (First_Of (Separators), Node, S);
               begin
                  Place (Inner, Sep, Inner.Width, 0.0);
                  Inner.Width := Inner.Width + Sep.Width + 3.0 * Em * S / 18.0;
               end;
            end if;
         end loop;
         declare
            Left : Box := (if Open = "" then (others => <>) else Drawn (First_Of (Open), Node, S));
            Right : Box := (if Close = "" then (others => <>) else Drawn (First_Of (Close), Node, S));
            Result : Box;
         begin
            Stretch (Left, Inner.Height, Inner.Depth, S);
            Stretch (Right, Inner.Height, Inner.Depth, S);
            Place (Result, Left, 0.0, 0.0);
            Place (Result, Inner, Left.Width, 0.0);
            Place (Result, Right, Left.Width + Inner.Width, 0.0);
            Result.Width := Left.Width + Inner.Width + Right.Width;
            Result.Height := Float'Max (Inner.Height, Float'Max (Left.Height, Right.Height));
            Result.Depth := Float'Max (Inner.Depth, Float'Max (Left.Depth, Right.Depth));
            return Result;
         end;
      end Fenced;


      --  A line of dots from (X1, R1) to (X2, R2): diagonal strikes and circles.
      procedure Dots (Into : in out Box; Node : Positive; X1, R1, X2, R2, T : Float) is
         Long : constant Float := Float'Max (abs (X2 - X1), abs (R2 - R1));
         Count : constant Positive := Positive (Float'Max (1.0, Float'Min (400.0, Long / Float'Max (0.5, T * 0.6))));
      begin
         for K in 0 .. Count loop
            declare
               F : constant Float := Float (K) / Float (Count);
            begin
               Into.Pieces.Append (Rule (Node, X1 + (X2 - X1) * F - T / 2.0, T, R1 + (R2 - R1) * F, T));
            end;
         end loop;
      end Dots;

      --  A row of nothing: what an element draws when it is empty.
      Empty : constant Box := (others => <>);

      --  menclose: its content with lines about it, as notation lists.
      function Enclose (Node : Positive; Inner : Box; C : Context) return Box is
         E : constant Float := Em * Scale_Of (C);
         T : constant Float := Float'Max (1.0, E * 0.06);
         Given : constant String := Ada.Strings.Fixed.Trim (XML.Get (Doc.Tree (Node), "notation"), Ada.Strings.Both);
         Notation : constant String := " " & (if Given = "" then "longdiv" else Given) & " ";
         function Has (Word : String) return Boolean is
           (Ada.Strings.Fixed.Index (Notation, " " & Word & " ") > 0
            or else Ada.Strings.Fixed.Index (Notation, ASCII.HT & Word & " ") > 0);
         Rounded : constant Boolean := Has ("roundedbox") and then not Has ("box");
         Frame : constant Boolean := Has ("box");
         Circle : constant Boolean := Has ("circle");
         Left : constant Boolean := Frame or else Has ("left");
         Right : constant Boolean := Frame or else Has ("right") or else Has ("actuarial") or else Has ("madruwb");
         Top : constant Boolean := Frame or else Has ("top") or else Has ("actuarial") or else Has ("longdiv");
         Bottom : constant Boolean := Frame or else Has ("bottom") or else Has ("madruwb")
           or else Has ("phasorangle");
         Bracket : Box := (if Has ("longdiv") then Drawn (Character'Pos (')'), Node, Scale_Of (C)) else Empty);
         Pad : constant Float := (if Circle then 0.3 * E else 0.15 * E);
         Lead : constant Float := (if Has ("longdiv") then 0.0 else Pad) + (if Has ("phasorangle") then 0.6 * E
                                                                            else 0.0);
         Up : constant Float := Inner.Height + Pad;
         Down : constant Float := Inner.Depth + Pad;
         Result : Box;
      begin
         if Has ("radical") then
            return Radical (Node, Inner, 0, C);
         end if;
         if Has ("longdiv") then
            Stretch (Bracket, Up, Down, Scale_Of (C));
            Place (Result, Bracket, 0.0, 0.0);
         end if;
         declare
            X0 : constant Float := Bracket.Width;
            Width : constant Float := Lead + Inner.Width + Pad;
            X1 : constant Float := X0 + Width;
         begin
            Place (Result, Inner, X0 + Lead, 0.0);
            if Top then
               Result.Pieces.Append (Rule (Node, X0, Width, Up, T));
            end if;
            if Bottom then
               Result.Pieces.Append (Rule (Node, X0, Width, -Down, T));
            end if;
            if Left then
               Result.Pieces.Append (Post (Node, X0 - T / 2.0, -Down - T / 2.0, Up + Down + T, T));
            end if;
            if Right then
               Result.Pieces.Append (Post (Node, X1 - T / 2.0, -Down - T / 2.0, Up + Down + T, T));
            end if;
            if Has ("horizontalstrike") then
               Result.Pieces.Append (Rule (Node, X0, Width, Axis * E, T));
            end if;
            if Has ("verticalstrike") then
               Result.Pieces.Append (Post (Node, X0 + Width / 2.0 - T / 2.0, -Down, Up + Down, T));
            end if;
            if Has ("updiagonalstrike") or else Has ("updiagonalarrow") then
               Dots (Result, Node, X0, -Down, X1, Up, T);
            end if;
            if Has ("downdiagonalstrike") then
               Dots (Result, Node, X0, Up, X1, -Down, T);
            end if;
            if Has ("phasorangle") then
               Dots (Result, Node, X0, -Down, X0 + 0.6 * E, Up, T);
            end if;
            if Rounded then
               --  Sides shortened by the corners' radius, the corners quarter circles.
               declare
                  Radius : constant Float := Float'Min (0.3 * E, Float'Min ((Up + Down) / 2.0, Width / 2.0));
                  Steps : constant := 12;
                  procedure Corner (CX, CR, From : Float) is
                     function X_At (K : Natural) return Float is
                       (CX + Radius * Cos (From + Float (K) * Ada.Numerics.Pi / 2.0 / Float (Steps)));
                     function R_At (K : Natural) return Float is
                       (CR + Radius * Sin (From + Float (K) * Ada.Numerics.Pi / 2.0 / Float (Steps)));
                  begin
                     for K in 0 .. Steps - 1 loop
                        Dots (Result, Node, X_At (K), R_At (K), X_At (K + 1), R_At (K + 1), T);
                     end loop;
                  end Corner;
               begin
                  Result.Pieces.Append (Rule (Node, X0 + Radius, Width - 2.0 * Radius, Up, T));
                  Result.Pieces.Append (Rule (Node, X0 + Radius, Width - 2.0 * Radius, -Down, T));
                  Result.Pieces.Append (Post (Node, X0 - T / 2.0, -Down + Radius, Up + Down - 2.0 * Radius, T));
                  Result.Pieces.Append (Post (Node, X1 - T / 2.0, -Down + Radius, Up + Down - 2.0 * Radius, T));
                  Corner (X1 - Radius, Up - Radius, 0.0);
                  Corner (X0 + Radius, Up - Radius, Ada.Numerics.Pi / 2.0);
                  Corner (X0 + Radius, -Down + Radius, Ada.Numerics.Pi);
                  Corner (X1 - Radius, -Down + Radius, 1.5 * Ada.Numerics.Pi);
               end;
            end if;
            if Circle then
               declare
                  CX : constant Float := X0 + Width / 2.0;
                  CR : constant Float := (Up - Down) / 2.0;
                  RX : constant Float := Width / 2.0;
                  RY : constant Float := (Up + Down) / 2.0;
                  Steps : constant := 96;
                  function X_At (K : Natural) return Float is
                    (CX + RX * Cos (Float (K) * 2.0 * Ada.Numerics.Pi / Float (Steps)));
                  function R_At (K : Natural) return Float is
                    (CR + RY * Sin (Float (K) * 2.0 * Ada.Numerics.Pi / Float (Steps)));
               begin
                  for K in 0 .. Steps - 1 loop
                     Dots (Result, Node, X_At (K), R_At (K), X_At (K + 1), R_At (K + 1), T);
                  end loop;
               end;
            end if;
            Result.Width := X1 + (if Right or else Circle or else Rounded then T else 0.0);
            Result.Height := Float'Max (Bracket.Height, Up + (if Top or else Circle or else Rounded then T else 0.0));
            Result.Depth := Float'Max (Bracket.Depth, Down + (if Bottom or else Circle or else Rounded then T
                                                              else 0.0));
         end;
         return Result;
      end Enclose;

      Depth_Left : Natural := 64;  --  How deep elements nest before the rest is a row of nothing.

      --  The rows of an mstack or of an mlongdiv after its divisor and
      --  result, right aligned, the first on the baseline and the rest under
      --  it: msline a line across, mscarries smaller over the row after it,
      --  msgroup its rows.
      function Stack (Owner : Positive; Rows : Index_List; C : Context) return Box is
         S : constant Float := Scale_Of (C);
         E : constant Float := Em * S;
         T_Default : constant Float := Float'Max (1.0, E * 0.06);
         Gap : constant Float := 0.12 * E;
         function Owner_Attribute (Name : String) return String is
           (Ada.Strings.Fixed.Trim (XML.Get (Doc.Tree (Owner), Name), Ada.Strings.Both));
         Stack_Align : constant String :=
           (if Owner_Attribute ("stackalign") /= "" then Owner_Attribute ("stackalign") else "decimalpoint");
         Char_Align : constant String :=
           (if Owner_Attribute ("charalign") /= "" then Owner_Attribute ("charalign") else "right");
         Spacing : constant String := Owner_Attribute ("charspacing");
         Column_Gap : constant Float :=
           (if Spacing = "loose" then 0.2 * E elsif Spacing = "tight" then 0.0
            elsif Spacing = "" or else Spacing = "medium" then 0.1 * E else Length (Spacing, S, 0.1 * E));
         Point : constant Natural :=
           (if Owner_Attribute ("decimalpoint") /= "" then Character'Pos (Owner_Attribute ("decimalpoint") (1))
            else Character'Pos ('.'));
         Max_Cells : constant := 400;
         type Strike is (Up_Strike, Down_Strike, Vertical_Strike, Horizontal_Strike);
         type Cell is record
            Set : Box;
            Decimal : Boolean := False;
            Strikes : Natural := 0;  --  For a carry: which strikes cross out the digit under it, as bits.
            Location : Natural := 0;  --  For a carry: 0 above, 1 below, 2 to 5 nw, ne, sw, se.
            Column : Integer := 0;
         end record;
         package Cell_Vectors is new Ada.Containers.Vectors (Positive, Cell);
         type Line_Kind is (Text_Line, Rule_Line, Carry_Line);
         type Line is record
            Kind : Line_Kind := Text_Line;
            Cells : Cell_Vectors.Vector;
            Node : Positive := 1;
            Position : Integer := 0;
            --  A rule's columns (0 the stack's width), overhangs and thickness.
            Columns : Natural := 0;
            Left_Over, Right_Over : Float := 0.0;
            Thickness : Float := 0.0;
            Below : Boolean := False;  --  Carries below the next row rather than above it.
            Height, Depth : Float := 0.0;
         end record;
         package Line_Vectors is new Ada.Containers.Vectors (Positive, Line);
         Lines : Line_Vectors.Vector;
         Total_Cells : Natural := 0;

         --  A column count or shift, within what a stack can hold.
         function Number (Text : String) return Integer is
         begin
            return (if Text = "" then 0 else Integer'Max (-Max_Cells, Integer'Min (Max_Cells, Integer'Value (Text))));
         exception
            when Constraint_Error => return 0;
         end Number;

         --  The cells of element N: an mn's characters one each, an msrow's
         --  children's, none an empty one, anything else one.
         procedure Cells_Of (N : Positive; Context_Of : Context; Into : in out Cell_Vectors.Vector) is
         begin
            if Total_Cells >= Max_Cells then
               return;
            end if;
            if Named (Doc, N, "mn") then
               declare
                  Set : constant Box := Token (N, Context_Of);
               begin
                  for P of Set.Pieces loop
                     exit when Total_Cells >= Max_Cells;
                     Total_Cells := Total_Cells + 1;
                     Into.Append (Cell'(Set => (Width => P.Advance, Height => Set.Height, Depth => Set.Depth,
                                                Pieces => Piece_Vectors.To_Vector ((P with delta X => 0.0), 1)),
                                        Decimal => P.Codepoint = Point, others => <>));
                  end loop;
               end;
            elsif Named (Doc, N, "msrow") then
               for K of Children (Doc, N) loop
                  Cells_Of (K, Context_Of, Into);
               end loop;
            elsif Named (Doc, N, "none") then
               Total_Cells := Total_Cells + 1;
               Into.Append (Cell'(others => <>));
            else
               Total_Cells := Total_Cells + 1;
               Into.Append (Cell'(Set => Lay (N, Context_Of), others => <>));
            end if;
         end Cells_Of;

         function Strikes_Of (Text : String) return Natural is
            Result : Natural := 0;
         begin
            if Ada.Strings.Fixed.Index (Text, "updiagonalstrike") > 0 then
               Result := Result + 2 ** Strike'Pos (Up_Strike);
            end if;
            if Ada.Strings.Fixed.Index (Text, "downdiagonalstrike") > 0 then
               Result := Result + 2 ** Strike'Pos (Down_Strike);
            end if;
            if Ada.Strings.Fixed.Index (Text, "verticalstrike") > 0 then
               Result := Result + 2 ** Strike'Pos (Vertical_Strike);
            end if;
            if Ada.Strings.Fixed.Index (Text, "horizontalstrike") > 0 then
               Result := Result + 2 ** Strike'Pos (Horizontal_Strike);
            end if;
            return Result;
         end Strikes_Of;

         function Location_Of (Text : String; Default : Natural) return Natural is
           (if Text = "n" then 0 elsif Text = "s" then 1 elsif Text = "nw" then 2 elsif Text = "ne" then 3
            elsif Text = "sw" then 4 elsif Text = "se" then 5 else Default);

         --  The rows of List, a group's shifted by Shift columns a row from Start.
         procedure Gather (List : Index_List; Start, Shift : Integer) is
            Offset : Integer := Start;
         begin
            for N of List loop
               exit when Natural (Lines.Length) >= 200;
               declare
                  Own : constant Integer := Number (XML.Get (Doc.Tree (N), "position"));
                  L : Line;
               begin
                  L.Node := N;
                  L.Position := Integer'Max (-Max_Cells, Integer'Min (Max_Cells, Offset + Own));
                  if Named (Doc, N, "msgroup") then
                     Gather (Children (Doc, N), L.Position, Number (XML.Get (Doc.Tree (N), "shift")));
                     goto Next;
                  elsif Named (Doc, N, "msline") then
                     L.Kind := Rule_Line;
                     L.Columns := Natural'Max (0, Number (XML.Get (Doc.Tree (N), "length")));
                     L.Left_Over := Length (XML.Get (Doc.Tree (N), "leftoverhang"), S, 0.0);
                     L.Right_Over := Length (XML.Get (Doc.Tree (N), "rightoverhang"), S, 0.0);
                     L.Thickness := Float'Max (0.0, Length (XML.Get (Doc.Tree (N), "mslinethickness"), S, T_Default));
                     if XML.Get (Doc.Tree (N), "mslinethickness") = "thin" then
                        L.Thickness := Float'Max (1.0, T_Default / 2.0);
                     elsif XML.Get (Doc.Tree (N), "mslinethickness") = "thick" then
                        L.Thickness := T_Default * 2.0;
                     end if;
                  elsif Named (Doc, N, "mscarries") then
                     L.Kind := Carry_Line;
                     declare
                        Group : constant Natural := Location_Of (XML.Get (Doc.Tree (N), "location"), 0);
                        Group_Cross : constant Natural := Strikes_Of (XML.Get (Doc.Tree (N), "crossout"));
                        Inner : constant Context := Script (C);
                     begin
                        L.Below := Group in 1 | 4 | 5;
                        for K of Children (Doc, N) loop
                           exit when Total_Cells >= Max_Cells;
                           declare
                              Carry : Cell;
                              Kids : constant Index_List :=
                                (if Named (Doc, K, "mscarry") then Children (Doc, K) else [1 => K]);
                           begin
                              Total_Cells := Total_Cells + 1;
                              if not Named (Doc, K, "none") then
                                 Carry.Set := Row (Kids, Inner, K);
                              end if;
                              Carry.Strikes := (if Named (Doc, K, "mscarry")
                                                  and then XML.Get (Doc.Tree (K), "crossout") /= ""
                                                then Strikes_Of (XML.Get (Doc.Tree (K), "crossout")) else Group_Cross);
                              Carry.Location := (if Named (Doc, K, "mscarry")
                                                 then Location_Of (XML.Get (Doc.Tree (K), "location"), Group)
                                                 else Group);
                              L.Cells.Append (Carry);
                           end;
                        end loop;
                     end;
                  else
                     Cells_Of (N, C, L.Cells);
                  end if;
                  Lines.Append (L);
               end;
               <<Next>>
               Offset := Integer'Max (-Max_Cells, Integer'Min (Max_Cells, Offset + Shift));
            end loop;
         end Gather;

         Low, High : Integer := 0;  --  The columns used, the alignment point between -1 and 0.
         Result : Box;
      begin
         Gather (Rows, 0, 0);
         --  Each text row's cells in columns, then each carry row over the
         --  row after it.
         for L of Lines loop
            if L.Kind = Text_Line and then not L.Cells.Is_Empty then
               declare
                  Count : constant Integer := Integer (L.Cells.Length);
                  Point_At : Natural := 0;
                  Base : Integer;
               begin
                  for K in 1 .. Count loop
                     if L.Cells (K).Decimal and then Point_At = 0 then
                        Point_At := K;
                     end if;
                  end loop;
                  Base := (if Stack_Align = "left" then 0
                           elsif Stack_Align = "center" then -(Count / 2)
                           elsif Stack_Align = "right" or else Point_At = 0 then -Count
                           else -Point_At + 1) - L.Position;
                  for K in 1 .. Count loop
                     L.Cells (K).Column := Base + K - 1;
                  end loop;
                  Low := Integer'Min (Low, Base);
                  High := Integer'Max (High, Base + Count - 1);
               end;
            end if;
         end loop;
         for I in 1 .. Lines.Last_Index loop
            if Lines (I).Kind = Carry_Line then
               declare
                  Next : Natural := 0;
               begin
                  for J in I + 1 .. Lines.Last_Index loop
                     if Lines (J).Kind = Text_Line then
                        Next := J;
                        exit;
                     end if;
                  end loop;
                  declare
                     Count : constant Integer := Integer (Lines (I).Cells.Length);
                     Last_Column : constant Integer :=
                       (if Next /= 0 and then not Lines (Next).Cells.Is_Empty
                        then Lines (Next).Cells.Last_Element.Column else -1) - Lines (I).Position;
                  begin
                     for K in 1 .. Count loop
                        Lines (I).Cells (K).Column := Last_Column - (Count - K);
                        Low := Integer'Min (Low, Lines (I).Cells (K).Column);
                        High := Integer'Max (High, Lines (I).Cells (K).Column);
                     end loop;
                  end;
               end;
            end if;
         end loop;
         declare
            Widths : array (Low .. High) of Float := [others => 0.0];
            Starts : array (Low .. High + 1) of Float := [others => 0.0];
            Baseline : Float := 0.0;
            Started : Boolean := False;
            Last_Depth : Float := 0.0;
            Held : Natural := 0;  --  A carry row to place below the next row.
            procedure Text_Row (L : Line; Rise : Float) is
            begin
               for Item of L.Cells loop
                  declare
                     Inside : constant Float :=
                       (if Char_Align = "left" then 0.0
                        elsif Char_Align = "center" then (Widths (Item.Column) - Item.Set.Width) / 2.0
                        else Widths (Item.Column) - Item.Set.Width);
                  begin
                     Place (Result, Item.Set, Starts (Item.Column) + Inside, Rise);
                  end;
               end loop;
            end Text_Row;
            --  A carry row over (or under) the text row at Rise of height Up and depth Down.
            procedure Carries (L : Line; Rise, Up, Down : Float) is
            begin
               for Item of L.Cells loop
                  declare
                     Left : constant Float := Starts (Item.Column);
                     Wide : constant Float := Widths (Item.Column);
                     Half : constant Float := (Wide + Column_Gap) / 2.0;
                     X : constant Float := Left + (Wide - Item.Set.Width) / 2.0
                       + (if Item.Location in 2 | 4 then -Half elsif Item.Location in 3 | 5 then Half else 0.0);
                     Below : constant Boolean := Item.Location in 1 | 4 | 5;
                     Carry_Rise : constant Float :=
                       (if Below then Rise - Down - Gap / 2.0 - Item.Set.Height
                        else Rise + Up + Gap / 2.0 + Item.Set.Depth);
                     T : constant Float := T_Default;
                  begin
                     Place (Result, Item.Set, X, Carry_Rise);
                     Result.Height := Float'Max (Result.Height, Carry_Rise + Item.Set.Height);
                     Result.Depth := Float'Max (Result.Depth, Item.Set.Depth - Carry_Rise);
                     --  The digit under it crossed out.
                     if Item.Strikes / 2 ** Strike'Pos (Up_Strike) mod 2 = 1 then
                        Dots (Result, L.Node, Left, Rise - Down, Left + Wide, Rise + Up, T);
                     end if;
                     if Item.Strikes / 2 ** Strike'Pos (Down_Strike) mod 2 = 1 then
                        Dots (Result, L.Node, Left, Rise + Up, Left + Wide, Rise - Down, T);
                     end if;
                     if Item.Strikes / 2 ** Strike'Pos (Vertical_Strike) mod 2 = 1 then
                        Result.Pieces.Append (Post (L.Node, Left + Wide / 2.0 - T / 2.0, Rise - Down, Up + Down, T));
                     end if;
                     if Item.Strikes / 2 ** Strike'Pos (Horizontal_Strike) mod 2 = 1 then
                        Result.Pieces.Append (Rule (L.Node, Left, Wide, Rise + (Up - Down) / 2.0, T));
                     end if;
                  end;
               end loop;
            end Carries;
         begin
            for L of Lines loop
               for Item of L.Cells loop
                  Widths (Item.Column) := Float'Max (Widths (Item.Column), Item.Set.Width);
               end loop;
            end loop;
            for Column in Low .. High loop
               Starts (Column + 1) := Starts (Column) + Widths (Column) + (if Column < High then Column_Gap else 0.0);
            end loop;
            Result.Width := Starts (High + 1);
            for I in 1 .. Lines.Last_Index loop
               declare
                  L : constant Line := Lines (I);
               begin
                  case L.Kind is
                     when Rule_Line =>
                        Baseline := (if Started then Baseline - Last_Depth - Gap else Baseline + Gap);
                        declare
                           T : constant Float := Float'Max (0.5, L.Thickness);
                           Right_Column : constant Integer := Integer'Min (High, -1 - L.Position);
                           Left_Column : constant Integer :=
                             (if L.Columns = 0 then Low else Integer'Max (Low, Right_Column - L.Columns + 1));
                           From : constant Float :=
                             (if L.Columns = 0 then 0.0 else Starts (Integer'Min (High, Left_Column))) - L.Left_Over;
                           To : constant Float :=
                             (if L.Columns = 0 then Result.Width
                              else Starts (Right_Column) + Widths (Right_Column)) + L.Right_Over;
                        begin
                           if L.Thickness > 0.0 and then To > From then
                              Result.Pieces.Append (Rule (L.Node, From, To - From, Baseline - T / 2.0, T));
                           end if;
                           Result.Depth := Float'Max (Result.Depth, -Baseline + T);
                           Result.Height := Float'Max (Result.Height, Baseline + T);
                           Last_Depth := T;
                        end;
                        Started := True;
                     when Carry_Line =>
                        if L.Below then
                           Held := I;
                        else
                           --  Placed with the row it belongs to.
                           null;
                        end if;
                     when Text_Line =>
                        declare
                           Up, Down : Float := 0.0;
                           Above : Natural := 0;
                        begin
                           for Item of L.Cells loop
                              Up := Float'Max (Up, Item.Set.Height);
                              Down := Float'Max (Down, Item.Set.Depth);
                           end loop;
                           if Up = 0.0 and then Down = 0.0 then
                              Up := 0.73 * E;
                           end if;
                           --  A carry row above this one, just before it.
                           if I > 1 and then Lines (I - 1).Kind = Carry_Line and then not Lines (I - 1).Below then
                              Above := I - 1;
                           end if;
                           if Started then
                              declare
                                 Carry_Up : Float := 0.0;
                              begin
                                 if Above /= 0 then
                                    for Item of Lines (Above).Cells loop
                                       Carry_Up := Float'Max (Carry_Up, Item.Set.Height + Item.Set.Depth + Gap / 2.0);
                                    end loop;
                                 end if;
                                 Baseline := Baseline - Last_Depth - Gap - Up - Carry_Up;
                              end;
                           end if;
                           Text_Row (L, Baseline);
                           Result.Height := Float'Max (Result.Height, Baseline + Up);
                           Result.Depth := Float'Max (Result.Depth, Down - Baseline);
                           Last_Depth := Down;
                           if Above /= 0 then
                              Carries (Lines (Above), Baseline, Up, Down);
                           end if;
                           if Held /= 0 then
                              Carries (Lines (Held), Baseline, Up, Down);
                              for Item of Lines (Held).Cells loop
                                 Last_Depth := Float'Max (Last_Depth, Down + Gap / 2.0 + Item.Set.Height
                                                          + Item.Set.Depth);
                              end loop;
                              Held := 0;
                           end if;
                           Started := True;
                        end;
                  end case;
               end;
            end loop;
         end;
         return Result;
      end Stack;

      --  Long division in the layout longdivstyle names: lefttop (the
      --  default), righttop, stackedrightright and its medium and short
      --  forms, stackedleftleft, stackedleftlinetop, and on one line
      --  left/\right, left)(right and :right=right.
      function Long_Division (Node : Positive; C : Context) return Box is
         Kids : constant Index_List := Children (Doc, Node);
         S : constant Float := Scale_Of (C);
         E : constant Float := Em * S;
         T : constant Float := Float'Max (1.0, E * K (Fraction_Rule_Thickness, 0.06));
         Gap : constant Float := 0.15 * E;
         Divisor : constant Box := (if Kids'Length >= 1 then Lay (Kids (Kids'First), C) else Empty);
         Quotient : constant Box := (if Kids'Length >= 2 then Lay (Kids (Kids'First + 1), C) else Empty);
         Steps : constant Box :=
           (if Kids'Length >= 3 then Stack (Node, Kids (Kids'First + 2 .. Kids'Last), C) else Empty);
         Style : constant String := Ada.Strings.Fixed.Trim (XML.Get (Doc.Tree (Node), "longdivstyle"),
                                                            Ada.Strings.Both);
         First_Up : constant Float := 0.73 * E;
         Result : Box;
         procedure Fit (B : Box; X, Rise : Float) is
         begin
            Place (Result, B, X, Rise);
            Result.Width := Float'Max (Result.Width, X + B.Width);
            Result.Height := Float'Max (Result.Height, Rise + B.Height);
            Result.Depth := Float'Max (Result.Depth, B.Depth - Rise);
         end Fit;
         --  On one line: the parts with the drawn characters between them.
         procedure Inline (Parts : Index_List; Between : String) is
            X : Float := 0.0;
            Boxes : constant array (1 .. 3) of Box := [Divisor, Steps, Quotient];
            I : Integer := Between'First;
            Code : Natural;
         begin
            for N in Parts'Range loop
               Fit (Boxes (Parts (N)), X, 0.0);
               X := X + Boxes (Parts (N)).Width;
               if I <= Between'Last then
                  Guikit.Utf8.Decode_Next_Codepoint (Between, I, Code);
                  declare
                     Sign : constant Box := Drawn (Code, Node, S);
                  begin
                     Fit (Sign, X + 0.1 * E, 0.0);
                     X := X + Sign.Width + 0.2 * E;
                  end;
               end if;
            end loop;
         end Inline;
      begin
         if Style = "left/\right" then
            Inline ([1, 2, 3], "/\");
         elsif Style = "left)(right" then
            Inline ([1, 2, 3], ")(");
         elsif Style = ":right=right" then
            Inline ([2, 1, 3], ":=");
         elsif Style in "stackedrightright" | "mediumstackedrightright" | "shortstackedrightright" then
            --  The dividend and steps on the left; a line, then the divisor
            --  over a rule over the quotient on the right.
            declare
               Line_X : constant Float := Steps.Width + Gap;
               Right_X : constant Float := Line_X + T + Gap;
               Under_Rise : constant Float := -Divisor.Depth - Gap;
               Quotient_Rise : constant Float := Under_Rise - T - Gap - Quotient.Height;
               Line_Top : constant Float := First_Up + Gap;
               Line_Bottom : constant Float :=
                 (if Style = "shortstackedrightright" then Under_Rise
                  elsif Style = "mediumstackedrightright" then Quotient_Rise - Quotient.Depth
                  else Float'Min (-Steps.Depth, Quotient_Rise - Quotient.Depth));
               Column : constant Float := Float'Max (Divisor.Width, Quotient.Width) + Gap;
            begin
               Fit (Steps, 0.0, 0.0);
               Fit (Divisor, Right_X, 0.0);
               Fit (Quotient, Right_X, Quotient_Rise);
               Result.Pieces.Append (Post (Node, Line_X, Line_Bottom, Line_Top - Line_Bottom, T));
               Result.Pieces.Append (Rule (Node, Line_X, Right_X - Line_X + Column, Under_Rise - T / 2.0, T));
               Result.Width := Float'Max (Result.Width, Right_X + Column);
               Result.Height := Float'Max (Result.Height, Line_Top);
               Result.Depth := Float'Max (Result.Depth, -Line_Bottom);
            end;
         elsif Style in "stackedleftleft" | "stackedleftlinetop" then
            --  The divisor over a rule over the quotient on the left; a line,
            --  then the dividend and steps, under a rule for linetop.
            declare
               Column : constant Float := Float'Max (Divisor.Width, Quotient.Width) + Gap;
               Line_X : constant Float := Column + Gap;
               Body_X : constant Float := Line_X + T + Gap;
               Under_Rise : constant Float := -Divisor.Depth - Gap;
               Quotient_Rise : constant Float := Under_Rise - T - Gap - Quotient.Height;
               Line_Top : constant Float := First_Up + Gap;
               Line_Bottom : constant Float := Float'Min (-Steps.Depth, Quotient_Rise - Quotient.Depth);
            begin
               Fit (Divisor, Column - Divisor.Width, 0.0);
               Fit (Quotient, Column - Quotient.Width, Quotient_Rise);
               Fit (Steps, Body_X, 0.0);
               Result.Pieces.Append (Post (Node, Line_X, Line_Bottom, Line_Top - Line_Bottom, T));
               if Style = "stackedleftleft" then
                  Result.Pieces.Append (Rule (Node, 0.0, Line_X, Under_Rise - T / 2.0, T));
               else
                  Result.Pieces.Append (Rule (Node, 0.0, Line_X, Under_Rise - T / 2.0, T));
                  Result.Pieces.Append (Rule (Node, Line_X, Body_X - Line_X + Steps.Width + Gap, Line_Top - T / 2.0,
                                              T));
                  Result.Width := Float'Max (Result.Width, Body_X + Steps.Width + Gap);
               end if;
               Result.Height := Float'Max (Result.Height, Line_Top);
               Result.Depth := Float'Max (Result.Depth, -Line_Bottom);
            end;
         else
            --  lefttop and righttop: the quotient over a rule over the
            --  dividend, the divisor before a ")" or after a "(".
            declare
               Right : constant Boolean := Style = "righttop";
               Over : constant Float := First_Up + Gap;
               Bracket : Box := Drawn (Character'Pos ((if Right then '(' else ')')), Node, S);
               Width : constant Float := Float'Max (Steps.Width, Quotient.Width) + 0.1 * E;
               Quotient_Rise : constant Float := Over + T + Gap + Quotient.Depth;
            begin
               Stretch (Bracket, Over, 0.25 * E, S);
               if Right then
                  Fit (Steps, Width - Steps.Width - 0.1 * E, 0.0);
                  Fit (Quotient, Width - Quotient.Width - 0.1 * E, Quotient_Rise);
                  Fit (Bracket, Width, 0.0);
                  Fit (Divisor, Width + Bracket.Width + 0.1 * E, 0.0);
                  Result.Pieces.Append (Rule (Node, 0.0, Width + Bracket.Width * 0.5, Over + T / 2.0, T));
               else
                  declare
                     X0 : constant Float := Divisor.Width + 0.1 * E;
                     Body_X : constant Float := X0 + Bracket.Width + 0.1 * E;
                  begin
                     Fit (Divisor, 0.0, 0.0);
                     Fit (Bracket, X0, 0.0);
                     Fit (Steps, Body_X + Width - Steps.Width - 0.1 * E, 0.0);
                     Fit (Quotient, Body_X + Width - Quotient.Width - 0.1 * E, Quotient_Rise);
                     Result.Pieces.Append (Rule (Node, X0 + Bracket.Width * 0.5,
                                                 Body_X - X0 - Bracket.Width * 0.5 + Width, Over + T / 2.0, T));
                     Result.Width := Float'Max (Result.Width, Body_X + Width);
                  end;
               end if;
               Result.Height := Float'Max (Result.Height, Over + T);
            end;
         end if;
         return Result;
      end Long_Division;

      --  mmultiscripts: pairs of a subscript and a superscript after the
      --  base and, after mprescripts, before it; none for an empty place.
      function Multiscripts (Node : Positive; C : Context) return Box is
         Kids : constant Index_List := Children (Doc, Node);
         E : constant Float := Em * Scale_Of (C);
         Kern : constant Float := 0.05 * E;
         Base : constant Box := (if Kids'Length >= 1 then Lay (Kids (Kids'First), C) else Empty);
         Split : Natural := 0;
         function Script_At (I : Natural) return Box is
           (if I = 0 or else I > Kids'Last or else Named (Doc, Kids (I), "none") or else Named (Doc, Kids (I),
                                                                                                 "mprescripts")
            then Empty else Lay (Kids (I), Script (C)));
         U : Float := Float'Max (0.38 * E, Base.Height - 0.3 * E);
         D : Float := Float'Max (0.2 * E, Base.Depth + 0.05 * E);
         Result : Box;
         X : Float := 0.0;
         --  Place the pairs from From to To on the side Before the base.
         procedure Pairs (From, To : Natural; Before : Boolean) is
            I : Natural := From;
         begin
            while I + 1 <= To loop
               declare
                  Lower : constant Box := Script_At (I);
                  Upper : constant Box := Script_At (I + 1);
                  Wide : constant Float := Float'Max (Lower.Width, Upper.Width);
               begin
                  if Before then
                     Place (Result, Upper, X + Wide - Upper.Width, U);
                     Place (Result, Lower, X + Wide - Lower.Width, -D);
                  else
                     Place (Result, Upper, X + Kern, U);
                     Place (Result, Lower, X, -D);
                  end if;
                  Result.Height := Float'Max (Result.Height, U + Upper.Height);
                  Result.Depth := Float'Max (Result.Depth, D + Lower.Depth);
                  X := X + Wide + Kern;
               end;
               I := I + 2;
            end loop;
         end Pairs;
      begin
         for I in Kids'First + 1 .. Kids'Last loop
            if Named (Doc, Kids (I), "mprescripts") then
               Split := I;
               exit;
            end if;
         end loop;
         --  As high and deep as the tallest scripts need.
         for I in Kids'First + 1 .. Kids'Last loop
            if I /= Split then
               declare
                  Part : constant Box := Script_At (I);
                  Upper : constant Boolean := (I - Kids'First - (if Split /= 0 and then I > Split then 1 else 0))
                    mod 2 = 0;
               begin
                  if Upper then
                     U := Float'Max (U, Part.Depth + 0.25 * E);
                  else
                     D := Float'Max (D, Part.Height - 0.4 * E);
                  end if;
               end;
            end if;
         end loop;
         Result.Height := Base.Height;
         Result.Depth := Base.Depth;
         if Split /= 0 then
            Pairs (Split + 1, Kids'Last, True);
         end if;
         Place (Result, Base, X, 0.0);
         X := X + Base.Width;
         Pairs (Kids'First + 1, (if Split /= 0 then Split - 1 else Kids'Last), False);
         Result.Width := X + 0.04 * E;
         return Result;
      end Multiscripts;

      --  A picture in a formula: its width and height attributes, else its
      --  own size (one keeping the other's proportion), its bottom at
      --  valign; without a picture its alternative text. Either covers the
      --  mark that stands in for it in the text.
      function Glyph_Picture (Node : Positive; C : Context) return Box is
         S : constant Float := Scale_Of (C);
         First : constant Natural := (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0);
         Limit : constant Natural := (if Node <= Doc.Info.Last_Index then Doc.Info (Node).Limit else 0);
         Result : Box;
      begin
         if Doc.Pictures.Contains (Node) and then Doc.Pictures (Node).Width > 0 and then Doc.Pictures (Node).Height > 0
         then
            declare
               Own_W : constant Float := Float (Doc.Pictures (Node).Width);
               Own_H : constant Float := Float (Doc.Pictures (Node).Height);
               Given_W : constant Float := Length (XML.Get (Doc.Tree (Node), "width"), S, 0.0);
               Given_H : constant Float := Length (XML.Get (Doc.Tree (Node), "height"), S, 0.0);
               W : constant Float := (if Given_W > 0.0 then Given_W elsif Given_H > 0.0 then Given_H * Own_W / Own_H
                                      else Own_W);
               H : constant Float := (if Given_H > 0.0 then Given_H elsif Given_W > 0.0 then Given_W * Own_H / Own_W
                                      else Own_H);
               Bottom : constant Float := Length (XML.Get (Doc.Tree (Node), "valign"), S, 0.0);
            begin
               Result.Pieces.Append (Piece'(Codepoint => Picture, Glyph => 0, Node => Node, First => First,
                                            Limit => Limit, X => 0.0, Rise => Bottom, Advance => W, Scale => H));
               Result.Width := W;
               Result.Height := Float'Max (0.0, Bottom + H);
               Result.Depth := Float'Max (0.0, -Bottom);
            end;
         else
            declare
               Text : constant String := XML.Get (Doc.Tree (Node), "alt");
               I : Integer := Text'First;
               Code : Natural;
            begin
               while I <= Text'Last and then Natural (Result.Pieces.Length) < 256 loop
                  Guikit.Utf8.Decode_Next_Codepoint (Text, I, Code);
                  declare
                     Up, Down : Float;
                     Width : constant Float := Advance (Code, Node) * S;
                  begin
                     Extent (Code, Node, Up, Down);
                     Result.Pieces.Append (Piece'(Codepoint => Code, Glyph => 0, Node => Node, First => First,
                                                  Limit => (if Result.Pieces.Is_Empty then Limit else First),
                                                  X => Result.Width,
                                                  Rise => 0.0, Advance => Width, Scale => S));
                     Result.Width := Result.Width + Width;
                     Result.Height := Float'Max (Result.Height, Up * Em * S);
                     Result.Depth := Float'Max (Result.Depth, Down * Em * S);
                  end;
               end loop;
            end;
         end if;
         return Result;
      end Glyph_Picture;

      function Lay (Node : Positive; C : Context) return Box is
         Name : constant String := Name_Of (Doc, Node);
         Kids : constant Index_List := Children (Doc, Node);
         function Kid (I : Positive) return Natural is (if I <= Kids'Last then Kids (I) else 0);
         Result : Box;
      begin
         if Name = "" or else Depth_Left = 0
           or else (Node <= Doc.Info.Last_Index and then Doc.Info (Node).Suppressed)
         then
            return (others => <>);
         end if;
         Depth_Left := Depth_Left - 1;
         if Name in "mi" | "mn" | "mo" | "mtext" | "ms" then
            Result := Token (Node, C);
         elsif Name = "mspace" then
            Result := (Width => Length (XML.Get (Doc.Tree (Node), "width"), Scale_Of (C), 0.0),
                       Height => Length (XML.Get (Doc.Tree (Node), "height"), Scale_Of (C), 0.0),
                       Depth => Length (XML.Get (Doc.Tree (Node), "depth"), Scale_Of (C), 0.0), Pieces => <>);
         elsif Name = "mfrac" then
            Result := Fraction (Node, C);
         elsif Name = "mglyph" then
            Result := Glyph_Picture (Node, C);
         elsif Name in "msup" | "msub" | "msubsup" then
            Result := Scripts ((if Kid (1) = 0 then (others => <>) else Lay (Kid (1), C)),
                               (if Name = "msup" then 0 else Kid (2)),
                               (if Name = "msup" then Kid (2) elsif Name = "msubsup" then Kid (3) else 0), C,
                               Large => Kid (1) /= 0 and then Large_Operator (Kid (1)));
         elsif Name = "mmultiscripts" then
            Result := Multiscripts (Node, C);
         elsif Name = "menclose" then
            Result := Enclose (Node, Row (Kids, C, Node), C);
         elsif Name = "mstack" then
            Result := Stack (Node, Kids, C);
            --  Centred on the axis, as a table is.
            declare
               Shift : constant Float := Axis * Em * Scale_Of (C) - (Result.Height - Result.Depth) / 2.0;
            begin
               for P of Result.Pieces loop
                  P.Rise := P.Rise + Shift;
               end loop;
               Result.Height := Result.Height + Shift;
               Result.Depth := Result.Depth - Shift;
            end;
         elsif Name = "mlongdiv" then
            Result := Long_Division (Node, C);
         elsif Name in "munder" | "mover" | "munderover" then
            Result := Limits (Node, (if Name = "mover" then 0 else Kid (2)),
                              (if Name = "munder" then 0 elsif Name = "mover" then Kid (2) else Kid (3)), C);
         elsif Name = "msqrt" then
            Result := Radical (Node, Row (Kids, C, Node), 0, C);
         elsif Name = "mroot" then
            Result := Radical (Node, (if Kid (1) = 0 then (others => <>) else Lay (Kid (1), C)), Kid (2), C);
         elsif Name = "mtable" then
            Result := Table (Node, C);
         elsif Name = "mfenced" then
            Result := Fenced (Node, C);
         elsif Name in "semantics" | "maction" then
            Result := (if Kid (1) = 0 then (others => <>) else Lay (Kid (1), C));
         elsif Name in "annotation" | "annotation-xml" | "none" | "mprescripts" then
            null;
         elsif Name = "mstyle" then
            declare
               Inner : Context := C;
               Style : constant String := XML.Get (Doc.Tree (Node), "displaystyle");
               Level : constant String := XML.Get (Doc.Tree (Node), "scriptlevel");
            begin
               if Style = "true" then
                  Inner.Display := True;
               elsif Style = "false" then
                  Inner.Display := False;
               end if;
               if Level = "+1" or else Level = "1" then
                  Inner.Level := Inner.Level + 1;
               elsif Level = "+2" or else Level = "2" then
                  Inner.Level := Inner.Level + 2;
               elsif Level = "-1" and then Inner.Level > 0 then
                  Inner.Level := Inner.Level - 1;
               elsif Level = "0" then
                  Inner.Level := 0;
               end if;
               Result := Row (Kids, Inner, Node);
            end;
         elsif Name = "mphantom" then
            Result := Row (Kids, C, Node);
            Result.Pieces.Clear;
         else
            Result := Row (Kids, C, Node);
         end if;
         Depth_Left := Depth_Left + 1;
         return Result;
      end Lay;

      Top : constant Context :=
        (Level => 0,
         Display => XML.Get (Doc.Tree (Root), "display") = "block"
           or else (Root <= Doc.Info.Last_Index and then Doc.Info (Root).Style.Display = Styles.Block_Box));
      --  Broken into lines no wider than Width where it can be.
      function Broken (Whole : Box) return Box is
         Node : Positive := Root;
      begin
         loop
            declare
               Kids : constant Index_List := Children (Doc, Node);
            begin
               exit when Kids'Length /= 1 or else not Named (Doc, Kids (Kids'First), "mrow");
               Node := Kids (Kids'First);
            end;
         end loop;
         declare
            Kids : constant Index_List := Children (Doc, Node);
            Indent : constant Float := 2.0 * Em;
            Gap : constant Float := 0.4 * Em;
            Result : Box;
            A : Positive := Kids'First;
            Baseline : Float := 0.0;
            Last_Depth : Float := 0.0;
            function Breaks_Before (I : Positive) return Boolean is
               Left, Right : Natural;
            begin
               if I = Kids'First or else not Named (Doc, Kids (I), "mo") then
                  return False;
               end if;
               Spacing (First_Of (Token_Text (Doc, Kids (I))), Infix, Left, Right);
               return Left > 0 and then XML.Get (Doc.Tree (Kids (I)), "linebreak") /= "nobreak";
            end Breaks_Before;
         begin
            if Kids'Length < 2 or else not (for some I in Kids'Range => Breaks_Before (I)) then
               return Whole;
            end if;
            while A <= Kids'Last loop
               declare
                  Room : constant Float := Width - (if A = Kids'First then 0.0 else Indent);
                  B : Positive := Kids'Last;  --  The line's last element.
                  First_Break : Natural := 0;
               begin
                  --  The last break that fits, else the first there is.
                  for P in A + 1 .. Kids'Last loop
                     if Breaks_Before (P) then
                        if First_Break = 0 then
                           First_Break := P;
                        end if;
                        exit when Row (Kids (A .. P - 1), Top, Node, A /= Kids'First).Width > Room;
                        B := P - 1;
                     end if;
                  end loop;
                  if Row (Kids (A .. Kids'Last), Top, Node, A /= Kids'First).Width <= Room then
                     B := Kids'Last;
                  elsif B = Kids'Last and then First_Break /= 0 then
                     B := First_Break - 1;
                  end if;
                  declare
                     Line : constant Box := Row (Kids (A .. B), Top, Node, A /= Kids'First);
                  begin
                     if A /= Kids'First then
                        Baseline := Baseline - Last_Depth - Gap - Line.Height;
                     end if;
                     Place (Result, Line, (if A = Kids'First then 0.0 else Indent), Baseline);
                     Result.Width := Float'Max (Result.Width, Line.Width + (if A = Kids'First then 0.0 else Indent));
                     Result.Height := Float'Max (Result.Height, Baseline + Line.Height);
                     Result.Depth := Float'Max (Result.Depth, Line.Depth - Baseline);
                     Last_Depth := Line.Depth;
                  end;
                  A := B + 1;
               end;
            end loop;
            return Result;
         end;
      end Broken;
      Whole : constant Box := Lay (Root, Top);
   begin
      if Width <= 0.0 or else Whole.Width <= Width then
         return Whole;
      end if;
      return Broken (Whole);
   end Typeset;
end Books.Math;
