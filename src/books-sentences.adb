package body Books.Sentences is
   --  Abbreviations a full stop ends without ending the sentence, in
   --  lower case, their own last full stop left out.
   type Word is access constant String;
   Known : constant array (Positive range <>) of Word :=
     [new String'("mr"), new String'("mrs"), new String'("ms"), new String'("dr"), new String'("prof"),
      new String'("st"), new String'("jr"), new String'("sr"), new String'("vs"), new String'("cf"),
      new String'("e.g"), new String'("i.e"), new String'("no"), new String'("nos"), new String'("fig"),
      new String'("vol"), new String'("pp"), new String'("ch"), new String'("approx"), new String'("ca"),
      new String'("nr"), new String'("bzw"), new String'("vgl"), new String'("z.b"), new String'("d.h"),
      new String'("u.a"), new String'("evtl"), new String'("ggf"), new String'("hr"), new String'("str"),
      new String'("mme"), new String'("mlle"), new String'("sra"), new String'("sto"), new String'("p.ex")];
   function Next (Text : String; From : Natural; First, Limit : out Natural) return Boolean is
      --  Byte offset N of Text, as a character.
      function At_Offset (N : Natural) return Character is (Text (Text'First + N));
      Size : constant Natural := Text'Length;
      --  The length of the whitespace at offset N: a space, tab or line
      --  break, or the no-break space; 0 for none.
      function Space (N : Natural) return Natural is
        (if N >= Size then 0
         elsif At_Offset (N) in ' ' | ASCII.HT | ASCII.CR | ASCII.LF then 1
         elsif N + 1 < Size and then At_Offset (N) = Character'Val (16#C2#)
           and then At_Offset (N + 1) = Character'Val (16#A0#) then 2
         else 0);
      --  The length of the sentence end at offset N: . ! ? or the ellipsis.
      function Stop (N : Natural) return Natural is
        (if At_Offset (N) in '.' | '!' | '?' then 1
         elsif N + 2 < Size and then At_Offset (N) = Character'Val (16#E2#)
           and then At_Offset (N + 1) = Character'Val (16#80#) and then At_Offset (N + 2) = Character'Val (16#A6#)
         then 3
         else 0);
      --  The length of a closing mark at offset N: ) ] " ' or the closing
      --  quotation marks and guillemets.
      function Closing (N : Natural) return Natural is
        (if At_Offset (N) in ')' | ']' | '"' | ''' then 1
         elsif N + 1 < Size and then At_Offset (N) = Character'Val (16#C2#)
           and then At_Offset (N + 1) in Character'Val (16#BB#) | Character'Val (16#AB#) then 2
         elsif N + 2 < Size and then At_Offset (N) = Character'Val (16#E2#)
           and then At_Offset (N + 1) = Character'Val (16#80#)
           and then At_Offset (N + 2) in Character'Val (16#99#) | Character'Val (16#9D#) | Character'Val (16#BA#)
         then 3
         else 0);
      --  Whether the full stop at Dot ends an abbreviation, not a sentence:
      --  the word it ends is one letter (an initial, as in "J. R. R.") or a
      --  known abbreviation, or what follows begins in lower case.
      function Abbreviation (Dot, After : Natural) return Boolean is
         Start : Natural := Dot;
         Next : Natural := After;
      begin
         while Start > First and then Space (Start - 1) = 0 loop
            Start := Start - 1;
         end loop;
         while Next < Size and then Space (Next) > 0 loop
            Next := Next + Space (Next);
         end loop;
         if Next < Size and then At_Offset (Next) in 'a' .. 'z' then
            return True;
         end if;
         declare
            Lower : String := Text (Text'First + Start .. Text'First + Dot - 1);
         begin
            for C of Lower loop
               if C in 'A' .. 'Z' then
                  C := Character'Val (Character'Pos (C) + 32);
               end if;
            end loop;
            return (Lower'Length = 1 and then Lower (Lower'First) in 'a' .. 'z')
              or else (for some K of Known => K.all = Lower);
         end;
      end Abbreviation;
      N : Natural := From;
      Last_Space : Natural := 0;
   begin
      First := 0;
      Limit := 0;
      while N < Size and then Space (N) > 0 loop
         N := N + Space (N);
      end loop;
      if N >= Size then
         return False;
      end if;
      First := N;
      while N < Size loop
         if At_Offset (N) = ASCII.LF then
            Limit := N;
            exit;
         elsif N - First >= Max_Length then
            Limit := (if Last_Space > First then Last_Space else N);
            --  Never inside a character.
            while Limit > First + 1 and then Character'Pos (At_Offset (Limit)) in 16#80# .. 16#BF# loop
               Limit := Limit - 1;
            end loop;
            exit;
         elsif Stop (N) > 0 then
            declare
               After : Natural := N + Stop (N);
            begin
               while After < Size and then (Stop (After) > 0 or else Closing (After) > 0) loop
                  After := After + Natural'Max (Stop (After), Closing (After));
               end loop;
               if (After >= Size or else Space (After) > 0)
                 and then not (After = N + 1 and then At_Offset (N) = '.' and then Abbreviation (N, After))
               then
                  Limit := After;
                  exit;
               end if;
               N := After;
            end;
         else
            if Space (N) > 0 then
               Last_Space := N;
            end if;
            N := N + 1;
         end if;
      end loop;
      if Limit = 0 then
         Limit := Size;
      end if;
      --  Whitespace before a line break is no part of the sentence.
      while Limit > First and then Space (Limit - 1) > 0 loop
         Limit := Limit - 1;
      end loop;
      return Limit > First;
   end Next;
end Books.Sentences;
