with Books.Limits;
with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Hash;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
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
   --  A declaration's value lowercased outside quoted strings and url()
   --  arguments, whose case is the publication's.
   function Lower_Value (S : String) return String is
      Value : String := S;
      Quote : Character := ' ';
      In_URL : Boolean := False;
   begin
      for I in Value'Range loop
         if Quote /= ' ' then
            if Value (I) = Quote and then (I = Value'First or else Value (I - 1) /= '\') then
               Quote := ' ';
            end if;
         elsif In_URL then
            In_URL := Value (I) /= ')';
         elsif Value (I) in '"' | ''' then
            Quote := Value (I);
         elsif Value (I) in 'A' .. 'Z' then
            Value (I) := Ada.Characters.Handling.To_Lower (Value (I));
         elsif Value (I) = '(' and then I - Value'First >= 3 and then Lower (Value (I - 3 .. I - 1)) = "url" then
            In_URL := True;
         end if;
      end loop;
      return Value;
   end Lower_Value;
   function U (S : String) return Unbounded_String renames To_Unbounded_String;
   subtype Space is Character with Static_Predicate => Space in ' ' | ASCII.CR | ASCII.LF | ASCII.FF | ASCII.HT;
   subtype Separator is Character with Static_Predicate => Separator in '>' | '+' | '~';
   Limit, Invalid : exception;
   Max_Sheet : constant := 262_144;
   --  @font-face rules a chapter may declare; only faces its text selects load.
   Max_Faces : constant := 32;
   type Property is (Font_Size, Font_Family, Weight, Slant, Leading, Align, Spaces, Decoration, Ink, Paper,
                     Display, Indent, Flow, Width, Min_W, Max_W, Sizing, Height, Max_H, Margin_T, Margin_R, Margin_B,
                     Margin_L,
                     Padding_T, Padding_R, Padding_B, Padding_L, Page_Before, Page_After, Inside, Fragments,
                     Float_P, Clear_P, Position_P, Z_P, Inset_T, Inset_R, Inset_B, Inset_L,
                     Col_Count, Col_Width, Col_Gap, Rule_Style, Rule_Width, Rule_Ink,
                     Col_Span, Col_Fill, Flow_Into_P, Flow_From_P, Region_Before_P, Region_After_P,
                     Widows, Orphans, List_Style, Vertical, Count_Reset, Count_Increment, Count_Set,
                     Text_Transform, Caps, Hyphens_P, Hyphen_Lines_P, Letters, Words_Apart, Content_P, Quotes_P,
                     Line_T, Line_R, Line_B, Line_L, Width_T, Width_R, Width_B, Width_L, Ink_T, Ink_R, Ink_B, Ink_L,
                     Opacity_P, Outline_P, Outline_Style_P, Outline_Width_P, Outline_Ink_P, Shadow_P, Box_Shadow_P,
                     Writing_P, Orient_P, Combine_P, Ruby_Side_P, Ruby_Align_P, Ruby_Merge_P);
   subtype Line_Style is Property range Line_T .. Line_L;
   subtype Line_Width is Property range Width_T .. Width_L;
   subtype Line_Ink is Property range Ink_T .. Ink_L;
   --  The side a border property is for.
   function Side_Of (K : Property) return Styles.Side is
     (Styles.Side'Val (if K in Line_Style then Property'Pos (K) - Property'Pos (Line_T)
                       elsif K in Line_Ink then Property'Pos (K) - Property'Pos (Ink_T)
                       else Property'Pos (K) - Property'Pos (Width_T)));
   type Word_List is array (1 .. 8) of Unbounded_String;
   type Parts_Of is record
      Items : Word_List;
      Count : Natural := 0;
   end record;
   type Declaration is record
      Key : Property;
      Value : Unbounded_String;
      Important : Boolean;
   end record;
   package Declarations is new Ada.Containers.Vectors (Positive, Declaration);
   --  A selector is parsed once into compounds of simple selectors.
   type Simple_Kind is (Element_Sel, Id_Sel, Class_Sel, Attribute_Sel, Pseudo_Sel, Not_Sel, Is_Sel, Has_Sel);
   type Pseudo_Kind is (First_Child, Last_Child, Only_Child, Nth_Child, Nth_Last_Child, First_Of_Type,
                        Last_Of_Type, Only_Of_Type, Nth_Of_Type, Nth_Last_Of_Type, Empty, Root, Link, Lang,
                        Dynamic);
   type Simple is record
      Kind : Simple_Kind := Element_Sel;
      Pseudo : Pseudo_Kind := Root;
      Name, Value, URI : Unbounded_String;
      --  Element and attribute namespaces: any, or exactly URI.
      Any_Namespace : Boolean := True;
      --  Attribute operator: ' ' presence, '=', '~', '|', '^', '$' or '*'.
      Op : Character := ' ';
      Fold : Boolean := False;
      --  An+B of the nth pseudo-classes.
      A, B : Integer := 0;
      --  Arguments of :not, :is and :has, complex selectors: a range of Lists.
      --  A :has argument's first compound holds its leading combinator.
      First, Last : Natural := 0;
   end record;
   package Simples is new Ada.Containers.Vectors (Positive, Simple);
   type Compound_Range is record
      First, Last : Natural := 0;
   end record;
   package Compounds is new Ada.Containers.Vectors (Positive, Compound_Range);
   type Compound is record
      Index : Positive;
      Relation : Character;
   end record;
   package Parts is new Ada.Containers.Vectors (Positive, Compound);
   --  Selectors as compounds and the combinators between them.
   package Chains is new Ada.Containers.Vectors (Positive, Parts.Vector, Parts."=");
   type Prefix is record
      Name, URI : Unbounded_String;
   end record;
   package Prefixes is new Ada.Containers.Vectors (Positive, Prefix);
   --  The element a rule styles, or one of its pseudo-elements.
   type Element_Part is (Whole, Before_Part, After_Part, Letter_Part, Marker_Part, Line_Part);
   type Rule is record
      Chain : Parts.Vector;
      Specificity, Block : Natural := 0;
      Part : Element_Part := Whole;
   end record;
   package Rules is new Ada.Containers.Vectors (Positive, Rule);
   package Blocks is new Ada.Containers.Vectors (Positive, Declarations.Vector, Declarations."=");
   type Choice is record
      Rank : Natural := 0;
      Value : Unbounded_String;
   end record;
   type Winners is array (Property) of Choice;

   --  Remove comments outside strings. Decode escapes that cannot introduce
   --  delimiters into the subsequent selector and rule scans; leave any other
   --  as a backslash and its character.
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
               if Point = 0 or else Point > 16#10FFFF# or else Point in 16#D800# .. 16#DFFF# then
                  Append (Value, Guikit.Utf8.Encode (16#FFFD#));
               elsif Point >= 128 then
                  Append (Value, Guikit.Utf8.Encode (Point));
               elsif Character'Val (Point) in '0' .. '9' | 'a' .. 'z' | 'A' .. 'Z' | '-' | '_' then
                  Append (Value, Character'Val (Point));
               else
                  --  A character that would be syntax stays escaped, as a
                  --  backslash and itself, for Unescape to take literally.
                  Append (Value, '\' & Character'Val (Point));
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

   --  Take every backslash's next character literally, as Clean left them.
   function Unescape (S : String) return String is
      Value : Unbounded_String;
      I : Positive := S'First;
   begin
      while I <= S'Last loop
         if S (I) = '\' and then I < S'Last then
            I := I + 1;
         end if;
         Append (Value, S (I));
         I := I + 1;
      end loop;
      return To_String (Value);
   end Unescape;

   --  The position after the identifier at From: letters, digits, '-', '_',
   --  non-ASCII and escaped characters.
   function Name_End (S : String; From : Positive) return Positive is
      I : Positive := From;
   begin
      while I <= S'Last loop
         if S (I) = '\' and then I < S'Last then
            I := I + 2;
         elsif S (I) in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_' or else Character'Pos (S (I)) >= 128 then
            I := I + 1;
         else
            exit;
         end if;
      end loop;
      return I;
   end Name_End;

   --  An+B: odd, even, B, An, An+B and -n+B, spaces around the sign allowed.
   procedure Nth (Raw : String; A, B : out Integer) is
      S : Unbounded_String;
   begin
      for C of Lower (Raw) loop
         if C not in Space then
            Append (S, C);
         end if;
      end loop;
      declare
         T : constant String := To_String (S);
         N : constant Natural := Fixed.Index (T, "n");
      begin
         if T = "odd" then
            A := 2;
            B := 1;
         elsif T = "even" then
            A := 2;
            B := 0;
         elsif N = 0 then
            A := 0;
            B := Integer'Value (T);
         else
            declare
               Head : constant String := T (T'First .. N - 1);
               Tail : constant String := T (N + 1 .. T'Last);
            begin
               A := (if Head in "" | "+" then 1 elsif Head = "-" then -1 else Integer'Value (Head));
               if Tail /= "" and then Tail (Tail'First) not in '+' | '-' then
                  raise Invalid;
               end if;
               B := (if Tail = "" then 0 else Integer'Value (Tail));
            end;
         end if;
      end;
      if abs A > 100_000 or else abs B > 100_000 then
         raise Invalid;
      end if;
   exception
      when Constraint_Error => raise Invalid;
   end Nth;

   --  Whether Position is A * n + B for some n >= 0.
   function Is_Nth (A, B : Integer; Position : Positive) return Boolean is
     (if A = 0 then Position = B else (Position - B) mod A = 0 and then (Position - B) / A >= 0);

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
     (Raw : String; Em, Base, Percent : Float; Unitless : Boolean := False; Scale : Float := 1.0;
      Bounded : Boolean := True) return Float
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
      if Bounded and then V not in Pixels then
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
      elsif Name = "text-transform" then
         return Text_Transform;
      elsif Name in "font-variant" | "font-variant-caps" then
         return Caps;
      elsif Name in "hyphens" | "-webkit-hyphens" | "-epub-hyphens" | "-moz-hyphens" | "-ms-hyphens" then
         return Hyphens_P;
      elsif Name in "hyphenate-limit-lines" | "-webkit-hyphenate-limit-lines" | "-epub-hyphenate-limit-lines"
                  | "-ms-hyphenate-limit-lines"
      then
         return Hyphen_Lines_P;
      elsif Name = "letter-spacing" then
         return Letters;
      elsif Name = "opacity" then
         return Opacity_P;
      elsif Name in "writing-mode" | "-epub-writing-mode" | "-webkit-writing-mode" | "-ms-writing-mode" then
         return Writing_P;
      elsif Name in "text-orientation" | "-epub-text-orientation" | "-webkit-text-orientation" then
         return Orient_P;
      elsif Name in "text-combine-upright" | "-epub-text-combine" | "-webkit-text-combine"
                  | "-ms-text-combine-horizontal" | "text-combine-horizontal"
      then
         return Combine_P;
      elsif Name in "ruby-position" | "-webkit-ruby-position" | "-epub-ruby-position" then
         return Ruby_Side_P;
      elsif Name in "ruby-align" | "-webkit-ruby-align" then
         return Ruby_Align_P;
      elsif Name = "ruby-merge" then
         return Ruby_Merge_P;
      elsif Name = "outline" then
         return Outline_P;
      elsif Name = "outline-style" then
         return Outline_Style_P;
      elsif Name = "outline-width" then
         return Outline_Width_P;
      elsif Name = "outline-color" then
         return Outline_Ink_P;
      elsif Name = "text-shadow" then
         return Shadow_P;
      elsif Name in "box-shadow" | "-webkit-box-shadow" then
         return Box_Shadow_P;
      elsif Name = "word-spacing" then
         return Words_Apart;
      elsif Name = "content" then
         return Content_P;
      elsif Name = "quotes" then
         return Quotes_P;
      elsif Name = "text-indent" then
         return Indent;
      elsif Name = "direction" then
         return Flow;
      elsif Name = "width" then
         return Width;
      elsif Name = "min-width" then
         return Min_W;
      elsif Name = "max-width" then
         return Max_W;
      elsif Name in "box-sizing" | "-webkit-box-sizing" | "-moz-box-sizing" then
         return Sizing;
      elsif Name = "height" then
         return Height;
      elsif Name = "max-height" then
         return Max_H;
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
      elsif Name in "box-decoration-break" | "-webkit-box-decoration-break" then
         return Fragments;
      elsif Name = "float" then
         return Float_P;
      elsif Name = "position" then
         return Position_P;
      elsif Name = "z-index" then
         return Z_P;
      elsif Name = "top" then
         return Inset_T;
      elsif Name = "right" then
         return Inset_R;
      elsif Name = "bottom" then
         return Inset_B;
      elsif Name = "left" then
         return Inset_L;
      elsif Name = "column-count" then
         return Col_Count;
      elsif Name = "column-width" then
         return Col_Width;
      elsif Name in "column-gap" | "gap" then
         return Col_Gap;
      elsif Name = "column-rule-style" then
         return Rule_Style;
      elsif Name = "column-rule-width" then
         return Rule_Width;
      elsif Name = "column-rule-color" then
         return Rule_Ink;
      elsif Name = "column-span" then
         return Col_Span;
      elsif Name = "column-fill" then
         return Col_Fill;
      elsif Name in "flow-into" | "-webkit-flow-into" | "-ms-flow-into" then
         return Flow_Into_P;
      elsif Name in "flow-from" | "-webkit-flow-from" | "-ms-flow-from" then
         return Flow_From_P;
      elsif Name = "-webkit-region-break-before" then
         return Region_Before_P;
      elsif Name = "-webkit-region-break-after" then
         return Region_After_P;
      elsif Name = "clear" then
         return Clear_P;
      elsif Name = "widows" then
         return Widows;
      elsif Name = "orphans" then
         return Orphans;
      elsif Name = "list-style-type" then
         return List_Style;
      elsif Name = "counter-reset" then
         return Count_Reset;
      elsif Name = "counter-increment" then
         return Count_Increment;
      elsif Name = "counter-set" then
         return Count_Set;
      elsif Name = "border-top-color" then
         return Ink_T;
      elsif Name = "border-right-color" then
         return Ink_R;
      elsif Name = "border-bottom-color" then
         return Ink_B;
      elsif Name = "border-left-color" then
         return Ink_L;
      elsif Name = "border-top-style" then
         return Line_T;
      elsif Name = "border-right-style" then
         return Line_R;
      elsif Name = "border-bottom-style" then
         return Line_B;
      elsif Name = "border-left-style" then
         return Line_L;
      elsif Name = "border-top-width" then
         return Width_T;
      elsif Name = "border-right-width" then
         return Width_R;
      elsif Name = "border-bottom-width" then
         return Width_B;
      elsif Name = "border-left-width" then
         return Width_L;
      elsif Name = "vertical-align" then
         return Vertical;
      else
         raise Invalid;
      end if;
   end Key;

   --  A font-family list as Books keeps it: names unquoted and unescaped,
   --  each unquoted name's spaces collapsed, joined by commas.
   function Families (S : String) return String is
      Result : Unbounded_String;
      I : Positive := S'First;
      J : Positive;
   begin
      while I <= S'Last loop
         J := Find (S, I, ",");
         declare
            Raw : constant String := Trim (S (I .. J - 1));
            Name : Unbounded_String;
            Gap : Boolean := False;
         begin
            if Raw = "" then
               raise Invalid;
            elsif Raw (Raw'First) in '"' | ''' then
               Name := U (Unescape (Unquote (Raw)));
            else
               for C of Raw loop
                  if C in Space then
                     Gap := True;
                  else
                     if Gap then
                        Append (Name, ' ');
                     end if;
                     Gap := False;
                     Append (Name, C);
                  end if;
               end loop;
               Name := U (Unescape (To_String (Name)));
            end if;
            if Fixed.Index (To_String (Name), ",") /= 0 or else Length (Result) + Length (Name) > 256 then
               raise Invalid;
            end if;
            if Length (Result) > 0 then
               Append (Result, ',');
            end if;
            Append (Result, Name);
         end;
         I := J + 1;
      end loop;
      if Length (Result) = 0 then
         raise Invalid;
      end if;
      return To_String (Result);
   end Families;

   package Word_Lists is new Ada.Containers.Vectors (Positive, Unbounded_String);
   --  A value's words, split at spaces outside parentheses (so rgb(1, 2, 3)
   --  is one).
   function Words (Value : String) return Word_Lists.Vector is
      Result : Word_Lists.Vector;
      Current : Unbounded_String;
      Depth : Natural := 0;
   begin
      for Ch of Value loop
         if Ch = '(' then
            Depth := Depth + 1;
         elsif Ch = ')' and then Depth > 0 then
            Depth := Depth - 1;
         end if;
         if Depth = 0 and then Ch in ' ' | ASCII.HT | ASCII.LF | ASCII.CR then
            if Length (Current) > 0 then
               Result.Append (Current);
               Current := Null_Unbounded_String;
            end if;
         else
            Append (Current, Ch);
         end if;
         exit when Natural (Result.Length) >= 16;
      end loop;
      if Length (Current) > 0 then
         Result.Append (Current);
      end if;
      return Result;
   end Words;
   --  A text-shadow's first shadow: up to its first comma outside
   --  parentheses.
   function First_Shadow (Value : String) return String is
      Depth : Natural := 0;
   begin
      for I in Value'Range loop
         if Value (I) = '(' then
            Depth := Depth + 1;
         elsif Value (I) = ')' and then Depth > 0 then
            Depth := Depth - 1;
         elsif Value (I) = ',' and then Depth = 0 then
            return Value (Value'First .. I - 1);
         end if;
      end loop;
      return Value;
   end First_Shadow;
   function Outline_Drawn (Style : String) return Boolean is
     (Style in "dotted" | "dashed" | "solid" | "double" | "groove" | "ridge" | "inset" | "outset" | "auto");

   procedure Apply
     (C : in out Computed; Parent : Computed; K : Property; S : String; Options : Preferences)
   is
      Base : constant Float := Float (Options.Base_Size) * Options.Scale;
      function Length (Raw : String; Em, Base, Percent : Float; Unitless : Boolean := False) return Float is
        (CSS.Dimension (Raw, Em, Base, Percent, Unitless, Options.Scale));
      function Length_Value return Float is (Length (S, C.Size, Base, Float (Options.Width)));
      --  An outline's width: thin, medium or thick, else a length, at most
      --  64 pixels.
      type Shadow_Lengths is array (1 .. 4) of Float;
      --  A shadow's lengths (each within 64 pixels), how many it has, its
      --  colour ("" for the text's) and whether it is inset.
      procedure Shadow_Parts
        (Value : String; Values : out Shadow_Lengths; Count : out Natural; Ink : out Unbounded_String;
         Inset : out Boolean) is
      begin
         Values := [others => 0.0];
         Count := 0;
         Ink := Null_Unbounded_String;
         Inset := False;
         for Word of Words (Value) loop
            if To_String (Word) = "inset" then
               Inset := True;
            elsif Length (Word) > 0 and then Element (Word, 1) in '0' .. '9' | '.' | '-' | '+' then
               Count := Count + 1;
               if Count <= 4 then
                  Values (Count) :=
                    Float'Max (-64.0, Float'Min (64.0, Length (To_String (Word), C.Size, Base, C.Size)));
               end if;
            else
               Ink := Word;
            end if;
         end loop;
      end Shadow_Parts;
      function Outline_Measure (Value : String) return Float is
        (if Value = "thin" then 1.0 elsif Value = "medium" then 3.0 elsif Value = "thick" then 5.0
         else Float'Max (0.0, Float'Min (64.0, Length (Value, C.Size, Base, C.Size))));
      --  A percentage's share of its containing block: zero for any other value.
      function Share return Float is
        (if S'Length > 1 and then S (S'Last) = '%' then Length (S, C.Size, Base, 1.0) else 0.0);
   begin
      if S in "initial" | "inherit" | "unset" then
         declare
            Inherited : constant Boolean :=
              K in Font_Size .. Spaces | Ink | Indent | Flow | Widows | Orphans | List_Style | Text_Transform
                 | Caps | Hyphens_P | Hyphen_Lines_P | Letters | Words_Apart | Quotes_P | Writing_P | Orient_P
                 | Ruby_Side_P | Ruby_Align_P | Ruby_Merge_P;
            Source : constant Computed :=
              (if S = "inherit" or else (S = "unset" and then Inherited) then Styles.Physical (Parent)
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
               when Width =>
                  C.Width := Source.Width;
                  C.Width_Share := Source.Width_Share;
               when Min_W =>
                  C.Min_Width := Source.Min_Width;
                  C.Min_Share := Source.Min_Share;
               when Max_W =>
                  C.Max_Width := Source.Max_Width;
                  C.Max_Share := Source.Max_Share;
               when Sizing => C.Border_Box := Source.Border_Box;
               when Height => C.Height := Source.Height;
               when Max_H => C.Max_Height := Source.Max_Height;
               when Page_Before =>
                  C.Break_Before := Source.Break_Before;
                  C.Avoid_Before := Source.Avoid_Before;
               when Page_After =>
                  C.Break_After := Source.Break_After;
                  C.Avoid_After := Source.Avoid_After;
               when Inside => C.Avoid_Split := Source.Avoid_Split;
               when Fragments => C.Clone := Source.Clone;
               when Float_P => C.Floating := Source.Floating;
               when Clear_P => C.Clearing := Source.Clearing;
               when Position_P => C.Position := Source.Position;
               when Z_P =>
                  C.Stacked := Source.Stacked;
                  C.Z_Index := Source.Z_Index;
               when Inset_T =>
                  C.Offset.Top := Source.Offset.Top;
                  C.Placed (Top) := Source.Placed (Top);
               when Inset_R =>
                  C.Offset.Right := Source.Offset.Right;
                  C.Placed (Right) := Source.Placed (Right);
               when Inset_B =>
                  C.Offset.Bottom := Source.Offset.Bottom;
                  C.Placed (Bottom) := Source.Placed (Bottom);
               when Inset_L =>
                  C.Offset.Left := Source.Offset.Left;
                  C.Placed (Left) := Source.Placed (Left);
               when Col_Count => C.Columns := Source.Columns;
               when Col_Width => C.Column_Width := Source.Column_Width;
               when Col_Gap => C.Column_Gap := Source.Column_Gap;
               when Rule_Style => C.Rule_On := Source.Rule_On;
               when Rule_Width => C.Rule_Width := Source.Rule_Width;
               when Rule_Ink => C.Rule_Ink := Source.Rule_Ink;
               when Col_Span => C.Span_All := Source.Span_All;
               when Col_Fill => C.Fill_Auto := Source.Fill_Auto;
               when Flow_Into_P => C.Flow_Into := Source.Flow_Into;
               when Flow_From_P => C.Flow_From := Source.Flow_From;
               when Region_Before_P => C.Region_Before := Source.Region_Before;
               when Region_After_P => C.Region_After := Source.Region_After;
               when Widows => C.Widows := Source.Widows;
               when Orphans => C.Orphans := Source.Orphans;
               when List_Style =>
                  C.Marker := Source.Marker;
                  C.Marker_Text := Source.Marker_Text;
               when Count_Reset =>
                  C.Count_Reset := Source.Count_Reset;
                  C.Counter_Ops (Styles.Reset_Op) := Source.Counter_Ops (Styles.Reset_Op);
               when Text_Transform => C.Transform := Source.Transform;
               when Hyphens_P => C.Hyphens := Source.Hyphens;
               when Hyphen_Lines_P => C.Hyphen_Lines := Source.Hyphen_Lines;
               when Caps => C.Caps := Source.Caps;
               when Letters => C.Letter_Spacing := Source.Letter_Spacing;
               when Words_Apart => C.Word_Spacing := Source.Word_Spacing;
               when Content_P => C.Content := Source.Content;
               when Quotes_P => C.Quotes := Source.Quotes;
               when Count_Increment =>
                  C.Count_Increment := Source.Count_Increment;
                  C.Counter_Ops (Styles.Increment_Op) := Source.Counter_Ops (Styles.Increment_Op);
               when Count_Set =>
                  C.Count_Set := Source.Count_Set;
                  C.Counter_Ops (Styles.Set_Op) := Source.Counter_Ops (Styles.Set_Op);
               when Line_Ink => C.Inks (Side_Of (K)) := Source.Inks (Side_Of (K));
               when Line_Style =>
                  C.Lines (Side_Of (K)) := Source.Lines (Side_Of (K));
                  C.Kinds (Side_Of (K)) := Source.Kinds (Side_Of (K));
               when Width_T => C.Line_Width.Top := Source.Line_Width.Top;
               when Width_R => C.Line_Width.Right := Source.Line_Width.Right;
               when Width_B => C.Line_Width.Bottom := Source.Line_Width.Bottom;
               when Width_L => C.Line_Width.Left := Source.Line_Width.Left;
               --  Baseline carries the parent's shift: initial is the parent's baseline.
               when Vertical => C.Baseline := Parent.Baseline;
               when Margin_T => C.Margin.Top := Source.Margin.Top;
               when Margin_R =>
                  C.Margin.Right := Source.Margin.Right;
                  C.Auto_Right := Source.Auto_Right;
               when Margin_B => C.Margin.Bottom := Source.Margin.Bottom;
               when Margin_L =>
                  C.Margin.Left := Source.Margin.Left;
                  C.Auto_Left := Source.Auto_Left;
               when Padding_T => C.Padding.Top := Source.Padding.Top;
               when Padding_R => C.Padding.Right := Source.Padding.Right;
               when Padding_B => C.Padding.Bottom := Source.Padding.Bottom;
               when Padding_L => C.Padding.Left := Source.Padding.Left;
               when Decoration =>
                  C.Underline := Source.Underline;
                  C.Strike := Source.Strike;
               when Opacity_P => C.Opacity := Source.Opacity;
               when Writing_P => C.Writing := Source.Writing;
               when Orient_P => C.Orientation := Source.Orientation;
               when Combine_P => C.Combine := Source.Combine;
               when Ruby_Side_P => C.Ruby_Side := Source.Ruby_Side;
               when Ruby_Align_P => C.Ruby_Align := Source.Ruby_Align;
               when Ruby_Merge_P => C.Ruby_Collapse := Source.Ruby_Collapse;
               when Outline_P =>
                  C.Outlined := Source.Outlined;
                  C.Outline_Width := Source.Outline_Width;
                  C.Outline_Ink := Source.Outline_Ink;
               when Outline_Style_P => C.Outlined := Source.Outlined;
               when Outline_Width_P => C.Outline_Width := Source.Outline_Width;
               when Outline_Ink_P => C.Outline_Ink := Source.Outline_Ink;
               when Shadow_P =>
                  C.Shadowed := Source.Shadowed;
                  C.Shadow_X := Source.Shadow_X;
                  C.Shadow_Y := Source.Shadow_Y;
                  C.Shadow_Blur := Source.Shadow_Blur;
                  C.Shadow_Ink := Source.Shadow_Ink;
               when Box_Shadow_P =>
                  C.Boxed_Shadow := Source.Boxed_Shadow;
                  C.Box_X := Source.Box_X;
                  C.Box_Y := Source.Box_Y;
                  C.Box_Blur := Source.Box_Blur;
                  C.Box_Spread := Source.Box_Spread;
                  C.Box_Ink := Source.Box_Ink;
            end case;
         end;
         return;
      end if;
      case K is
         when Font_Size =>
            --  Absolute keywords scale the reader's base size, as medium.
            C.Size :=
              (if S = "xx-small" then Base * 0.6 elsif S = "x-small" then Base * 0.75
               elsif S = "small" then Base * 8.0 / 9.0 elsif S = "medium" then Base
               elsif S = "large" then Base * 1.2 elsif S = "x-large" then Base * 1.5
               elsif S = "xx-large" then Base * 2.0 elsif S = "xxx-large" then Base * 3.0
               elsif S = "smaller" then Parent.Size / 1.2 elsif S = "larger" then Parent.Size * 1.2
               else Length (S, Parent.Size, Base, Parent.Size));
         when Font_Family => C.Family := U (Lower (Families (S)));
         when Weight =>
            if S = "bold" then
               C.Weight := 700;
            elsif S = "normal" then
               C.Weight := 400;
            elsif S = "bolder" then
               C.Weight := (if Parent.Weight < 350 then 400 elsif Parent.Weight < 550 then 700 else 900);
            elsif S = "lighter" then
               C.Weight := (if Parent.Weight < 550 then 100 elsif Parent.Weight < 750 then 400 else 700);
            elsif S = "" or else (for some Digit of S => Digit not in '0' .. '9') or else Integer'Value (S) > 1_000
            then
               raise Invalid;
            else
               C.Weight := Integer'Max (100, Integer'Min (900, Integer'Value (S)));
            end if;
         when Slant => C.Italic := S in "italic" | "oblique";
         when Writing_P =>
            --  With the old SVG and Internet Explorer names.
            C.Writing :=
              (if S in "horizontal-tb" | "lr" | "lr-tb" | "rl" | "rl-tb" then Horizontal_TB
               elsif S in "vertical-rl" | "tb" | "tb-rl" | "sideways-rl" then Vertical_RL
               elsif S in "vertical-lr" | "tb-lr" | "sideways-lr" then Vertical_LR
               else raise Invalid);
            --  sideways-rl and -lr set every letter on its side.
            if S in "sideways-rl" | "sideways-lr" then
               C.Orientation := Sideways_Orientation;
            end if;
         when Orient_P =>
            C.Orientation :=
              (if S in "mixed" | "vertical-right" | "use-glyph-orientation" then Mixed_Orientation
               elsif S = "upright" then Upright_Orientation
               elsif S in "sideways" | "sideways-right" then Sideways_Orientation
               else raise Invalid);
         when Combine_P =>
            --  digits (some digits alone set across) is taken as none.
            C.Combine :=
              (if S in "all" | "horizontal" then True
               elsif S = "none" or else (S'Length >= 6 and then S (S'First .. S'First + 5) = "digits") then False
               else raise Invalid);
         when Ruby_Side_P =>
            --  With WebKit's before and after.
            C.Ruby_Side :=
              (if S in "over" | "before" | "alternate over" | "over alternate" then
                 (if S'Length > 9 then Alternate_Side else Over_Side)
               elsif S in "under" | "after" then Under_Side
               elsif S in "alternate" | "alternate under" | "under alternate" then Alternate_Side
               elsif S = "inter-character" then Inter_Character
               else raise Invalid);
         when Ruby_Align_P =>
            C.Ruby_Align :=
              (if S in "space-around" | "distribute-space" then Space_Around
               elsif S in "start" | "left" then Align_Start
               elsif S = "center" then Align_Center
               elsif S in "space-between" | "distribute-letter" then Space_Between
               else raise Invalid);
         when Ruby_Merge_P =>
            --  auto is taken as separate.
            C.Ruby_Collapse :=
              (if S = "collapse" then True elsif S in "separate" | "auto" then False else raise Invalid);
         when Opacity_P =>
            declare
               Value : constant Float :=
                 (if S'Length > 1 and then S (S'Last) = '%' then Float'Value (S (S'First .. S'Last - 1)) / 100.0
                  else Float'Value (S));
            begin
               C.Opacity := Float'Max (0.0, Float'Min (1.0, Value));
            end;
         when Outline_Style_P => C.Outlined := Outline_Drawn (S);
         when Outline_Width_P => C.Outline_Width := Outline_Measure (S);
         when Outline_Ink_P => C.Outline_Ink := U (S);
         when Outline_P =>
            --  Its style, width and colour, in any order; those left out
            --  their initial values.
            C.Outlined := False;
            C.Outline_Width := 3.0;
            C.Outline_Ink := Ada.Strings.Unbounded.Null_Unbounded_String;
            for Word of Words (S) loop
               if To_String (Word) in "none" | "hidden" | "dotted" | "dashed" | "solid" | "double" | "groove"
                 | "ridge" | "inset" | "outset" | "auto"
               then
                  C.Outlined := Outline_Drawn (To_String (Word));
               elsif To_String (Word) in "thin" | "medium" | "thick"
                 or else (Length (Word) > 0 and then Element (Word, 1) in '0' .. '9' | '.')
               then
                  C.Outline_Width := Outline_Measure (To_String (Word));
               else
                  C.Outline_Ink := Word;
               end if;
            end loop;
         when Shadow_P =>
            --  The first shadow: two lengths (a blur after them left out)
            --  and its colour before or after them, else the text's.
            C.Shadowed := False;
            C.Shadow_X := 0.0;
            C.Shadow_Y := 0.0;
            C.Shadow_Blur := 0.0;
            C.Shadow_Ink := Ada.Strings.Unbounded.Null_Unbounded_String;
            if S /= "none" then
               declare
                  Values : Shadow_Lengths;
                  Count : Natural;
                  Inset : Boolean;
               begin
                  Shadow_Parts (First_Shadow (S), Values, Count, C.Shadow_Ink, Inset);
                  if Count < 2 or else Count > 3 or else Inset then
                     raise Invalid;
                  end if;
                  C.Shadow_X := Values (1);
                  C.Shadow_Y := Values (2);
                  C.Shadow_Blur := Float'Max (0.0, Values (3));
                  C.Shadowed := True;
               end;
            end if;
         when Box_Shadow_P =>
            --  The first shadow, unless it is inset (inside the box, which
            --  narration does not draw): offsets, blur and spread.
            C.Boxed_Shadow := False;
            C.Box_X := 0.0;
            C.Box_Y := 0.0;
            C.Box_Blur := 0.0;
            C.Box_Spread := 0.0;
            C.Box_Ink := Ada.Strings.Unbounded.Null_Unbounded_String;
            if S /= "none" then
               declare
                  Values : Shadow_Lengths;
                  Count : Natural;
                  Inset : Boolean;
               begin
                  Shadow_Parts (First_Shadow (S), Values, Count, C.Box_Ink, Inset);
                  if Count < 2 then
                     raise Invalid;
                  end if;
                  C.Box_X := Values (1);
                  C.Box_Y := Values (2);
                  C.Box_Blur := Float'Max (0.0, Values (3));
                  C.Box_Spread := Values (4);
                  C.Boxed_Shadow := not Inset;
               end;
            end if;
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
         when Width =>
            if S = "auto" then
               C.Width := 0.0;
            else
               C.Width := Length_Value;
            end if;
            C.Width_Share := Share;
         when Min_W =>
            if S = "auto" then
               C.Min_Width := 0.0;
            else
               C.Min_Width := Length_Value;
            end if;
            C.Min_Share := Share;
         when Max_W =>
            if S = "none" then
               C.Max_Width := 0.0;
            else
               C.Max_Width := Length_Value;
            end if;
            C.Max_Share := Share;
         when Sizing =>
            if S not in "border-box" | "content-box" then
               raise Invalid;
            end if;
            C.Border_Box := S = "border-box";
         when Height => C.Height := Length_Value;
         when Max_H => C.Max_Height := (if S = "none" then 0.0 else Length_Value);
         when Margin_T => C.Margin.Top := (if S = "auto" then 0.0 else Length_Value);
         when Margin_R =>
            C.Auto_Right := S = "auto";
            C.Margin.Right := (if S = "auto" then 0.0 else Length_Value);
         when Margin_B => C.Margin.Bottom := (if S = "auto" then 0.0 else Length_Value);
         when Margin_L =>
            C.Auto_Left := S = "auto";
            C.Margin.Left := (if S = "auto" then 0.0 else Length_Value);
         when Padding_T => C.Padding.Top := Length_Value;
         when Padding_R => C.Padding.Right := Length_Value;
         when Padding_B => C.Padding.Bottom := Length_Value;
         when Padding_L => C.Padding.Left := Length_Value;
         when Page_Before | Page_After =>
            declare
               Forced : constant Boolean := S in "always" | "page" | "left" | "right" | "recto" | "verso";
               Avoided : constant Boolean := S in "avoid" | "avoid-page";
            begin
               if not (Forced or else Avoided or else S in "auto" | "column" | "avoid-column" | "region"
                                                        | "avoid-region")
               then
                  raise Invalid;
               end if;
               if K = Page_Before then
                  C.Break_Before := Forced;
                  C.Avoid_Before := Avoided;
                  C.Column_Before := S = "column";
                  C.Region_Before := S = "region";
               else
                  C.Break_After := Forced;
                  C.Avoid_After := Avoided;
                  C.Column_After := S = "column";
                  C.Region_After := S = "region";
               end if;
            end;
         when Inside => C.Avoid_Split := S in "avoid" | "avoid-page";
         when Fragments =>
            if S in "clone" | "slice" then
               C.Clone := S = "clone";
            end if;
         when Col_Count =>
            if S = "auto" then
               C.Columns := 0;
            elsif S'Length in 1 .. 4 and then (for all Ch of S => Ch in '0' .. '9') and then Natural'Value (S) >= 1 then
               C.Columns := Natural'Min (64, Natural'Value (S));
            else
               raise Invalid;
            end if;
         when Col_Width =>
            if S = "auto" then
               C.Column_Width := 0.0;
            elsif Fixed.Index (S, "%") /= 0 then
               raise Invalid;
            else
               C.Column_Width := Length (S, C.Size, Base, 0.0);
               if C.Column_Width < 0.0 then
                  raise Invalid;
               end if;
            end if;
         when Col_Gap =>
            C.Column_Gap := (if S = "normal" then -1.0 else Float'Max (0.0, Length_Value));
         when Rule_Style =>
            if S in "none" | "hidden" then
               C.Rule_On := False;
            elsif S in "solid" | "dotted" | "dashed" | "double" | "groove" | "ridge" | "inset" | "outset" then
               C.Rule_On := True;
            else
               raise Invalid;
            end if;
         when Rule_Width =>
            C.Rule_Width :=
              (if S = "thin" then 1.0 * Options.Scale elsif S = "medium" then 3.0 * Options.Scale
               elsif S = "thick" then 5.0 * Options.Scale elsif Fixed.Index (S, "%") /= 0 then raise Invalid
               else Float'Max (0.0, Length (S, C.Size, Base, 0.0)));
         when Rule_Ink => C.Rule_Ink := (if S = "currentcolor" then Null_Unbounded_String else U (S));
         when Col_Span =>
            if S in "all" | "none" then
               C.Span_All := S = "all";
            else
               raise Invalid;
            end if;
         when Col_Fill =>
            if S in "auto" | "balance" | "balance-all" then
               C.Fill_Auto := S = "auto";
            else
               raise Invalid;
            end if;
         --  A flow's name, and for flow-into element or content, which
         --  Books takes as element.
         when Flow_Into_P | Flow_From_P =>
            declare
               Space : constant Natural := Fixed.Index (S, " ");
               Name : constant String := (if Space = 0 then S else S (S'First .. Space - 1));
               Rest : constant String :=
                 (if Space = 0 then "" else Fixed.Trim (S (Space + 1 .. S'Last), Ada.Strings.Both));
               Value : Unbounded_String;
            begin
               if Name = "" or else Name in "none" | "auto" | "default"
                 or else not (for all Ch of Name => Ch in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '-' | '_')
                 or else Name (Name'First) in '0' .. '9'
                 or else (K = Flow_From_P and then Rest /= "")
                 or else Rest not in "" | "element" | "content"
               then
                  if S /= "none" then
                     raise Invalid;
                  end if;
               else
                  Value := U (Name);
               end if;
               if K = Flow_Into_P then
                  C.Flow_Into := Value;
               else
                  C.Flow_From := Value;
               end if;
            end;
         when Region_Before_P | Region_After_P =>
            if S not in "always" | "auto" | "avoid" | "left" | "right" then
               raise Invalid;
            elsif K = Region_Before_P then
               C.Region_Before := S = "always";
            else
               C.Region_After := S = "always";
            end if;
         --  inline-start and inline-end as in left-to-right text.
         when Float_P =>
            if S in "left" | "inline-start" then
               C.Floating := Float_Left;
            elsif S in "right" | "inline-end" then
               C.Floating := Float_Right;
            elsif S = "none" then
               C.Floating := No_Float;
            else
               raise Invalid;
            end if;
         when Position_P =>
            if S in "static" | "sticky" then
               C.Position := Static_Position;
            elsif S = "relative" then
               C.Position := Relative_Position;
            elsif S in "absolute" | "fixed" then
               C.Position := Absolute_Position;
            else
               raise Invalid;
            end if;
         when Z_P =>
            if S = "auto" then
               C.Stacked := False;
               C.Z_Index := 0;
            else
               declare
                  Digits_Of : constant String := (if S'Length > 1 and then S (S'First) in '-' | '+'
                                                  then S (S'First + 1 .. S'Last) else S);
               begin
                  if Digits_Of = "" or else Digits_Of'Length > 6
                    or else (for some Digit of Digits_Of => Digit not in '0' .. '9')
                  then
                     raise Invalid;
                  end if;
                  C.Stacked := True;
                  C.Z_Index := (if S (S'First) = '-' then -1 else 1) * Integer'Value (Digits_Of);
               end;
            end if;
         --  Offsets: a percentage of the page's width, or of its height for
         --  top and bottom.
         when Inset_T | Inset_R | Inset_B | Inset_L =>
            declare
               Where : constant Side := Side'Val (Property'Pos (K) - Property'Pos (Inset_T));
               Value : constant Float :=
                 (if S = "auto" then 0.0
                  else Length (S, C.Size, Base,
                               Float (if Where in Top | Bottom then Options.Height else Options.Width)));
            begin
               C.Placed (Where) := S /= "auto";
               case Where is
                  when Top => C.Offset.Top := Value;
                  when Right => C.Offset.Right := Value;
                  when Bottom => C.Offset.Bottom := Value;
                  when Left => C.Offset.Left := Value;
               end case;
            end;
         when Clear_P =>
            if S in "left" | "inline-start" then
               C.Clearing := Clear_Left;
            elsif S in "right" | "inline-end" then
               C.Clearing := Clear_Right;
            elsif S = "both" then
               C.Clearing := Clear_Both;
            elsif S = "none" then
               C.Clearing := No_Clear;
            else
               raise Invalid;
            end if;
         when List_Style =>
            if S'Length >= 2 and then S (S'First) in '"' | ''' then
               C.Marker := Custom;
               C.Marker_Text := U (Unescape (Unquote (S)));
            elsif S in "lower-latin" | "upper-latin" then
               C.Marker := (if S = "lower-latin" then Lower_Alpha else Upper_Alpha);
            elsif S in "unspecified" | "custom" then
               raise Invalid;
            else
               C.Marker := Marker_Kind'Value (Fixed.Translate (S, Ada.Strings.Maps.To_Mapping ("-", "_")));
            end if;
         when Hyphens_P =>
            C.Hyphens :=
              (if S = "auto" then Auto_Hyphens elsif S = "manual" then Manual_Hyphens elsif S = "none" then No_Hyphens
               else raise Invalid);
         when Hyphen_Lines_P =>
            --  no-limit, or a count of lines; a count that is no integer, or
            --  below one, is invalid.
            if S = "no-limit" then
               C.Hyphen_Lines := 0;
            elsif S'Length in 1 .. 4 and then (for all Ch of S => Ch in '0' .. '9') and then Natural'Value (S) >= 1
            then
               C.Hyphen_Lines := Natural'Value (S);
            else
               raise Invalid;
            end if;
         when Text_Transform =>
            C.Transform :=
              (if S = "none" then No_Transform elsif S = "uppercase" then Uppercase
               elsif S = "lowercase" then Lowercase elsif S = "capitalize" then Capitalize
               elsif S in "full-width" | "full-size-kana" then No_Transform else raise Invalid);
         when Caps =>
            --  Of font-variant's values Books draws the caps; the others are
            --  read and ignored.
            if S = "normal" or else S = "none" then
               C.Caps := Normal_Caps;
            elsif Fixed.Index (S, "all-small-caps") /= 0 or else Fixed.Index (S, "all-petite-caps") /= 0 then
               C.Caps := All_Small_Caps;
            elsif Fixed.Index (S, "small-caps") /= 0 or else Fixed.Index (S, "petite-caps") /= 0
              or else Fixed.Index (S, "unicase") /= 0 or else Fixed.Index (S, "titling-caps") /= 0
            then
               C.Caps := (if Fixed.Index (S, "titling-caps") /= 0 or else Fixed.Index (S, "unicase") /= 0
                          then Normal_Caps else Small_Caps);
            else
               C.Caps := Normal_Caps;
            end if;
         when Letters | Words_Apart =>
            declare
               V : constant Float :=
                 (if S = "normal" then 0.0 elsif Fixed.Index (S, "%") /= 0 then raise Invalid
                  else Length (S, C.Size, Base, 0.0));
            begin
               if abs V > 4.0 * C.Size then
                  raise Invalid;
               end if;
               if K = Letters then
                  C.Letter_Spacing := V;
               else
                  C.Word_Spacing := V;
               end if;
            end;
         when Content_P =>
            C.Content := (if S = "normal" then Null_Unbounded_String else U (S));
         when Quotes_P =>
            C.Quotes := (if S = "auto" then Null_Unbounded_String else U (S));
         when Count_Reset | Count_Increment | Count_Set =>
            C.Counter_Ops (if K = Count_Reset then Styles.Reset_Op elsif K = Count_Increment then Styles.Increment_Op
                           else Styles.Set_Op) := (if S = "none" then Null_Unbounded_String else U (S));
            --  Of the counters named, Books keeps list-item's: its value, or
            --  the default, 0 for a reset or set and 1 for an increment.
            declare
               W : Natural := S'First;
               Found : Integer := No_Count;
            begin
               if S /= "none" then
                  while W <= S'Last loop
                     declare
                        Stop_At : constant Positive := Find (S, W, " ");
                        Name : constant String := S (W .. Stop_At - 1);
                        Next : Positive := Stop_At + 1;
                        Amount : Integer := (if K = Count_Increment then 1 else 0);
                     begin
                        if Name = "" or else Name (Name'First) in '0' .. '9' | '-' | '+' then
                           raise Invalid;
                        end if;
                        if Next <= S'Last and then S (Next) in '0' .. '9' | '-' | '+' then
                           declare
                              Last : constant Positive := Find (S, Next, " ");
                           begin
                              Amount := Integer'Value (S (Next .. Last - 1));
                              Next := Last + 1;
                           end;
                        end if;
                        if Name = "list-item" then
                           Found := Amount;
                        end if;
                        W := Next;
                     end;
                  end loop;
               end if;
               case K is
                  when Count_Reset => C.Count_Reset := Found;
                  when Count_Increment => C.Count_Increment := Found;
                  when others => C.Count_Set := Found;
               end case;
            end;
         when Line_Ink => C.Inks (Side_Of (K)) := (if S = "currentcolor" then Null_Unbounded_String else U (S));
         when Line_Style =>
            if S in "none" | "hidden" then
               C.Lines (Side_Of (K)) := False;
            elsif S in "solid" | "dotted" | "dashed" | "double" | "groove" | "ridge" | "inset" | "outset" then
               C.Lines (Side_Of (K)) := True;
               C.Kinds (Side_Of (K)) :=
                 (if S = "dotted" then Styles.Dotted elsif S = "dashed" then Styles.Dashed
                  elsif S = "double" then Styles.Double elsif S = "groove" then Styles.Groove
                  elsif S = "ridge" then Styles.Ridge elsif S = "inset" then Styles.Inset
                  elsif S = "outset" then Styles.Outset else Styles.Solid);
            else
               raise Invalid;
            end if;
         when Line_Width =>
            declare
               V : constant Float :=
                 (if S = "thin" then 1.0 * Options.Scale elsif S = "medium" then 3.0 * Options.Scale
                  elsif S = "thick" then 5.0 * Options.Scale
                  elsif Fixed.Index (S, "%") /= 0 then raise Invalid
                  else Length (S, C.Size, Base, 0.0));
            begin
               if V < 0.0 then
                  raise Invalid;
               end if;
               case Side_Of (K) is
                  when Styles.Top => C.Line_Width.Top := V;
                  when Styles.Right => C.Line_Width.Right := V;
                  when Styles.Bottom => C.Line_Width.Bottom := V;
                  when Styles.Left => C.Line_Width.Left := V;
               end case;
            end;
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

   --  Whether a media query list holds at Options' viewport and scale.
   function Media_Holds (Query : String; Options : Preferences) return Boolean is
      --  One media feature, the text inside its parentheses. A feature the
      --  reader cannot know (height, orientation, preferences) is false.
      function Feature (Raw : String) return Boolean is
         S : constant String := Trim (Raw);
         Colon : constant Natural := Fixed.Index (S, ":");
         --  The viewport in CSS pixels; an em is 16 CSS pixels in queries.
         Viewport : constant Float := Float (Options.Width) / Options.Scale;
         --  Compared only, so not held to the lengths a box may have: a
         --  query of 10000px is as valid as one of 100px.
         function Pixels_Of (V : String) return Float is
           (Dimension (Trim (V), 16.0, 16.0, Viewport, Bounded => False));
         function Dots_Of (V : String) return Float is
            T : constant String := Trim (V);
         begin
            if T'Length > 4 and then T (T'Last - 3 .. T'Last) = "dppx" then
               return Float'Value (T (T'First .. T'Last - 4));
            elsif T'Length > 3 and then T (T'Last - 2 .. T'Last) = "dpi" then
               return Float'Value (T (T'First .. T'Last - 3)) / 96.0;
            elsif T'Length > 1 and then T (T'Last) = 'x' then
               return Float'Value (T (T'First .. T'Last - 1));
            end if;
            raise Invalid;
         end Dots_Of;
         function Compare (Have : Float; Op : String; Want : Float) return Boolean is
           (if Op = "<" then Have < Want elsif Op = "<=" then Have <= Want elsif Op = ">" then Have > Want
            elsif Op = ">=" then Have >= Want elsif Op = "=" then Have = Want else raise Invalid);
      begin
         if Colon /= 0 then
            declare
               Name : constant String := Trim (S (S'First .. Colon - 1));
               Value : constant String := Trim (S (Colon + 1 .. S'Last));
            begin
               if Name = "width" then
                  return Viewport = Pixels_Of (Value);
               elsif Name = "min-width" then
                  return Viewport >= Pixels_Of (Value);
               elsif Name = "max-width" then
                  return Viewport <= Pixels_Of (Value);
               elsif Name = "resolution" then
                  return Options.Scale = Dots_Of (Value);
               elsif Name = "min-resolution" then
                  return Options.Scale >= Dots_Of (Value);
               elsif Name = "max-resolution" then
                  return Options.Scale <= Dots_Of (Value);
               elsif Name in "monochrome" | "grid" then
                  return Value = "0";
               elsif Name in "color" | "min-color" then
                  return Natural'Value (Value) <= 8;
               elsif Name = "max-monochrome" then
                  return True;
               end if;
               return False;
            end;
         elsif S = "color" then
            return True;
         elsif (for some C of S => C in '<' | '>' | '=') then
            --  Ranges: width op value, value op width, value op width op value.
            declare
               Bounds : array (1 .. 3) of Unbounded_String;
               Ops : array (1 .. 2) of Unbounded_String;
               Count : Positive := 1;
               I : Positive := S'First;
            begin
               while I <= S'Last loop
                  if S (I) in '<' | '>' | '=' then
                     if Count = 3 then
                        raise Invalid;
                     end if;
                     Ops (Count) := U (if I < S'Last and then S (I + 1) = '=' then S (I .. I + 1) else S (I .. I));
                     I := I + Length (Ops (Count));
                     Count := Count + 1;
                  else
                     Append (Bounds (Count), S (I));
                     I := I + 1;
                  end if;
               end loop;
               declare
                  Left : constant String := Trim (To_String (Bounds (1)));
                  Middle : constant String := Trim (To_String (Bounds (2)));
               begin
                  if Count = 2 and then Left = "width" then
                     return Compare (Viewport, To_String (Ops (1)), Pixels_Of (Middle));
                  elsif Count = 2 and then Middle = "width" then
                     return Compare (Pixels_Of (Left), To_String (Ops (1)), Viewport);
                  elsif Count = 3 and then Middle = "width" then
                     return Compare (Pixels_Of (Left), To_String (Ops (1)), Viewport)
                       and then Compare (Viewport, To_String (Ops (2)), Pixels_Of (To_String (Bounds (3))));
                  elsif Left in "height" | "aspect-ratio" or else Middle in "height" | "aspect-ratio" then
                     return False;
                  end if;
                  raise Invalid;
               end;
            end;
         end if;
         return False;
      exception
         when Constraint_Error => raise Invalid;
      end Feature;

      --  A media query list: true when any of its queries is. A malformed
      --  query is false, negated or not.
      function Media (Query : String) return Boolean is
         S : constant String := Lower (Trim (Query));

         function One (Q : String) return Boolean is
            I : Positive := Q'First;
            Negate : Boolean := False;
            Result : Boolean := True;
            --  Whether the next item may be a feature without "and".
            Fresh : Boolean := True;
            procedure Skip is
            begin
               while I <= Q'Last and then Q (I) in Space loop
                  I := I + 1;
               end loop;
            end Skip;
         begin
            Skip;
            if I > Q'Last then
               raise Invalid;
            end if;
            while I <= Q'Last loop
               if Q (I) = '(' then
                  declare
                     Close : constant Positive := Find (Q, I + 1, ")");
                  begin
                     if Close > Q'Last or else not Fresh then
                        raise Invalid;
                     end if;
                     Result := Feature (Q (I + 1 .. Close - 1)) and then Result;
                     I := Close + 1;
                     Fresh := False;
                  end;
               else
                  declare
                     J : Positive := I;
                  begin
                     while J <= Q'Last and then Q (J) not in Space | '(' loop
                        J := J + 1;
                     end loop;
                     declare
                        W : constant String := Q (I .. J - 1);
                     begin
                        I := J;
                        if W = "and" and then not Fresh then
                           Fresh := True;
                        elsif not Fresh then
                           raise Invalid;
                        elsif W = "not" and then not Negate then
                           Negate := True;
                        elsif W = "only" then
                           null;
                        elsif W in "all" | "screen" then
                           Fresh := False;
                        elsif W in "and" | "or" then
                           raise Invalid;
                        else
                           --  print, speech and every other device type.
                           Result := False;
                           Fresh := False;
                        end if;
                     end;
                  end;
               end if;
               Skip;
            end loop;
            if Fresh then
               raise Invalid;
            end if;
            return Result /= Negate;
         exception
            when Invalid => return False;
         end One;

         Start : Positive := S'First;
         Stop_At : Positive;
      begin
         if S = "" then
            return True;
         end if;
         while Start <= S'Last loop
            Stop_At := Find (S, Start, ",");
            if One (Trim (S (Start .. Stop_At - 1))) then
               return True;
            end if;
            Start := Stop_At + 1;
         end loop;
         return False;
      end Media;
   begin
      return Media (Query);
   end Media_Holds;

   procedure Compute
     (Book : in out Containers.Source; Path : Unbounded_String;
      Tree : XML.Elements.Vector; Options : Preferences; Stop : Jobs.Cancellation;
      Sheet : out Styles.Table.Vector; Fonts : out Embedded.Faces.Vector;
      Warnings : out Natural; Status : out Code; Generated : out Styles.Pseudo_Boxes.Vector;
      Active, Playing : String; Active_Paints : out Styles.Paint_Sets.Map; Playing_Paints : out Styles.Paints.Map;
      Active_Shapes : out Styles.Shape_Sets.Map; Playing_Shapes : out Styles.Shapes.Map;
      Pretend_Element : Natural := 0; Pretend_Root : Boolean := False)
   is
      Data : Blocks.Vector;
      --  What pseudo-elements' default styles derive from.
      Pseudo_Element : XML.Element;
      Selectors : Rules.Vector;
      --  Each element's previous sibling element, its position among its
      --  parent's elements and among theirs of its name, and their counts.
      type Counts is array (1 .. Tree.Last_Index) of Natural;
      Previous, Position, Siblings, Type_Position, Type_Siblings : Counts := [others => 0];
      Pool : Simples.Vector;
      Pieces : Compounds.Vector;
      Lists : Chains.Vector;
      Spaces_Of : Prefixes.Vector;
      Budget : Natural := 4_000_000;
      --  While the narration's paints are found: the element taken to have
      --  the active class (0 for none), and whether the root has the
      --  playback class.
      Pretend : Natural := Pretend_Element;
      Pretend_Playing : Boolean := Pretend_Root;
      --  The elements :has may visit in one chapter.
      Has_Budget : Natural := 2_000_000;
      Has_Spent : Boolean := False;
      --  Whether a :has argument is being parsed; :has does not nest.
      In_Has : Boolean := False;
      Bytes_Left : Natural := Max_Sheet;
      Imports_Left : Natural := 32;
      Chain : array (1 .. 8) of Unbounded_String;
      Cancel, Stale : exception;
      --  The pseudo-element of the selector being parsed.
      Found_Part : Element_Part := Whole;
      Has_Parts : Boolean := False;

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

      --  font: [style] [variant] [weight] [stretch] size[/line-height] family.
      --  What it leaves out returns to its initial value.
      procedure Font_Shorthand (List : in out Declarations.Vector; Value : String; Strong : Boolean) is
         Slant_Value, Weight_Value, Leading_Value, Caps_Value : Unbounded_String := U ("normal");
         I : Positive := Value'First;
         J : Positive;
      begin
         loop
            while I <= Value'Last and then Value (I) in Space loop
               I := I + 1;
            end loop;
            if I > Value'Last then
               raise Invalid;
            end if;
            J := Find (Value, I, " " & ASCII.HT & ASCII.LF & ASCII.CR & "/");
            declare
               Word : constant String := Value (I .. J - 1);
            begin
               if Word in "italic" | "oblique" then
                  Slant_Value := U (Word);
               elsif Word in "bold" | "bolder" | "lighter"
                 or else (Word'Length = 3 and then (for all C of Word => C in '0' .. '9'))
               then
                  Weight_Value := U (Word);
               elsif Word = "small-caps" then
                  Caps_Value := U (Word);
               elsif Word in "normal" | "condensed" | "semi-condensed" | "expanded"
                                 | "semi-expanded" | "ultra-condensed" | "extra-condensed" | "extra-expanded"
                                 | "ultra-expanded"
               then
                  null;
               else
                  --  The size, then an optional /line-height, then the families.
                  declare
                     Size : constant String := Word;
                     K : Positive := J;
                  begin
                     while K <= Value'Last and then Value (K) in Space loop
                        K := K + 1;
                     end loop;
                     if K <= Value'Last and then Value (K) = '/' then
                        K := K + 1;
                        while K <= Value'Last and then Value (K) in Space loop
                           K := K + 1;
                        end loop;
                        J := Find (Value, K, " " & ASCII.HT & ASCII.LF & ASCII.CR);
                        Leading_Value := U (Value (K .. J - 1));
                        K := J;
                     end if;
                     if K > Value'Last or else Trim (Value (K .. Value'Last)) = "" then
                        raise Invalid;
                     end if;
                     List.Append (Declaration'(Slant, Slant_Value, Strong));
                     List.Append (Declaration'(Weight, Weight_Value, Strong));
                     List.Append (Declaration'(Font_Size, U (Size), Strong));
                     List.Append (Declaration'(Leading, Leading_Value, Strong));
                     List.Append (Declaration'(Caps, Caps_Value, Strong));
                     List.Append (Declaration'(Font_Family, U (Trim (Value (K .. Value'Last))), Strong));
                     return;
                  end;
               end if;
            end;
            I := J;
         end loop;
      end Font_Shorthand;

      --  The words of a value, spaces apart outside parentheses and strings.
      function Words (Value : String) return Parts_Of is
         Result : Parts_Of;
         I : Positive := Value'First;
         J : Positive;
      begin
         loop
            while I <= Value'Last and then Value (I) in Space loop
               I := I + 1;
            end loop;
            exit when I > Value'Last;
            J := Find (Value, I, " " & ASCII.HT & ASCII.LF & ASCII.CR);
            if Result.Count = Result.Items'Last then
               raise Invalid;
            end if;
            Result.Count := Result.Count + 1;
            Result.Items (Result.Count) := U (Value (I .. J - 1));
            I := J;
         end loop;
         return Result;
      end Words;

      --  One to four values for top, right, bottom and left, from First on.
      procedure Four_Sides (List : in out Declarations.Vector; First : Property; Value : String;
                            Strong : Boolean) is
         W : constant Parts_Of := Words (Value);
         Index : constant array (1 .. 4, 1 .. 4) of Positive :=
           [[1, 1, 1, 1], [1, 2, 1, 2], [1, 2, 3, 2], [1, 2, 3, 4]];
      begin
         if W.Count not in 1 .. 4 then
            raise Invalid;
         end if;
         for J in 1 .. 4 loop
            List.Append (Declaration'(Property'Val (Property'Pos (First) + J - 1), W.Items (Index (W.Count, J)),
                                      Strong));
         end loop;
      end Four_Sides;

      --  border and border-<side>: a width, a style and a color in any order,
      --  each returning to its initial value when left out.
      procedure Border_Shorthand (List : in out Declarations.Vector; Name, Value : String; Strong : Boolean) is
         W : constant Parts_Of := Words (Value);
         Width_Value, Style_Value, Ink : Unbounded_String;
         Kept : constant Natural := Natural (List.Length);
         First, Last : Natural;
      begin
         if W.Count not in 1 .. 3 then
            raise Invalid;
         end if;
         for I in 1 .. W.Count loop
            declare
               Item : constant String := To_String (W.Items (I));
            begin
               if Item in "none" | "hidden" | "solid" | "dotted" | "dashed" | "double" | "groove" | "ridge"
                        | "inset" | "outset"
               then
                  if Style_Value /= "" then
                     raise Invalid;
                  end if;
                  Style_Value := W.Items (I);
               elsif Item in "thin" | "medium" | "thick" or else Item (Item'First) in '0' .. '9' | '.' then
                  if Width_Value /= "" then
                     raise Invalid;
                  end if;
                  Width_Value := W.Items (I);
               else
                  if Ink /= "" then
                     raise Invalid;
                  end if;
                  Ink := W.Items (I);
               end if;
            end;
         end loop;
         First := (if Name = "border-right" then 2 elsif Name = "border-bottom" then 3
                   elsif Name = "border-left" then 4 else 1);
         Last := (if Name = "border" then 4 else First);
         for J in First .. Last loop
            List.Append (Declaration'(Property'Val (Property'Pos (Line_T) + J - 1),
                                      (if Style_Value = "" then U ("none") else Style_Value), Strong));
            List.Append (Declaration'(Property'Val (Property'Pos (Width_T) + J - 1),
                                      (if Width_Value = "" then U ("medium") else Width_Value), Strong));
         end loop;
         for J in First .. Last loop
            List.Append (Declaration'(Property'Val (Property'Pos (Ink_T) + J - 1),
                                      (if Ink = "" then U ("currentcolor") else Ink), Strong));
         end loop;
      exception
         when Invalid =>
            List.Set_Length (Ada.Containers.Count_Type (Kept));
            raise;
      end Border_Shorthand;

      procedure Add_Declaration (List : in out Declarations.Vector; Name, Value : String; Strong : Boolean) is
         Values : array (1 .. 4) of Unbounded_String;
         Count : Natural := 0;
         I : Positive := Value'First;
         Start : Positive;
      begin
         if Value'Length not in 1 .. 512 or else List.Last_Index >= 128 then
            raise Invalid;
         end if;
         if Name = "font" then
            Font_Shorthand (List, Value, Strong);
         elsif Name in "border" | "border-top" | "border-right" | "border-bottom" | "border-left" then
            Border_Shorthand (List, Name, Value, Strong);
         elsif Name = "columns" then
            --  A count, a width, or both, in either order; auto for either.
            declare
               W : constant Parts_Of := Words (Value);
               Count_Value, Width_Value : Unbounded_String;
            begin
               if W.Count not in 1 .. 2 then
                  raise Invalid;
               end if;
               for I in 1 .. W.Count loop
                  declare
                     Item : constant String := To_String (W.Items (I));
                  begin
                     if Item /= "auto" and then (for all Ch of Item => Ch in '0' .. '9') then
                        Count_Value := W.Items (I);
                     elsif Item /= "auto" then
                        Width_Value := W.Items (I);
                     end if;
                  end;
               end loop;
               List.Append (Declaration'(Col_Count, (if Count_Value = "" then U ("auto") else Count_Value), Strong));
               List.Append (Declaration'(Col_Width, (if Width_Value = "" then U ("auto") else Width_Value), Strong));
            end;
         elsif Name = "column-rule" then
            --  A width, a style and a color in any order.
            declare
               W : constant Parts_Of := Words (Value);
               Width_Value, Style_Value, Ink : Unbounded_String;
            begin
               if W.Count not in 1 .. 3 then
                  raise Invalid;
               end if;
               for I in 1 .. W.Count loop
                  declare
                     Item : constant String := To_String (W.Items (I));
                  begin
                     if Item in "none" | "hidden" | "solid" | "dotted" | "dashed" | "double" | "groove" | "ridge"
                              | "inset" | "outset"
                     then
                        Style_Value := W.Items (I);
                     elsif Item in "thin" | "medium" | "thick" or else Item (Item'First) in '0' .. '9' | '.' then
                        Width_Value := W.Items (I);
                     else
                        Ink := W.Items (I);
                     end if;
                  end;
               end loop;
               List.Append (Declaration'(Rule_Style, (if Style_Value = "" then U ("none") else Style_Value), Strong));
               List.Append (Declaration'(Rule_Width, (if Width_Value = "" then U ("medium") else Width_Value), Strong));
               List.Append (Declaration'(Rule_Ink, (if Ink = "" then U ("currentcolor") else Ink), Strong));
            end;
         elsif Name = "list-style" then
            declare
               W : constant Parts_Of := Words (Value);
               Kind : Unbounded_String;
            begin
               for I in 1 .. W.Count loop
                  declare
                     Item : constant String := To_String (W.Items (I));
                  begin
                     if Item in "inside" | "outside" or else (Item'Length > 4 and then Item (1 .. 4) = "url(") then
                        null;
                     elsif Kind = "" or else (Kind = "none" and then Item /= "none") then
                        Kind := W.Items (I);
                     else
                        raise Invalid;
                     end if;
                  end;
               end loop;
               List.Append (Declaration'(List_Style, (if Kind = "" then U ("disc") else Kind), Strong));
            end;
         elsif Name in "list-style-position" | "list-style-image" then
            --  Read and ignored: markers sit outside, and are never images.
            null;
         elsif Name in "border-width" | "border-style" | "border-color" then
            Four_Sides (List, (if Name = "border-width" then Width_T elsif Name = "border-style" then Line_T
                               else Ink_T), Value, Strong);
         elsif Name in "margin" | "padding" | "inset" then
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
                 (Property'Val (Property'Pos (if Name = "margin" then Margin_T elsif Name = "inset" then Inset_T
                                              else Padding_T) + J - 1),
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
                  V : constant String := Lower_Value (Trim (S (K + 1 .. J - 1)));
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

      function Namespace_Of (Name : String) return Unbounded_String is
      begin
         for P of Spaces_Of loop
            if P.Name = Name then
               return P.URI;
            end if;
         end loop;
         raise Invalid;
      end Namespace_Of;

      function Chain_Of (S : String; Depth : Natural; Weight : out Natural) return Parts.Vector;

      --  Parse a compound selector into Pool and Pieces; return its piece.
      function Compound_Of (S : String; Depth : Natural; Weight : out Natural) return Positive is
         Local : Simples.Vector;
         I : Positive := S'First;

         --  Read '*' or an identifier at I.
         function Word return String is
            J : Positive;
         begin
            if I <= S'Last and then S (I) = '*' then
               I := I + 1;
               return "*";
            end if;
            J := Name_End (S, I);
            if J = I then
               raise Invalid;
            end if;
            return Result : constant String := Unescape (S (I .. J - 1)) do
               I := J;
            end return;
         end Word;

         --  A qualified name, prefix|name, *|name or |name, at I.
         procedure Qualified (Item : in out Simple) is
            First : constant String := (if I <= S'Last and then S (I) = '|' then "" else Word);
         begin
            if I <= S'Last and then S (I) = '|' and then (I = S'Last or else S (I + 1) /= '=') then
               I := I + 1;
               Item.Name := U (Word);
               Item.Any_Namespace := First = "*";
               Item.URI := (if First in "" | "*" then Null_Unbounded_String else Namespace_Of (First));
            elsif First = "" then
               raise Invalid;
            else
               Item.Name := U (First);
            end if;
         end Qualified;

         procedure Skip (Limit : Positive) is
         begin
            while I < Limit and then S (I) in Space loop
               I := I + 1;
            end loop;
         end Skip;

         --  [name], [name op value] and [name op value i], I after '['.
         procedure Attribute (Item : in out Simple) is
            Close : constant Positive := Find (S, I, "]");
         begin
            if Close > S'Last then
               raise Invalid;
            end if;
            Skip (Close);
            Item.Kind := Attribute_Sel;
            Item.Any_Namespace := False;
            Qualified (Item);
            Skip (Close);
            if I < Close then
               if S (I) = '=' then
                  Item.Op := '=';
                  I := I + 1;
               elsif I + 1 < Close and then S (I) in '~' | '|' | '^' | '$' | '*' and then S (I + 1) = '=' then
                  Item.Op := S (I);
                  I := I + 2;
               else
                  raise Invalid;
               end if;
               declare
                  Rest : constant String := Trim (S (I .. Close - 1));
                  Gap : constant Positive := (if Rest = "" then 1 else Find (Rest, Rest'First, " " & ASCII.HT));
                  Raw : constant String := (if Gap <= Rest'Last then Trim (Rest (Rest'First .. Gap - 1)) else Rest);
                  Flag : constant String := (if Gap <= Rest'Last then Lower (Trim (Rest (Gap .. Rest'Last))) else "");
               begin
                  if Raw = "" or else Flag not in "" | "i" | "s"
                    or else (Raw (Raw'First) not in '"' | ''' and then Name_End (Raw, Raw'First) <= Raw'Last)
                  then
                     raise Invalid;
                  end if;
                  Item.Fold := Flag = "i";
                  Item.Value := U (Unescape (Unquote (Raw)));
               end;
            end if;
            I := Close + 1;
         end Attribute;

         --  A pseudo-class, I after ':'.
         procedure Pseudo_Class (Item : in out Simple) is
            Name : constant String := Lower (Word);
            Argument : Unbounded_String;
            Has_Argument : constant Boolean := I <= S'Last and then S (I) = '(';
         begin
            if Has_Argument then
               declare
                  Close : constant Positive := Find (S, I + 1, ")");
               begin
                  if Close > S'Last then
                     raise Invalid;
                  end if;
                  Argument := U (Trim (S (I + 1 .. Close - 1)));
                  I := Close + 1;
               end;
            end if;
            Item.Kind := Pseudo_Sel;
            Weight := Weight + 300;
            if Has_Argument and then Name in "not" | "is" | "where" | "matches" | "any" | "has" then
               if Name = "has" and then In_Has then
                  raise Invalid;
               end if;
               Item.Kind := (if Name = "not" then Not_Sel elsif Name = "has" then Has_Sel else Is_Sel);
               declare
                  Text : constant String := To_String (Argument);
                  Start : Positive := Text'First;
                  Stop_At : Positive;
                  Inner, Most : Natural := 0;
                  Chosen : Chains.Vector;
               begin
                  if Text = "" then
                     raise Invalid;
                  end if;
                  while Start <= Text'Last loop
                     Stop_At := Find (Text, Start, ",");
                     declare
                        Part : constant String := Trim (Text (Start .. Stop_At - 1));
                     begin
                        if Part = "" then
                           raise Invalid;
                        end if;
                        if Name = "has" then
                           --  A relative selector: a leading combinator, or a descendant.
                           declare
                              Lead : constant Character := (if Part (Part'First) in Separator then Part (Part'First)
                                                            else ' ');
                              Rest : constant String :=
                                (if Lead = ' ' then Part else Trim (Part (Part'First + 1 .. Part'Last)));
                              Relative : Parts.Vector;
                           begin
                              In_Has := True;
                              Relative := Chain_Of (Rest, Depth + 1, Inner);
                              In_Has := False;
                              Relative (1).Relation := Lead;
                              Chosen.Append (Relative);
                           exception
                              when others =>
                                 In_Has := False;
                                 raise;
                           end;
                        else
                           Chosen.Append (Chain_Of (Part, Depth + 1, Inner));
                        end if;
                        Most := Natural'Max (Most, Inner);
                     end;
                     Start := Stop_At + 1;
                  end loop;
                  Item.First := Lists.Last_Index + 1;
                  Lists.Append_Vector (Chosen);
                  Item.Last := Lists.Last_Index;
                  --  :is and :not weigh their heaviest argument, :where nothing.
                  Weight := Weight - 300 + (if Name = "where" then 0 else Most);
               end;
            elsif Has_Argument and then Name in "nth-child" | "nth-last-child" | "nth-of-type" | "nth-last-of-type"
            then
               Item.Pseudo := (if Name = "nth-child" then Nth_Child elsif Name = "nth-last-child" then Nth_Last_Child
                               elsif Name = "nth-of-type" then Nth_Of_Type else Nth_Last_Of_Type);
               Nth (To_String (Argument), Item.A, Item.B);
            elsif Has_Argument and then Name = "lang" and then Length (Argument) > 0 then
               Item.Pseudo := Lang;
               Item.Value := U (Lower (Unescape (Unquote (To_String (Argument)))));
            elsif Has_Argument then
               raise Invalid;
            elsif Name = "first-child" then
               Item.Pseudo := First_Child;
            elsif Name = "last-child" then
               Item.Pseudo := Last_Child;
            elsif Name = "only-child" then
               Item.Pseudo := Only_Child;
            elsif Name = "first-of-type" then
               Item.Pseudo := First_Of_Type;
            elsif Name = "last-of-type" then
               Item.Pseudo := Last_Of_Type;
            elsif Name = "only-of-type" then
               Item.Pseudo := Only_Of_Type;
            elsif Name = "empty" then
               Item.Pseudo := Empty;
            elsif Name = "root" then
               Item.Pseudo := Root;
            elsif Name in "link" | "any-link" then
               Item.Pseudo := Link;
            elsif Name in "visited" | "hover" | "active" | "focus" | "focus-within" | "focus-visible" | "target"
                        | "checked" | "disabled" | "enabled" | "indeterminate"
            then
               --  No reader state matches these.
               Item.Pseudo := Dynamic;
            else
               --  Pseudo-elements in the old one-colon syntax among them.
               raise Invalid;
            end if;
         end Pseudo_Class;
      begin
         Weight := 0;
         if S'Length = 0 or else Depth > 4 or else Pool.Last_Index >= 32_768 or else Found_Part /= Whole then
            raise Invalid;
         end if;
         if S (I) in '*' | '|' or else Name_End (S, I) > I then
            declare
               Item : Simple;
            begin
               Qualified (Item);
               if Item.Name /= "*" then
                  Weight := Weight + 1;
               end if;
               if Item.Name /= "*" or else not Item.Any_Namespace then
                  Local.Append (Item);
               end if;
            end;
         end if;
         while I <= S'Last loop
            declare
               Item : Simple;
               Mark : constant Character := S (I);
               Skip_Item : Boolean := False;
            begin
               I := I + 1;
               if Found_Part /= Whole then
                  raise Invalid;
               end if;
               case Mark is
                  when '#' | '.' =>
                     Item.Kind := (if Mark = '#' then Id_Sel else Class_Sel);
                     Item.Name := U (Word);
                     Weight := Weight + (if Mark = '#' then 100_000 else 300);
                  when '[' =>
                     Attribute (Item);
                     Weight := Weight + 300;
                  when ':' =>
                     declare
                        Double : constant Boolean := I <= S'Last and then S (I) = ':';
                        From : constant Positive := I + Boolean'Pos (Double);
                        Stop_At : constant Positive := Name_End (S, From);
                        Name : constant String := Lower (S (From .. Stop_At - 1));
                     begin
                        if Double or else Name in "before" | "after" | "first-letter" | "first-line" then
                           --  A pseudo-element ends a whole selector; ::first-line,
                           --  ::marker and the others are not drawn.
                           if Depth > 0 or else Stop_At <= S'Last or else Found_Part /= Whole
                             or else Name not in "before" | "after" | "first-letter" | "marker" | "first-line"
                             or else (Name = "marker" and then not Double)
                           then
                              raise Invalid;
                           end if;
                           Found_Part := (if Name = "before" then Before_Part elsif Name = "after" then After_Part
                                          elsif Name = "marker" then Marker_Part
                                          elsif Name = "first-line" then Line_Part else Letter_Part);
                           Weight := Weight + 1;
                           I := Stop_At;
                           Skip_Item := True;
                        else
                           Pseudo_Class (Item);
                        end if;
                     end;
                  when others =>
                     raise Invalid;
               end case;
               if not Skip_Item then
                  Local.Append (Item);
               end if;
            end;
         end loop;
         declare
            Piece : constant Compound_Range := (Pool.Last_Index + 1, Pool.Last_Index + Local.Last_Index);
         begin
            Pool.Append_Vector (Local);
            Pieces.Append (Piece);
         end;
         return Pieces.Last_Index;
      end Compound_Of;

      --  A complex selector: compounds and the combinators before them.
      function Chain_Of (S : String; Depth : Natural; Weight : out Natural) return Parts.Vector is
         Result : Parts.Vector;
         I : Positive := S'First;
         J : Positive;
         Op : Character := ' ';
         Piece_Weight : Natural;
      begin
         Weight := 0;
         while I <= S'Last loop
            J := Find (S, I, " >+~" & ASCII.LF & ASCII.HT & ASCII.CR);
            if J = I or else Result.Last_Index = 16 then
               raise Invalid;
            end if;
            Result.Append (Compound'(Compound_Of (S (I .. J - 1), Depth, Piece_Weight), Op));
            Weight := Weight + Piece_Weight;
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
         return Result;
      end Chain_Of;

      procedure Selector (S : String) is
         R : Rule;
      begin
         if S'Length not in 1 .. 256 or else Selectors.Last_Index >= 2_048 then
            raise Invalid;
         end if;
         R.Block := Data.Last_Index;
         Found_Part := Whole;
         begin
            R.Chain := Chain_Of (S, 0, R.Specificity);
         exception
            when Invalid =>
               Found_Part := Whole;
               raise;
         end;
         R.Part := Found_Part;
         Found_Part := Whole;
         Has_Parts := Has_Parts or else R.Part /= Whole;
         Selectors.Append (R);
      exception
         when Invalid => Warn;
      end Selector;

      function Language_Of (I : Positive) return String is
         XML_Space : constant String := "http://www.w3.org/XML/1998/namespace";
         J : Natural := I;
      begin
         while J /= 0 loop
            declare
               Own : constant String := XML.Get (Tree (J), "lang", XML_Space);
               Value : constant String := (if Own /= "" then Own else XML.Get (Tree (J), "lang"));
            begin
               if Value /= "" then
                  return Lower (Value);
               end if;
            end;
            J := Tree (J).Parent;
         end loop;
         return "";
      end Language_Of;

      --  Whether Have is Want or starts with Want and a hyphen.
      function Dash_Match (Have, Want : String) return Boolean is
        (Have = Want or else (Have'Length > Want'Length
                              and then Have (Have'First .. Have'First + Want'Length) = Want & "-"));

      function Match (E : XML.Element; I : Positive; Piece : Positive) return Boolean;
      --  Whether element I matches Chain up to Part. Given an Anchor, the
      --  chain is relative: its first compound stands to Anchor as its
      --  leading combinator says.
      function Matches (Chain : Parts.Vector; Part : Positive; I : Natural; Anchor : Natural := 0) return Boolean;

      function Holds (E : XML.Element; I : Positive; Item : Simple) return Boolean is
         Child : constant Boolean := E.Parent /= 0;
      begin
         Charge;
         case Item.Kind is
            when Element_Sel =>
               return (Item.Name = "*" or else E.Name = Item.Name)
                 and then (Item.Any_Namespace or else E.URI = Item.URI);
            when Id_Sel =>
               return XML.Get (E, "id") = Item.Name;
            when Class_Sel =>
               declare
                  Class : constant String := XML.Get (E, "class");
               begin
                  Charge (Class'Length);
                  return XML.Token (Class, To_String (Item.Name))
                    or else (Pretend = I and then Active /= "" and then Item.Name = Active)
                    or else (Pretend_Playing and then not Child and then Playing /= "" and then Item.Name = Playing);
               end;
            when Attribute_Sel =>
               for F of E.Fields loop
                  if F.Name = Item.Name and then (Item.Any_Namespace or else F.URI = Item.URI) then
                     declare
                        Have : constant String :=
                          (if Item.Fold then Lower (To_String (F.Value)) else To_String (F.Value));
                        Want : constant String :=
                          (if Item.Fold then Lower (To_String (Item.Value)) else To_String (Item.Value));
                     begin
                        Charge (Have'Length);
                        case Item.Op is
                           when ' ' => return True;
                           when '=' => return Have = Want;
                           when '~' =>
                              return Want /= "" and then Fixed.Index (Want, " ") = 0 and then XML.Token (Have, Want);
                           when '|' => return Dash_Match (Have, Want);
                           when '^' =>
                              return Want /= "" and then Have'Length >= Want'Length
                                and then Have (Have'First .. Have'First + Want'Length - 1) = Want;
                           when '$' =>
                              return Want /= "" and then Have'Length >= Want'Length
                                and then Have (Have'Last - Want'Length + 1 .. Have'Last) = Want;
                           when others => return Want /= "" and then Fixed.Index (Have, Want) /= 0;
                        end case;
                     end;
                  end if;
               end loop;
               return False;
            when Not_Sel | Is_Sel =>
               return (for some L in Item.First .. Item.Last => Matches (Lists (L), Lists (L).Last_Index, I))
                 = (Item.Kind = Is_Sel);
            when Has_Sel =>
               --  The elements a relative selector can reach: I's subtree, or
               --  the subtrees of its later siblings.
               for L in Item.First .. Item.Last loop
                  declare
                     Lead : constant Character := Lists (L) (1).Relation;
                     Parent : constant Natural := Tree (I).Parent;
                     First : constant Positive := (if Lead in '+' | '~' then Tree (I).Last + 1 else I + 1);
                     Last : constant Natural :=
                       (if Lead not in '+' | '~' then Tree (I).Last
                        elsif Parent = 0 then Tree.Last_Index else Tree (Parent).Last);
                  begin
                     for J in First .. Last loop
                        if Has_Budget = 0 then
                           --  Past its budget :has matches nothing, once warned.
                           if not Has_Spent then
                              Has_Spent := True;
                              Warn;
                           end if;
                           return False;
                        end if;
                        Has_Budget := Has_Budget - 1;
                        if not Tree (J).Is_Text and then Matches (Lists (L), Lists (L).Last_Index, J, I) then
                           return True;
                        end if;
                     end loop;
                  end;
               end loop;
               return False;
            when Pseudo_Sel =>
               case Item.Pseudo is
                  when First_Child => return Child and then Position (I) = 1;
                  when Last_Child => return Child and then Position (I) = Siblings (I);
                  when Only_Child => return Child and then Siblings (I) = 1;
                  when Nth_Child => return Child and then Is_Nth (Item.A, Item.B, Position (I));
                  when Nth_Last_Child => return Child and then Is_Nth (Item.A, Item.B, Siblings (I) - Position (I) + 1);
                  when First_Of_Type => return Child and then Type_Position (I) = 1;
                  when Last_Of_Type => return Child and then Type_Position (I) = Type_Siblings (I);
                  when Only_Of_Type => return Child and then Type_Siblings (I) = 1;
                  when Nth_Of_Type => return Child and then Is_Nth (Item.A, Item.B, Type_Position (I));
                  when Nth_Last_Of_Type =>
                     return Child and then Is_Nth (Item.A, Item.B, Type_Siblings (I) - Type_Position (I) + 1);
                  when Empty =>
                     return (for all J in I + 1 .. E.Last => Tree (J).Is_Text and then Tree (J).Content = "");
                  when Root => return I = 1;
                  when Link => return E.Name = "a" and then XML.Get (E, "href") /= "";
                  when Lang => return Dash_Match (Language_Of (I), To_String (Item.Value));
                  when Dynamic => return False;
               end case;
         end case;
      end Holds;

      function Match (E : XML.Element; I : Positive; Piece : Positive) return Boolean is
        (for all K in Pieces (Piece).First .. Pieces (Piece).Last => Holds (E, I, Pool (K)));

      function Matches (Chain : Parts.Vector; Part : Positive; I : Natural; Anchor : Natural := 0) return Boolean is
         Op : constant Character := Chain (Part).Relation;
         J : Natural := I;
      begin
         if I = 0 or else not Match (Tree (I), I, Chain (Part).Index) then
            return False;
         elsif Part = 1 then
            if Anchor = 0 then
               return True;
            end if;
            case Op is
               when '>' => return Tree (I).Parent = Anchor;
               when '+' => return Previous (I) = Anchor;
               when '~' => return I > Anchor and then Tree (I).Parent = Tree (Anchor).Parent;
               when others => return I > Anchor and then I <= Tree (Anchor).Last;
            end case;
         end if;
         loop
            J := (if Op in '+' | '~' then Previous (J) else Tree (J).Parent);
            exit when J = 0;
            if Matches (Chain, Part - 1, J, Anchor) then
               return True;
            end if;
            exit when Op in '>' | '+';
         end loop;
         return False;
      end Matches;

      function Media (Query : String) return Boolean is (Media_Holds (Query, Options));

      --  An @supports condition: declarations Books applies, selector() that
      --  it parses, combined with not, and, or and parentheses.
      function Supports (Raw : String) return Boolean is
         Saved : constant Natural := Warnings;

         function Declaration_Holds (D : String) return Boolean is
            List : constant Declarations.Vector := Parse_List (D);
            Trial : Computed;
         begin
            if Warnings /= Saved or else List.Is_Empty then
               return False;
            end if;
            for Item of List loop
               Apply (Trial, Trial, Item.Key, To_String (Item.Value), Options);
            end loop;
            return True;
         exception
            when Invalid => return False;
         end Declaration_Holds;

         function Condition (C : String) return Boolean;

         --  not T, selector(S) or a parenthesized condition or declaration.
         function Term (T : String) return Boolean is
            X : constant String := Trim (T);
         begin
            if X'Length > 4 and then X (X'First .. X'First + 3) = "not " then
               return not Term (X (X'First + 4 .. X'Last));
            elsif X'Length > 10 and then X (X'First .. X'First + 8) = "selector(" and then X (X'Last) = ')' then
               begin
                  declare
                     Weight : Natural;
                     --  Parsed only to see that it parses.
                     Piece : constant Positive := Compound_Of (Trim (X (X'First + 9 .. X'Last - 1)), 0, Weight);
                     pragma Unreferenced (Piece);
                  begin
                     return True;
                  end;
               exception
                  when Invalid => return False;
               end;
            elsif X'Length >= 2 and then X (X'First) = '(' and then Find (X, X'First + 1, ")") = X'Last then
               declare
                  Inner : constant String := Trim (X (X'First + 1 .. X'Last - 1));
               begin
                  if Inner /= "" and then (Inner (Inner'First) = '('
                    or else (Inner'Length > 4 and then Inner (Inner'First .. Inner'First + 3) = "not "))
                  then
                     return Condition (Inner);
                  end if;
                  return Declaration_Holds (Inner);
               end;
            end if;
            raise Invalid;
         end Term;

         --  Terms joined by "and" or by "or", never both unparenthesized.
         function Condition (C : String) return Boolean is
            X : constant String := Trim (C);
            First_End : constant Positive :=
              (if X'Length > 4 and then X (X'First .. X'First + 3) = "not " then X'Last + 1
               elsif X /= "" and then X (X'First) = '(' then Find (X, X'First + 1, ")")
               elsif X'Length > 9 and then X (X'First .. X'First + 8) = "selector(" then Find (X, X'First + 9, ")")
               else X'Last + 1);
         begin
            if First_End >= X'Last then
               return Term (X);
            end if;
            declare
               Rest : constant String := Trim (X (First_End + 1 .. X'Last));
               Left : constant Boolean := Term (X (X'First .. First_End));
            begin
               if Rest'Length > 4 and then Rest (Rest'First .. Rest'First + 3) = "and " then
                  return Condition (Rest (Rest'First + 4 .. Rest'Last)) and then Left;
               elsif Rest'Length > 3 and then Rest (Rest'First .. Rest'First + 2) = "or " then
                  return Condition (Rest (Rest'First + 3 .. Rest'Last)) or else Left;
               end if;
               raise Invalid;
            end;
         end Condition;
      begin
         return Result : constant Boolean := Condition (Lower (Raw)) do
            Warnings := Saved;
         end return;
      exception
         when Invalid =>
            Warnings := Saved;
            return False;
      end Supports;

      --  unicode-range: U+hex, U+hex-hex and U+hex with ? wildcards, comma
      --  separated. An invalid list, or one of more than Max_Ranges ranges,
      --  leaves the face covering every codepoint.
      procedure Unicode_Range (V : String; Face : in out Embedded.Descriptor) is
         A : Positive := V'First;
         B : Positive;
         function Hex (S : String) return Natural is
           (if S'Length in 1 .. 6 and then (for all C of S => C in '0' .. '9' | 'a' .. 'f')
            then Natural'Value ("16#" & S & "#") else raise Invalid);
      begin
         while A <= V'Last loop
            B := Find (V, A, ",");
            declare
               Item : constant String := Trim (V (A .. B - 1));
               Dash : constant Natural := Fixed.Index (Item, "-");
               First, Last : Natural;
            begin
               if Item'Length < 3 or else Item (Item'First .. Item'First + 1) /= "u+"
                 or else Face.Range_Count = Embedded.Max_Ranges
               then
                  raise Invalid;
               end if;
               if Dash /= 0 then
                  First := Hex (Item (Item'First + 2 .. Dash - 1));
                  Last := Hex (Item (Dash + 1 .. Item'Last));
               elsif Fixed.Index (Item, "?") /= 0 then
                  declare
                     Digits_Of : constant String := Item (Item'First + 2 .. Item'Last);
                     Mark : constant Positive := Fixed.Index (Digits_Of, "?");
                  begin
                     if Digits_Of'Length > 6
                       or else (for some C of Digits_Of (Mark .. Digits_Of'Last) => C /= '?')
                     then
                        raise Invalid;
                     end if;
                     First := (if Mark = Digits_Of'First then 0 else Hex (Digits_Of (Digits_Of'First .. Mark - 1)))
                       * 16 ** (Digits_Of'Last - Mark + 1);
                     Last := First + 16 ** (Digits_Of'Last - Mark + 1) - 1;
                  end;
               else
                  First := Hex (Item (Item'First + 2 .. Item'Last));
                  Last := First;
               end if;
               Last := Natural'Min (Last, 16#10FFFF#);
               if First > Last then
                  raise Invalid;
               end if;
               Face.Range_Count := Face.Range_Count + 1;
               Face.Ranges (Face.Range_Count) := (First, Last);
            end;
            A := B + 1;
         end loop;
      exception
         when Invalid | Constraint_Error =>
            Face.Range_Count := 0;
            Warn;
      end Unicode_Range;

      --  List with each url() of a content value resolved against Base, the
      --  style sheet's, to a publication path after a NUL; a reference out
      --  of the publication generates nothing.
      function Resolve_Images (List : Declarations.Vector; Base : String) return Declarations.Vector is
         Hex_Digits : constant String := "0123456789ABCDEF";
         Result : Declarations.Vector := List;
      begin
         for D of Result loop
            if D.Key = Content_P and then Fixed.Index (To_String (D.Value), "url(") /= 0 then
               declare
                  V : constant String := To_String (D.Value);
                  Out_Value : Unbounded_String;
                  I : Positive := V'First;
               begin
                  while I <= V'Last loop
                     declare
                        At_Url : constant Natural := Fixed.Index (V (I .. V'Last), "url(");
                        Close : constant Positive := (if At_Url = 0 then V'Last + 1 else Find (V, At_Url + 4, ")"));
                     begin
                        if At_Url = 0 or else Close > V'Last then
                           Append (Out_Value, V (I .. V'Last));
                           exit;
                        end if;
                        Append (Out_Value, V (I .. At_Url - 1));
                        declare
                           Target : constant URIs.Target :=
                             URIs.Resolve (Base, Unescape (Unquote (Trim (V (At_Url + 4 .. Close - 1)))));
                        begin
                           if Target.Valid then
                              --  Percent-encoded, so no space splits it.
                              Append (Out_Value, "url(" & ASCII.NUL);
                              for C of To_String (Target.Path) loop
                                 if C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '/' | '.' | '-' | '_' | '~' then
                                    Append (Out_Value, C);
                                 else
                                    Append (Out_Value, '%' & Hex_Digits (Character'Pos (C) / 16 + 1)
                                            & Hex_Digits (Character'Pos (C) mod 16 + 1));
                                 end if;
                              end loop;
                              Append (Out_Value, ")");
                           end if;
                        end;
                        I := Close + 1;
                     end;
                  end loop;
                  D.Value := Out_Value;
               end;
            end if;
         end loop;
         return Result;
      end Resolve_Images;

      procedure Font_Face (S, Base : String) is
         Face : Embedded.Descriptor;
         I : Positive := S'First;
         J, K : Positive;
      begin
         if Fonts.Last_Index >= Max_Faces then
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
                     Face.Family := U (Lower (Families (V)));
                  elsif Name = "font-weight" then
                     --  One weight, or the range a variable face covers.
                     declare
                        L : constant String := Lower (V);
                        Gap : constant Natural := Fixed.Index (L, " ");
                        function Of_Word (W : String) return Positive is
                          (if W = "bold" then 700 elsif W = "normal" then 400
                           else Positive'Max (100, Positive'Min (900, Positive'Value (W))));
                     begin
                        Face.Weight := Of_Word (Trim (if Gap = 0 then L else L (L'First .. Gap - 1)));
                        Face.Heaviest := (if Gap = 0 then Face.Weight else Of_Word (Trim (L (Gap .. L'Last))));
                        if Face.Heaviest < Face.Weight then
                           raise Invalid;
                        end if;
                     end;
                  elsif Name = "font-style" then
                     Face.Italic := Lower (V) /= "normal";
                  elsif Name = "unicode-range" then
                     Face.Range_Count := 0;
                     Unicode_Range (Lower (V), Face);
                  elsif Name = "src" then
                     --  The first url() source whose format Books reads; local()
                     --  names a host font, never used.
                     declare
                        A : Positive := V'First;
                        B : Positive;
                     begin
                        while A <= V'Last and then Face.Path = "" loop
                           B := Find (V, A, ",");
                           declare
                              Item : constant String := Trim (V (A .. B - 1));
                              Last : constant Positive :=
                                (if Item'Length > 5 then Find (Item, Item'First + 4, ")") else Item'Last + 1);
                           begin
                              if Item'Length > 5 and then Lower (Item (Item'First .. Item'First + 3)) = "url("
                                and then Last <= Item'Last
                              then
                                 declare
                                    Rest : constant String := Lower (Trim (Item (Last + 1 .. Item'Last)));
                                    Kind : constant String :=
                                      (if Rest'Length > 8 and then Rest (Rest'First .. Rest'First + 6) = "format("
                                       then Unquote
                                         (Trim (Rest (Rest'First + 7 .. Find (Rest, Rest'First + 7, ")") - 1)))
                                       else "");
                                    Ref : constant String :=
                                      Unescape (Unquote (Trim (Item (Item'First + 4 .. Last - 1))));
                                    Target : constant URIs.Target := URIs.Resolve (Base, Ref);
                                 begin
                                    if Kind in "" | "truetype" | "opentype" | "woff" | "woff2" | "truetype-variations"
                                                | "opentype-variations" | "woff-variations" | "woff2-variations"
                                      and then Target.Valid
                                    then
                                       Face.Path := Target.Path;
                                    end if;
                                 end;
                              end if;
                           end;
                           A := B + 1;
                        end loop;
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

      --  @namespace prefix "uri" or url(uri). The default namespace changes
      --  nothing: every element Books styles is XHTML's.
      procedure Namespace (Rest : String) is
         Gap : constant Positive := (if Rest = "" then 1 else Find (Rest, Rest'First, " " & ASCII.HT));
         Name : constant String := (if Gap <= Rest'Last then Rest (Rest'First .. Gap - 1) else "");
         Ref : constant String := Trim (if Gap <= Rest'Last then Rest (Gap .. Rest'Last) else Rest);
         Inner : constant String :=
           (if Ref'Length > 5 and then Lower (Ref (Ref'First .. Ref'First + 3)) = "url(" and then Ref (Ref'Last) = ')'
            then Trim (Ref (Ref'First + 4 .. Ref'Last - 1)) else Ref);
      begin
         if Name /= "" then
            if Spaces_Of.Last_Index >= 16 then
               raise Limit;
            end if;
            Spaces_Of.Append (Prefix'(U (Unescape (Name)), U (Unescape (Unquote (Inner)))));
         end if;
      end Namespace;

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
                  if J - I > 8 and then Lower (S (I .. I + 7)) = "@charset" then
                     null;
                  elsif J - I > 10 and then Lower (S (I .. I + 9)) = "@namespace" then
                     Namespace (Trim (S (I + 10 .. J - 1)));
                  elsif J - I > 7 and then S (I .. I + 6) = "@import" then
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
                     elsif J - I >= 9 and then Lower (S (I .. I + 8)) = "@supports" then
                        if Supports (S (I + 9 .. J - 1)) then
                           Parse (S (J + 1 .. K - 1), Base, Depth, Nesting + 1);
                        end if;
                     else
                        Warn;
                     end if;
                  else
                     if Data.Last_Index >= 2_048 then
                        raise Limit;
                     end if;
                     Data.Append (Resolve_Images (Parse_List (S (J + 1 .. K - 1)), Base));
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

      --  Counters in scope, innermost last: each the element whose children
      --  and later siblings' subtrees it covers, Owner, 0 for the document.
      type Counter_Instance is record
         Name : Unbounded_String;
         Value : Integer := 0;
         Owner : Natural := 0;
      end record;
      package Counter_Stacks is new Ada.Containers.Vectors (Positive, Counter_Instance);
      Counters : Counter_Stacks.Vector;
      Quote_Depth : Natural := 0;
      --  ::after boxes waiting for the end of their element's subtree.
      type Waiting_After is record
         Element, Last : Positive;
         Style : Computed;
      end record;
      package Afters is new Ada.Containers.Vectors (Positive, Waiting_After);
      Waiting : Afters.Vector;

      --  Whether A is X or one of its ancestors.
      function Covers (A : Natural; X : Positive) return Boolean is
         J : Natural := X;
      begin
         if A = 0 then
            return True;
         end if;
         while J /= 0 loop
            if J = A then
               return True;
            end if;
            J := Tree (J).Parent;
         end loop;
         return False;
      end Covers;

      --  The innermost counter Name in scope, 0 if none.
      function Innermost (Name : String) return Natural is
      begin
         for K in reverse 1 .. Counters.Last_Index loop
            if Counters (K).Name = Name then
               return K;
            end if;
         end loop;
         return 0;
      end Innermost;

      --  Counters leave scope when the walk leaves their owner.
      procedure Enter_Scope (X : Positive) is
      begin
         while not Counters.Is_Empty and then not Covers (Counters.Last_Element.Owner, Tree (X).Parent) loop
            Counters.Delete_Last;
         end loop;
      end Enter_Scope;

      --  counter-reset, counter-increment and counter-set (Ops) of an
      --  element or pseudo-element whose counters Owner scopes. A counter
      --  incremented or set out of any scope is first reset to 0 there.
      --  Implied list-item steps follow HTML: lists reset it (ol from its
      --  start), list items increment it.
      procedure Count (Ops : Styles.Counter_Texts; Owner : Natural; E : XML.Element) is
         function Named (Op : Styles.Counter_Op; Name : String) return Boolean is
           (Fixed.Index (" " & To_String (Ops (Op)) & " ", " " & Name & " ") /= 0);
         procedure Each (Op : Styles.Counter_Op; Text : String) is
            I : Positive := Text'First;
         begin
            while I <= Text'Last loop
               while I <= Text'Last and then Text (I) in Space loop
                  I := I + 1;
               end loop;
               exit when I > Text'Last;
               declare
                  Stop_At : constant Positive := Find (Text, I, " ");
                  Name : constant String := Text (I .. Stop_At - 1);
                  Next : Positive := Stop_At + 1;
                  Amount : Integer := (if Op = Styles.Increment_Op then 1 else 0);
                  Found : Natural := Innermost (Name);
               begin
                  while Next <= Text'Last and then Text (Next) in Space loop
                     Next := Next + 1;
                  end loop;
                  if Next <= Text'Last and then Text (Next) in '0' .. '9' | '-' | '+' then
                     declare
                        Last : constant Positive := Find (Text, Next, " ");
                     begin
                        Amount := Integer'Value (Text (Next .. Last - 1));
                        Next := Last + 1;
                     exception
                        when Constraint_Error => Next := Last + 1;
                     end;
                  end if;
                  if Name'Length in 1 .. 64 and then Name /= "none" then
                     if Op = Styles.Reset_Op and then (Found = 0 or else Counters (Found).Owner /= Owner) then
                        if Counters.Last_Index < 256 then
                           Counters.Append (Counter_Instance'(U (Name), Amount, Owner));
                        end if;
                     elsif Found = 0 then
                        if Counters.Last_Index < 256 then
                           Counters.Append (Counter_Instance'(U (Name), Amount, Owner));
                        end if;
                     elsif Op = Styles.Increment_Op then
                        Counters (Found).Value := Counters (Found).Value + Amount;
                     else
                        Counters (Found).Value := Amount;
                     end if;
                     Found := 0;
                  end if;
                  I := Next;
               end;
            end loop;
         end Each;
         Tag : constant String := To_String (E.Name);
         Start : constant String := XML.Get (E, "start");
         HTML_Element : constant Boolean := To_String (E.URI) = "http://www.w3.org/1999/xhtml";
      begin
         Each (Styles.Reset_Op, To_String (Ops (Styles.Reset_Op)));
         if HTML_Element and then Tag in "ol" | "ul" | "menu" and then not Named (Styles.Reset_Op, "list-item") then
            declare
               First : Integer := 1;
            begin
               if Tag = "ol" and then Start /= "" then
                  First := Integer'Value (Start);
               end if;
               Each (Styles.Reset_Op, "list-item" & Integer'Image (First - 1));
            exception
               when Constraint_Error => Each (Styles.Reset_Op, "list-item 0");
            end;
         end if;
         Each (Styles.Increment_Op, To_String (Ops (Styles.Increment_Op)));
         if HTML_Element and then Tag = "li" and then not Named (Styles.Increment_Op, "list-item") then
            Each (Styles.Increment_Op, "list-item 1");
         end if;
         Each (Styles.Set_Op, To_String (Ops (Styles.Set_Op)));
      end Count;

      --  A counter style's name as list-style-type has it, decimal if unknown.
      function Kind_Of (Name : String) return Styles.Marker_Kind is
      begin
         if Name = "lower-latin" then
            return Styles.Lower_Alpha;
         elsif Name = "upper-latin" then
            return Styles.Upper_Alpha;
         elsif Name in "unspecified" | "custom" | "" then
            return Styles.Decimal;
         end if;
         return Styles.Marker_Kind'Value (Fixed.Translate (Name, Ada.Strings.Maps.To_Mapping ("-", "_")));
      exception
         when Constraint_Error => return Styles.Decimal;
      end Kind_Of;

      --  The quote at depth Level, opening or closing, from quotes (Value).
      function Quote (Value : String; Level : Natural; Opening : Boolean) return String is
         Pairs : constant String := (if Value = "" then "'" & Character'Val (16#E2#) & Character'Val (16#80#)
                                       & Character'Val (16#9C#) & "' '" & Character'Val (16#E2#)
                                       & Character'Val (16#80#) & Character'Val (16#9D#) & "' '"
                                       & Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#98#)
                                       & "' '" & Character'Val (16#E2#) & Character'Val (16#80#)
                                       & Character'Val (16#99#) & "'" else Value);
         Items : array (1 .. 16) of Unbounded_String;
         Count : Natural := 0;
         I : Positive := Pairs'First;
      begin
         if Value = "none" then
            return "";
         end if;
         while I <= Pairs'Last and then Count < Items'Last loop
            while I <= Pairs'Last and then Pairs (I) in Space loop
               I := I + 1;
            end loop;
            exit when I > Pairs'Last;
            declare
               Stop_At : constant Positive := Find (Pairs, I, " ");
               Item : constant String := Pairs (I .. Stop_At - 1);
            begin
               if Item'Length >= 2 and then Item (Item'First) in '"' | ''' then
                  Count := Count + 1;
                  Items (Count) := U (Unescape (Unquote (Item)));
               end if;
               I := Stop_At + 1;
            end;
         end loop;
         if Count < 2 then
            return "";
         end if;
         declare
            Pair : constant Positive := Natural'Min (Level, Count / 2 - 1) * 2 + 1;
         begin
            return To_String (Items (if Opening then Pair else Pair + 1));
         end;
      end Quote;

      --  The text content (Value) generates for a pseudo-element of E;
      --  Shown is false for normal and none.
      procedure Generate (Value : String; E : XML.Element; Style : Computed; Text : out Unbounded_String;
                          Shown : out Boolean) is
         I : Positive := Value'First;
         function Argument_List (Inner : String) return Parts_Of is
            Result : Parts_Of;
            A : Positive := Inner'First;
            B : Positive;
         begin
            while A <= Inner'Last + 1 and then Result.Count < Result.Items'Last loop
               B := Find (Inner, A, ",");
               Result.Count := Result.Count + 1;
               Result.Items (Result.Count) := U (Trim (Inner (A .. B - 1)));
               A := B + 1;
               exit when B > Inner'Last;
            end loop;
            return Result;
         end Argument_List;
         function Text_Of (Item : String) return String is
           (if Item'Length >= 2 and then Item (Item'First) in '"' | ''' then Unescape (Unquote (Item)) else "");
      begin
         Text := Null_Unbounded_String;
         Shown := Value /= "" and then Value /= "none" and then Value /= "normal";
         if not Shown then
            return;
         end if;
         while I <= Value'Last loop
            while I <= Value'Last and then Value (I) in Space loop
               I := I + 1;
            end loop;
            exit when I > Value'Last;
            declare
               Stop_At : constant Positive := Find (Value, I, " ");
               Item : constant String := Value (I .. Stop_At - 1);
               Open : constant Natural := Fixed.Index (Item, "(");
               Name : constant String := (if Open > 0 then Item (Item'First .. Open - 1) else Item);
               Inner : constant String :=
                 (if Open > 0 and then Item (Item'Last) = ')' then Item (Open + 1 .. Item'Last - 1) else "");
               Args : constant Parts_Of := Argument_List (Inner);
               function Arg (K : Positive) return String is
                 (if K <= Args.Count then To_String (Args.Items (K)) else "");
            begin
               if Item (Item'First) in '"' | ''' then
                  Append (Text, Text_Of (Item));
               elsif Name = "counter" then
                  declare
                     Found : constant Natural := Innermost (Arg (1));
                  begin
                     Append (Text, Styles.Counter_Text (Kind_Of (Arg (2)),
                                                        (if Found = 0 then 0 else Counters (Found).Value)));
                  end;
               elsif Name = "counters" then
                  declare
                     First : Boolean := True;
                  begin
                     for K in 1 .. Counters.Last_Index loop
                        if Counters (K).Name = Arg (1) then
                           if not First then
                              Append (Text, Text_Of (Arg (2)));
                           end if;
                           Append (Text, Styles.Counter_Text (Kind_Of (Arg (3)), Counters (K).Value));
                           First := False;
                        end if;
                     end loop;
                     if First then
                        Append (Text, Styles.Counter_Text (Kind_Of (Arg (3)), 0));
                     end if;
                  end;
               elsif Name = "attr" then
                  Append (Text, XML.Get (E, Arg (1)));
               elsif Item = "open-quote" then
                  Append (Text, Quote (To_String (Style.Quotes), Quote_Depth, True));
                  Quote_Depth := Quote_Depth + 1;
               elsif Item = "close-quote" then
                  if Quote_Depth > 0 then
                     Quote_Depth := Quote_Depth - 1;
                     Append (Text, Quote (To_String (Style.Quotes), Quote_Depth, False));
                  end if;
               elsif Item = "no-open-quote" then
                  Quote_Depth := Quote_Depth + 1;
               elsif Item = "no-close-quote" then
                  Quote_Depth := Natural'Max (0, Quote_Depth - 1);
               elsif Name = "url" and then Inner'Length > 1 and then Inner (Inner'First) = ASCII.NUL then
                  --  An image of the publication, its path between NULs.
                  Append (Text, ASCII.NUL & Inner (Inner'First + 1 .. Inner'Last) & ASCII.NUL);
               end if;
               --  Other images and unknown values generate nothing.
               I := Stop_At + 1;
            end;
            if Length (Text) > 4_096 then
               raise Limit;
            end if;
         end loop;
      end Generate;

      procedure Add_Box (Element : Positive; Part : Styles.Pseudo_Part; Style : Computed) is
         Text : Unbounded_String;
         Shown : Boolean := True;
      begin
         if Part not in Styles.First_Letter | Styles.First_Line then
            Count (Style.Counter_Ops, Element, Pseudo_Element);
            Generate (To_String (Style.Content), Tree (Element), Style, Text, Shown);
         end if;
         if Shown and then Generated.Last_Index < 4_096 then
            Generated.Append (Styles.Pseudo_Box'(Element, Part, Style, Text));
         end if;
      end Add_Box;

      --  The ::after boxes whose element's subtree ends at I, innermost first.
      procedure Close_Afters (I : Positive) is
      begin
         while not Waiting.Is_Empty and then Waiting.Last_Element.Last <= I loop
            Enter_Scope (Waiting.Last_Element.Last);
            Add_Box (Waiting.Last_Element.Element, Styles.After, Waiting.Last_Element.Style);
            Waiting.Delete_Last;
         end loop;
      end Close_Afters;

      procedure Style_Node (I : Positive) is
         E : XML.Element renames Tree (I);
         Parent : Computed;
         C : Computed;
         Selected : Winners;
         procedure Select_List (List : Declarations.Vector; Specificity : Natural; Into : in out Winners;
                                Base : Computed) is
         begin
            Charge (List.Last_Index);
            for D of List loop
               declare
                  Rank : constant Positive := 1 + Specificity + (if D.Important then 100_000_000 else 0);
               begin
                  if Rank >= Into (D.Key).Rank then
                     declare
                        Trial : Computed := Base;
                     begin
                        Apply (Trial, Parent, D.Key, To_String (D.Value), Options);
                        Into (D.Key) := (Rank, D.Value);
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
         end if;
         C := Defaults (E, Parent);
         if Options.Publisher and then not E.Is_Text then
            --  MathML's presentation attributes, below any style sheet.
            if To_String (E.URI) = "http://www.w3.org/1998/Math/MathML" then
               declare
                  Hints : Unbounded_String;
                  Size : constant String := Ada.Strings.Fixed.Trim (XML.Get (E, "mathsize"), Ada.Strings.Both);
                  function Safe (Value : String) return Boolean is
                    (for all Ch of Value => Ch not in ';' | '{' | '}' | '!');
               begin
                  if XML.Get (E, "mathcolor") /= "" and then Safe (XML.Get (E, "mathcolor")) then
                     Append (Hints, "color:" & XML.Get (E, "mathcolor") & ";");
                  end if;
                  if XML.Get (E, "mathbackground") /= "" and then Safe (XML.Get (E, "mathbackground")) then
                     Append (Hints, "background-color:" & XML.Get (E, "mathbackground") & ";");
                  end if;
                  if Size /= "" and then Safe (Size) then
                     Append (Hints, "font-size:"
                             & (if Size = "small" then "0.8em" elsif Size = "normal" then "1em"
                                elsif Size = "big" then "1.2em" else Size) & ";");
                  end if;
                  if Length (Hints) > 0 then
                     Select_List (Parse_List (To_String (Hints)), 1, Selected, C);
                  end if;
               end;
            end if;
            for R of Selectors loop
               if R.Part = Whole and then Matches (R.Chain, R.Chain.Last_Index, I) then
                  Select_List (Data (R.Block), R.Specificity, Selected, C);
               end if;
            end loop;
            Select_List (Parse_List (Clean (XML.Get (E, "style"))), 50_000_000, Selected, C);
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
         Styles.Override (C, E, Options);
         Styles.Settle_Border (C);
         Styles.Make_Logical (C);
         Sheet.Append (C);
         if E.Is_Text then
            return;
         end if;
         Enter_Scope (I);
         Count (C.Counter_Ops, E.Parent, E);
         --  The pseudo-elements' styles inherit from the element's.
         if Has_Parts and then Options.Publisher and then C.Display /= Hidden then
            for Part in Before_Part .. Line_Part loop
               declare
                  Chosen : Winners;
                  Any : Boolean := False;
                  P : Computed := Defaults (Pseudo_Element, C);
                  Saved : constant Computed := Parent;
               begin
                  for R of Selectors loop
                     if R.Part = Part and then Matches (R.Chain, R.Chain.Last_Index, I) then
                        Parent := C;
                        Select_List (Data (R.Block), R.Specificity, Chosen, P);
                        Parent := Saved;
                        Any := True;
                     end if;
                  end loop;
                  if Any then
                     for K in Property loop
                        if Chosen (K).Rank > 0 then
                           begin
                              Apply (P, C, K, To_String (Chosen (K).Value), Options);
                           exception
                              when Invalid => Warn;
                           end;
                        end if;
                     end loop;
                     Styles.Settle_Border (P);
                     Styles.Make_Logical (P);
                     case Part is
                        when Before_Part => Add_Box (I, Styles.Before, P);
                        when After_Part =>
                           if Waiting.Last_Index < 256 then
                              Waiting.Append (Waiting_After'(I, Natural'Max (I, E.Last), P));
                           end if;
                        when Letter_Part => Add_Box (I, Styles.First_Letter, P);
                        when Line_Part => Add_Box (I, Styles.First_Line, P);
                        when Marker_Part =>
                           --  The element keeps what its marker shows.
                           declare
                              Own : Computed renames Sheet.Reference (I);
                              Text : Unbounded_String;
                              Shown : Boolean;
                           begin
                              if Chosen (Ink).Rank > 0 then
                                 Own.Marker_Color := P.Foreground;
                              end if;
                              if Chosen (Font_Size).Rank > 0 then
                                 Own.Marker_Size := P.Size;
                              end if;
                              if P.Content /= "" then
                                 Generate (To_String (P.Content), E, P, Text, Shown);
                                 --  A marker shows text only.
                                 declare
                                    Plain : Unbounded_String;
                                    Inside : Boolean := False;
                                 begin
                                    for Ch of To_String (Text) loop
                                       if Ch = ASCII.NUL then
                                          Inside := not Inside;
                                       elsif not Inside then
                                          Append (Plain, Ch);
                                       end if;
                                    end loop;
                                    Text := Plain;
                                 end;
                                 Own.Marker_Set := True;
                                 Own.Marker_Content := (if Shown then Text else Null_Unbounded_String);
                              end if;
                           end;
                     end case;
                  end if;
               end;
            end loop;
         end if;
      end Style_Node;
   begin
      Sheet.Clear;
      Generated.Clear;
      Fonts.Clear;
      Warnings := 0;
      Active_Paints.Clear;
      Playing_Paints.Clear;
      Active_Shapes.Clear;
      Playing_Shapes.Clear;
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
      --  Sibling positions, before any rule matches: the structural
      --  pseudo-classes count the siblings after an element too.
      declare
         package Name_Counts is new Ada.Containers.Indefinite_Hashed_Maps (String, Natural, Ada.Strings.Hash, "=");
         Last_Child, Children : Counts := [others => 0];
         Of_Type : Name_Counts.Map;
         function Key (E : XML.Element) return String is
           (E.Parent'Image & " " & To_String (E.URI) & " " & To_String (E.Name));
      begin
         for I in 1 .. Tree.Last_Index loop
            Charge;
            declare
               E : XML.Element renames Tree (I);
            begin
               if not E.Is_Text and then E.Parent /= 0 then
                  declare
                     Found : constant Name_Counts.Cursor := Of_Type.Find (Key (E));
                  begin
                     Previous (I) := Last_Child (E.Parent);
                     Last_Child (E.Parent) := I;
                     Children (E.Parent) := Children (E.Parent) + 1;
                     Position (I) := Children (E.Parent);
                     if Name_Counts.Has_Element (Found) then
                        Of_Type.Replace_Element (Found, Name_Counts.Element (Found) + 1);
                     else
                        Of_Type.Insert (Key (E), 1);
                     end if;
                     Type_Position (I) := Of_Type.Element (Key (E));
                  end;
               end if;
            end;
         end loop;
         for I in 1 .. Tree.Last_Index loop
            if not Tree (I).Is_Text and then Tree (I).Parent /= 0 then
               Siblings (I) := Children (Tree (I).Parent);
               Type_Siblings (I) := Of_Type.Element (Key (Tree (I)));
            end if;
         end loop;
      end;
      for I in 1 .. Tree.Last_Index loop
         Charge;
         Style_Node (I);
         Close_Afters (I);
      end loop;
      --  The narration's classes, through the cascade: the rules that name
      --  one of them and set a property drawn, matched as if the element
      --  read (or the root) had the class and not otherwise.
      if Options.Publisher and then (Active /= "" or else Playing /= "") then
         declare
            Painting : constant array (Property) of Boolean :=
              [Ink | Paper | Decoration | Weight | Slant | Line_Style | Line_Width | Line_Ink | Opacity_P | Outline_P
               | Outline_Style_P | Outline_Width_P | Outline_Ink_P | Shadow_P | Box_Shadow_P => True,
               others => False];
            --  What a class changes by styling the chapter again: all else.
            Reshaping : constant array (Property) of Boolean := [for K in Property => not Painting (K)];
            --  Whether a rule's selector reaches a later sibling (+ or ~).
            function Across (Chain : Parts.Vector) return Boolean is
              (for some Step of Chain => Step.Relation in '+' | '~');
            --  Whether a chain names the class Name, in any argument.
            function Names (Chain : Parts.Vector; Name : String; Depth : Natural := 0) return Boolean is
            begin
               for Step of Chain loop
                  for J in Pieces (Step.Index).First .. Pieces (Step.Index).Last loop
                     declare
                        Item : Simple renames Pool (J);
                     begin
                        if Item.Kind = Class_Sel and then Item.Name = Name then
                           return True;
                        elsif Item.Kind in Not_Sel | Is_Sel | Has_Sel and then Depth < 8 then
                           for L in Item.First .. Item.Last loop
                              if Names (Lists (L), Name, Depth + 1) then
                                 return True;
                              end if;
                           end loop;
                        end if;
                     end;
                  end loop;
               end loop;
               return False;
            end Names;
            function Candidates (Name : String) return Rules.Vector is
               Result : Rules.Vector;
            begin
               if Name /= "" then
                  for R of Selectors loop
                     if R.Part = Whole
                       and then (for some D of Data (R.Block) => Painting (D.Key) or else Reshaping (D.Key))
                       and then Names (R.Chain, Name)
                     then
                        Result.Append (R);
                     end if;
                  end loop;
               end if;
               return Result;
            end Candidates;
            For_Active : constant Rules.Vector := Candidates (Active);
            For_Playing : constant Rules.Vector := Candidates (Playing);
            --  The paint of element D from the rules of List that hold for
            --  it now and not without the class; False for none.
            function Paint_Of
              (D : Positive; List : Rules.Vector; Result : out Styles.Narration_Paint; Shape : out Computed;
               Reshaped : out Boolean)
               return Boolean
            is
               Ranks : array (Property) of Natural := [others => 0];
               Trial : Computed := Sheet (D);
               Parent : constant Computed :=
                 (if Tree (D).Parent = 0 then Trial else Sheet (Tree (D).Parent));
               Saved : constant Natural := Pretend;
               Saved_Playing : constant Boolean := Pretend_Playing;
               Any : Boolean := False;
               Holding : array (1 .. List.Last_Index) of Boolean := [others => False];
            begin
               Result := (others => <>);
               Reshaped := False;
               for K in List.First_Index .. List.Last_Index loop
                  Holding (K) := Matches (List (K).Chain, List (K).Chain.Last_Index, D);
               end loop;
               Pretend := 0;
               Pretend_Playing := False;
               for K in List.First_Index .. List.Last_Index loop
                  if Holding (K) then
                     Holding (K) := not Matches (List (K).Chain, List (K).Chain.Last_Index, D);
                  end if;
               end loop;
               Pretend := Saved;
               Pretend_Playing := Saved_Playing;
               for K in List.First_Index .. List.Last_Index loop
                  if Holding (K) then
                     for Item of Data (List (K).Block) loop
                        declare
                           Rank : constant Positive :=
                             1 + List (K).Specificity + (if Item.Important then 100_000_000 else 0);
                        begin
                           if Reshaping (Item.Key) and then Rank >= Ranks (Item.Key) then
                              Apply (Trial, Parent, Item.Key, To_String (Item.Value), Options);
                              Ranks (Item.Key) := Rank;
                              Reshaped := True;
                           elsif Painting (Item.Key) and then Rank >= Ranks (Item.Key) then
                              Apply (Trial, Parent, Item.Key, To_String (Item.Value), Options);
                              Ranks (Item.Key) := Rank;
                              Any := True;
                              case Item.Key is
                                 when Ink => Result.Ink := Trial.Foreground;
                                 when Paper => Result.Paper := Trial.Background;
                                 when Decoration =>
                                    Result.Decorated := True;
                                    Result.Underline := Trial.Underline;
                                    Result.Strike := Trial.Strike;
                                 when Weight =>
                                    Result.Weighted := True;
                                    Result.Bold := Trial.Weight >= 600;
                                 when Slant =>
                                    Result.Slanted := True;
                                    Result.Italic := Trial.Italic;
                                 when Line_Style | Line_Width | Line_Ink =>
                                    Result.Bordered := True;
                                 when Opacity_P =>
                                    Result.Faded_Set := True;
                                    Result.Opacity := Trial.Opacity;
                                 when Outline_P | Outline_Style_P | Outline_Width_P | Outline_Ink_P =>
                                    Result.Outline_Width :=
                                      (if Trial.Outlined then Natural'Max (1, Natural (Trial.Outline_Width)) else 0);
                                    Result.Outline_Ink := Trial.Outline_Ink;
                                 when Shadow_P =>
                                    Result.Shadow_Set := True;
                                    Result.Shadowed := Trial.Shadowed;
                                    Result.Shadow_X := Integer (Trial.Shadow_X);
                                    Result.Shadow_Y := Integer (Trial.Shadow_Y);
                                    Result.Shadow_Blur := Natural (Trial.Shadow_Blur);
                                    Result.Shadow_Ink := Trial.Shadow_Ink;
                                 when Box_Shadow_P =>
                                    Result.Box_Set := True;
                                    Result.Box_Shadowed := Trial.Boxed_Shadow;
                                    Result.Box_X := Integer (Trial.Box_X);
                                    Result.Box_Y := Integer (Trial.Box_Y);
                                    Result.Box_Blur := Natural (Trial.Box_Blur);
                                    Result.Box_Spread := Integer (Trial.Box_Spread);
                                    Result.Box_Ink := Trial.Box_Ink;
                                 when others => null;
                              end case;
                           end if;
                        exception
                           when Invalid => null;
                        end;
                     end loop;
                  end if;
               end loop;
               if Result.Bordered then
                  --  One border all round, as wide and coloured as its top or
                  --  else its first side drawn.
                  Styles.Settle_Border (Trial);
                  Result.Border_Width := 0;
                  for Side in Styles.Side loop
                     if Trial.Lines (Side) then
                        Result.Border_Width := Natural (Float'Max (1.0, Float'Min (
                          64.0, (case Side is
                                   when Styles.Top => Trial.Border.Top, when Styles.Right => Trial.Border.Right,
                                   when Styles.Bottom => Trial.Border.Bottom, when Styles.Left => Trial.Border.Left))));
                        Result.Border_Ink := Trial.Inks (Side);
                        exit;
                     end if;
                  end loop;
               end if;
               Shape := Trial;
               return Any or else Reshaped;
            end Paint_Of;
            Reaches_Across : constant Boolean := (for some R of For_Active => Across (R.Chain));
            Paint : Styles.Narration_Paint;
            Shape : Computed;
            Reshaped : Boolean;
            Saved_Budget : constant Natural := Budget;
         begin
            --  A budget of its own: a book whose classes reach too far is
            --  painted as far as it goes, and still read. The sheet is done:
            --  from here each element is tried with the classes in turn.
            Pretend := 0;
            Pretend_Playing := False;
            Budget := 1_000_000;
            begin
               if not For_Playing.Is_Empty then
                  Pretend_Playing := True;
                  for D in 1 .. Tree.Last_Index loop
                     if not Tree (D).Is_Text and then Paint_Of (D, For_Playing, Paint, Shape, Reshaped) then
                        Playing_Paints.Insert (D, Paint);
                        if Reshaped then
                           Playing_Shapes.Insert (D, Shape);
                        end if;
                     end if;
                  end loop;
                  Pretend_Playing := False;
               end if;
               if not For_Active.Is_Empty then
                  for T in 1 .. Tree.Last_Index loop
                     if not Tree (T).Is_Text and then (XML.Get (Tree (T), "id") /= "" or else Tree (T).Name = "body")
                     then
                        declare
                           Reached : Styles.Paints.Map;
                           Reshapes : Styles.Shapes.Map;
                        begin
                           Pretend := T;
                           --  The element and its descendants, and where a rule
                           --  reaches across (+ or ~) its later siblings and
                           --  theirs.
                           for D in T .. (if Reaches_Across and then Tree (T).Parent /= 0
                                          then Tree (Tree (T).Parent).Last else Tree (T).Last)
                           loop
                              if not Tree (D).Is_Text and then Paint_Of (D, For_Active, Paint, Shape, Reshaped)
                              then
                                 Reached.Insert (D, Paint);
                                 if Reshaped then
                                    Reshapes.Insert (D, Shape);
                                 end if;
                              end if;
                           end loop;
                           Pretend := 0;
                           if not Reached.Is_Empty then
                              Active_Paints.Insert (T, Reached);
                           end if;
                           if not Reshapes.Is_Empty then
                              Active_Shapes.Insert (T, Reshapes);
                           end if;
                        end;
                     end if;
                  end loop;
               end if;
            exception
               when Limit => null;
            end;
            Pretend := 0;
            Pretend_Playing := False;
            Budget := Saved_Budget;
         end;
      end if;
   exception
      when Cancel => Status := Stopped;
      when Stale => Status := Source_Changed;
      when Limit | Storage_Error => Status := Too_Large;
   end Compute;
end Books.CSS;
