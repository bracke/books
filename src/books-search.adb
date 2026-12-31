with Ada.Characters.Handling;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Guikit.Utf8;
with I18N.Casing;
with I18N.Normalization;
with I18N.Segmentation;
with Ada.Wide_Wide_Characters.Handling;
with Regexp;

package body Books.Search is
   package Norm renames I18N.Normalization;
   package Seg renames I18N.Segmentation;
   Limit_Error, Cancel : exception;
   function Key (Text : String; Settings : Options) return String is
      Upper : constant String := (if Settings.Match_Case then Text else I18N.Casing.To_Upper (Text));
   begin
      if Settings.Match_Accents then
         return Norm.Normalize (Upper, Norm.NFC);
      end if;
      declare
         Data : constant String := Norm.Normalize (Upper, Norm.NFD);
         Value : Unbounded_String;
         I : Integer := Data'First;
         C : Natural;
      begin
         while I <= Data'Last loop
            Guikit.Utf8.Decode_Next_Codepoint (Data, I, C);
            if Norm.Combining_Class (C) = 0 then
               Append (Value, Guikit.Utf8.Encode (C));
            end if;
         end loop;
         return To_String (Value);
      end;
   end Key;

   --  Whether the character before byte offset At of Content (0-based), or
   --  the one from it on (After), is a letter or a digit: a word goes on
   --  across it. Content's edges and its NUL bytes part words.
   function Word_Goes_On (Content : String; At_Offset : Natural; After : Boolean) return Boolean is
      I : Integer := Content'First + At_Offset;
      C : Natural;
   begin
      if not After then
         if I <= Content'First then
            return False;
         end if;
         I := I - 1;
         while I > Content'First and then Character'Pos (Content (I)) in 128 .. 191 loop
            I := I - 1;
         end loop;
      end if;
      if I > Content'Last or else Content (I) = ASCII.NUL then
         return False;
      end if;
      Guikit.Utf8.Decode_Next_Codepoint (Content, I, C);
      return C <= 16#10FFFF#
        and then Ada.Wide_Wide_Characters.Handling.Is_Alphanumeric (Wide_Wide_Character'Val (C));
   end Word_Goes_On;

   function Whole (Content : String; Value : Span) return Boolean is
     (not Word_Goes_On (Content, Value.First, After => False)
      and then not Word_Goes_On (Content, Value.Limit, After => True));

   procedure Scan
     (Content, Query : String; Cursor : Natural; Backwards : Boolean;
      Stop : Jobs.Cancellation; Result, Wrapped : out Span; Status : out Errors.Code;
      Settings : Options := (others => <>);
      On_Match : access procedure (Value : Span) := null)
   is
      use Books.Errors;
      procedure Locate (Pattern : String) is
         --  Prefix lengths and a ring mapping normalized bytes to source clusters.
         N : constant Positive := Pattern'Length;
         Prefix : array (1 .. N) of Natural := [others => 0];
         Origins : array (0 .. N - 1) of Natural;
         Count, Matched : Natural := 0;
         Start : Integer := Content'First;

         procedure Feed (C : Character; A, B : Natural) is
            Value : Span;
         begin
            Origins (Count mod N) := A;
            Count := Count + 1;
            while Matched > 0 and then Pattern (Matched + 1) /= C loop
               Matched := Prefix (Matched);
            end loop;
            if Pattern (Matched + 1) = C then
               Matched := Matched + 1;
            end if;
            if Matched = N and then Settings.Whole_Word
              and then not Whole (Content, (Origins (Count mod N), B))
            then
               Matched := Prefix (N);
            elsif Matched = N then
               Value := (Origins (Count mod N), B);
               if On_Match /= null then
                  On_Match (Value);
               end if;
               if (if Backwards then Value.Limit <= Cursor else Value.First >= Cursor) then
                  if Backwards or else Result.Limit = 0 then
                     Result := Value;
                  end if;
               elsif Backwards or else Wrapped.Limit = 0 then
                  Wrapped := Value;
               end if;
               Matched := Prefix (N);
            end if;
         end Feed;

         procedure Paragraph (Last : Integer) is
            Boundaries : constant Seg.Offset_Array := Seg.Boundaries (Content (Start .. Last), Seg.Grapheme);
         begin
            for J in 1 .. Boundaries'Last - 1 loop
               declare
                  A : constant Integer := Start + Boundaries (J) - 1;
                  B : constant Integer := Start + Boundaries (J + 1) - 1;
                  From : constant Natural := A - Content'First;
                  To : constant Natural := B - Content'First;
               begin
                  if Stop.Requested then
                     raise Cancel;
                  elsif B - A > 4096 then
                     raise Limit_Error;
                  elsif B = A + 1 and then Content (A) = ASCII.NUL then
                     null;  --  Not the book's text (Documents.Searchable): passed over.
                  elsif B = A + 1 and then Character'Pos (Content (A)) < 128 then
                     Feed ((if Settings.Match_Case then Content (A)
                            else Ada.Characters.Handling.To_Upper (Content (A))), From, To);
                  else
                     for C of Key (Content (A .. B - 1), Settings) loop
                        Feed (C, From, To);
                     end loop;
                  end if;
               end;
            end loop;
         end Paragraph;
      begin
         for I in 2 .. N loop
            while Matched > 0 and then Pattern (Matched + 1) /= Pattern (I) loop
               Matched := Prefix (Matched);
            end loop;
            if Pattern (Matched + 1) = Pattern (I) then
               Matched := Matched + 1;
            end if;
            Prefix (I) := Matched;
         end loop;
         Matched := 0;
         for I in Content'Range loop
            if I - Start > 32_768 then
               raise Limit_Error;
            elsif Content (I) = ASCII.LF or else I = Content'Last then
               Paragraph (I);
               Start := I + 1;
            end if;
         end loop;
      end Locate;

      procedure Take (Value : Span) is
      begin
         if On_Match /= null then
            On_Match (Value);
         end if;
         if (if Backwards then Value.Limit <= Cursor else Value.First >= Cursor) then
            if Backwards or else Result.Limit = 0 then
               Result := Value;
            end if;
         elsif Backwards or else Wrapped.Limit = 0 then
            Wrapped := Value;
         end if;
      end Take;

      --  The query as a regular expression. A match may span line breaks
      --  (\s or [^x] take them; a dot does not, and ^ and $ match at
      --  every line's start and end), never the NUL bytes standing for text
      --  Books adds itself. It is matched over windows of whole lines, each
      --  begun an eighth of a window past the last: a line may be a quarter
      --  of a window long (32 KiB), and a match up to three eighths (48 KiB)
      --  is found whole wherever it begins.
      procedure Match_Pattern is
         Compiled : constant Regexp.Compile_Result :=
           Regexp.Compile (Query, Character_Mode => Regexp.UTF_8_Mode);
         use type Regexp.Compile_Status, Regexp.Match_Status;
         Settings_Of : constant Regexp.Match_Options :=
           (Case_Sensitive => Settings.Match_Case, Whole_Word => Settings.Whole_Word,
            Multiline_Anchors => True, Character_Mode => Regexp.UTF_8_Mode, Max_Steps => 8_000_000,
            others => <>);
         Window : constant := 131_072;
         Step : constant := Window / 8;
         Longest_Line : constant := Window / 4;
         --  Where the next match may begin.
         P : Integer := Content'First;
         --  Where the line holding Index begins: past the line break or the
         --  NUL before it.
         function Line_Start (Index : Integer) return Integer is
            I : Integer := Index;
         begin
            while I > Content'First and then Content (I - 1) not in ASCII.LF | ASCII.NUL loop
               I := I - 1;
               if Index - I > Longest_Line then
                  raise Limit_Error;
               end if;
            end loop;
            return I;
         end Line_Start;
      begin
         if Compiled.Status /= Regexp.Compile_Ok then
            Status := Invalid_Pattern;
            return;
         end if;
         while P <= Content'Last loop
            if Stop.Requested then
               raise Cancel;
            end if;
            if Content (P) = ASCII.NUL then
               P := P + 1;
            else
               declare
                  First : constant Integer := Line_Start (P);
                  Last : Integer := First;
                  Region_End : Boolean;
                  Since_Break : Natural := 0;
               begin
                  --  The window: to the next NUL or the text's end, at most a
                  --  window long, and then back to a line's end; no line in
                  --  it longer than a quarter of a window.
                  while Last < Content'Last and then Content (Last + 1) /= ASCII.NUL
                    and then Last + 1 - First < Window
                  loop
                     Last := Last + 1;
                     Since_Break := (if Content (Last) = ASCII.LF then 0 else Since_Break + 1);
                     if Since_Break > Longest_Line then
                        raise Limit_Error;
                     end if;
                  end loop;
                  Region_End := Last = Content'Last or else Content (Last + 1) = ASCII.NUL;
                  if not Region_End then
                     while Last >= P and then Content (Last) /= ASCII.LF loop
                        Last := Last - 1;
                     end loop;
                     if Last <= P then
                        raise Limit_Error;
                     end if;
                     Last := Last - 1;
                  end if;
                  declare
                     Text : constant String (1 .. Last - First + 1) := Content (First .. Last);
                     Found : constant Regexp.Match_Result :=
                       Regexp.Find_From (Compiled.Expression, Text, P - First + 1, Settings_Of);
                     At_First : constant Integer := First + Found.First - 1;
                     At_Last : constant Integer := First + Found.Last - 1;
                  begin
                     if Found.Status = Regexp.Match_Limit_Exceeded then
                        raise Limit_Error;
                     elsif Found.Status /= Regexp.Match_Ok then
                        if Region_End then
                           P := Last + 1;
                        else
                           --  No match begins before the next window, a
                           --  line start a quarter of a window on.
                           P := Integer'Max (P + 1, First + Step);
                           while P <= Last and then Content (P - 1) /= ASCII.LF loop
                              P := P + 1;
                           end loop;
                           if P > Last then
                              P := Last + 2;
                           end if;
                        end if;
                     elsif not Region_End and then At_Last > Last - Step and then Line_Start (At_First) > First
                     then
                        --  It may go on past the window: taken again from its
                        --  own line, with the window's room after it.
                        P := At_First;
                     else
                        if At_Last >= At_First then
                           Take ((At_First - Content'First, At_Last - Content'First + 1));
                           P := At_Last + 1;
                        else
                           P := At_First + 1;
                        end if;
                     end if;
                  end;
               end;
            end if;
         end loop;
      end Match_Pattern;
   begin
      Result := (others => <>);
      Wrapped := (others => <>);
      Status := OK;
      if Query = "" then
         return;
      elsif Query'Length > 4096 then
         raise Limit_Error;
      elsif Settings.Regular then
         Match_Pattern;
         return;
      elsif not Norm.Available or else not Seg.Available or else not I18N.Casing.Available then
         Status := Missing;
         return;
      end if;
      declare
         Pattern : constant String := Key (Query, Settings);
      begin
         if Pattern'Length > 0 then
            Locate (Pattern);
         end if;
      end;
   exception
      when Cancel => Status := Stopped;
      when Limit_Error | Storage_Error => Status := Too_Large;
   end Scan;
end Books.Search;
