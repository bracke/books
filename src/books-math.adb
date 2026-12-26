with Ada.Numerics;
with Ada.Numerics.Elementary_Functions; use Ada.Numerics.Elementary_Functions;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Books.Styles;
with Books.XML;
with Guikit.Utf8;

package body Books.Math is
   use type Books.Styles.Display_Mode;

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
         else
            return All_Kids;
         end if;
      end Form;
   begin
      return (if Alt /= "" then Alt else Form (Root));
   end Spoken;

   --  Where a character reaches above and below the baseline, in em.
   procedure Extent (C : Natural; Up, Down : out Float) is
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
   end Extent;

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

   function Typeset (Doc : Documents.Chapter; Root : Positive; Width : Float := 0.0) return Box is
      Em : constant Float := (if Root <= Doc.Info.Last_Index then Doc.Info (Root).Style.Size else 18.0);
      Axis : constant Float := 0.25;  --  The math axis above the baseline, in em.

      type Context is record
         Level : Natural := 0;  --  The script level: 0, 1 for scripts, 2 for theirs.
         Display : Boolean := False;  --  Display style: limits above and below, larger operators.
      end record;
      function Scale_Of (C : Context) return Float is
        (case C.Level is when 0 => 1.0, when 1 => 0.71, when others => 0.5);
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
        ((Codepoint => Bar, Node => Node,
          First => (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0),
          Limit => (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0),
          X => X, Rise => Rise, Advance => Width, Scale => Thickness));

      --  A character MathML draws with no text of its own, of element Node.
      function Drawn (C : Natural; Node : Positive; S : Float) return Box is
         Up, Down : Float;
         At_Byte : constant Natural := (if Node <= Doc.Info.Last_Index then Doc.Info (Node).First else 0);
         Width : constant Float := Advance (C, Node) * S;
      begin
         Extent (C, Up, Down);
         return (Width => Width, Height => Up * Em * S, Depth => Down * Em * S,
                 Pieces => Piece_Vectors.To_Vector
                   ((Codepoint => C, Node => Node, First => At_Byte, Limit => At_Byte, X => 0.0, Rise => 0.0,
                     Advance => Width, Scale => S), 1));
      end Drawn;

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
                           if Operator and then Is_Large (Shown) and then C.Display then
                              Size := S * 1.4;
                              Large := True;
                           end if;
                           Extent (Shown, Up, Down);
                           --  A token sized apart from the formula (mathsize) reaches as far as its size.
                           if Doc.Info (J).Style.Size > 0.0 and then Em > 0.0 then
                              Up := Up * Doc.Info (J).Style.Size / Em;
                              Down := Down * Doc.Info (J).Style.Size / Em;
                           end if;
                           Result.Pieces.Append
                             (Piece'(Codepoint => Shown, Node => J, First => At_Byte,
                               Limit => From + (I - Text'First), X => Result.Width, Rise => 0.0,
                               Advance => Advance (Shown, J) * Size, Scale => Size));
                           Result.Width := Result.Width + Advance (Shown, J) * Size;
                           Result.Height := Float'Max (Result.Height, Up * Em * Size);
                           Result.Depth := Float'Max (Result.Depth, Down * Em * Size);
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
      begin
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
         T : constant Float :=
           (if Thick = "thin" then Float'Max (1.0, E * 0.03) elsif Thick = "thick" then Float'Max (2.0, E * 0.1)
            elsif Thick in "" | "medium" then Float'Max (1.0, E * 0.06)
            else Float'Max (0.0, Length (Thick, S, Float'Max (1.0, E * 0.06))));
         Gap : constant Float := (if C.Display then 0.15 else 0.1) * E;
         Width : constant Float := Float'Max (Num.Width, Den.Width) + 0.2 * E;
         Up : constant Float := Axis * E + T / 2.0 + Gap + Num.Depth;
         Down : constant Float := Den.Height + Gap + T / 2.0 - Axis * E;
         Result : Box := (Width => Width, Height => Up + Num.Height, Depth => Down + Den.Depth, Pieces => <>);
      begin
         Place (Result, Num, (Width - Num.Width) / 2.0, Up);
         Place (Result, Den, (Width - Den.Width) / 2.0, -Down);
         if T > 0.0 then
            Result.Pieces.Append (Rule (Node, 0.05 * E, Width - 0.1 * E, Axis * E, T));
         end if;
         return Result;
      end Fraction;

      --  A base with a subscript and a superscript, either absent (0).
      function Scripts (Base : Box; Sub, Sup : Natural; C : Context) return Box is
         E : constant Float := Em * Scale_Of (C);
         Lower : constant Box := (if Sub = 0 then (others => <>) else Lay (Sub, Script (C)));
         Upper : constant Box := (if Sup = 0 then (others => <>) else Lay (Sup, Script (C)));
         U : Float := Float'Max (0.38 * E, Base.Height - 0.3 * E);
         D : Float := Float'Max (0.2 * E, Base.Depth + 0.05 * E);
         Result : Box := Base;
         Kern : constant Float := 0.05 * E;
      begin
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
         if Sup /= 0 then
            Place (Result, Upper, Base.Width + Kern, U);
            Result.Height := Float'Max (Result.Height, U + Upper.Height);
         end if;
         if Sub /= 0 then
            Place (Result, Lower, Base.Width, -D);
            Result.Depth := Float'Max (Result.Depth, D + Lower.Depth);
         end if;
         Result.Width := Base.Width + Float'Max ((if Sup = 0 then 0.0 else Upper.Width + Kern),
                                                 (if Sub = 0 then 0.0 else Lower.Width)) + 0.04 * E;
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

      --  A base with what goes under and over it, either absent (0).
      function Limits (Node : Positive; Under, Over : Natural; C : Context) return Box is
         Kids : constant Index_List := Children (Doc, Node);
         E : constant Float := Em * Scale_Of (C);
         Base : constant Box := (if Kids'Length >= 1 then Lay (Kids (1), C) else (others => <>));
         Accent_Over : constant Boolean := XML.Get (Doc.Tree (Node), "accent") = "true"
           or else (Over /= 0 and then Named (Doc, Over, "mo")
                    and then First_Of (Token_Text (Doc, Over)) in 16#5E# | 16#7E# | 16#AF# | 16#2C6# | 16#2DC#
                      | 16#2D9# | 16#A8# | 16#2192# | 16#20D7# | 16#203E#);
         Accent_Under : constant Boolean := XML.Get (Doc.Tree (Node), "accentunder") = "true";
         Movable : constant Boolean := Kids'Length >= 1 and then Large_Operator (Kids (1))
           and then XML.Get (Doc.Tree (Node), "movablelimits") /= "false";
      begin
         --  Inline, a large operator takes its limits as scripts.
         if Movable and then not C.Display then
            return Scripts (Base, Under, Over, C);
         end if;
         declare
            Line_Over : constant Boolean := Over /= 0 and then Named (Doc, Over, "mo")
              and then First_Of (Token_Text (Doc, Over)) in 16#AF# | 16#203E# | 16#5F# | 16#2015# | 16#2014#;
            Line_Under : constant Boolean := Under /= 0 and then Named (Doc, Under, "mo")
              and then First_Of (Token_Text (Doc, Under)) in 16#5F# | 16#AF# | 16#203E# | 16#2015# | 16#2014#;
            Low : constant Box :=
              (if Under = 0 or else Line_Under then (others => <>)
               else Lay (Under, (if Accent_Under then C else Script (C))));
            High : constant Box :=
              (if Over = 0 or else Line_Over then (others => <>)
               else Lay (Over, (if Accent_Over then C else Script (C))));
            Width : constant Float := Float'Max (Base.Width, Float'Max (Low.Width, High.Width));
            T : constant Float := Float'Max (1.0, E * 0.06);
            Result : Box := (Width => Width, Height => Base.Height, Depth => Base.Depth, Pieces => <>);
         begin
            Place (Result, Base, (Width - Base.Width) / 2.0, 0.0);
            if Line_Over then
               Result.Pieces.Append (Rule (Over, (Width - Base.Width) / 2.0, Base.Width,
                                           Base.Height + 0.1 * E + T / 2.0, T));
               Result.Height := Base.Height + 0.1 * E + T + 0.05 * E;
            elsif Over /= 0 then
               declare
                  Gap : constant Float := (if Accent_Over then 0.05 else 0.12) * E;
                  --  An accent's ink is drawn above a lowercase letter, an
                  --  arrow's about the math axis: either set on the base.
                  Mark : constant Natural := (if Accent_Over then First_Of (Token_Text (Doc, Over)) else 0);
                  Bottom : constant Float :=
                    (if Mark in 16#2190# .. 16#21FF# | 16#20D7# | 16#27F5# .. 16#27FA# then 0.15 else 0.55);
                  Rise : constant Float :=
                    (if Accent_Over then Float'Max (0.0, Base.Height + Gap - Bottom * E)
                     else Base.Height + Gap + High.Depth);
               begin
                  Place (Result, High, (Width - High.Width) / 2.0, Rise);
                  Result.Height := Float'Max (Result.Height, Rise + High.Height);
               end;
            end if;
            if Line_Under then
               Result.Pieces.Append (Rule (Under, (Width - Base.Width) / 2.0, Base.Width,
                                           -(Base.Depth + 0.1 * E + T / 2.0), T));
               Result.Depth := Base.Depth + 0.1 * E + T + 0.05 * E;
            elsif Under /= 0 then
               declare
                  Drop : constant Float := Base.Depth + (if Accent_Under then 0.02 else 0.12) * E + Low.Height;
               begin
                  Place (Result, Low, (Width - Low.Width) / 2.0, -Drop);
                  Result.Depth := Float'Max (Result.Depth, Drop + Low.Depth);
               end;
            end if;
            return Result;
         end;
      end Limits;

      --  A root: the radical sign grown to its radicand, a line over that,
      --  and an index (0 for none) above the sign's left.
      function Radical (Node : Positive; Inner : Box; Index : Natural; C : Context) return Box is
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
         Result.Pieces.Append (Piece'(Codepoint => 16#221A#, Node => Node, First => At_Byte, Limit => At_Byte,
                                X => Offset, Rise => Sign_Rise, Advance => Sign_Width, Scale => S * F));
         Place (Result, Inner, Offset + Sign_Width, 0.0);
         Result.Pieces.Append (Rule (Node, Offset + Sign_Width - 0.02 * E, Inner.Width + 0.1 * E,
                                     Inner.Height + Gap + T / 2.0, T));
         return Result;
      end Radical;

      --  A table: its cells in columns as wide as their widest, rows as
      --  tall as their tallest, centred on the axis.
      function Table (Node : Positive; C : Context) return Box is
         Rows : constant Index_List := Children (Doc, Node);
         E : constant Float := Em * Scale_Of (C);
         Column_Gap : constant Float := 0.8 * E;
         Row_Gap : constant Float := 0.5 * E;
         Columns : Natural := 0;
         Result : Box;
      begin
         for R of Rows loop
            Columns := Natural'Max (Columns, Children (Doc, R)'Length);
         end loop;
         declare
            type Grid is array (Rows'Range, 1 .. Natural'Max (1, Columns)) of Box;
            Cells : Grid;
            Widths : array (1 .. Natural'Max (1, Columns)) of Float := [others => 0.0];
            Ups, Downs : array (Rows'Range) of Float := [others => 0.0];
            Total, Top, X : Float := 0.0;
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
                        Cells (I, Column) := Row (Cell_Kids, C, Kids (J));
                        Widths (Column) := Float'Max (Widths (Column), Cells (I, Column).Width);
                        Ups (I) := Float'Max (Ups (I), Cells (I, Column).Height);
                        Downs (I) := Float'Max (Downs (I), Cells (I, Column).Depth);
                     end;
                  end loop;
               end;
               Total := Total + Ups (I) + Downs (I) + (if I > Rows'First then Row_Gap else 0.0);
            end loop;
            Top := Axis * E + Total / 2.0;
            for I in Rows'Range loop
               Top := Top - Ups (I);
               X := 0.0;
               for J in Widths'Range loop
                  Place (Result, Cells (I, J), X + (Widths (J) - Cells (I, J).Width) / 2.0, Top);
                  X := X + Widths (J) + Column_Gap;
               end loop;
               Top := Top - Downs (I) - Row_Gap;
            end loop;
            for W of Widths loop
               Result.Width := Result.Width + W;
            end loop;
            Result.Width := Result.Width + Float (Natural'Max (0, Columns - 1)) * Column_Gap;
            Result.Height := Axis * E + Total / 2.0;
            Result.Depth := Total / 2.0 - Axis * E;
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

      --  A vertical rule: Height high from Bottom above the baseline.
      function Post (Node : Positive; X, Bottom, Height, Thickness : Float) return Piece is
        ((Rule (Node, X, Thickness, Bottom + Height / 2.0, Height)));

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
         Frame : constant Boolean := Has ("box") or else Has ("roundedbox");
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
            Result.Width := X1 + (if Right or else Circle then T else 0.0);
            Result.Height := Float'Max (Bracket.Height, Up + (if Top or else Circle then T else 0.0));
            Result.Depth := Float'Max (Bracket.Depth, Down + (if Bottom or else Circle then T else 0.0));
         end;
         return Result;
      end Enclose;

      Depth_Left : Natural := 64;  --  How deep elements nest before the rest is a row of nothing.

      --  The rows of an mstack or of an mlongdiv after its divisor and
      --  result, right aligned, the first on the baseline and the rest under
      --  it: msline a line across, mscarries smaller over the row after it,
      --  msgroup its rows.
      function Stack (Rows : Index_List; C : Context) return Box is
         E : constant Float := Em * Scale_Of (C);
         T : constant Float := Float'Max (1.0, E * 0.06);
         Gap : constant Float := 0.12 * E;
         type Line_Kind is (Text_Line, Rule_Line, Carry_Line);
         type Line is record
            Kind : Line_Kind := Text_Line;
            Set : Box;
            Node : Positive := 1;
         end record;
         package Line_Vectors is new Ada.Containers.Vectors (Positive, Line);
         Lines : Line_Vectors.Vector;
         procedure Gather (List : Index_List) is
         begin
            for N of List loop
               exit when Natural (Lines.Length) >= 200;
               if Named (Doc, N, "msgroup") then
                  Gather (Children (Doc, N));
               elsif Named (Doc, N, "msline") then
                  Lines.Append (Line'(Rule_Line, Empty, N));
               elsif Named (Doc, N, "mscarries") then
                  Lines.Append (Line'(Carry_Line, Row (Children (Doc, N), Script (C), N), N));
               elsif Named (Doc, N, "msrow") then
                  Lines.Append (Line'(Text_Line, Row (Children (Doc, N), C, N), N));
               else
                  Lines.Append (Line'(Text_Line, Lay (N, C), N));
               end if;
            end loop;
         end Gather;
         Width : Float := 0.0;
         Result : Box;
         Baseline : Float := 0.0;
         Started : Boolean := False;
         Last_Depth : Float := 0.0;
      begin
         Gather (Rows);
         for L of Lines loop
            Width := Float'Max (Width, L.Set.Width);
         end loop;
         for L of Lines loop
            case L.Kind is
               when Rule_Line =>
                  Baseline := (if Started then Baseline - Last_Depth - Gap else Baseline + Gap);
                  Result.Pieces.Append (Rule (L.Node, 0.0, Width, Baseline - T / 2.0, T));
                  Result.Depth := Float'Max (Result.Depth, -Baseline + T);
                  Result.Height := Float'Max (Result.Height, Baseline + T);
                  Last_Depth := T;
                  Started := True;
               when Text_Line | Carry_Line =>
                  if Started then
                     Baseline := Baseline - Last_Depth - Gap - L.Set.Height;
                  end if;
                  Place (Result, L.Set, Width - L.Set.Width, Baseline);
                  Result.Height := Float'Max (Result.Height, Baseline + L.Set.Height);
                  Result.Depth := Float'Max (Result.Depth, L.Set.Depth - Baseline);
                  Last_Depth := L.Set.Depth;
                  Started := True;
            end case;
         end loop;
         Result.Width := Width;
         return Result;
      end Stack;

      --  A long division: the divisor, a bracket and the dividend under a
      --  line with the result over it, the steps under the dividend.
      function Long_Division (Node : Positive; C : Context) return Box is
         Kids : constant Index_List := Children (Doc, Node);
         E : constant Float := Em * Scale_Of (C);
         T : constant Float := Float'Max (1.0, E * 0.06);
         Divisor : constant Box := (if Kids'Length >= 1 then Lay (Kids (Kids'First), C) else Empty);
         Quotient : constant Box := (if Kids'Length >= 2 then Lay (Kids (Kids'First + 1), C) else Empty);
         Steps : constant Box := (if Kids'Length >= 3 then Stack (Kids (Kids'First + 2 .. Kids'Last), C) else Empty);
         First_Up : constant Float := Float'Max (0.73 * E, 0.0);
         Bracket : Box := Drawn (Character'Pos (')'), Node, Scale_Of (C));
         Over : constant Float := First_Up + 0.15 * E;
         Result : Box;
      begin
         Stretch (Bracket, Over, 0.25 * E, Scale_Of (C));
         Place (Result, Divisor, 0.0, 0.0);
         declare
            X0 : constant Float := Divisor.Width + 0.1 * E;
            Body_X : constant Float := X0 + Bracket.Width + 0.1 * E;
            Width : constant Float := Float'Max (Steps.Width, Quotient.Width) + 0.1 * E;
            Quotient_Rise : constant Float := Over + T + 0.15 * E + Quotient.Depth;
         begin
            Place (Result, Bracket, X0, 0.0);
            Place (Result, Steps, Body_X + Width - Steps.Width - 0.1 * E, 0.0);
            Place (Result, Quotient, Body_X + Width - Quotient.Width - 0.1 * E, Quotient_Rise);
            Result.Pieces.Append (Rule (Node, X0 + Bracket.Width * 0.5, Body_X - X0 - Bracket.Width * 0.5 + Width,
                                        Over + T / 2.0, T));
            Result.Width := Body_X + Width;
            Result.Height := Float'Max (Quotient_Rise + Quotient.Height, Bracket.Height);
            Result.Depth := Float'Max (Float'Max (Steps.Depth, Divisor.Depth), Bracket.Depth);
         end;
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
         elsif Name in "msup" | "msub" | "msubsup" then
            Result := Scripts ((if Kid (1) = 0 then (others => <>) else Lay (Kid (1), C)),
                               (if Name = "msup" then 0 else Kid (2)),
                               (if Name = "msup" then Kid (2) elsif Name = "msubsup" then Kid (3) else 0), C);
         elsif Name = "mmultiscripts" then
            Result := Multiscripts (Node, C);
         elsif Name = "menclose" then
            Result := Enclose (Node, Row (Kids, C, Node), C);
         elsif Name = "mstack" then
            Result := Stack (Kids, C);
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
