with Guikit.Utf8;

package body Books.Pace is
   function Words (Text : String) return Natural is
      Count : Natural := 0;
      In_Word : Boolean := False;
      I : Integer := Text'First;
      Code : Natural;
      function Unspaced (C : Natural) return Boolean is
        (C in 16#2E80# .. 16#9FFF# | 16#F900# .. 16#FAFF# | 16#20000# .. 16#3FFFF#
           | 16#0E00# .. 16#0EFF# | 16#1000# .. 16#109F# | 16#1780# .. 16#17FF# | 16#0F00# .. 16#0FFF#);
   begin
      while I <= Text'Last loop
         Guikit.Utf8.Decode_Next_Codepoint (Text, I, Code);
         if Code in 16#20# | 16#09# | 16#0A# | 16#0D# | 16#A0# | 16#3000# | 16#2000# .. 16#200B# | 16#FFFC# then
            In_Word := False;
         elsif Unspaced (Code) then
            Count := Count + 1;
            In_Word := False;
         elsif not In_Word then
            Count := Count + 1;
            In_Word := True;
         end if;
      end loop;
      return Count;
   end Words;

   function Learn (Current : Speed; Count : Natural; Seconds : Duration) return Speed is
   begin
      if Count < 20 or else Seconds < 2.0 or else Seconds > 600.0 then
         return Current;
      end if;
      declare
         Sample : constant Float := Float (Count) * 60.0 / Float (Seconds);
      begin
         if Sample < Float (Speed'First) or else Sample > Float (Speed'Last) then
            return Current;
         end if;
         return Speed (Float'Rounding ((3.0 * Float (Current) + Sample) / 4.0));
      end;
   end Learn;
end Books.Pace;
