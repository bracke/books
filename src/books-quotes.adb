with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package body Books.Quotes is

   function Code (Value : Natural) return String is
     (if Value < 16#800# then
        Character'Val (16#C0# + Value / 64) & Character'Val (16#80# + Value mod 64)
      else
        Character'Val (16#E0# + Value / 4096) & Character'Val (16#80# + Value / 64 mod 64)
        & Character'Val (16#80# + Value mod 64));

   Low_Double : constant String := Code (16#201E#);    --  „
   Left_Double : constant String := Code (16#201C#);   --  “
   Right_Double : constant String := Code (16#201D#);  --  ”
   Left_Angle : constant String := Code (16#00AB#);    --  «
   Right_Angle : constant String := Code (16#00BB#);   --  »
   No_Break : constant String := Code (16#00A0#);
   Corner_Open : constant String := Code (16#300C#);   --  「
   Corner_Close : constant String := Code (16#300D#);  --  」
   Dash : constant String := Code (16#2014#);          --  —

   function Primary (Language : String) return String is
      Dash_At : constant Natural := Ada.Strings.Fixed.Index (Language, "-");
      Result : String := Language (Language'First .. (if Dash_At = 0 then Language'Last else Dash_At - 1));
   begin
      for C of Result loop
         if C in 'A' .. 'Z' then
            C := Character'Val (Character'Pos (C) + 32);
         end if;
      end loop;
      return Result;
   end Primary;

   type Style is (English, German, Polish, Danish, Swedish, Angled, French, Corners);

   function Style_Of (Language : String) return Style is
      P : constant String := Primary (Language);
   begin
      if P in "de" | "cs" | "sk" | "bg" | "lt" | "yi" | "is" then
         return German;
      elsif P in "pl" | "hu" | "ro" | "hr" then
         return Polish;
      elsif P = "da" then
         return Danish;
      elsif P in "sv" | "fi" then
         return Swedish;
      elsif P = "fr" then
         return French;
      elsif P in "nb" | "nn" | "no" | "es" | "it" | "pt" | "ru" | "uk" | "be" | "ar" | "fa" | "el" | "ca" | "eu"
        | "hy" | "ps"
      then
         return Angled;
      elsif P = "ja" or else Language = "zh-TW" or else Language = "zh-Hant" then
         return Corners;
      end if;
      return English;
   end Style_Of;

   function Opening (Language : String) return String is
     (case Style_Of (Language) is
         when English => Left_Double,
         when German | Polish => Low_Double,
         when Danish => Right_Angle,
         when Swedish => Right_Double,
         when Angled => Left_Angle,
         when French => Left_Angle & No_Break,
         when Corners => Corner_Open);

   function Closing (Language : String) return String is
     (case Style_Of (Language) is
         when English | Polish | Swedish => Right_Double,
         when German => Left_Double,
         when Danish => Left_Angle,
         when Angled => Right_Angle,
         when French => No_Break & Right_Angle,
         when Corners => Corner_Close);

   function Trimmed (Value : String) return String is
      First : Positive := Value'First;
      Last : Natural := Value'Last;
      function Space (C : Character) return Boolean is (C in ' ' | ASCII.LF | ASCII.CR | ASCII.HT);
   begin
      while First <= Last and then Space (Value (First)) loop
         First := First + 1;
      end loop;
      while Last >= First and then Space (Value (Last)) loop
         Last := Last - 1;
      end loop;
      return Value (First .. Last);
   end Trimmed;

   function Attribution (Author, Title : String) return String is
     (if Author = "" and then Title = "" then ""
      elsif Author = "" then Dash & " " & Title
      elsif Title = "" then Dash & " " & Author
      else Dash & " " & Author & ", " & Title);

   function Plain (Passage, Author, Title, Language : String) return String is
      Said : constant String := Attribution (Trimmed (Author), Trimmed (Title));
   begin
      return Opening (Language) & Trimmed (Passage) & Closing (Language) & (if Said = "" then "" else ASCII.LF & Said);
   end Plain;

   function Escaped (Value : String) return String is
      Result : Unbounded_String;
   begin
      for C of Value loop
         case C is
            when '&' => Append (Result, "&amp;");
            when '<' => Append (Result, "&lt;");
            when '>' => Append (Result, "&gt;");
            when '"' => Append (Result, "&quot;");
            when ASCII.CR => null;
            when others => Append (Result, C);
         end case;
      end loop;
      return To_String (Result);
   end Escaped;

   function HTML (Passage, Author, Title, Language : String) return String is
      Text : constant String := Trimmed (Passage);
      Who : constant String := Trimmed (Author);
      What : constant String := Trimmed (Title);
      Result : Unbounded_String := To_Unbounded_String
        ("<blockquote" & (if Language = "" then "" else " lang=""" & Escaped (Language) & """") & ">");
      Start : Positive := Text'First;
   begin
      for I in Text'First .. Text'Last + 1 loop
         if I > Text'Last or else Text (I) = ASCII.LF then
            declare
               Line : constant String := Trimmed (Text (Start .. I - 1));
            begin
               if Line /= "" then
                  Append (Result, "<p>" & Escaped (Line) & "</p>");
               end if;
            end;
            Start := I + 1;
         end if;
      end loop;
      Append (Result, "</blockquote>");
      if Who /= "" or else What /= "" then
         Append (Result, "<p>" & Dash & " " & Escaped (Who) & (if Who /= "" and then What /= "" then ", " else "")
                 & (if What = "" then "" else "<cite>" & Escaped (What) & "</cite>") & "</p>");
      end if;
      return To_String (Result);
   end HTML;

end Books.Quotes;
