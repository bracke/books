with Ada.Directories;
with Guikit.Utf8;
with Hostkit.Host;
with Textrender.Fonts;
package body Books.Last_Resort is
   use type Hostkit.Host.Kind;

   Asked : Boolean := False with Atomic;

   function Find return String is
      function Candidate (I : Positive) return String is
        (case I is
            when 1 => "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc",
            when 2 => "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc",
            when 3 => "/usr/share/fonts/google-noto-cjk/NotoSansCJK-Regular.ttc",
            when others => "/usr/share/fonts/opentype/noto-cjk/NotoSansCJK-Regular.ttc");
   begin
      if Hostkit.Host.Current = Hostkit.Host.Linux then
         for I in 1 .. 4 loop
            if Ada.Directories.Exists (Candidate (I)) then
               --  Face 1 of the collection is the Korean one.
               return Candidate (I) & "#1";
            end if;
         end loop;
      end if;
      return "";
   end Find;

   Found : constant String := Find;

   function Path return String is (Found);

   function Is_Old_Hangul (C : Natural) return Boolean is
     (C in 16#1100# .. 16#11FF# | 16#A960# .. 16#A97F# | 16#D7B0# .. 16#D7FF#
      and then C not in 16#1100# .. 16#1112# | 16#115F# .. 16#1175# | 16#11A8# .. 16#11C2#);

   function Has_Old_Hangul (Text : String) return Boolean is
      Pos : Integer := Text'First;
      C : Natural;
   begin
      while Pos <= Text'Last loop
         --  Each such jamo's first byte is E1, EA or ED.
         if Character'Pos (Text (Pos)) in 16#E1# | 16#EA# | 16#ED# then
            Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
            if Is_Old_Hangul (C) then
               return True;
            end if;
         else
            Pos := Pos + 1;
         end if;
      end loop;
      return False;
   end Has_Old_Hangul;

   procedure Want is
   begin
      Asked := True;
   end Want;

   function Wanted return Boolean is (Asked);

   function Index (Font : Textrender.Renderer) return Natural is
      Face : constant String := Path;
      I : Natural := 1;
   begin
      if Face /= "" then
         while Font.Font_Path (I) /= "" loop
            if Font.Font_Path (I) = Face then
               return I;
            end if;
            I := I + 1;
         end loop;
      end if;
      return 0;
   end Index;

   procedure Sync (Font : in out Textrender.Renderer) is
      Face : constant String := Path;
   begin
      if Asked and then Face /= "" and then Index (Font) = 0
        and then Textrender.Fonts.Face_Count (Textrender.Fonts.Face_File (Face)) > 1
      then
         declare
            --  Where it cannot load, Old Hangul is drawn from the chain.
            Unused : constant Textrender.Status_Code := Font.Add_Fallback_Font (Face);
         begin
            null;
         end;
      end if;
   end Sync;
end Books.Last_Resort;
