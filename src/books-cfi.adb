with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Books.XML;

package body Books.CFI is
   use type Types.Affinity;
   package Indices is new Ada.Containers.Vectors (Positive, Positive);

   function Image (N : Natural) return String is (Ada.Strings.Fixed.Trim (N'Image, Ada.Strings.Left));

   --  An assertion's text, its special characters escaped with ^.
   function Escape (Value : String) return String is
      Result : Unbounded_String;
   begin
      for C of Value loop
         if C in '^' | '[' | ']' | '(' | ')' | ',' | ';' | '=' then
            Append (Result, '^');
         end if;
         Append (Result, C);
      end loop;
      return To_String (Result);
   end Escape;

   function Is_Space (C : Character) return Boolean is (C in ' ' | ASCII.LF | ASCII.CR | ASCII.HT);

   --  UTF-16 code units of UTF-8 bytes: two for a four-byte sequence.
   function Units (Data : String) return Natural is
      Result : Natural := 0;
   begin
      for C of Data loop
         case Character'Pos (C) is
            when 128 .. 191 => null;
            when 240 .. 255 => Result := Result + 2;
            when others => Result := Result + 1;
         end case;
      end loop;
      return Result;
   end Units;

   --  The bytes of Data that make up its first Count UTF-16 units, at most
   --  all of them.
   function Bytes (Data : String; Count : Natural) return Natural is
      Seen : Natural := 0;
   begin
      for I in Data'Range loop
         if Character'Pos (Data (I)) not in 128 .. 191 then
            if Seen >= Count then
               return I - Data'First;
            end if;
            Seen := Seen + (if Character'Pos (Data (I)) >= 240 then 2 else 1);
         end if;
      end loop;
      return Data'Length;
   end Bytes;

   --  The DOM of a chapter's tree: ::before and ::after boxes are not in
   --  it, and a ::first-letter box's children are its parent's.
   function Name_Of (Doc : Documents.Chapter; K : Positive) return String is
     (if Doc.Tree (K).Is_Text then "" else To_String (Doc.Tree (K).Name));
   function Skipped (Doc : Documents.Chapter; K : Positive) return Boolean is
     (Name_Of (Doc, K) in "::before" | "::after");
   function Transparent (Doc : Documents.Chapter; K : Positive) return Boolean is
     (Name_Of (Doc, K) = "::first-letter");

   --  An element of a named flow, moved into its region, stands where it
   --  is in the book.
   function Tree_Parent (Doc : Documents.Chapter; K : Positive) return Natural is
     (if Doc.Info (K).Source_Parent /= 0 then Doc.Info (K).Source_Parent else Doc.Tree (K).Parent);

   function Parent_Of (Doc : Documents.Chapter; K : Positive) return Natural is
      P : Natural := Tree_Parent (Doc, K);
   begin
      while P /= 0 and then Transparent (Doc, P) loop
         P := Tree_Parent (Doc, P);
      end loop;
      return P;
   end Parent_Of;

   --  P's children in the DOM, in order.
   function Children (Doc : Documents.Chapter; P : Positive) return Indices.Vector is
      Result : Indices.Vector;
      procedure Add (Q : Positive) is
         J : Positive := Q + 1;
      begin
         while J <= Doc.Tree (Q).Last loop
            if Skipped (Doc, J) or else (Doc.Info (J).Source_Parent /= 0 and then Doc.Info (J).Source_Parent /= Q)
            then
               null;
            elsif Transparent (Doc, J) then
               Add (J);
            else
               Result.Append (J);
            end if;
            J := Doc.Tree (J).Last + 1;
         end loop;
      end Add;
   begin
      Add (P);
      if Doc.Moved then
         --  The flow's elements P holds in the book, in their order there.
         for J in 1 .. Doc.Info.Last_Index loop
            if Doc.Info (J).Source_Parent = P then
               declare
                  At_Place : Natural := Result.Last_Index;
               begin
                  while At_Place > 0 and then Doc.Tree (Result (At_Place)).Offset > Doc.Tree (J).Offset loop
                     At_Place := At_Place - 1;
                  end loop;
                  Result.Insert (At_Place + 1, J);
               end;
            end if;
         end loop;
      end if;
      return Result;
   end Children;

   --  Where each byte of text node T's DOM text lands in Visible; the bytes
   --  white space collapses away land, not shown, on what follows them.
   --  From_Visible: Result is the first byte shown at or past Offset (zero-
   --  based, the length past the end). Else where byte Byte (the length for
   --  the end) lands.
   procedure Walk (Doc : Documents.Chapter; T : Positive; Offset, Byte : Natural; From_Visible : Boolean;
                   Result : out Natural) is
      Content : constant String := To_String (Doc.Tree (T).Content);
      Limit : constant Natural := Doc.Info (T).Limit;
      V : Natural := Doc.Info (T).First;
      Landing : Natural;
      Shown : Boolean;
      function Visible (At_Index : Natural) return Character is (Element (Doc.Visible, At_Index + 1));
   begin
      for I in Content'Range loop
         if Is_Space (Content (I)) then
            Landing := V;
            Shown := V < Limit and then Is_Space (Visible (V));
            if Shown then
               V := V + 1;
            end if;
         else
            while V < Limit and then Is_Space (Visible (V)) loop
               V := V + 1;
            end loop;
            Landing := V;
            Shown := True;
            if V < Limit then
               V := V + 1;
            end if;
         end if;
         if From_Visible then
            if Shown and then Landing >= Offset then
               Result := I - Content'First;
               return;
            end if;
         elsif I - Content'First = Byte then
            Result := Landing;
            return;
         end if;
      end loop;
      Result := (if From_Visible then Content'Length else Limit);
   end Walk;

   function Element_Path (Doc : Documents.Chapter; E : Positive) return String is
      P : constant Natural := Parent_Of (Doc, E);
      Count : Natural := 0;
   begin
      if P = 0 then
         return "";
      end if;
      for K of Children (Doc, P) loop
         if not Doc.Tree (K).Is_Text then
            Count := Count + 1;
         end if;
         exit when K = E;
      end loop;
      declare
         ID : constant String := XML.Get (Doc.Tree (E), "id");
      begin
         return Element_Path (Doc, P) & "/" & Image (2 * Count) & (if ID = "" then "" else "[" & Escape (ID) & "]");
      end;
   end Element_Path;

   --  The book's own place of Offset in Doc's Visible: past generated text.
   function Own_Place (Doc : Documents.Chapter; Offset : Natural; Side : Types.Affinity) return Natural is
     (if Documents.Is_Generated (Doc, Offset) then Documents.From_Own (Doc, Documents.To_Own (Doc, Offset), Side)
      else Offset);

   --  The text node or image At_Offset is in, or at the end of the one
   --  before it (where a block's line break is); 0 for none.
   function Node_At (Doc : Documents.Chapter; At_Offset : Natural; Side : Types.Affinity) return Natural is
      Total : constant Natural := Length (Doc.Visible);
      Found, Before : Natural := 0;
   begin
      for K in 1 .. Doc.Info.Last_Index loop
         declare
            N : Documents.Node renames Doc.Info (K);
         begin
            if not N.Suppressed and then not N.Generated and then N.Kind in Documents.Text_Node | Documents.Image
              and then N.Limit > N.First
            then
               if At_Offset in N.First .. N.Limit
                 and then (At_Offset < N.Limit or else Side = Types.Before or else At_Offset = Total)
               then
                  Found := K;
                  exit;
               elsif N.Limit <= At_Offset then
                  Before := K;
               end if;
            end if;
         end;
      end loop;
      return (if Found = 0 then Before else Found);
   end Node_At;

   function Media_Point (Doc : Documents.Chapter; Node : Positive; Ms : Natural) return String is
      Whole : constant String := Natural'Image (Ms / 1_000);
      Part : String := Natural'Image (1_000 + Ms mod 1_000);
      Last : Natural := Part'Last;
   begin
      while Last > Part'Last - 2 and then Part (Last) = '0' loop
         Last := Last - 1;
      end loop;
      Part (Part'First + 1) := '.';
      return Element_Path (Doc, Node) & "~" & Whole (Whole'First + 1 .. Whole'Last)
        & (if Ms mod 1_000 = 0 then "" else Part (Part'First + 1 .. Last));
   end Media_Point;

   function Time_Of (Fragment : String) return Integer is
      I : Natural := Fragment'First;
   begin
      while I <= Fragment'Last loop
         if Fragment (I) = '^' then
            I := I + 1;
         elsif Fragment (I) = ',' and then I > Fragment'First
           and then (for some C of Fragment (Fragment'First .. I - 1) => C = ',')
         then
            return -1;  --  Past a range's start.
         elsif Fragment (I) = '~' then
            declare
               Seconds, Fraction : Long_Long_Integer := 0;
               Scale : Long_Long_Integer := 1_000;
               J : Positive := I + 1;
               Digits_Seen : Boolean := False;
            begin
               while J <= Fragment'Last and then Fragment (J) in '0' .. '9' loop
                  Seconds := Seconds * 10 + Long_Long_Integer (Character'Pos (Fragment (J)) - Character'Pos ('0'));
                  Digits_Seen := True;
                  if Seconds > Long_Long_Integer (Integer'Last / 1_000) then
                     return -1;
                  end if;
                  J := J + 1;
               end loop;
               if J <= Fragment'Last and then Fragment (J) = '.' then
                  J := J + 1;
                  while J <= Fragment'Last and then Fragment (J) in '0' .. '9' loop
                     Scale := Scale / 10;
                     Fraction := Fraction
                       + Scale * Long_Long_Integer (Character'Pos (Fragment (J)) - Character'Pos ('0'));
                     J := J + 1;
                  end loop;
               end if;
               return (if Digits_Seen then Integer (Seconds * 1_000 + Fraction) else -1);
            end;
         end if;
         I := I + 1;
      end loop;
      return -1;
   end Time_Of;

   function Local (Doc : Documents.Chapter; Offset : Natural; Side : Types.Affinity := Types.After) return String is
      use type Documents.Role;
      At_Offset : constant Natural := Own_Place (Doc, Offset, Side);
      Found : Natural;
   begin
      if Doc.Tree.Is_Empty then
         return "";
      end if;
      Found := Node_At (Doc, At_Offset, Side);
      if Found = 0 then
         declare
            Body_Path : Unbounded_String;
         begin
            for K of Children (Doc, 1) loop
               if Name_Of (Doc, K) = "body" then
                  Body_Path := To_Unbounded_String (Element_Path (Doc, K));
               end if;
            end loop;
            return To_String (Body_Path);
         end;
      elsif Doc.Info (Found).Kind = Documents.Image then
         return Element_Path (Doc, Found);
      end if;
      declare
         T : constant Positive := Found;
         P : constant Positive := Parent_Of (Doc, T);
         Byte : Natural;
         Elements, Chunk_Units : Natural := 0;
      begin
         Walk (Doc, T, Natural'Min (At_Offset, Doc.Info (T).Limit), 0, True, Byte);
         for K of Children (Doc, P) loop
            exit when K = T;
            if Doc.Tree (K).Is_Text then
               Chunk_Units := Chunk_Units + Units (To_String (Doc.Tree (K).Content));
            else
               Elements := Elements + 1;
               Chunk_Units := 0;
            end if;
         end loop;
         declare
            Content : constant String := To_String (Doc.Tree (T).Content);
         begin
            return Element_Path (Doc, P) & "/" & Image (2 * Elements + 1) & ":"
              & Image (Chunk_Units + Units (Content (Content'First .. Content'First + Byte - 1)))
              & (if Side = Types.Before then "[;s=b]" else "");
         end;
      end;
   end Local;

   function Package_Steps (P : Publications.Publication; Spine : Types.Occurrence_ID) return String is
      C : Publications.Chapter renames P.Spine (Positive (Spine));
   begin
      return "/" & Image (P.Spine_Step) & "/" & Image (C.Step)
        & (if Length (C.Idref) = 0 then "" else "[" & Escape (To_String (C.Idref)) & "]") & "!";
   end Package_Steps;

   function Point (P : Publications.Publication; Spine : Types.Occurrence_ID; Local : String) return String is
     ("epubcfi(" & Package_Steps (P, Spine) & Local & ")");

   --  A path's tokens: each step ("/N" and its assertion), character offset
   --  (":N" and its), temporal ("~T") and spatial ("@X:Y") offset.
   package Token_Lists is new Ada.Containers.Vectors (Positive, Unbounded_String);
   function Tokens (Path : String) return Token_Lists.Vector is
      Result : Token_Lists.Vector;
      Current : Unbounded_String;
      I : Natural := Path'First;
      Depth : Natural := 0;
   begin
      while I <= Path'Last loop
         if Path (I) = '^' and then I < Path'Last then
            Append (Current, Path (I .. I + 1));
            I := I + 1;
         else
            if Depth = 0 and then Length (Current) > 0
              and then (Path (I) in '/' | '!' | '~' | '@'
                        or else (Path (I) = ':' and then Element (Current, 1) /= '@'))
            then
               Result.Append (Current);
               Current := Null_Unbounded_String;
            end if;
            if Path (I) = '[' then
               Depth := Depth + 1;
            elsif Path (I) = ']' and then Depth > 0 then
               Depth := Depth - 1;
            end if;
            Append (Current, Path (I));
         end if;
         I := I + 1;
      end loop;
      if Length (Current) > 0 then
         Result.Append (Current);
      end if;
      return Result;
   end Tokens;

   function Span (P : Publications.Publication; Spine : Types.Occurrence_ID; First, Limit : String) return String is
      A : constant Token_Lists.Vector := Tokens (First);
      B : constant Token_Lists.Vector := Tokens (Limit);
      Common : Natural := 0;
      Parent, Start, Finish : Unbounded_String;
   begin
      if First = Limit then
         return Point (P, Spine, First);
      end if;
      while Common < Natural'Min (A.Last_Index, B.Last_Index) - 1 and then A (Common + 1) = B (Common + 1) loop
         Common := Common + 1;
      end loop;
      for K in 1 .. Common loop
         Append (Parent, A (K));
      end loop;
      for K in Common + 1 .. A.Last_Index loop
         Append (Start, A (K));
      end loop;
      for K in Common + 1 .. B.Last_Index loop
         Append (Finish, B (K));
      end loop;
      return "epubcfi(" & Package_Steps (P, Spine) & To_String (Parent) & "," & To_String (Start) & ","
        & To_String (Finish) & ")";
   end Span;

   --  A CFI's path, its start for a range: what is between "epubcfi(" and
   --  ")", up to the second top-level comma, without the first.
   function Start_Path (Fragment : String) return String is
      Inner : constant String := Fragment (Fragment'First + 8 .. Fragment'Last - 1);
      Result : Unbounded_String;
      Commas, Depth : Natural := 0;
      I : Natural := Inner'First;
   begin
      while I <= Inner'Last loop
         if Inner (I) = '^' and then I < Inner'Last then
            Append (Result, Inner (I .. I + 1));
            I := I + 1;
         elsif Depth = 0 and then Inner (I) = ',' then
            Commas := Commas + 1;
            exit when Commas = 2;
         else
            if Inner (I) = '[' then
               Depth := Depth + 1;
            elsif Inner (I) = ']' and then Depth > 0 then
               Depth := Depth - 1;
            end if;
            Append (Result, Inner (I));
         end if;
         I := I + 1;
      end loop;
      return To_String (Result);
   end Start_Path;

   type Step_Kind is (Path_Step, Character_Offset, Media_Offset);
   type Step is record
      Kind : Step_Kind := Path_Step;
      Index : Natural := 0;
      ID : Unbounded_String;  --  A path step's ID assertion.
      --  A character offset's text location assertion, the text before and
      --  after it, and its side bias (s=b: with what comes before).
      Before_Text, After_Text : Unbounded_String;
      Side_Before : Boolean := False;
   end record;
   package Steps is new Ada.Containers.Vectors (Positive, Step);
   Malformed : exception;

   --  The steps of a token list, assertions unescaped. Temporal and spatial
   --  offsets, which name a time or point in media, are Media_Offset.
   function Parse (List : Token_Lists.Vector; From, To : Positive) return Steps.Vector is
      Result : Steps.Vector;
   begin
      for K in From .. To loop
         declare
            Token : constant String := To_String (List (K));
            S : Step;
            I : Positive := Token'First + 1;
         begin
            case Token (Token'First) is
               when '/' => S.Kind := Path_Step;
               when ':' => S.Kind := Character_Offset;
               when '~' | '@' => S.Kind := Media_Offset;
               when others => raise Malformed;
            end case;
            if S.Kind = Media_Offset then
               if Token'Length = 1 or else (for some C of Token (Token'First + 1 .. Token'Last) =>
                                              C not in '0' .. '9' | '.' | ':')
               then
                  raise Malformed;
               end if;
            else
               while I <= Token'Last and then Token (I) in '0' .. '9' loop
                  S.Index := S.Index * 10 + Character'Pos (Token (I)) - Character'Pos ('0');
                  if S.Index > 100_000_000 then
                     raise Malformed;
                  end if;
                  I := I + 1;
               end loop;
               if I = Token'First + 1 then
                  raise Malformed;
               end if;
               if I <= Token'Last and then Token (I) = '[' then
                  declare
                     --  The assertion's fields: its value (an ID, or the text
                     --  before and after an offset), then its parameters.
                     Field : Natural := 1;
                     Parameters : Unbounded_String;
                  begin
                     I := I + 1;
                     while I <= Token'Last and then Token (I) /= ']' loop
                        if Token (I) = '^' and then I < Token'Last then
                           I := I + 1;
                           case Field is
                              when 1 => Append (S.ID, Token (I));
                              when 2 => Append (S.After_Text, Token (I));
                              when others => Append (Parameters, Token (I));
                           end case;
                        elsif Token (I) = ';' then
                           Field := 3;
                           Append (Parameters, ';');
                        elsif Token (I) = ',' and then Field = 1 then
                           Field := 2;
                        else
                           case Field is
                              when 1 => Append (S.ID, Token (I));
                              when 2 => Append (S.After_Text, Token (I));
                              when others => Append (Parameters, Token (I));
                           end case;
                        end if;
                        I := I + 1;
                     end loop;
                     S.Side_Before := Index (Parameters, ";s=b") /= 0;
                  end;
               end if;
               if S.Kind = Character_Offset then
                  S.Before_Text := S.ID;
                  S.ID := Null_Unbounded_String;
               end if;
            end if;
            Result.Append (S);
         end;
      end loop;
      return Result;
   end Parse;

   function Occurrence (P : Publications.Publication; Fragment : String) return Natural is
   begin
      if not Is_CFI (Fragment) then
         return 0;
      end if;
      declare
         List : constant Token_Lists.Vector := Tokens (Start_Path (Fragment));
         Bang : Natural := 0;
      begin
         for K in 1 .. List.Last_Index loop
            if List (K) = "!" then
               Bang := K;
               exit;
            end if;
         end loop;
         if Bang /= 3 then
            return 0;
         end if;
         declare
            Path : constant Steps.Vector := Parse (List, 1, 2);
            Idref : constant String := To_String (Path (2).ID);
         begin
            if Path (1).Index /= P.Spine_Step or else Path (1).Kind /= Path_Step or else Path (2).Kind /= Path_Step
            then
               return 0;
            end if;
            for C of P.Spine loop
               if C.Step = Path (2).Index and then (Idref = "" or else C.Idref = Idref) then
                  return Natural (C.ID);
               end if;
            end loop;
            for C of P.Spine loop
               if Idref /= "" and then C.Idref = Idref then
                  return Natural (C.ID);
               end if;
            end loop;
            return 0;
         end;
      end;
   exception
      when Malformed | Constraint_Error => return 0;
   end Occurrence;

   --  Whether a text location assertion holds at Byte (zero-based) in Text.
   function Fits (Text : String; Byte : Natural; Before, After : String) return Boolean is
     (Byte >= Before'Length and then Text'Length - Byte >= After'Length
      and then Text (Text'First + Byte - Before'Length .. Text'First + Byte - 1) = Before
      and then Text (Text'First + Byte .. Text'First + Byte + After'Length - 1) = After);

   --  Where Before & After occurs once in Text, the byte between them; -1
   --  where it occurs never or more than once.
   function Unique (Text, Before, After : String) return Integer is
      Pattern : constant String := Before & After;
      I : constant Natural := (if Pattern = "" then 0 else Ada.Strings.Fixed.Index (Text, Pattern));
   begin
      if I = 0 or else Ada.Strings.Fixed.Index (Text (I + 1 .. Text'Last), Pattern) /= 0 then
         return -1;
      end if;
      return I - Text'First + Before'Length;
   end Unique;

   function Resolve (Doc : Documents.Chapter; Fragment : String) return Integer is
   begin
      if not Is_CFI (Fragment) or else Doc.Tree.Is_Empty then
         return -1;
      end if;
      declare
         List : constant Token_Lists.Vector := Tokens (Start_Path (Fragment));
         From : Positive := 1;
      begin
         for K in 1 .. List.Last_Index loop
            if List (K) = "!" then
               From := K + 1;
            end if;
         end loop;
         if From > List.Last_Index then
            return -1;
         end if;
         declare
            Path : constant Steps.Vector := Parse (List, From, List.Last_Index);
            Last_Step, Offset_Step : Natural := 0;
            Current : Positive := 1;

            --  Byte (zero-based) of the DOM text of Chunk's text nodes, in
            --  Visible: at the end of one, the next one's start, unless
            --  Earlier (side bias s=b).
            function Land (Chunk : Indices.Vector; Byte : Natural; Earlier : Boolean) return Natural is
               Seen : Natural := 0;
               Result : Natural;
            begin
               for N in 1 .. Chunk.Last_Index loop
                  declare
                     Size : constant Natural := Length (Doc.Tree (Chunk (N)).Content);
                  begin
                     if Byte < Seen + Size or else (Byte = Seen + Size and then (N = Chunk.Last_Index or else Earlier))
                     then
                        Walk (Doc, Chunk (N), 0, Byte - Seen, False, Result);
                        return Natural'Min (Result, Length (Doc.Visible));
                     end if;
                     Seen := Seen + Size;
                  end;
               end loop;
               return Natural'Min (Doc.Info (Chunk.Last_Element).Limit, Length (Doc.Visible));
            end Land;

            --  The steps' place: -1 where they name nothing.
            function By_Steps return Integer is
            begin
               for K in 1 .. Last_Step loop
                  declare
                     S : Step renames Path (K);
                  begin
                     if Length (S.ID) > 0 and then S.Index mod 2 = 0
                       and then Documents.Anchor (Doc, To_String (S.ID)) /= 0
                     then
                        Current := Documents.Anchor (Doc, To_String (S.ID));
                     elsif S.Index >= 2 and then S.Index mod 2 = 0 then
                        declare
                           Count : Natural := 0;
                           Next : Natural := 0;
                        begin
                           for C of Children (Doc, Current) loop
                              if not Doc.Tree (C).Is_Text then
                                 Count := Count + 1;
                                 if Count = S.Index / 2 then
                                    Next := C;
                                    exit;
                                 end if;
                              end if;
                           end loop;
                           if Next = 0 then
                              return -1;
                           end if;
                           Current := Next;
                        end;
                     elsif S.Index mod 2 = 1 and then K = Last_Step then
                        --  Text: the chunk after the (Index - 1) / 2th element.
                        declare
                           Chunk : Indices.Vector;
                           Texts : Unbounded_String;
                           Elements : Natural := 0;
                           Edge : Natural := Doc.Info (Current).First;
                           O : constant Step := (if Offset_Step = 0 then (others => <>) else Path (Offset_Step));
                        begin
                           for C of Children (Doc, Current) loop
                              if not Doc.Tree (C).Is_Text then
                                 Elements := Elements + 1;
                                 exit when Elements > S.Index / 2;
                                 Edge := Doc.Info (C).Limit;
                              elsif Elements = S.Index / 2 then
                                 Chunk.Append (C);
                                 Append (Texts, Doc.Tree (C).Content);
                              end if;
                           end loop;
                           if Elements < S.Index / 2 then
                              return -1;  --  Fewer elements than the step counts.
                           elsif Chunk.Is_Empty then
                              return Natural'Min (Edge, Length (Doc.Visible));
                           end if;
                           declare
                              Text : constant String := To_String (Texts);
                              Before : constant String := To_String (O.Before_Text);
                              After : constant String := To_String (O.After_Text);
                              Byte : Integer := (if Units (Text) < O.Index then -1 else Bytes (Text, O.Index));
                           begin
                              --  Where the text assertion fails, the one place
                              --  in the text it holds.
                              if (Before /= "" or else After /= "")
                                and then (Byte < 0 or else not Fits (Text, Byte, Before, After))
                                and then Unique (Text, Before, After) >= 0
                              then
                                 Byte := Unique (Text, Before, After);
                              end if;
                              return (if Byte < 0 then -1 else Land (Chunk, Byte, O.Side_Before));
                           end;
                        end;
                     else
                        return -1;
                     end if;
                  end;
               end loop;
               return Natural'Min (Doc.Info (Current).First, Length (Doc.Visible));
            end By_Steps;

            Result : Integer;
         begin
            for K in 1 .. Path.Last_Index loop
               if Path (K).Kind = Path_Step then
                  if Offset_Step /= 0 then
                     raise Malformed;  --  A step after an offset.
                  end if;
                  Last_Step := K;
               elsif Path (K).Kind = Character_Offset and then Offset_Step = 0 then
                  Offset_Step := K;
               end if;
            end loop;
            if Last_Step = 0 then
               return -1;
            end if;
            Result := By_Steps;
            --  Where the steps name nothing, the one place in the chapter's
            --  own text its text assertion holds.
            if Result < 0 and then Offset_Step /= 0
              and then Length (Path (Offset_Step).Before_Text & Path (Offset_Step).After_Text) > 0
            then
               declare
                  Own : constant String := To_String (Documents.Own_Text (Doc, 0, Length (Doc.Visible)));
                  At_Text : constant Integer :=
                    Unique (Own, To_String (Path (Offset_Step).Before_Text), To_String (Path (Offset_Step).After_Text));
               begin
                  if At_Text >= 0 then
                     Result := Documents.From_Own (Doc, At_Text);
                  end if;
               end;
            end if;
            return Result;
         end;
      end;
   exception
      when Malformed | Constraint_Error => return -1;
   end Resolve;
   --  XPointers.

   function Lower (Value : String) return String is
      Result : String := Value;
   begin
      for C of Result loop
         if C in 'A' .. 'Z' then
            C := Character'Val (Character'Pos (C) + 32);
         end if;
      end loop;
      return Result;
   end Lower;

   --  Whether text node K is white space alone, which crengine does not keep.
   function Blank (Doc : Documents.Chapter; K : Positive) return Boolean is
     (for all C of To_String (Doc.Tree (K).Content) => Is_Space (C));

   --  Unicode characters of UTF-8 bytes.
   function Characters (Data : String) return Natural is
      Result : Natural := 0;
   begin
      for C of Data loop
         if Character'Pos (C) not in 128 .. 191 then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Characters;

   --  The bytes of Data that make up its first Count characters, at most
   --  all of them.
   function Character_Bytes (Data : String; Count : Natural) return Natural is
      Seen : Natural := 0;
   begin
      for I in Data'Range loop
         if Character'Pos (Data (I)) not in 128 .. 191 then
            if Seen = Count then
               return I - Data'First;
            end if;
            Seen := Seen + 1;
         end if;
      end loop;
      return Data'Length;
   end Character_Bytes;

   --  "[Index]" where Count is more than one.
   function Indexed (Index, Count : Natural) return String is (if Count > 1 then "[" & Image (Index) & "]" else "");

   --  The steps from the html element to element E: "/body/div/p[2]".
   function Named_Path (Doc : Documents.Chapter; E : Positive) return String is
      P : constant Natural := Parent_Of (Doc, E);
      Name : constant String := Lower (Name_Of (Doc, E));
      Index, Count : Natural := 0;
   begin
      if P = 0 then
         return "";
      end if;
      for K of Children (Doc, P) loop
         if not Doc.Tree (K).Is_Text and then Lower (Name_Of (Doc, K)) = Name then
            Count := Count + 1;
            if K = E then
               Index := Count;
            end if;
         end if;
      end loop;
      return Named_Path (Doc, P) & "/" & Name & Indexed (Index, Count);
   end Named_Path;

   function XPointer (Doc : Documents.Chapter; Offset : Natural; Fragment : Positive;
                      Side : Types.Affinity := Types.After) return String is
      use type Documents.Role;
      At_Offset : constant Natural := Own_Place (Doc, Offset, Side);
      Found : Natural;
      Head : constant String := "/body/DocFragment[" & Image (Fragment) & "]";
   begin
      if Doc.Tree.Is_Empty then
         return "";
      end if;
      Found := Node_At (Doc, At_Offset, Side);
      if Found = 0 then
         for K of Children (Doc, 1) loop
            if Name_Of (Doc, K) = "body" then
               return Head & Named_Path (Doc, K);
            end if;
         end loop;
         return "";
      elsif Doc.Info (Found).Kind = Documents.Image then
         return Head & Named_Path (Doc, Found);
      end if;
      declare
         T : constant Positive := Found;
         P : constant Positive := Parent_Of (Doc, T);
         Content : constant String := To_String (Doc.Tree (T).Content);
         Byte : Natural;
         Index, Count : Natural := 0;
      begin
         Walk (Doc, T, Natural'Min (At_Offset, Doc.Info (T).Limit), 0, True, Byte);
         for K of Children (Doc, P) loop
            if Doc.Tree (K).Is_Text and then (K = T or else not Blank (Doc, K)) then
               Count := Count + 1;
               if K = T then
                  Index := Count;
               end if;
            end if;
         end loop;
         return Head & Named_Path (Doc, P) & "/text()" & Indexed (Index, Count) & "."
           & Image (Characters (Content (Content'First .. Content'First + Byte - 1)));
      end;
   end XPointer;

   --  An XPointer step's name and index: "p[2]" is ("p", 2), "div" ("div", 1).
   procedure Split_Step (Item : String; Name : out Unbounded_String; Index : out Natural) is
      Open : constant Natural := Ada.Strings.Fixed.Index (Item, "[");
   begin
      Index := 1;
      if Open = 0 then
         Name := To_Unbounded_String (Item);
         return;
      elsif Item (Item'Last) /= ']' or else Open + 1 > Item'Last - 1
        or else (for some C of Item (Open + 1 .. Item'Last - 1) => C not in '0' .. '9')
        or else Item'Last - Open > 9
      then
         raise Malformed;
      end if;
      Name := To_Unbounded_String (Item (Item'First .. Open - 1));
      Index := Natural'Value (Item (Open + 1 .. Item'Last - 1));
   end Split_Step;

   --  An XPointer's steps: what is between its slashes.
   function Steps_Of (Path : String) return Token_Lists.Vector is
      Result : Token_Lists.Vector;
      Start : Positive := Path'First + 1;
   begin
      if Path'Length < 2 or else Path (Path'First) /= '/' then
         raise Malformed;
      end if;
      for I in Path'First + 1 .. Path'Last + 1 loop
         if I > Path'Last or else Path (I) = '/' then
            if I = Start then
               raise Malformed;
            end if;
            Result.Append (To_Unbounded_String (Path (Start .. I - 1)));
            Start := I + 1;
         end if;
      end loop;
      return Result;
   end Steps_Of;

   function XPointer_Fragment (Path : String) return Natural is
      List : Token_Lists.Vector;
      Name : Unbounded_String;
      Index : Natural;
   begin
      List := Steps_Of (Path);
      if List.Last_Index < 2 or else List (1) /= "body" then
         return 0;
      end if;
      Split_Step (To_String (List (2)), Name, Index);
      return (if Name = "DocFragment" then Index else 0);
   exception
      when Malformed | Constraint_Error => return 0;
   end XPointer_Fragment;

   function From_XPointer (Doc : Documents.Chapter; Path : String) return Integer is
      List : Token_Lists.Vector;
      Current : Positive := 1;
   begin
      if Doc.Tree.Is_Empty or else XPointer_Fragment (Path) = 0 then
         return -1;
      end if;
      List := Steps_Of (Path);
      for K in 3 .. List.Last_Index loop
         declare
            Item : constant String := To_String (List (K));
            Dot : constant Natural := Ada.Strings.Fixed.Index (Item, ".", Ada.Strings.Backward);
            Has_Offset : constant Boolean := K = List.Last_Index and then Dot > Item'First and then Dot < Item'Last
              and then (for all C of Item (Dot + 1 .. Item'Last) => C in '0' .. '9');
            Step_Text : constant String := (if Has_Offset then Item (Item'First .. Dot - 1) else Item);
            Name : Unbounded_String;
            Index : Natural;
            Seen : Natural := 0;
            Next : Natural := 0;
         begin
            Split_Step (Step_Text, Name, Index);
            if Name = "text()" then
               if K /= List.Last_Index then
                  return -1;
               end if;
               for C of Children (Doc, Current) loop
                  if Doc.Tree (C).Is_Text and then not Blank (Doc, C) then
                     Seen := Seen + 1;
                     if Seen = Index then
                        Next := C;
                        exit;
                     end if;
                  end if;
               end loop;
               if Next = 0 then
                  return -1;
               end if;
               declare
                  Content : constant String := To_String (Doc.Tree (Next).Content);
                  Wanted : constant Natural :=
                    (if Has_Offset and then Item'Last - Dot <= 9 then Natural'Value (Item (Dot + 1 .. Item'Last))
                     else 0);
                  Result : Natural;
               begin
                  if Wanted > Characters (Content) then
                     return -1;
                  end if;
                  Walk (Doc, Next, 0, Character_Bytes (Content, Wanted), False, Result);
                  return Natural'Min (Result, Length (Doc.Visible));
               end;
            end if;
            if K = 3 and then Lower (To_String (Name)) /= "body" then
               return -1;
            end if;
            for C of Children (Doc, Current) loop
               if not Doc.Tree (C).Is_Text and then Lower (Name_Of (Doc, C)) = Lower (To_String (Name)) then
                  Seen := Seen + 1;
                  if Seen = Index then
                     Next := C;
                     exit;
                  end if;
               end if;
            end loop;
            if Next = 0 then
               return -1;
            end if;
            Current := Next;
         end;
      end loop;
      --  An element: where its text starts, past the break before it.
      declare
         Result : Natural := Natural'Min (Doc.Info (Current).First, Length (Doc.Visible));
      begin
         while Result < Length (Doc.Visible) and then Element (Doc.Visible, Result + 1) in ASCII.LF | ' ' loop
            Result := Result + 1;
         end loop;
         return Result;
      end;
   exception
      when Malformed | Constraint_Error => return -1;
   end From_XPointer;
end Books.CFI;
