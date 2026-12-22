with Books.Limits;
with Ada.Characters.Handling;
with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Books.URIs;
with Guikit.Utf8;

package body Books.CSS is
   use Books.Styles, Books.Errors;
   package Fixed renames Ada.Strings.Fixed;
   function Lower (S : String) return String is
      Value : String := S;
   begin
      for C of Value loop
         if C in 'A' .. 'Z' then
            C := Ada.Characters.Handling.To_Lower (C);
         end if;
      end loop;
      return Value;
   end Lower;
   function U (S : String) return Unbounded_String renames To_Unbounded_String;
   subtype Space is Character with Static_Predicate => Space in ' ' | ASCII.CR | ASCII.LF | ASCII.FF | ASCII.HT;
   subtype Separator is Character with Static_Predicate => Separator in '>' | '+' | '~';
   Limit, Invalid : exception;
   Max_Sheet : constant := 262_144;
   type Property is (Font_Size, Font_Family, Weight, Slant, Leading, Align, Spaces, Decoration, Ink, Paper,
                     Display, Indent, Flow, Width, Height, Margin_T, Margin_R, Margin_B, Margin_L,
                     Padding_T, Padding_R, Padding_B, Padding_L, Page_Before, Page_After, Inside, Widows, Orphans,
                     List_Style, Border, Vertical);
   type Declaration is record
      Key : Property;
      Value : Unbounded_String;
      Important : Boolean;
   end record;
   package Declarations is new Ada.Containers.Vectors (Positive, Declaration);
   type Compound is record
      Selector : Unbounded_String;
      Relation : Character;
   end record;
   package Parts is new Ada.Containers.Vectors (Positive, Compound);
   type Rule is record
      Chain : Parts.Vector;
      Specificity, Block : Natural := 0;
   end record;
   package Rules is new Ada.Containers.Vectors (Positive, Rule);
   package Blocks is new Ada.Containers.Vectors (Positive, Declarations.Vector, Declarations."=");
   type Choice is record
      Rank : Natural := 0;
      Value : Unbounded_String;
   end record;
   type Winners is array (Property) of Choice;

   --  Remove comments outside strings. Only decode escapes that cannot
   --  introduce delimiters into the subsequent selector and rule scans.
   function Clean (S : String) return String is
      I : Positive := S'First;
      Quote : Character := ASCII.NUL;
      Value : Unbounded_String;
      subtype Hex is Character with Static_Predicate => Hex in '0' .. '9' | 'A' .. 'F' | 'a' .. 'f';
   begin
      while I <= S'Last loop
         if Quote = ASCII.NUL and then I < S'Last and then S (I .. I + 1) = "/*" then
            I := I + 2;
            while I < S'Last and then S (I .. I + 1) /= "*/" loop
               I := I + 1;
            end loop;
            Append (Value, ' ');
            I := I + 2;
         elsif S (I) = '\' and then I < S'Last then
            declare
               Start : constant Positive := I;
               Point : Natural;
            begin
               I := I + 1;
               if S (I) in Hex then
                  while I <= S'Last and then I - Start <= 6 and then S (I) in Hex loop
                     I := I + 1;
                  end loop;
                  Point := Natural'Value ("16#" & S (Start + 1 .. I - 1) & "#");
                  if I <= S'Last and then S (I) in Space then
                     I := I + 1;
                  end if;
               else
                  Point := Character'Pos (S (I));
                  I := I + 1;
               end if;
               if Point in 128 .. 16#10FFFF# and then Point not in 16#D800# .. 16#DFFF# then
                  Append (Value, Guikit.Utf8.Encode (Point));
               elsif Point < 128 and then Character'Val (Point) in '0' .. '9' | 'a' .. 'z' | 'A' .. 'Z' | '-' | '_' then
                  Append (Value, Character'Val (Point));
               else
                  Append (Value, S (Start .. I - 1));
               end if;
            end;
         else
            if Quote = ASCII.NUL and then S (I) in '"' | ''' then
               Quote := S (I);
            elsif S (I) = Quote then
               Quote := ASCII.NUL;
            end if;
            Append (Value, S (I));
            I := I + 1;
         end if;
      end loop;
      return To_String (Value);
   end Clean;

   function Trim (S : String) return String is
      A : Positive := S'First;
      B : Natural := S'Last;
   begin
      while A <= B and then S (A) in Space loop
         A := A + 1;
      end loop;
      while B >= A and then S (B) in Space loop
         B := B - 1;
      end loop;
      return S (A .. B);
   end Trim;

   function Unquote (S : String) return String is
     (if S'Length >= 2 and then S (S'First) in '"' | ''' and then S (S'First) = S (S'Last)
      then S (S'First + 1 .. S'Last - 1) else S);

   --  Ignore punctuation inside strings, attribute selectors, functions and nested groups.
   function Find (S : String; From : Positive; Delimiters : String) return Positive is
      Quote : Character := ASCII.NUL;
      Depth : Natural := 0;
      Escape : Boolean := False;
   begin
      for I in From .. S'Last loop
         if Escape then
            Escape := False;
         elsif S (I) = '\' then
            Escape := True;
         elsif Quote /= ASCII.NUL then
            if S (I) = Quote then
               Quote := ASCII.NUL;
            end if;
         elsif S (I) in '"' | ''' then
            Quote := S (I);
         elsif Depth = 0 and then (for some C of Delimiters => C = S (I)) then
            return I;
         elsif S (I) in '(' | '[' | '{' then
            Depth := Depth + 1;
         elsif S (I) in ')' | ']' | '}' and then Depth > 0 then
            Depth := Depth - 1;
         end if;
      end loop;
      return S'Last + 1;
   end Find;

   --  Scale multiplies absolute lengths, px and pt.
   function Dimension
     (Raw : String; Em, Base, Percent : Float; Unitless : Boolean := False; Scale : Float := 1.0) return Float
   is
      S : constant String := Trim (Raw);
      I : Positive := S'First;
      V : Float;
   begin
      while I <= S'Last and then S (I) in '0' .. '9' | '.' | '-' | '+' loop
         I := I + 1;
      end loop;
      if I = S'First or else I - S'First > 12 then
         raise Invalid;
      end if;
      V := Float'Value (S (S'First .. I - 1));
      declare
         Unit : constant String := S (I .. S'Last);
      begin
         if Unit = "em" then
            V := V * Em;
         elsif Unit = "rem" then
            V := V * Base;
         elsif Unit = "%" then
            V := V * Percent / 100.0;
         elsif Unit = "pt" then
            V := V * 4.0 / 3.0 * Scale;
         elsif Unit = "" and then Unitless then
            V := V * Em;
         elsif Unit = "px" then
            V := V * Scale;
         elsif Unit /= "" or else V /= 0.0 then
            raise Invalid;
         end if;
      end;
      if V not in Pixels then
         raise Invalid;
      end if;
      return V;
   exception
      when Constraint_Error => raise Invalid;
   end Dimension;

   function Key (Name : String) return Property is
   begin
      if Name = "font-size" then
         return Font_Size;
      elsif Name = "font-family" then
         return Font_Family;
      elsif Name = "font-weight" then
         return Weight;
      elsif Name = "font-style" then
         return Slant;
      elsif Name = "line-height" then
         return Leading;
      elsif Name = "text-align" then
         return Align;
      elsif Name = "white-space" then
         return Spaces;
      elsif Name = "text-decoration" then
         return Decoration;
      elsif Name = "color" then
         return Ink;
      elsif Name in "background-color" | "background" then
         return Paper;
      elsif Name = "display" then
         return Display;
      elsif Name = "text-indent" then
         return Indent;
      elsif Name = "direction" then
         return Flow;
      elsif Name = "width" then
         return Width;
      elsif Name = "height" then
         return Height;
      elsif Name = "margin-top" then
         return Margin_T;
      elsif Name = "margin-right" then
         return Margin_R;
      elsif Name = "margin-bottom" then
         return Margin_B;
      elsif Name = "margin-left" then
         return Margin_L;
      elsif Name = "padding-top" then
         return Padding_T;
      elsif Name = "padding-right" then
         return Padding_R;
      elsif Name = "padding-bottom" then
         return Padding_B;
      elsif Name = "padding-left" then
         return Padding_L;
      elsif Name in "break-before" | "page-break-before" then
         return Page_Before;
      elsif Name in "break-after" | "page-break-after" then
         return Page_After;
      elsif Name in "break-inside" | "page-break-inside" then
         return Inside;
      elsif Name = "widows" then
         return Widows;
      elsif Name = "orphans" then
         return Orphans;
      elsif Name in "list-style" | "list-style-type" then
         return List_Style;
      elsif Name in "border" | "border-width" then
         return Border;
      elsif Name = "vertical-align" then
         return Vertical;
      else
         raise Invalid;
      end if;
   end Key;

   procedure Apply
     (C : in out Computed; Parent : Computed; K : Property; S : String; Options : Preferences)
   is
      Base : constant Float := Float (Options.Base_Size) * Options.Scale;
      function Length (Raw : String; Em, Base, Percent : Float; Unitless : Boolean := False) return Float is
        (CSS.Dimension (Raw, Em, Base, Percent, Unitless, Options.Scale));
      function Length_Value return Float is (Length (S, C.Size, Base, Float (Options.Width)));
   begin
      if S in "initial" | "inherit" | "unset" then
         declare
            Inherited : constant Boolean :=
              K in Font_Size .. Spaces | Ink | Indent | Flow | Widows | Orphans | List_Style;
            Source : constant Computed :=
              (if S = "inherit" or else (S = "unset" and then Inherited) then Parent
               else (Size => Base, others => <>));
         begin
            case K is
               when Font_Size => C.Size := Source.Size;
               when Font_Family => C.Family := Source.Family;
               when Weight => C.Weight := Source.Weight;
               when Slant => C.Italic := Source.Italic;
               when Leading => C.Leading := Source.Leading;
               when Align => C.Align := Source.Align;
               when Spaces => C.Spaces := Source.Spaces;
               when Ink => C.Foreground := Source.Foreground;
               when Paper => C.Background := Source.Background;
               when Display => C.Display := Source.Display;
               when Indent => C.Indent := Source.Indent;
               when Flow => C.Flow := Source.Flow;
               when Width => C.Width := Source.Width;
               when Height => C.Height := Source.Height;
               when Page_Before => C.Break_Before := Source.Break_Before;
               when Page_After => C.Break_After := Source.Break_After;
               when Inside => C.Avoid_Split := Source.Avoid_Split;
               when Widows => C.Widows := Source.Widows;
               when Orphans => C.Orphans := Source.Orphans;
               when List_Style => C.Marker := Source.Marker;
               when Border => C.Border := Source.Border;
               --  Baseline carries the parent's shift: initial is the parent's baseline.
               when Vertical => C.Baseline := Parent.Baseline;
               when Margin_T => C.Margin.Top := Source.Margin.Top;
               when Margin_R => C.Margin.Right := Source.Margin.Right;
               when Margin_B => C.Margin.Bottom := Source.Margin.Bottom;
               when Margin_L => C.Margin.Left := Source.Margin.Left;
               when Padding_T => C.Padding.Top := Source.Padding.Top;
               when Padding_R => C.Padding.Right := Source.Padding.Right;
               when Padding_B => C.Padding.Bottom := Source.Padding.Bottom;
               when Padding_L => C.Padding.Left := Source.Padding.Left;
               when Decoration =>
                  C.Underline := Source.Underline;
                  C.Strike := Source.Strike;
            end case;
         end;
         return;
      end if;
      case K is
         when Font_Size => C.Size := Length (S, Parent.Size, Base, Parent.Size);
         when Font_Family => C.Family := U (Unquote (Trim (S (S'First .. Find (S, S'First, ",") - 1))));
         when Weight =>
            if S in "bold" | "bolder" then
               C.Weight := 700;
            elsif S in "normal" | "lighter" then
               C.Weight := 400;
            else
               C.Weight := Integer'Value (S);
            end if;
         when Slant => C.Italic := S in "italic" | "oblique";
         when Leading =>
            C.Leading := (if S = "normal" then 1.4 else Length (S, C.Size, Base, C.Size, True) / C.Size);
         when Align => C.Align := Alignment'Value (S);
         when Flow => C.Flow := Direction'Value (S);
         when Spaces =>
            C.Spaces := (if S in "pre" | "pre-wrap" then Preserve elsif S = "pre-line" then Pre_Line
                         elsif S = "nowrap" then No_Wrap else Collapse);
         when Decoration =>
            C.Underline := XML.Token (S, "underline");
            C.Strike := XML.Token (S, "line-through");
         when Ink => C.Foreground := U (S);
         when Paper => C.Background := U (S);
         when Display =>
            if S = "none" then
               C.Display := Hidden;
            elsif S in "block" | "list-item" | "table" then
               C.Display := Block_Box;
            elsif S in "inline" | "inline-block" then
               C.Display := Inline_Box;
            else
               raise Invalid;
            end if;
         when Indent => C.Indent := Length_Value;
         when Width => C.Width := Length_Value;
         when Height => C.Height := Length_Value;
         when Margin_T => C.Margin.Top := Length_Value;
         when Margin_R => C.Margin.Right := Length_Value;
         when Margin_B => C.Margin.Bottom := Length_Value;
         when Margin_L => C.Margin.Left := Length_Value;
         when Padding_T => C.Padding.Top := Length_Value;
         when Padding_R => C.Padding.Right := Length_Value;
         when Padding_B => C.Padding.Bottom := Length_Value;
         when Padding_L => C.Padding.Left := Length_Value;
         when Page_Before => C.Break_Before := S in "always" | "page";
         when Page_After => C.Break_After := S in "always" | "page";
         when Inside => C.Avoid_Split := S in "avoid" | "avoid-page";
         when List_Style =>
            C.Marker := (if S in "circle" | "square" then Disc else Marker_Kind'Value (S));
         when Border =>
            C.Border := (if S = "none" then 0.0 else
                           Length (S (S'First .. Find (S, S'First, " ") - 1), C.Size, Base, Float (Options.Width)));
         when Vertical =>
            --  Down is positive. Lengths and percentages of the line height raise.
            C.Baseline := Parent.Baseline +
              (if S = "baseline" then 0.0 elsif S = "sub" then Parent.Size * 0.2
               elsif S = "super" then -Parent.Size * 0.35
               else -Length (S, C.Size, Base, C.Leading * C.Size));
         when Widows | Orphans =>
            if S = "" or else (for some Digit of S => Digit not in '0' .. '9') then
               raise Invalid;
            elsif K = Widows then
               C.Widows := Positive'Value (S);
            else
               C.Orphans := Positive'Value (S);
            end if;
      end case;
   exception
      when Constraint_Error => raise Invalid;
   end Apply;

   procedure Compute
     (Book : in out Containers.Source; Path : Unbounded_String;
      Tree : XML.Elements.Vector; Options : Preferences; Stop : Jobs.Cancellation;
      Sheet : out Styles.Table.Vector; Fonts : out Embedded.Faces.Vector;
      Warnings : out Natural; Status : out Code)
   is
      Data : Blocks.Vector;
      Selectors : Rules.Vector;
      Previous, Last_Child : array (1 .. Tree.Last_Index) of Natural := [others => 0];
      Budget : Natural := 4_000_000;
      Bytes_Left : Natural := Max_Sheet;
      Imports_Left : Natural := 32;
      Chain : array (1 .. 8) of Unbounded_String;
      Cancel, Stale : exception;

      procedure Charge (Amount : Natural := 1) is
      begin
         if Stop.Requested then
            raise Cancel;
         elsif Amount > Budget then
            raise Limit;
         end if;
         Budget := Budget - Amount;
      end Charge;

      procedure Warn is
      begin
         Warnings := Warnings + 1;
      end Warn;

      procedure Add_Declaration (List : in out Declarations.Vector; Name, Value : String; Strong : Boolean) is
         Values : array (1 .. 4) of Unbounded_String;
         Count : Natural := 0;
         I : Positive := Value'First;
         Start : Positive;
      begin
         if Value'Length not in 1 .. 512 or else List.Last_Index >= 128 then
            raise Invalid;
         end if;
         if Name in "margin" | "padding" then
            while I <= Value'Last loop
               if Count = 4 then
                  raise Invalid;
               end if;
               Start := I;
               while I <= Value'Last and then Value (I) not in Space loop
                  I := I + 1;
               end loop;
               Count := Count + 1;
               Values (Count) := U (Value (Start .. I - 1));
               while I <= Value'Last and then Value (I) in Space loop
                  I := I + 1;
               end loop;
            end loop;
            if Count = 1 then
               Values (2) := Values (1);
            end if;
            if Count < 3 then
               Values (3) := Values (1);
            end if;
            if Count < 4 then
               Values (4) := Values (2);
            end if;
            for J in 1 .. 4 loop
               List.Append (Declaration'
                 (Property'Val (Property'Pos (if Name = "margin" then Margin_T else Padding_T) + J - 1),
                  Values (J), Strong));
            end loop;
         else
            List.Append (Declaration'(Key (Name), U (Value), Strong));
         end if;
      exception
         when Invalid => Warn;
      end Add_Declaration;

      function Parse_List (S : String) return Declarations.Vector is
         List : Declarations.Vector;
         I : Positive := S'First;
         J, K : Positive;
      begin
         while I <= S'Last loop
            J := Find (S, I, ";");
            K := Find (S (I .. J - 1), I, ":");
            if K < J then
               declare
                  Name : constant String := Lower (Trim (S (I .. K - 1)));
                  V : constant String := Lower (Trim (S (K + 1 .. J - 1)));
                  Bang : constant Natural := Fixed.Index (V, "!", Ada.Strings.Backward);
                  Strong : constant Boolean := Bang > 0 and then Trim (V (Bang + 1 .. V'Last)) = "important";
               begin
                  Add_Declaration (List, Name, (if Strong then Trim (V (V'First .. Bang - 1)) else V), Strong);
               end;
            elsif Trim (S (I .. J - 1)) /= "" then
               Warn;
            end if;
            I := J + 1;
         end loop;
         return List;
      end Parse_List;

      procedure Selector (S : String) is
         R : Rule;
         I : Positive := S'First;
         J : Positive;
         Op : Character := ' ';
      begin
         if S'Length not in 1 .. 256 or else Selectors.Last_Index >= 2_048 then
            raise Invalid;
         end if;
         R.Block := Data.Last_Index;
         while I <= S'Last loop
            J := Find (S, I, " >+~" & ASCII.LF & ASCII.HT & ASCII.CR);
            if J = I or else R.Chain.Last_Index = 16 then
               raise Invalid;
            end if;
            R.Chain.Append (Compound'(U (S (I .. J - 1)), Op));
            if S (I) not in '#' | '.' | '[' | ':' | '*' then
               R.Specificity := R.Specificity + 1;
            end if;
            for C of S (I .. J - 1) loop
               if C = '#' then
                  R.Specificity := R.Specificity + 100_000;
               elsif C in '.' | ':' | '[' then
                  R.Specificity := R.Specificity + 300;
               end if;
            end loop;
            I := J;
            Op := ' ';
            while I <= S'Last and then S (I) in Space loop
               I := I + 1;
            end loop;
            if I <= S'Last and then S (I) in Separator then
               Op := S (I);
               I := I + 1;
               while I <= S'Last and then S (I) in Space loop
                  I := I + 1;
               end loop;
               if I > S'Last then
                  raise Invalid;
               end if;
            end if;
         end loop;
         Selectors.Append (R);
      exception
         when Invalid => Warn;
      end Selector;

      function Match (E : XML.Element; I : Positive; S : String) return Boolean is
         A : Positive := S'First;
         B : Positive;
         Mark : Character;
      begin
         Charge (S'Length);
         while A <= S'Last loop
            Mark := S (A);
            if Mark = '[' then
               B := A + 1;
               while B <= S'Last and then S (B) /= ']' loop
                  B := B + 1;
               end loop;
               if B > S'Last then
                  return False;
               end if;
               declare
                  Part : constant String := Trim (S (A + 1 .. B - 1));
                  Eq : constant Natural := Fixed.Index (Part, "=");
                  Name : constant String := (if Eq = 0 then Part else Trim (Part (Part'First .. Eq - 1)));
               begin
                  if not (for some F of E.Fields => F.URI = "" and then F.Name = Name) or else
                    (Eq /= 0 and then XML.Get (E, Name) /= Unquote (Trim (Part (Eq + 1 .. Part'Last))))
                  then
                     return False;
                  end if;
               end;
               A := B + 1;
            else
               if Mark in '.' | '#' | ':' then
                  A := A + 1;
               else
                  Mark := ' ';
               end if;
               B := A;
               while B <= S'Last and then S (B) not in '.' | '#' | ':' | '[' loop
                  B := B + 1;
               end loop;
               if B = A then
                  return False;
               end if;
               declare
                  V : constant String := S (A .. B - 1);
               begin
                  case Mark is
                     when '#' =>
                        if XML.Get (E, "id") /= V then
                           return False;
                        end if;
                     when '.' =>
                        declare
                           Class : constant String := XML.Get (E, "class");
                        begin
                           Charge (Class'Length);
                           if not XML.Token (Class, V) then
                              return False;
                           end if;
                        end;
                     when ':' =>
                        if not ((V = "first-child" and then Previous (I) = 0 and then E.Parent /= 0)
                                or else (V = "root" and then I = 1)
                                or else (V = "link" and then E.Name = "a" and then XML.Get (E, "href") /= ""))
                        then
                           return False;
                        end if;
                     when others =>
                        if V /= "*" and then E.Name /= V then
                           return False;
                        end if;
                  end case;
               end;
               A := B;
            end if;
         end loop;
         return True;
      end Match;

      function Matches (R : Rule; Part : Positive; I : Natural) return Boolean is
         Op : constant Character := R.Chain (Part).Relation;
         J : Natural := I;
      begin
         if I = 0 or else not Match (Tree (I), I, To_String (R.Chain (Part).Selector)) then
            return False;
         elsif Part = 1 then
            return True;
         end if;
         loop
            J := (if Op in '+' | '~' then Previous (J) else Tree (J).Parent);
            exit when J = 0;
            if Matches (R, Part - 1, J) then
               return True;
            end if;
            exit when Op in '>' | '+';
         end loop;
         return False;
      end Matches;

      function Media (Query : String) return Boolean is
         S : constant String := Lower (Query);
         A : constant Natural := Fixed.Index (S, "width:");
      begin
         if Fixed.Index (S, "print") /= 0 then
            return False;
         end if;
         if A /= 0 then
            declare
               B : constant Positive := Find (S, A + 6, ")");
               --  Media queries compare CSS pixels.
               W : constant Float := Dimension (S (A + 6 .. B - 1), 16.0, 16.0, Float (Options.Width))
                 * Options.Scale;
            begin
               return (if Fixed.Index (S, "max-width") /= 0 then Float (Options.Width) <= W
                       else Float (Options.Width) >= W);
            end;
         end if;
         return Trim (S) in "" | "screen" | "all";
      exception
         when Invalid => return False;
      end Media;

      procedure Font_Face (S, Base : String) is
         Face : Embedded.Descriptor;
         I : Positive := S'First;
         J, K : Positive;
      begin
         if Fonts.Last_Index >= 4 then
            raise Invalid;
         end if;
         while I <= S'Last loop
            J := Find (S, I, ";");
            K := Find (S (I .. J - 1), I, ":");
            if K < J then
               declare
                  Name : constant String := Lower (Trim (S (I .. K - 1)));
                  V : constant String := Trim (S (K + 1 .. J - 1));
               begin
                  if Name = "font-family" then
                     Face.Family := U (Lower (Unquote (V)));
                  elsif Name = "font-weight" then
                     Face.Weight := (if V = "bold" then 700 elsif V = "normal" then 400 else Positive'Value (V));
                  elsif Name = "font-style" then
                     Face.Italic := V in "italic" | "oblique";
                  elsif Name = "src" and then V'Length > 5 and then Lower (V (V'First .. V'First + 3)) = "url(" then
                     declare
                        Last : constant Positive := Find (V, V'First + 4, ")");
                        Ref : constant String := Unquote (Trim (V (V'First + 4 .. Last - 1)));
                        Target : constant URIs.Target := URIs.Resolve (Base, Ref);
                     begin
                        if Last <= V'Last and then Target.Valid then
                           Face.Path := Target.Path;
                        end if;
                     end;
                  end if;
               end;
            end if;
            I := J + 1;
         end loop;
         if Length (Face.Family) not in 1 .. 128 or else Face.Path = "" or else Face.Weight not in 100 .. 900 then
            raise Invalid;
         end if;
         Fonts.Append (Face);
      exception
         when Invalid | Constraint_Error => Warn;
      end Font_Face;

      procedure Parse (S, Base : String; Depth, Nesting : Natural);

      procedure Import (Ref, Base : String; Depth : Positive) is
         Target : constant URIs.Target := URIs.Resolve (Base, Ref);
      begin
         if Ref = "" or else not Target.Valid or else Depth > Chain'Last
           or else (for some I in 1 .. Depth - 1 => Chain (I) = Target.Path)
         then
            Warn;
            return;
         end if;
         if Imports_Left = 0 then
            raise Limit;
         end if;
         Imports_Left := Imports_Left - 1;
         Charge (1_024);
         Chain (Depth) := Target.Path;
         declare
            File : constant Containers.Resource :=
              Containers.Read (Book, To_String (Target.Path), Stop, Books.Limits.Size (Bytes_Left));
         begin
            case File.Status is
               when OK =>
                  Bytes_Left := Bytes_Left - Length (File.Data);
                  Parse (Clean (To_String (File.Data)), To_String (Target.Path), Depth, 0);
               when Source_Changed => raise Stale;
               when Stopped => raise Cancel;
               when others => Warn;
            end case;
         end;
      end Import;

      procedure Parse (S, Base : String; Depth, Nesting : Natural) is
         I : Positive := S'First;
         J, K, A, B : Positive;
      begin
         if Nesting > 8 then
            raise Limit;
         end if;
         Charge (S'Length);
         while I <= S'Last loop
            if S (I) in Space | ';' then
               I := I + 1;
            else
               J := Find (S, I, "{;");
               if J > S'Last then
                  Warn;
                  return;
               end if;
               if S (J) = ';' then
                  if J - I > 7 and then S (I .. I + 6) = "@import" then
                     declare
                        Ref : constant String := Trim (S (I + 7 .. J - 1));
                     begin
                        if Ref'Length > 5 and then Ref (Ref'First .. Ref'First + 3) = "url("
                          and then Ref (Ref'Last) = ')'
                        then
                           Import (Unquote (Trim (Ref (Ref'First + 4 .. Ref'Last - 1))), Base, Depth + 1);
                        else
                           Import (Unquote (Ref), Base, Depth + 1);
                        end if;
                     end;
                  else
                     Warn;
                  end if;
                  I := J + 1;
               else
                  K := Find (S, J + 1, "}");
                  if K > S'Last then
                     Warn;
                     return;
                  end if;
                  if S (I) = '@' then
                     if Lower (Trim (S (I .. J - 1))) = "@font-face" then
                        Font_Face (S (J + 1 .. K - 1), Base);
                     elsif J - I >= 6 and then S (I .. I + 5) = "@media" then
                        if Media (S (I + 6 .. J - 1)) then
                           Parse (S (J + 1 .. K - 1), Base, Depth, Nesting + 1);
                        end if;
                     else
                        Warn;
                     end if;
                  else
                     if Data.Last_Index >= 2_048 then
                        raise Limit;
                     end if;
                     Data.Append (Parse_List (S (J + 1 .. K - 1)));
                     A := I;
                     while A < J loop
                        B := Find (S (A .. J - 1), A, ",");
                        Selector (Trim (S (A .. B - 1)));
                        A := B + 1;
                     end loop;
                  end if;
                  I := K + 1;
               end if;
            end if;
         end loop;
      end Parse;

      procedure Style_Node (I : Positive) is
         E : XML.Element renames Tree (I);
         Parent : Computed;
         C : Computed;
         Selected : Winners;
         procedure Select_List (List : Declarations.Vector; Specificity : Natural) is
         begin
            Charge (List.Last_Index);
            for D of List loop
               declare
                  Rank : constant Positive := 1 + Specificity + (if D.Important then 100_000_000 else 0);
               begin
                  if Rank >= Selected (D.Key).Rank then
                     declare
                        Trial : Computed := C;
                     begin
                        Apply (Trial, Parent, D.Key, To_String (D.Value), Options);
                        Selected (D.Key) := (Rank, D.Value);
                     exception
                        when Invalid => Warn;
                     end;
                  end if;
               end;
            end loop;
         end Select_List;
      begin
         if E.Parent = 0 then
            Parent.Size := Float (Options.Base_Size) * Options.Scale;
         else
            Parent := Sheet (E.Parent);
            if not E.Is_Text then
               Previous (I) := Last_Child (E.Parent);
               Last_Child (E.Parent) := I;
            end if;
         end if;
         C := Defaults (E, Parent);
         if Options.Publisher and then not E.Is_Text then
            for R of Selectors loop
               if Matches (R, R.Chain.Last_Index, I) then
                  Select_List (Data (R.Block), R.Specificity);
               end if;
            end loop;
            Select_List (Parse_List (Clean (XML.Get (E, "style"))), 50_000_000);
            for K in Property loop
               if Selected (K).Rank > 0 then
                  begin
                     Apply (C, Parent, K, To_String (Selected (K).Value), Options);
                  exception
                     when Invalid => Warn;
                  end;
               end if;
            end loop;
         end if;
         Sheet.Append (C);
      end Style_Node;
   begin
      Sheet.Clear;
      Fonts.Clear;
      Warnings := 0;
      Status := OK;
      if Options.Publisher then
         for I in 1 .. Tree.Last_Index loop
            declare
               E : XML.Element renames Tree (I);
            begin
               Charge;
               if E.Name = "style" and then Media (XML.Get (E, "media")) then
                  declare
                     Source : Unbounded_String;
                  begin
                     for J in I + 1 .. E.Last loop
                        if Tree (J).Is_Text then
                           Append (Source, Tree (J).Content);
                        end if;
                     end loop;
                     if Length (Source) > Bytes_Left then
                        raise Limit;
                     end if;
                     Bytes_Left := Bytes_Left - Length (Source);
                     Parse (Clean (To_String (Source)), To_String (Path), 0, 0);
                  end;
               elsif E.Name = "link" and then XML.Token (XML.Get (E, "rel"), "stylesheet")
                 and then Media (XML.Get (E, "media"))
               then
                  Import (XML.Get (E, "href"), To_String (Path), 1);
               end if;
            end;
         end loop;
      end if;
      for I in 1 .. Tree.Last_Index loop
         Charge;
         Style_Node (I);
      end loop;
   exception
      when Cancel => Status := Stopped;
      when Stale => Status := Source_Changed;
      when Limit | Storage_Error => Status := Too_Large;
   end Compute;
end Books.CSS;
