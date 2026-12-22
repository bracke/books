with Shaping.Tags;
with Guikit.Bidi;
with Ada.Command_Line;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Ada.Unchecked_Deallocation;
with I18N.Data_Store;
with I18N.Segmentation;
with Shaping.Faces;
with Shaping.Features;
with Shaping.Fonts;
with Shaping.Results;
with Shaping.Scripts;
with Shaping.Shape_Results;
with Shaping.Shaping;
with Shaping.Text;
with Textrender.Fonts;

procedure Probe_Text is
   package IO renames Ada.Streams.Stream_IO;
   package Fonts renames Textrender.Fonts;
   package Runs renames Shaping.Shape_Results;
   use type Fonts.Load_Result, IO.Count, Shaping.Cluster_ID;
   Path : constant String := Ada.Command_Line.Argument (1);
   Font : Fonts.Font;
   File : IO.File_Type;
   type Holder is access Shaping.Byte_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Shaping.Byte_Array, Holder);
   Data : Holder;
   Face : Shaping.Faces.Face;
   Probe_Error : exception;

   procedure Check (Condition : Boolean; Label : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line ("Failed " & Label);
         raise Probe_Error;
      end if;
   end Check;

   function Measure (Text : String) return Natural is
      Bytes : aliased constant Shaping.Byte_Array := [for C of Text => Character'Pos (C)];
      Run : constant Runs.Shape_Result := Shaping.Shaping.Shape
        (Shaping.Fonts.Create (Face), Shaping.Text.From_UTF_8 (Bytes'Unchecked_Access),
         (Script => Shaping.Scripts.Latin_Script, others => <>), Shaping.Features.Empty);
      Width : Natural := 0;
      Glyph : Natural;
   begin
      Check (Runs.Is_Success (Run) and then Runs.Glyph_Count (Run) = Text'Length, "Latin shaping");
      for I in 1 .. Text'Length loop
         Check (Fonts.Glyph_Index_Of (Font, Character'Pos (Text (I)), Glyph), "missing glyph");
         Check (Natural (Runs.Glyph_At (Run, I).ID) = Glyph, "inconsistent font mapping");
         Check (Runs.Glyph_At (Run, I).Cluster = Shaping.Cluster_ID (I - 1), "cluster");
         Width := Width + Fonts.Advance_Width (Font, Glyph);
      end loop;
      Ada.Text_IO.Put_Line (Text & Width'Image);
      return Width;
   end Measure;

   procedure Check_Bidi is
      use Guikit.Bidi;
      Levels : Level_Array (1 .. 4);
      Paragraph : Natural;
      Arabic : constant String := Character'Val (216) & Character'Val (168);
      function Available (C : Natural) return Boolean is (Fonts.Has_Glyph (Font, C));
      Joined : constant Line := Lay_Out (Arabic & Arabic, Available'Access);
   begin
      Resolve_Levels ([65, 16#05D0#, 16#05D1#, 66], Auto, Levels, Paragraph);
      Check (Paragraph = 0 and then Visual_Order (Levels) = [1, 3, 2, 4], "Hebrew levels");
      Check (Joined.Right_To_Left
             and then Joined.Glyphs.Element (Joined.Clusters.Element (1).Glyph_First) = 16#FE90#
             and then Joined.Glyphs.Element (Joined.Clusters.Element (2).Glyph_First) = 16#FE91#, "Arabic joining");
      Check (Joined.Clusters.Element (1).First = 2 and then Joined.Clusters.Element (2).First = 0, "Arabic clusters");
   end Check_Bidi;

   procedure Check_Ligature is
      Settings : Shaping.Features.Feature_Set;
      Status : constant Shaping.Results.Status := Shaping.Features.Include
        (Shaping.Features.Empty, Shaping.Tags.Feature_Tag (Shaping.Tags.Make ('l', 'i', 'g', 'a')), 1, Settings);
      Text : aliased constant Shaping.Byte_Array := [102, 105];
      Run : constant Runs.Shape_Result := Shaping.Shaping.Shape
        (Shaping.Fonts.Create (Face), Shaping.Text.From_UTF_8 (Text'Unchecked_Access),
         (Script => Shaping.Scripts.Latin_Script, others => <>), Settings);
      Glyph : Natural;
   begin
      Check (Shaping.Results.Is_Success (Status), "liga activation");
      Ada.Text_IO.Put_Line ("fi glyphs" & Runs.Glyph_Count (Run)'Image);
      Check (Fonts.Glyph_Index_Of (Font, 16#FB01#, Glyph) and then Runs.Is_Success (Run)
             and then Runs.Glyph_Count (Run) = 1 and then Natural (Runs.Glyph_At (Run, 1).ID) = Glyph,
             "fi ligature");
      declare
         Pair : aliased constant Shaping.Byte_Array := [102, 105, 102, 105];
         Partial : Shaping.Features.Feature_Set;
         Set_Range : constant Shaping.Results.Status := Shaping.Features.Include_Range
           (Shaping.Features.Empty, Shaping.Tags.Feature_Tag (Shaping.Tags.Make ('l', 'i', 'g', 'a')),
            1, 2, 3, Partial);
         Result : constant Runs.Shape_Result := Shaping.Shaping.Shape
           (Shaping.Fonts.Create (Face), Shaping.Text.From_UTF_8 (Pair'Unchecked_Access),
            (Script => Shaping.Scripts.Latin_Script, others => <>), Partial);
      begin
         Check (Shaping.Results.Is_Success (Set_Range) and then Runs.Is_Success (Result)
                and then Runs.Glyph_Count (Result) = 3 and then Runs.Glyph_At (Result, 2).Cluster = 1
                and then Runs.Glyph_At (Result, 3).Cluster = 2 and then Natural (Runs.Glyph_At (Result, 3).ID) = Glyph,
                "ranged liga and source clusters");
      end;
   end Check_Ligature;
begin
   I18N.Data_Store.Configure_Data_Dir (Ada.Command_Line.Argument (2));
   Check (I18N.Segmentation.Available, "missing segmentation data");
   Check (I18N.Segmentation.Count ("a" & Character'Val (204) & Character'Val (129),
                                  I18N.Segmentation.Grapheme) = 1, "combining mark");
   Check (I18N.Segmentation.Count ("a b", I18N.Segmentation.Line) = 2, "line breaks");
   IO.Open (File, IO.In_File, Path);
   Check (IO.Size (File) in 1 .. 16 * 1024 * 1024, "font budget");
   Data := new Shaping.Byte_Array (1 .. Natural (IO.Size (File)));
   Shaping.Byte_Array'Read (IO.Stream (File), Data.all);
   IO.Close (File);
   Check (Shaping.Results.Is_Success (Shaping.Faces.From_Owned_Bytes (Data.all'Unchecked_Access, Face)), "face");
   Free (Data);
   Check (Fonts.Load (Font, Path) = Fonts.Loaded, "font");
   Check (Fonts.Ascent (Font) > 0 and then Fonts.Descent (Font) < 0, "metrics");
   Check (Measure ("iiii") < Measure ("WWWW"), "proportional advances");
   Check_Bidi;
   Check_Ligature;
   Fonts.Reset (Font);
exception
   when Probe_Error =>
      Free (Data);
      Fonts.Reset (Font);
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
end Probe_Text;
