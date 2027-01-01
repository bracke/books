package body Books.Vertical is
   type Span is record
      First, Last : Natural;
   end record;
   type Span_List is array (Positive range <>) of Span;

   --  Vertical_Orientation U and Tu, in order.
   Standing : constant Span_List :=
     [(16#A7#, 16#A7#), (16#A9#, 16#A9#), (16#AE#, 16#AE#), (16#B1#, 16#B1#), (16#BC#, 16#BE#),
      (16#D7#, 16#D7#), (16#F7#, 16#F7#), (16#2EA#, 16#2EB#), (16#1100#, 16#11FF#), (16#1401#, 16#167F#),
      (16#18B0#, 16#18FF#), (16#2016#, 16#2016#), (16#2020#, 16#2021#), (16#2030#, 16#2031#),
      (16#203B#, 16#203C#), (16#2042#, 16#2042#), (16#2047#, 16#2049#), (16#2051#, 16#2051#),
      (16#20DD#, 16#20E0#), (16#20E2#, 16#20E4#), (16#2100#, 16#2101#), (16#2103#, 16#2109#),
      (16#210F#, 16#210F#), (16#2113#, 16#2114#), (16#2116#, 16#2117#), (16#211E#, 16#2123#),
      (16#2125#, 16#2125#), (16#2127#, 16#2127#), (16#2129#, 16#2129#), (16#212E#, 16#212E#),
      (16#2135#, 16#213F#), (16#2145#, 16#214A#), (16#214C#, 16#214D#), (16#214F#, 16#2189#),
      (16#218C#, 16#218F#), (16#221E#, 16#221E#), (16#2234#, 16#2235#), (16#2300#, 16#2307#),
      (16#230C#, 16#231F#), (16#2324#, 16#232B#), (16#237D#, 16#239A#), (16#23BE#, 16#23CD#),
      (16#23CF#, 16#23CF#), (16#23D1#, 16#23DB#), (16#23E2#, 16#2422#), (16#2424#, 16#24FF#),
      (16#25A0#, 16#2619#), (16#2620#, 16#2767#), (16#2776#, 16#2793#), (16#2B12#, 16#2B2F#),
      (16#2B50#, 16#2B59#), (16#2BB8#, 16#2BFF#), (16#2E80#, 16#A4CF#), (16#A960#, 16#A97F#),
      (16#AC00#, 16#D7FF#), (16#E000#, 16#FAFF#), (16#FE10#, 16#FE1F#), (16#FE30#, 16#FE48#),
      (16#FE50#, 16#FE57#), (16#FE5F#, 16#FE62#), (16#FE67#, 16#FE6F#), (16#FF01#, 16#FF0C#),
      (16#FF0E#, 16#FF1B#), (16#FF1F#, 16#FF60#), (16#FFE0#, 16#FFE7#), (16#16FE0#, 16#18AFF#),
      (16#1B000#, 16#1B2FF#), (16#1D300#, 16#1D37F#), (16#1F000#, 16#1FAFF#), (16#20000#, 16#3FFFD#)];

   --  Those of the ranges above that are Tr: turned where no vertical
   --  glyph stands in.
   Turned : constant Span_List :=
     [(16#3008#, 16#3011#), (16#3014#, 16#301F#), (16#3030#, 16#3030#), (16#30A0#, 16#30A0#),
      (16#30FC#, 16#30FC#), (16#FE59#, 16#FE5E#), (16#FF08#, 16#FF09#), (16#FF3B#, 16#FF3B#),
      (16#FF3D#, 16#FF3D#), (16#FF3F#, 16#FF3F#), (16#FF5B#, 16#FF60#), (16#FFE3#, 16#FFE3#)];

   function Within (C : Natural; List : Span_List) return Boolean is
      Low : Positive := List'First;
      High : Natural := List'Last;
   begin
      while Low <= High loop
         declare
            Mid : constant Positive := (Low + High) / 2;
         begin
            if C < List (Mid).First then
               High := Mid - 1;
            elsif C > List (Mid).Last then
               Low := Mid + 1;
            else
               return True;
            end if;
         end;
      end loop;
      return False;
   end Within;

   function Upright (C : Natural) return Boolean is
     (Within (C, Standing) and then not Within (C, Turned));

   type Pair is record
      From, To : Natural;
   end record;
   type Pair_List is array (Positive range <>) of Pair;
   --  In order of From.
   Forms : constant Pair_List :=
     [(16#2013#, 16#FE32#), (16#2014#, 16#FE31#), (16#2025#, 16#FE30#), (16#2026#, 16#FE19#),
      (16#3001#, 16#FE11#), (16#3002#, 16#FE12#), (16#3008#, 16#FE3F#), (16#3009#, 16#FE40#),
      (16#300A#, 16#FE3D#), (16#300B#, 16#FE3E#), (16#300C#, 16#FE41#), (16#300D#, 16#FE42#),
      (16#300E#, 16#FE43#), (16#300F#, 16#FE44#), (16#3010#, 16#FE3B#), (16#3011#, 16#FE3C#),
      (16#3014#, 16#FE39#), (16#3015#, 16#FE3A#), (16#3016#, 16#FE17#), (16#3017#, 16#FE18#),
      (16#FF01#, 16#FE15#), (16#FF08#, 16#FE35#), (16#FF09#, 16#FE36#), (16#FF0C#, 16#FE10#),
      (16#FF1A#, 16#FE13#), (16#FF1B#, 16#FE14#), (16#FF1F#, 16#FE16#), (16#FF3B#, 16#FE47#),
      (16#FF3D#, 16#FE48#), (16#FF3F#, 16#FE33#), (16#FF5B#, 16#FE37#), (16#FF5D#, 16#FE38#)];

   function Form (C : Natural) return Natural is
   begin
      for P of Forms loop
         if P.From = C then
            return P.To;
         elsif P.From > C then
            return 0;
         end if;
      end loop;
      return 0;
   end Form;
end Books.Vertical;
