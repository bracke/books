with Ada.Characters.Handling;
with Ada.Containers;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Ordered_Sets;
with Books.Files;
with Hostkit.Resources;
with Books.Complex_Scripts;
with Shaping.Buffers;
with Shaping.Faces;
with Shaping.Features;
with Shaping.Fonts;
with Shaping.Indic;
with Shaping.Positioning;
with Shaping.Results;
with Shaping.Scripts;
with Shaping.Shape_Results;
with Shaping.Shaping;
with Shaping.Tags;
with Shaping.Text;
with Textrender.Fonts;
with Books.Limits;
with Books.Last_Resort;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Guikit.Bidi;
with Guikit.Utf8;
with I18N.Segmentation;
with Books.Styles;
with Books.Media;
with Books.Embedded;
with Books.Hyphenation;
with Books.Math;
with Books.Vertical;
with Ada.Wide_Wide_Characters.Handling;

package body Books.Layout is
   use Books.Errors, Books.Styles;
   use type Textrender.Status_Code;
   use type Documents.Role;
   use type Limits.Size;
   use type Shaping.Scripts.Script_ID, Shaping.Glyph_ID;
   package Seg renames I18N.Segmentation;
   type Cluster is record
      First, Limit, Node : Natural;
      Advance : Float;
      Allowed : Boolean;
      Glyph_Index : Natural;
      Tail : Natural := 0;  --  The last codepoint that takes space: the left of a kerned pair.
      --  An Indic syllable shaped into Shaped_Count glyphs of font Font_Index
      --  of the chain, from Shaped_First in the paragraph's shaped glyphs.
      Shaped_First, Shaped_Count, Font_Index : Natural := 0;
      --  A line may end after it with a hyphen: a soft hyphen, or a place the
      --  language's patterns allow one in a word.
      Hyphen : Boolean := False;
      --  A formula set as one piece (Books.Math): its math element.
      Formula : Natural := 0;
   end record;
   package Clusters is new Ada.Containers.Vectors (Positive, Cluster);
   --  A shaped glyph as the font's GPOS places it, in layout units: drawn at
   --  the pen plus (DX, DY), y up, then the pen moves by Advance. A cluster's
   --  glyphs are stored in drawing order, left to right.
   type Shaped_Glyph is record
      ID : Natural := 0;
      Advance, DX, DY : Float := 0.0;
   end record;
   package Glyph_Lists is new Ada.Containers.Vectors (Positive, Shaped_Glyph);
   --  A word's characters as hyphenation reads them, and the cluster each is in.
   package Letter_Lists is new Ada.Containers.Vectors (Positive, Wide_Wide_Character);
   package Owner_Lists is new Ada.Containers.Vectors (Positive, Positive);
   package Owner_Sorting is new Owner_Lists.Generic_Sorting;
   Overflow, Missing_Font, Cancel : exception;
   Soft_Hyphen : constant := 16#AD#;

   --  The face borrows immutable bytes for the lifetime of the program. Copies
   --  used by worker tasks therefore never duplicate the entire font per run.
   function Font_Bytes return Shaping.Byte_Array is
      Data : Unbounded_String;
   begin
      Data := Files.Read (Hostkit.Resources.Beside_Executable ("share/fonts/DejaVuSans.ttf"), 2 * Limits.MiB);
      return Bytes : Shaping.Byte_Array (1 .. Length (Data)) do
         for I in Bytes'Range loop
            Bytes (I) := Character'Pos (Element (Data, I));
         end loop;
      end return;
   exception
      when Files.File_Error => return [];
   end Font_Bytes;

   Bytes : aliased constant Shaping.Byte_Array := Font_Bytes;
   Default_Face : Shaping.Faces.Face;
   Settings : Shaping.Features.Feature_Set;
   Can_Shape : constant Boolean := Bytes'Length > 0 and then Shaping.Results.Is_Success
     (Shaping.Faces.From_Borrowed_Bytes (Bytes'Access, Default_Face)) and then Shaping.Results.Is_Success
     (Shaping.Features.Include (Shaping.Features.Empty,
       Shaping.Tags.Feature_Tag (Shaping.Tags.Make ('l', 'i', 'g', 'a')), 1, Settings));
   --  The fonts' vertical forms (vert and vrt2), for characters that stand
   --  upright in vertical text: punctuation, brackets and small kana placed
   --  in the em as the font draws them for vertical text.
   Vert_Only, Vert_Settings : Shaping.Features.Feature_Set;
   Can_Vert : constant Boolean := Shaping.Results.Is_Success
     (Shaping.Features.Include (Shaping.Features.Empty,
       Shaping.Tags.Feature_Tag (Shaping.Tags.Make ('v', 'e', 'r', 't')), 1, Vert_Only))
     and then Shaping.Results.Is_Success
       (Shaping.Features.Include (Vert_Only,
         Shaping.Tags.Feature_Tag (Shaping.Tags.Make ('v', 'r', 't', '2')), 1, Vert_Settings));

   --  Shaping asks its font service for every component of each candidate.
   --  The bundled face never changes, so resolve the letters it shapes once:
   --  Latin with its supplements and extensions, Greek and Cyrillic.
   Last_Letter : constant := 16#52F#;
   type Alphabet is array (0 .. Last_Letter) of Shaping.Glyph_ID;
   type Latin_Service is new Shaping.Fonts.Font_Service with record
      IDs : Alphabet := [others => 0];
   end record;

   --  The script a letter the bundled face shapes belongs to.
   function Script_Of (C : Natural) return Shaping.Scripts.Script_ID is
     (case C is
         when 16#41# .. 16#5A# | 16#61# .. 16#7A# | 16#C0# .. 16#D6# | 16#D8# .. 16#F6# | 16#F8# .. 16#24F# =>
            Shaping.Scripts.Latin_Script,
         when 16#370# .. 16#3FF# => Shaping.Scripts.Greek_Script,
         when 16#400# .. Last_Letter => Shaping.Scripts.Cyrillic_Script,
         when others => Shaping.Scripts.Unknown_Script);

   overriding function Nominal_Glyph
     (Service : Latin_Service; Value : Shaping.Code_Point; Glyph : out Shaping.Glyph_ID)
      return Shaping.Fonts.Mapping_Status
   is
   begin
      Glyph := 0;
      if Natural (Value) <= Last_Letter then
         Glyph := Service.IDs (Natural (Value));
      end if;
      return (if Glyph = 0 then Shaping.Fonts.Unsupported_Mapping else Shaping.Fonts.Mapped);
   end Nominal_Glyph;

   Service : aliased Latin_Service;
   function Prepare_Font return Shaping.Fonts.Font is
      use type Shaping.Fonts.Mapping_Status;
      Source : constant Shaping.Fonts.Font := Shaping.Fonts.Create (Default_Face);
   begin
      if Can_Shape then
         for C in Alphabet'Range loop
            if Script_Of (C) /= Shaping.Scripts.Unknown_Script
              and then Shaping.Fonts.Map_Nominal_Glyph (Source, Shaping.Code_Point (C), Service.IDs (C))
                /= Shaping.Fonts.Mapped
            then
               if C in 16#41# .. 16#7A# then
                  return Source;
               end if;
               Service.IDs (C) := 0;
            end if;
         end loop;
      end if;
      return Shaping.Fonts.With_Service (Source, Service'Access);
   end Prepare_Font;
   Latin_Font : constant Shaping.Fonts.Font := Prepare_Font;

   --  Shaping fonts for the host's fallback faces Indic text is drawn with,
   --  by font path. Their bytes stay for the program's lifetime, as the
   --  bundled face's do, so the borrowed faces copy cheaply.
   type Indic_Bytes is access Shaping.Byte_Array;
   Max_Indic_Faces : constant := 16;
   type Indic_Face is record
      Path : Unbounded_String;
      Font : Shaping.Fonts.Font;
      Valid : Boolean := False;
   end record;
   type Indic_Face_Array is array (1 .. Max_Indic_Faces) of Indic_Face;
   protected Indic_Faces is
      function Find (Path : String; Found : out Boolean) return Indic_Face;
      procedure Add (Item : Indic_Face);
   private
      Items : Indic_Face_Array;
      Count : Natural := 0;
   end Indic_Faces;

   protected body Indic_Faces is
      function Find (Path : String; Found : out Boolean) return Indic_Face is
      begin
         for I in 1 .. Count loop
            if Items (I).Path = Path then
               Found := True;
               return Items (I);
            end if;
         end loop;
         Found := False;
         return (others => <>);
      end Find;

      procedure Add (Item : Indic_Face) is
      begin
         if Count < Max_Indic_Faces and then (for all I in 1 .. Count => Items (I).Path /= Item.Path) then
            Count := Count + 1;
            Items (Count) := Item;
         end if;
      end Add;
   end Indic_Faces;

   --  The shaping font of a font path, read once; invalid when it cannot be read.
   function Indic_Font (Path : String) return Indic_Face is
      Found : Boolean;
      Result : Indic_Face := Indic_Faces.Find (Path, Found);
   begin
      if Found or else Path = "" then
         return Result;
      end if;
      Result.Path := To_Unbounded_String (Path);
      declare
         Data : constant Unbounded_String :=
           Files.Read (Textrender.Fonts.Face_File (Path), Positive (Limits.Max_Shaping_Face));
         Bytes : constant Indic_Bytes := new Shaping.Byte_Array (1 .. Length (Data));
         Face : Shaping.Faces.Face;
      begin
         for I in Bytes'Range loop
            Bytes (I) := Character'Pos (Element (Data, I));
         end loop;
         if Shaping.Results.Is_Success (Shaping.Faces.From_Borrowed_Bytes (Bytes.all'Unchecked_Access, Face)) then
            Result.Font := Shaping.Fonts.Create (Face, Shaping.Face_Index (Textrender.Fonts.Face_Index (Path)));
            Result.Valid := Shaping.Fonts.Is_Valid (Result.Font);
         end if;
      end;
      Indic_Faces.Add (Result);
      return Result;
   exception
      when Files.File_Error =>
         Indic_Faces.Add (Result);
         return Result;
   end Indic_Font;

   function Vertical_Form_Of (Path : String; C : Natural) return Natural is
      Face : constant Indic_Face := Indic_Font (Path);
      Bytes : constant String := Guikit.Utf8.Encode (C);
      Run : aliased Shaping.Byte_Array := [1 .. Bytes'Length => 0];
      Workspace : Shaping.Buffers.Shape_Workspace;
      Glyphs : Shaping.Shape_Results.Glyph_Array (1 .. 4);
      Count : Natural;
      Turned : Natural;
   begin
      if not Face.Valid or else not Can_Vert then
         return 0;
      end if;
      for K in Run'Range loop
         Run (K) := Character'Pos (Bytes (Bytes'First + K - 1));
      end loop;
      if not Shaping.Results.Is_Success (Shaping.Shaping.Shape_Bounded
        (Face.Font, Shaping.Text.From_UTF_8 (Run'Unchecked_Access),
         (Text_Direction => Shaping.Top_To_Bottom, others => <>), Vert_Settings, Shaping.Shaping.Defaults,
         Workspace, Glyphs, Count, Compute_Advances => False)) or else Count /= 1
      then
         return 0;
      end if;
      Turned := Natural (Glyphs (1).ID);
      if not Shaping.Results.Is_Success (Shaping.Shaping.Shape_Bounded
        (Face.Font, Shaping.Text.From_UTF_8 (Run'Unchecked_Access),
         (Text_Direction => Shaping.Left_To_Right, others => <>), Shaping.Features.Empty, Shaping.Shaping.Defaults,
         Workspace, Glyphs, Count, Compute_Advances => False)) or else Count /= 1
      then
         return 0;
      end if;
      return (if Turned = Natural (Glyphs (1).ID) then 0 else Turned);
   end Vertical_Form_Of;

   --  The chapter's writing mode: its body's, else its root's.
   function Writing_Of (Doc : Documents.Chapter) return Writing_Mode is
   begin
      for N in 1 .. Natural'Min (Doc.Info.Last_Index, Doc.Tree.Last_Index) loop
         if not Doc.Tree (N).Is_Text and then To_String (Doc.Tree (N).Name) = "body" then
            return Doc.Info (N).Style.Writing;
         end if;
      end loop;
      return (if Doc.Info.Is_Empty then Horizontal_TB else Doc.Info (1).Style.Writing);
   end Writing_Of;

   function Page_At (Model : Flow; Offset : Natural) return Positive is
   begin
      for Row of Model.Rows loop
         if Offset < Row.Limit then
            return Row.Page;
         end if;
      end loop;
      return Model.Pages;
   end Page_At;

   function First_Byte (Model : Flow; Page : Positive) return Natural is
   begin
      for Row of Model.Rows loop
         if Row.Page = Page then
            return Row.First;
         end if;
      end loop;
      return 0;
   end First_Byte;

   function Hit (Model : Flow; Page : Positive; X, Y : Float) return Natural is
   begin
      for Row of Model.Rows loop
         --  A cell of vertical text holds its character across its width.
         if Row.Vertical then
            if Row.Page = Page and then Row.Start_Glyph <= Row.End_Glyph and then Y >= Row.Y
              and then Y < Row.Y + Row.Height and then X >= Row.X and then X < Row.X + Row.Width
            then
               return Row.Start_Glyph;
            end if;
         elsif Row.Page = Page and then Y >= Row.Y and then Y < Row.Y + Row.Height then
            for I in Row.Start_Glyph .. Row.End_Glyph loop
               declare
                  G : Glyph renames Model.Items (I);
               begin
                  if X >= Row.X + G.X and then X < Row.X + G.X + G.Advance then
                     return I;
                  end if;
               end;
            end loop;
         end if;
      end loop;
      return 0;
   end Hit;

   --  CSS Regions: the content box of a region a named flow goes on in,
   --  where the first pass found it: its page, place and width, its height
   --  (0 for auto) and the row that marked it.
   --  Last_Page and Last_Top: where its height ends, on a later page for one
   --  taller than the room left on its own.
   type Frame is record
      Page : Positive := 1;
      X, Y, Width, Height : Float := 0.0;
      Anchor : Natural := 0;
      Last_Page : Positive := 1;
      Last_Top : Float := 0.0;
   end record;
   package Frame_Maps is new Ada.Containers.Ordered_Maps (Positive, Frame);

   --  Columns with floats on their last page are balanced by laying the
   --  chapter out again with a height for them there, found by bisection:
   --  for each run of columns (by its place among them), the page and top
   --  of its last page, the heights known to be too low and high enough,
   --  the one tried, whether it was tried in this pass and too low.
   type Column_Limit is record
      Page : Positive := 1;
      Top, Low, High, Limit : Float := 0.0;
      Tried, Over : Boolean := False;
   end record;
   package Limit_Maps is new Ada.Containers.Ordered_Maps (Positive, Column_Limit);

   --  Model's block boxes with a background or border as panels: each slice
   --  of one on a page or in a column, from its rows, laid out across pages
   --  Page_Height high; turned for vertical text (Mode), moved by DX and DY.
   --  Only those on page Only (all for 0), put on page On (theirs for 0).
   procedure Slice_Boxes
     (Model : Flow; Page_Height : Float; Mode : Writing_Mode; Into : in out Panel_Vectors.Vector;
      DX, DY : Float := 0.0; Only, On : Natural := 0)
   is
      function Area_Of (F : Natural) return Area is
        (if F in 1 .. Model.Fragments.Last_Index then Model.Fragments (F) else (others => <>));
   begin
      for D of Model.Decorations loop
         if D.First_Row >= 1 and then D.Last_Row >= D.First_Row and then D.Last_Row <= Model.Rows.Last_Index then
            declare
               Lo, Hi : Natural := 0;
               procedure Emit is
                  Rows : Lines.Vector renames Model.Rows;
                  Starts : constant Boolean := Lo = D.First_Row;
                  Ends : constant Boolean := Hi = D.Last_Row;
                  First_Here : constant Boolean := Starts or else Rows (Lo - 1).Page /= Rows (Lo).Page;
                  Last_Here : constant Boolean := Ends or else Rows (Hi + 1).Page /= Rows (Hi).Page;
                  Y0 : constant Float :=
                    (if Starts then Float'Max (0.0, Rows (Lo).Y - D.Above)
                     elsif First_Here then Float'Min (D.Edge_Top, Rows (Lo).Y) else Rows (Lo).Y);
                  Y1 : constant Float :=
                    (if Ends then Float'Min (Page_Height, Rows (Hi).Y + Rows (Hi).Height + D.Below)
                     elsif Last_Here then Float'Max (Page_Height - D.Edge_Bottom, Rows (Hi).Y + Rows (Hi).Height)
                     else Rows (Hi).Y + Rows (Hi).Height);
                  F : constant Natural := Rows (Lo).Fragment;
                  Own : constant Area := Area_Of (D.Fragment);
                  X : constant Float := (if F = D.Fragment then D.X else Area_Of (F).X + (D.X - Own.X));
                  W : constant Float :=
                    (if F = D.Fragment then D.Width else Float'Max (0.0, D.Width - (Own.Width - Area_Of (F).Width)));
                  Page : constant Positive := (if On /= 0 then On else Rows (Lo).Page);
               begin
                  if Y1 > Y0 and then W > 0.0 and then (Only = 0 or else Rows (Lo).Page = Only) then
                     Into.Append
                       (Panel'(case Mode is
                           when Horizontal_TB => (D.Node, Page, X + DX, Y0 + DY, W, Y1 - Y0, Starts, Ends),
                           when Vertical_RL => (D.Node, Page, Page_Height - Y1 + DX, X + DY, Y1 - Y0, W, Starts, Ends),
                           when Vertical_LR => (D.Node, Page, Y0 + DX, X + DY, Y1 - Y0, W, Starts, Ends)));
                  end if;
               end Emit;
            begin
               for I in D.First_Row .. D.Last_Row loop
                  if Lo /= 0 and then (Model.Rows (I).Page /= Model.Rows (Lo).Page
                                       or else Model.Rows (I).Fragment /= Model.Rows (Lo).Fragment)
                  then
                     Emit;
                     Lo := 0;
                  end if;
                  if Lo = 0 then
                     Lo := I;
                  end if;
                  Hi := I;
               end loop;
               Emit;
            end;
         end if;
      end loop;
   end Slice_Boxes;

   --  Lay Doc out in pages of Width by Height. Measuring, the first pass for
   --  regions, records in Places where each region the flows go on in is;
   --  otherwise Places tells.
   --  Root, when not 0, is an element set in another writing mode than the
   --  flow it is in: only it is laid out, in its own (Depth such flows deep).
   procedure Reflow_Page
     (Doc : Documents.Chapter; Font : in out Textrender.Renderer; Width, Height : Positive;
      Stop : Jobs.Cancellation; Result : out Flow; Status : out Code; Places : in out Frame_Maps.Map;
      Measuring : Boolean; Column_Limits : in out Limit_Maps.Map; Root : Natural := 0; Depth : Natural := 0)
   is
      Text : constant String := To_String (Doc.Visible);
      Work : Budgets.Lease;
      Charged : Limits.Size := 0;
      Node : Positive := 1;
      Top : Float := 0.0;
      New_Page : Boolean := False;
      --  Vertical text is laid out in lines across a page as high as this
      --  one is wide, then turned (Turn).
      Writing : constant Writing_Mode :=
        (if Root in 1 .. Doc.Info.Last_Index then Doc.Info (Root).Style.Writing else Writing_Of (Doc));
      --  The text laid out: the chapter's, or Root's.
      Lo : constant Positive := (if Root in 1 .. Doc.Info.Last_Index then Doc.Info (Root).First + 1 else 1);
      Hi : constant Natural := (if Root in 1 .. Doc.Info.Last_Index then Natural'Min (Text'Last, Doc.Info (Root).Limit)
                                else Text'Last);
      --  Elements of another writing mode than this flow's: whether it has
      --  any, and the text past the one laid out last (-1 for none).
      Mixed : constant Boolean := Depth < 4 and then
        (for some I in 1 .. Doc.Info.Last_Index => Doc.Info (I).Style.Writing /= Writing);
      Skip_Until : Integer := -1;
      Vertical : constant Boolean := Writing /= Horizontal_TB;
      Page_W : constant Float := Float (if Vertical then Height else Width);
      --  The width text is laid out in, and where it starts: the page's,
      --  or a float's while one is laid out.
      W : Float := Page_W;
      Column_X : Float := 0.0;
      --  How far floats push the line being laid out in from either side.
      Line_Left, Line_Right : Float := 0.0;
      H : constant Float := Float (if Vertical then Width else Height);
      --  While set, Advance gives a character's width across, upright
      --  characters of vertical text included.
      Across : Boolean := False;
      Metric : Textrender.Glyph_Metric;
      Up, Down : Float;

      --  Vertical spacing of nested block boxes. Margins collapse into Run,
      --  added when content, padding or a border follows, and dropped at the
      --  top of a page. Open lists the block boxes entered and not yet left,
      --  outermost first.
      Run : Float := 0.0;
      type Open_Box is record
         Node : Positive := 1;
         Index : Natural := 0;  --  Its entry in Result.Decorations; 0 when undecorated.
         First_Row : Natural := 0;  --  Its first row once placed.
         Waiting : Boolean := True;  --  Its top is where the pending margins end.
         Y : Float := 0.0;
         Page : Positive := 1;
         --  Its border box's left edge and width, and its first decoration.
         X, Width : Float := 0.0;
         First_Box : Positive := 1;
      end record;
      --  The previous text block's first row, 0 after anything else, and
      --  whether a page break after it is avoided.
      Previous_First : Natural := 0;
      Previous_Avoid : Boolean := False;
      Previous_Gap : Float := 0.0;
      Max_Depth : constant := 64;
      Open : array (1 .. Max_Depth) of Open_Box;
      Open_Count : Natural := 0;

      --  Floats. A floated box is laid out as a column of its own beside the
      --  text, at the left or right of the page (Column_X and W while it is
      --  laid out); text after it wraps beside it on its page. One placed on
      --  its page leaves an exclusion there; one that runs onto a later page
      --  leaves one on its last page, from that page's top, and the text after
      --  it continues there. Floats inside a float are laid out as blocks.
      --  In a multi-column box a float is placed in its column, beside that
      --  column's text (Column, 0 outside columns).
      type Exclusion is record
         Page : Positive := 1;
         Top, Bottom, Left, Right : Float := 0.0;
         On_Left : Boolean := True;
         Column : Natural := 0;
      end record;
      package Exclusions is new Ada.Containers.Vectors (Positive, Exclusion);
      Floats : Exclusions.Vector;
      Float_Root : Natural := 0;  --  The float being laid out; 0 when none.
      Column_Stop : Natural := 0;  --  A float's parent, or a multi-column box: margins inside stop there.
      Float_On_Left, Float_Shrinks : Boolean := False;
      Float_X, Float_Width, Float_Top, Saved_Top : Float := 0.0;
      Float_Page : Positive := 1;
      Float_First_Row, Float_First_Box : Positive := 1;
      Float_Column, Float_Saved_Stop, Float_Fragment, Float_Region : Natural := 0;

      --  The absolutely positioned box being laid out (0 when none), where
      --  and how wide it is, and the flow's state it goes on from.
      Abs_Root : Natural := 0;
      Abs_Right, Abs_Shrinks, Abs_Saved_Avoid : Boolean := False;
      Abs_Width, Abs_Saved_Top, Abs_Saved_W, Abs_Saved_X, Abs_Saved_Run, Abs_X : Float := 0.0;
      Abs_Saved_Stop, Abs_Saved_First : Natural := 0;
      --  The floats placed before it: those after are its own, laid out in
      --  it and left with it.
      Abs_First_Float : Natural := 0;
      Abs_First_Row, Abs_First_Box : Positive := 1;
      --  The absolutely positioned boxes around the one being laid out,
      --  innermost last: their state, back once it is left.
      type Abs_State is record
         Root : Natural := 0;
         Right, Shrinks, Saved_Avoid : Boolean := False;
         Width, Saved_Top, Saved_W, Saved_X, Saved_Run, X : Float := 0.0;
         Saved_Stop, Saved_First, First_Float : Natural := 0;
         First_Row, First_Box : Positive := 1;
      end record;
      Abs_Outer : array (1 .. 8) of Abs_State;
      Abs_Depth : Natural := 0;
      --  How many absolutely positioned boxes are open.
      function Abs_Level return Natural is (Abs_Depth + (if Abs_Root /= 0 then 1 else 0));

      --  Multi-column layout. Multi_Root's content is laid out in Multi_Count
      --  columns Multi_Step apart from Multi_X, from Multi_Top on this page,
      --  filling Multi_Col; a full column goes on in the next, the last on the
      --  next page. The columns' rows on this page start at Multi_Page_First,
      --  and the last page's are balanced. A column-span: all box (Span_Node)
      --  pauses them (Paused_Root) and they start again below it.
      Multi_Root, Paused_Root, Span_Node : Natural := 0;
      Multi_Count, Multi_Col : Positive := 1;
      Multi_X, Multi_Step, Multi_Gap, Multi_Top, Saved_W, Saved_X : Float := 0.0;
      --  The columns' box's edges inside the area they are in: in a region,
      --  the columns are laid out again in each region the flow goes on in.
      Multi_Left_Edge, Multi_Right_Edge : Float := 0.0;
      --  The run of columns being laid out (by its place among them), and the
      --  bottom its height on this page gives them, zero for none.
      Column_Run : Natural := 0;
      Column_Cap : Float := 0.0;
      Multi_Page_First : Positive := 1;
      Multi_Balance : Boolean := True;
      --  The floats placed before the columns, and how many absolutely
      --  positioned boxes the columns are in; whether the columns on this
      --  page hold a float, which keeps them from being balanced.
      Multi_First_Float, Multi_Abs_Level : Natural := 0;
      Column_Floated : Boolean := False;
      --  Whether floats go in a column: in the columns, and not in an
      --  absolutely positioned box inside them.
      function In_Column return Boolean is (Multi_Root /= 0 and then Abs_Level = Multi_Abs_Level);
      function Column_Base return Float is (Multi_X + Float (Multi_Col - 1) * Multi_Step);
      New_Column : Boolean := False;
      --  The fragment (Flow.Fragments) rows and boxes are laid out in: a
      --  column, a region or the page (0); the one the columns, and the
      --  holding region, are in.
      Current_Fragment, Multi_Outer_Fragment, Region_Outer_Fragment : Natural := 0;
      function New_Fragment (X, Width : Float; Parent : Natural; Jumped : Boolean := False) return Natural is
      begin
         Result.Fragments.Append (Area'(X, Width, Parent, Jumped));
         return Result.Fragments.Last_Index;
      end New_Fragment;
      package Float_Vectors is new Ada.Containers.Vectors (Positive, Float);
      package Row_Vectors is new Ada.Containers.Vectors (Positive, Positive);
      --  Rows a column break (break-before or -after: column) starts a column
      --  with: balancing keeps them there.
      package Row_Sets is new Ada.Containers.Ordered_Sets (Positive);
      Forced_Rows : Row_Sets.Set;
      --  The rows of absolutely positioned boxes inside the columns: out of
      --  their flow, so not spread over them.
      Placed_Rows : Row_Sets.Set;
      function In_Columns (I : Positive) return Boolean is (not Placed_Rows.Contains (I));
      --  The run of columns being laid out (Column_Run counts them all), the
      --  float it is in (0 for none: a float then is in the columns), and
      --  where margins stopped around it.
      Multi_Run, Multi_Float, Multi_Saved_Stop : Natural := 0;
      --  Columns inside columns (or inside a float in columns): the columns
      --  around the ones being laid out, innermost last, and the lowest
      --  height their balancing gives them on this page (0 for none).
      type Multi_State is record
         Root, Count, Col, Run, Float_Of, Saved_Stop, First_Float, Abs_Level_Of, Outer_Fragment : Natural := 0;
         Page_First : Positive := 1;
         X, Step, Gap, Top_Of, Saved_W_Of, Saved_X_Of, Left_Edge, Right_Edge, Cap : Float := 0.0;
         Balance, Floated : Boolean := True;
         Outer_Cap_Of : Float := 0.0;
         Placed : Row_Sets.Set;
      end record;
      Multi_Outer : array (1 .. 4) of Multi_State;
      Multi_Depth : Natural := 0;
      --  A column-span: all box in columns inside columns: the inner columns
      --  it pauses, kept while it is laid out in the outer ones.
      Paused_Inner : Multi_State;
      Paused_Nested : Boolean := False;
      Outer_Cap : Float := 0.0;

      --  CSS Regions (Start_Region). The region laying its flow's content
      --  out (0 when none), the flow, how far along the flow's regions it has
      --  got and that region's element, the top of its content box and its
      --  bottom (0 where it grows: the last, or one of auto height); the
      --  holding region's height, whether it is as tall as its height, and
      --  what it is in, back once it is left.
      Region_Root, Region_Flow, Region_At, Region_Node_At : Natural := 0;
      Region_Top, Region_Bottom, Region_Height : Float := 0.0;
      Region_Bounded, Home_Bounded, New_Region : Boolean := False;
      --  Where the region the flow is in ends, and where the holding one
      --  does (a later page for one taller than its page's room); whether
      --  the holding region has only a max-height, and whether the flow went
      --  on past it.
      Region_End_Page, Home_End_Page : Positive := 1;
      Region_End_Top, Home_End_Top : Float := 0.0;
      Region_Fit, Home_Left : Boolean := False;
      Region_Saved_W, Region_Saved_X : Float := 0.0;
      --  The content box of the region the flow is in, and the floats placed
      --  before the flow went into it: those after are its own.
      Region_X, Region_W : Float := 0.0;
      Region_First_Float, Region_Start_Float : Natural := 0;
      Region_Saved_Stop, Region_Abs_Level : Natural := 0;
      --  Once the flow goes on in another region: the holding region's last
      --  row and box, and the first of those laid out in the others, which
      --  the boxes around the holding region do not move (Jumped_Rows and
      --  Jumped_Boxes, once it is left); the last row of its own box.
      Region_Home_Row, Region_Jump_Row, Region_Jump_Box, Region_Box_Last : Natural := 0;
      type Index_Span is record
         First, Last : Natural := 0;
      end record;
      package Index_Spans is new Ada.Containers.Vectors (Positive, Index_Span);
      Jumped_Rows, Jumped_Boxes : Index_Spans.Vector;
      function Jumped (Spans : Index_Spans.Vector; I : Positive) return Boolean is
        (for some S of Spans => I in S.First .. S.Last);
      --  Where the flow ends in each region after the first it went on in.
      --  Past: the flow went on past it, to the next region.
      type Region_End is record
         Page : Positive := 1;
         Top : Float := 0.0;
         Past : Boolean := False;
      end record;
      package Region_Ends is new Ada.Containers.Ordered_Maps (Positive, Region_End);
      Ends : Region_Ends.Map;
      --  The region of Flow at Order among its regions, 0 when none.
      function Region_Node (Of_Flow, Order : Natural) return Natural is
      begin
         if Of_Flow /= 0 then
            for N in 1 .. Doc.Info.Last_Index loop
               if Doc.Info (N).Region = Of_Flow and then Doc.Info (N).Region_Order = Order then
                  return N;
               end if;
            end loop;
         end if;
         return 0;
      end Region_Node;

      --  The padding and borders the cloned boxes among the outermost Count
      --  open ones repeat at a page's top, or reserve at its bottom.
      function Clone_Edge (Count : Natural; Bottom : Boolean) return Float is
         Total : Float := 0.0;
      begin
         for I in 1 .. Count loop
            declare
               S : Computed renames Doc.Info (Open (I).Node).Style;
            begin
               if S.Clone then
                  Total := Total + (if Bottom then S.Padding.Bottom + S.Border.Bottom
                                    else S.Padding.Top + S.Border.Top);
               end if;
            end;
         end loop;
         return Float'Min (Total, H * 0.25);
      end Clone_Edge;
      --  Where a new page's content starts, and where a page's content ends.
      function Restart return Float is (Clone_Edge (Open_Count, False));
      --  In a region, its bottom.
      function Page_End return Float is
        (Float'Min ((if Region_Bottom > 0.0 then Float'Min (Region_Bottom, H - Clone_Edge (Open_Count, True))
                     else H - Clone_Edge (Open_Count, True)),
                    Float'Min ((if Column_Cap > 0.0 and then Multi_Root /= 0 then Column_Cap else Float'Last),
                               (if Outer_Cap > 0.0 and then Multi_Root /= 0 then Outer_Cap else Float'Last))));

      --  A region's height: its height, no more than its max-height, or its
      --  max-height alone (0 for neither).
      function Region_Want (S : Computed) return Float is
        (if S.Height > 0.0 then (if S.Max_Height > 0.0 then Float'Min (S.Height, S.Max_Height) else S.Height)
         else Float'Max (0.0, S.Max_Height));

      --  Where Height from From on this page ends: here, or on a later page
      --  for more than the room left, each page giving its room from its top.
      --  An absolutely positioned box or a fixed page ends on this one.
      procedure Span (From, Height : Float; Page : out Positive; Ends_At : out Float) is
         Left : Float := Height;
         At_Top : Float := From;
         Max_Pages : constant := 512;
      begin
         Page := Result.Pages;
         for Turn in 1 .. Max_Pages loop
            declare
               Room : constant Float := Float'Max (0.0, H - Clone_Edge (Open_Count, True) - At_Top);
            begin
               if Left <= Room or else Abs_Root /= 0 or else Doc.Fixed or else Turn = Max_Pages
                 or else H - Clone_Edge (Open_Count, True) - Restart < 1.0
               then
                  Ends_At := At_Top + (if Left <= Room or else Turn = 1 then Left else Room);
                  return;
               end if;
               Left := Left - Room;
               Page := Page + 1;
               At_Top := Restart;
            end;
         end loop;
         Ends_At := At_Top;
      end Span;

      --  The height balancing found for the columns, on the page where they
      --  end and where they start as they did.
      procedure Cap_Columns is
      begin
         Column_Cap := 0.0;
         if Column_Limits.Contains (Multi_Run) then
            declare
               L : Column_Limit renames Column_Limits.Reference (Multi_Run);
            begin
               if L.Limit > 0.0 and then L.Page = Result.Pages and then abs (L.Top - Multi_Top) < 0.01 then
                  Column_Cap := Multi_Top + L.Limit;
                  L.Tried := True;
               end if;
            end;
         end if;
      end Cap_Columns;

      --  Columns ending with floats on their last page: where, and whether the
      --  height tried was too low; the first time, as high as they are.
      procedure Measure_Columns (Bottom : Float) is
      begin
         if Column_Limits.Contains (Multi_Run) and then Column_Limits (Multi_Run).Tried then
            --  Too low where they went on to another page.
            Column_Limits.Reference (Multi_Run).Over := Column_Limits (Multi_Run).Page /= Result.Pages;
         elsif Multi_Balance and then Column_Floated and then not Measuring and then Abs_Root = 0
           and then (not Column_Limits.Contains (Multi_Run) or else Column_Limits (Multi_Run).Page /= Result.Pages
                     or else abs (Column_Limits (Multi_Run).Top - Multi_Top) >= 0.01)
         then
            Column_Limits.Include
              (Multi_Run, (Result.Pages, Multi_Top, 0.0, Bottom - Multi_Top, 0.0, False, False));
         end if;
         Column_Cap := 0.0;
      end Measure_Columns;

      --  The columns being laid out, as kept while columns inside them are.
      function Current_Multi return Multi_State is
        (Root => Multi_Root, Count => Multi_Count, Col => Multi_Col, Run => Multi_Run, Float_Of => Multi_Float,
         Saved_Stop => Multi_Saved_Stop, First_Float => Multi_First_Float, Abs_Level_Of => Multi_Abs_Level,
         Outer_Fragment => Multi_Outer_Fragment, Page_First => Multi_Page_First, X => Multi_X, Step => Multi_Step,
         Gap => Multi_Gap, Top_Of => Multi_Top, Saved_W_Of => Saved_W, Saved_X_Of => Saved_X,
         Left_Edge => Multi_Left_Edge, Right_Edge => Multi_Right_Edge, Cap => Column_Cap, Balance => Multi_Balance,
         Floated => Column_Floated, Outer_Cap_Of => Outer_Cap, Placed => Placed_Rows);
      procedure Set_Multi (M : Multi_State) is
      begin
         Multi_Root := M.Root;
         Multi_Count := Positive'Max (1, M.Count);
         Multi_Col := Positive'Max (1, M.Col);
         Multi_Run := M.Run;
         Multi_Float := M.Float_Of;
         Multi_Saved_Stop := M.Saved_Stop;
         Multi_First_Float := M.First_Float;
         Multi_Abs_Level := M.Abs_Level_Of;
         Multi_Outer_Fragment := M.Outer_Fragment;
         Multi_Page_First := M.Page_First;
         Multi_X := M.X;
         Multi_Step := M.Step;
         Multi_Gap := M.Gap;
         Multi_Top := M.Top_Of;
         Saved_W := M.Saved_W_Of;
         Saved_X := M.Saved_X_Of;
         Multi_Left_Edge := M.Left_Edge;
         Multi_Right_Edge := M.Right_Edge;
         Column_Cap := M.Cap;
         Multi_Balance := M.Balance;
         Column_Floated := M.Floated;
         Outer_Cap := M.Outer_Cap_Of;
         Placed_Rows := M.Placed;
      end Set_Multi;
      --  Keep the columns being laid out while columns inside them are: their
      --  height on this page bounds the inner ones too.
      procedure Push_Multi is
      begin
         Multi_Depth := Multi_Depth + 1;
         Multi_Outer (Multi_Depth) := Current_Multi;
         if Column_Cap > 0.0 then
            Outer_Cap := (if Outer_Cap > 0.0 then Float'Min (Outer_Cap, Column_Cap) else Column_Cap);
         end if;
      end Push_Multi;
      procedure Pop_Multi is
      begin
         Set_Multi (Multi_Outer (Multi_Depth));
         Multi_Depth := Multi_Depth - 1;
      end Pop_Multi;

      procedure Collapse (Margin : Float) is
      begin
         if Margin >= 0.0 and then Run >= 0.0 then
            Run := Float'Max (Run, Margin);
         elsif Margin < 0.0 and then Run < 0.0 then
            Run := Float'Min (Run, Margin);
         else
            Run := Run + Margin;
         end if;
      end Collapse;

      procedure Flush is
      begin
         if Top > 0.0 then
            Top := Float'Max (0.0, Top + Run);
         end if;
         Run := 0.0;
         for I in 1 .. Open_Count loop
            if Open (I).Waiting then
               Open (I) := (Open (I) with delta Waiting => False, Y => Top, Page => Result.Pages);
            end if;
         end loop;
      end Flush;

      --  How far the floats on this page reach into the text from the left
      --  or the right at height Y; none inside a float.
      --  Where floats are placed: the page, or the absolutely positioned
      --  box being laid out (its margin box, as the page's lines are).
      --  In columns, the column.
      --  Whether floats go in the region the flow is in: in it, and not in
      --  columns or an absolutely positioned box inside it.
      function In_Region return Boolean is
        (Region_Root /= 0 and then Abs_Level = Region_Abs_Level and then not In_Column);
      function Area_X return Float is
        (if In_Column then Column_Base elsif In_Region then Region_X elsif Abs_Root /= 0 then Abs_X else 0.0);
      function Area_W return Float is
        (if In_Column then Multi_Step - Multi_Gap elsif In_Region then Region_W elsif Abs_Root /= 0 then Abs_Width
         else Page_W);
      function Area_Column return Natural is (if In_Column then Multi_Col else 0);
      function Area_Region return Natural is (if In_Region then Region_At else 0);
      --  The floats placed before the area's: they are not in it. (In the
      --  columns, their column tells.)
      function Area_First return Natural is
        (if In_Column then 0 elsif In_Region then Region_First_Float elsif Abs_Root /= 0 then Abs_First_Float else 0);
      --  Whether float I is in the area, on this page.
      function Here (I : Positive) return Boolean is
        (I > Area_First and then Floats (I).Page = Result.Pages and then Floats (I).Column = Area_Column);

      function Intrusion (Y : Float; On_Left : Boolean) return Float is
         Amount : Float := 0.0;
      begin
         --  In an absolutely positioned box, its own floats from its edges;
         --  elsewhere, the page's from the page's.
         if Float_Root = 0 and then Paused_Root = 0 then
            for I in Area_First + 1 .. Floats.Last_Index loop
               declare
                  E : Exclusion renames Floats (I);
               begin
                  if Here (I) and then E.On_Left = On_Left and then Y < E.Bottom
                    and then Y + 1.0 > E.Top
                  then
                     Amount := Float'Max
                       (Amount, (if On_Left then E.Right - Area_X else Area_X + Area_W - E.Left));
                  end if;
               end;
            end loop;
         end if;
         return Float'Max (0.0, Float'Min (Amount, Area_W));
      end Intrusion;

      --  The nearest bottom below Y of a float on this page reaching height Y.
      function Next_Bottom (Y : Float) return Float is
         Lowest : Float := Float'Last;
      begin
         for I in Area_First + 1 .. Floats.Last_Index loop
            if Here (I) and then Y < Floats (I).Bottom and then Y + 1.0 > Floats (I).Top then
               Lowest := Float'Min (Lowest, Floats (I).Bottom);
            end if;
         end loop;
         return (if Lowest = Float'Last then Y else Lowest);
      end Next_Bottom;

      --  clear: below the floats of Side on this page.
      procedure Clear_Past (Side : Clear_Kind) is
      begin
         Flush;
         for I in Area_First + 1 .. Floats.Last_Index loop
            if Here (I) and then (Side = Clear_Both or else (Side = Clear_Left) = Floats (I).On_Left) then
               Top := Float'Max (Top, Floats (I).Bottom);
            end if;
         end loop;
      end Clear_Past;

      --  Open the float A: its width (its own, or the room beside the floats
      --  there, shrunk to its content when it is left), and its place, below
      --  floats that leave it no room.
      procedure Start_Float (A : Positive) is
         S : Computed renames Doc.Info (A).Style;
         Explicit : constant Boolean := S.Width > 0.0;
         Wanted : constant Float := Float'Min
           (Area_W, S.Width + S.Padding.Left + S.Padding.Right + S.Border.Left + S.Border.Right
                    + S.Margin.Left + S.Margin.Right);
         Y : Float;
         Left_In, Right_In, Room, Width_Of : Float := 0.0;
      begin
         Flush;
         Saved_Top := Top;
         Y := Top;
         for Attempt in 1 .. 64 loop
            Left_In := Intrusion (Y, True);
            Right_In := Intrusion (Y, False);
            Room := Float'Max (1.0, Area_W - Left_In - Right_In);
            Width_Of := (if Explicit then Wanted else Room);
            exit when Width_Of <= Room + 0.01 or else Next_Bottom (Y) = Y;
            Y := Next_Bottom (Y);
         end loop;
         Width_Of := Float'Min (Width_Of, Area_W);
         Float_Root := A;
         Float_Column := Area_Column;
         Float_Fragment := Current_Fragment;
         Float_Region := Area_Region;
         Column_Floated := Column_Floated or else In_Column;
         Float_Saved_Stop := Column_Stop;
         Column_Stop := Doc.Tree (A).Parent;
         Float_On_Left := S.Floating = Float_Left;
         Float_Shrinks := not Explicit;
         Float_X := Area_X + (if Float_On_Left then Left_In else Float'Max (0.0, Area_W - Right_In - Width_Of));
         Float_Width := Width_Of;
         Float_Top := Y;
         Float_Page := Result.Pages;
         Float_First_Row := Result.Rows.Last_Index + 1;
         Float_First_Box := Result.Decorations.Last_Index + 1;
         Column_X := Float_X;
         W := Width_Of;
         Top := Y;
         Run := 0.0;
         Previous_First := 0;
      end Start_Float;

      --  Close the float being laid out, once its box is left: shrink it to
      --  its content if it has no width of its own, and leave its exclusion.
      procedure End_Float is
         S : Computed renames Doc.Info (Float_Root).Style;
         Bottom : constant Float := Top + Float'Max (0.0, Run);
         Used : Float := 0.0;
         Spare : Float := 0.0;
      begin
         Run := 0.0;
         --  Not one that went on in another column.
         if Float_Shrinks and then Float_First_Row <= Result.Rows.Last_Index
           and then (Area_Column = Float_Column or else Float_Column = 0) and then Area_Region = Float_Region
         then
            for I in Float_First_Row .. Result.Rows.Last_Index loop
               Used := Float'Max (Used, Result.Rows (I).X - Column_X + Result.Rows (I).Width);
            end loop;
            Used := Used + S.Margin.Right + S.Padding.Right + S.Border.Right;
            Spare := Float'Max (0.0, Float_Width - Used);
            if Spare > 0.0 then
               for I in Float_First_Row .. Result.Rows.Last_Index loop
                  if not Float_On_Left then
                     Result.Rows.Reference (I).X := Result.Rows (I).X + Spare;
                  end if;
               end loop;
               for I in Float_First_Box .. Result.Decorations.Last_Index loop
                  declare
                     D : Box renames Result.Decorations.Reference (I);
                  begin
                     D.Width := Float'Max (0.0, D.Width - Spare);
                     if not Float_On_Left then
                        D.X := D.X + Spare;
                     end if;
                  end;
               end loop;
            end if;
         end if;
         declare
            Left_Edge : constant Float := Float_X + (if Float_On_Left then 0.0 else Spare);
            Right_Edge : constant Float := Left_Edge + Float_Width - Spare;
         begin
            Float_Root := 0;
            Column_Stop := Float_Saved_Stop;
            Column_X := Area_X;
            W := Area_W;
            if Result.Pages = Float_Page and then Area_Column = Float_Column and then Area_Region = Float_Region then
               Floats.Append
                 (Exclusion'(Float_Page, Float_Top, Bottom, Left_Edge, Right_Edge, Float_On_Left, Float_Column));
               Top := Saved_Top;
            elsif Result.Pages = Float_Page and then In_Column and then Float_Column /= 0
              and then Area_Column > Float_Column and then Area_Region = Float_Region
            then
               --  It went on in a later column of this page: an exclusion in
               --  each column it is in, and the text after it beside its
               --  start, in its first column.
               declare
                  Column_Bottom : constant Float := Page_End;
                  Last_Column : constant Positive := Area_Column;
               begin
                  for C in Float_Column .. Last_Column loop
                     declare
                        Back : constant Float := Float (Last_Column - C) * Multi_Step;
                     begin
                        Floats.Append
                          (Exclusion'(Float_Page, (if C = Float_Column then Float_Top else Multi_Top),
                                      (if C = Last_Column then Bottom else Column_Bottom),
                                      Left_Edge - Back, Right_Edge - Back, Float_On_Left, C));
                     end;
                  end loop;
                  Multi_Col := Float_Column;
                  Column_X := Area_X;
                  W := Area_W;
                  Current_Fragment := Float_Fragment;
                  Top := Saved_Top;
               end;
            else
               --  It went on in a later column, region or page: beside the text
               --  from that one's top.
               Top := (if In_Column then Multi_Top elsif In_Region then Region_Top else Restart);
               Floats.Append (Exclusion'(Result.Pages, Top, Bottom, Left_Edge, Right_Edge, Float_On_Left, Area_Column));
            end if;
         end;
         Previous_First := 0;
      end End_Float;

      --  How far a block box's border edge is from one side of the page: the
      --  margins, padding and borders of the boxes around it, and its margin.
      --  The room an in-flow block's width, min-width and max-width leave
      --  beside it, on the side of its auto margins (half on each for two,
      --  the right for none), added to its margin there. A percentage is
      --  of the containing block: the content box of the block around it,
      --  or the column. Kept per block for the column width it was for.
      type Spare is record
         Width : Float := -1.0;
         Stop : Natural := 0;
         Left, Right : Float := 0.0;
      end record;
      package Spare_Maps is new Ada.Containers.Ordered_Maps (Positive, Spare);
      Spares : Spare_Maps.Map;
      function Extra (A : Positive; Left : Boolean) return Float;
      --  The edges and room of the blocks around A, up to the column.
      function Outer (A : Positive; Left : Boolean) return Float is
         Total : Float := 0.0;
         P : Natural := Doc.Tree (A).Parent;
      begin
         while P /= 0 and then P /= Column_Stop loop
            declare
               S : Computed renames Doc.Info (P).Style;
            begin
               Total := Total + (if Left then S.Border.Left + S.Margin.Left + S.Padding.Left
                                 else S.Border.Right + S.Margin.Right + S.Padding.Right) + Extra (P, Left);
            end;
            P := Doc.Tree (P).Parent;
         end loop;
         return Total;
      end Outer;
      function Extra (A : Positive; Left : Boolean) return Float is
         S : Computed renames Doc.Info (A).Style;
      begin
         if (S.Width <= 0.0 and then S.Max_Width <= 0.0) or else S.Display /= Block_Box
           or else S.Floating /= No_Float or else S.Position = Absolute_Position
           or else Doc.Info (A).Kind in Documents.Table | Documents.Row | Documents.Cell | Documents.Image
         then
            return 0.0;
         end if;
         if Spares.Contains (A) and then Spares (A).Width = W and then Spares (A).Stop = Column_Stop then
            return (if Left then Spares (A).Left else Spares (A).Right);
         end if;
         declare
            Within : constant Float := Float'Max (0.0, W - Outer (A, True) - Outer (A, False));
            Edges_Of : constant Float := S.Padding.Left + S.Padding.Right + S.Border.Left + S.Border.Right;
            Room : constant Float := Within - S.Margin.Left - S.Margin.Right - Edges_Of;
            function Resolved (Value, Share : Float) return Float is
              ((if Share > 0.0 then Share * Within else Value) - (if S.Border_Box then Edges_Of else 0.0));
            Content : Float := Room;
            Left_Room, Right_Room, Rest : Float := 0.0;
         begin
            if S.Width > 0.0 then
               Content := Resolved (S.Width, S.Width_Share);
            end if;
            if S.Max_Width > 0.0 then
               Content := Float'Min (Content, Resolved (S.Max_Width, S.Max_Share));
            end if;
            if S.Min_Width > 0.0 then
               Content := Float'Max (Content, Resolved (S.Min_Width, S.Min_Share));
            end if;
            Rest := Room - Float'Max (0.0, Content);
            if Rest > 0.0 then
               if S.Auto_Left and then S.Auto_Right then
                  Left_Room := Rest / 2.0;
                  Right_Room := Rest / 2.0;
               elsif S.Auto_Left then
                  Left_Room := Rest;
               else
                  Right_Room := Rest;
               end if;
            end if;
            Spares.Include (A, (W, Column_Stop, Left_Room, Right_Room));
            return (if Left then Left_Room else Right_Room);
         end;
      end Extra;

      function Inset (A : Positive; Left : Boolean) return Float is
         Total : Float := (if Left then Doc.Info (A).Style.Margin.Left else Doc.Info (A).Style.Margin.Right);
         Room : Float := Extra (A, Left);
         P : Natural := Doc.Tree (A).Parent;
      begin
         while P /= 0 and then P /= Column_Stop loop
            declare
               S : Computed renames Doc.Info (P).Style;
            begin
               Total := Total + (if Left then S.Border.Left + S.Margin.Left + S.Padding.Left
                                 else S.Border.Right + S.Margin.Right + S.Padding.Right);
               Room := Room + Extra (P, Left);
            end;
            P := Doc.Tree (P).Parent;
         end loop;
         return Float'Max (0.0, Float'Min (Float'Min (4096.0, W * 0.4), Total)) + Room;
      end Inset;

      --  Where a column's or a page's content starts: content there breaks
      --  nowhere.
      function Fresh return Float is
        (if Multi_Root /= 0 then Multi_Top elsif Region_Root /= 0 then Region_Top else Restart);

      --  The lowest bottom of the columns' rows on this page.
      function Rows_Bottom return Float is
         Bottom : Float := Multi_Top;
      begin
         for I in Multi_Page_First .. Result.Rows.Last_Index loop
            if In_Columns (I) then
               Bottom := Float'Max (Bottom, Result.Rows (I).Y + Result.Rows (I).Height);
            end if;
         end loop;
         return Bottom;
      end Rows_Bottom;

      --  The column rules between the columns used on this page, down to
      --  Bottom. A row not below the one before it starts a column.
      procedure Add_Rules (Bottom : Float) is
         S : Computed renames Doc.Info (Multi_Root).Style;
         Used : Positive := 1;
      begin
         if not S.Rule_On or else S.Rule_Width <= 0.0 or else Multi_Page_First > Result.Rows.Last_Index
           or else Bottom <= Multi_Top
         then
            return;
         end if;
         --  The columns used: where the columns' rows are (columns inside
         --  them have rows of their own side by side).
         for I in Multi_Page_First .. Result.Rows.Last_Index loop
            if In_Columns (I) and then Multi_Step > 0.0 then
               Used := Positive'Max
                 (Used, Natural'Min (Multi_Count, Natural (Float'Floor
                    (Float'Max (0.0, Result.Rows (I).X - Multi_X + 0.5) / Multi_Step)) + 1));
            end if;
         end loop;
         for C in 1 .. Natural'Min (Used, Multi_Count) - 1 loop
            Result.Rules.Append
              (Rule'(Multi_Root, Result.Pages, Multi_X + Float (C) * Multi_Step - Multi_Gap / 2.0,
                     Float'Min (S.Rule_Width, Float'Max (1.0, Multi_Gap)), Multi_Top, Bottom, False));
         end loop;
      end Add_Rules;

      --  Spread the columns' rows on this page over the columns as evenly as
      --  they go (column-fill: balance), keeping their order and spacing; a
      --  column's first row loses the space above it. The columns' bottom.
      function Balance_Columns return Float is
         First : constant Positive := Multi_Page_First;
         Gaps, Heights, Moves : Float_Vectors.Vector;
         Old_Columns : Float_Vectors.Vector;
         --  The rows spread, by their place among them, and each row's move.
         Index_Of : Row_Vectors.Vector;
         Row_Moves : Float_Vectors.Vector;
         Bottom : Float := Multi_Top;
         Low, High, Used, Y : Float := 0.0;
         Column : Positive := 1;
         Column_Fragments : array (1 .. 64) of Natural := [others => 0];
         function Forced (K : Positive) return Boolean is (Forced_Rows.Contains (Index_Of (K)));
         function Columns_For (Limit : Float) return Positive is
            Count : Positive := 1;
            Filled : Float := 0.0;
         begin
            for K in 1 .. Heights.Last_Index loop
               if Filled > 0.0 and then (Forced (K) or else Filled + Gaps (K) + Heights (K) > Limit) then
                  Count := Count + 1;
                  Filled := Heights (K);
               else
                  Filled := Filled + (if Filled > 0.0 then Gaps (K) else 0.0) + Heights (K);
               end if;
            end loop;
            return Count;
         end Columns_For;
      begin
         if First > Result.Rows.Last_Index then
            return Multi_Top;
         end if;
         for I in First .. Result.Rows.Last_Index loop
            Row_Moves.Append (0.0);
            if In_Columns (I) then
               declare
                  Row : Line renames Result.Rows (I);
                  Before : constant Natural := (if Index_Of.Is_Empty then 0 else Index_Of.Last_Element);
                  Starts : constant Boolean := Before = 0 or else Row.Y <= Result.Rows (Before).Y;
               begin
                  if Starts and then Before /= 0 then
                     Column := Column + 1;
                  end if;
                  Index_Of.Append (I);
                  Gaps.Append (if Starts then 0.0
                               else Float'Max (0.0, Row.Y - (Result.Rows (Before).Y + Result.Rows (Before).Height)));
                  Heights.Append (Row.Height);
                  Old_Columns.Append (Float (Column));
                  Bottom := Float'Max (Bottom, Row.Y + Row.Height);
                  Low := Float'Max (Low, Row.Height);
                  High := High + Gaps.Last_Element + Row.Height;
               end;
            end if;
         end loop;
         if Index_Of.Is_Empty then
            return Multi_Top;
         end if;
         if not Multi_Balance or else Column_Floated then
            return Bottom;
         end if;
         for Step in 1 .. 40 loop
            declare
               Middle : constant Float := (Low + High) / 2.0;
            begin
               if Columns_For (Middle) <= Multi_Count then
                  High := Middle;
               else
                  Low := Middle;
               end if;
            end;
         end loop;
         Column := 1;
         Bottom := Multi_Top;
         Column_Fragments := [others => 0];
         for K in 1 .. Heights.Last_Index loop
            declare
               Row : Line renames Result.Rows (Index_Of (K));
               Move : Float;
            begin
               if Used > 0.0 and then (Forced (K) or else Used + Gaps (K) + Heights (K) > High + 0.001) then
                  Column := Column + 1;
                  Used := 0.0;
               end if;
               Y := Multi_Top + Used + (if Used > 0.0 then Gaps (K) else 0.0);
               Used := Y - Multi_Top + Heights (K);
               Move := (Float (Column) - Old_Columns (K)) * Multi_Step;
               Moves.Append (Move);
               Row_Moves.Replace_Element (Index_Of (K) - First + 1, Move);
               Row.X := Row.X + Move;
               Row.Baseline := Y + (Row.Baseline - Row.Y);
               Row.Y := Y;
               if Column_Fragments (Column) = 0 then
                  Column_Fragments (Column) := New_Fragment
                    (Multi_X + Float (Column - 1) * Multi_Step, Multi_Step - Multi_Gap, Multi_Outer_Fragment);
               end if;
               Row.Fragment := Column_Fragments (Column);
               Bottom := Float'Max (Bottom, Y + Heights (K));
            end;
         end loop;
         --  Boxes inside the columns move with their first row.
         for I in reverse 1 .. Result.Decorations.Last_Index loop
            declare
               D : Box renames Result.Decorations.Reference (I);
            begin
               exit when D.First_Row < First;
               if D.First_Row - First + 1 <= Row_Moves.Last_Index then
                  D.X := D.X + Row_Moves (D.First_Row - First + 1);
                  if D.Fragment /= 0 and then D.Fragment /= Multi_Outer_Fragment then
                     D.Fragment := Result.Rows (D.First_Row).Fragment;
                  end if;
               end if;
            end;
         end loop;
         return Bottom;
      end Balance_Columns;

      --  A break: to the next column, or to the next page (Whole, or after
      --  the last column), where the columns start again at its top.
      procedure Break_Page (Whole : Boolean := False) is
         --  Where in its column the text is laid out (a float's place in it),
         --  kept in the next.
         Shift : constant Float := (if Multi_Root /= 0 then Column_X - Column_Base else 0.0);
         Old_Base : constant Float := (if Multi_Root /= 0 then Column_Base else 0.0);
         --  Columns inside the region: the next column, and, once the region
         --  goes on, the columns again there, from its top.
         Region_Columns : constant Boolean :=
           Region_Root /= 0 and then Abs_Level = Region_Abs_Level and then Multi_Root /= 0 and then In_Column
           and then Multi_Float = 0;
         --  Where the text is in the region (a float's place in it).
         Region_Shift : constant Float := Column_X - Region_X;
         Old_Region_X : constant Float := Region_X;
         procedure Next_Column is
         begin
            Multi_Col := Multi_Col + 1;
            Current_Fragment := New_Fragment (Column_Base, Multi_Step - Multi_Gap, Multi_Outer_Fragment);
            Column_X := Column_Base + Shift;
            if Float_Root /= 0 and then Multi_Float = 0 then
               Float_X := Float_X + Column_Base - Old_Base;
            end if;
            Top := Multi_Top;
         end Next_Column;
         --  The region moved on (to the next page, or region): where the
         --  text is laid out there, and the columns in it again.
         procedure Region_Moved (Jumped : Boolean := False) is
         begin
            if Region_Columns then
               declare
                  Content : constant Float := Float'Max (1.0, Region_W - Multi_Left_Edge - Multi_Right_Edge);
               begin
                  Multi_Step := (Content - Float (Multi_Count - 1) * Multi_Gap) / Float (Multi_Count) + Multi_Gap;
                  Multi_X := Region_X + Multi_Left_Edge;
                  Saved_X := Region_X;
                  Saved_W := Region_W;
                  Multi_Col := 1;
                  if Jumped then
                     --  In the next region's fragment.
                     Multi_Outer_Fragment := Current_Fragment;
                  end if;
                  Current_Fragment := New_Fragment (Multi_X, Multi_Step - Multi_Gap, Multi_Outer_Fragment);
                  Column_X := Multi_X + Shift;
                  if Float_Root /= 0 and then Multi_Float = 0 then
                     Float_X := Float_X + Multi_X - Old_Base;
                  else
                     W := Multi_Step - Multi_Gap;
                  end if;
                  Multi_Top := Top;
                  Multi_Page_First := Result.Rows.Last_Index + 1;
                  Column_Floated := Float_Root /= 0;
                  Cap_Columns;
               end;
            else
               Column_X := Region_X + Region_Shift;
               if Float_Root /= 0 then
                  Float_X := Float_X + Region_X - Old_Region_X;
               else
                  W := Region_W;
               end if;
            end if;
            --  The floats of the region left are not in this one.
            Region_First_Float := Floats.Last_Index;
         end Region_Moved;
      begin
         if Multi_Depth > 0 and then Multi_Root /= 0 and then In_Column and then Abs_Root = 0 then
            --  Columns inside columns: the next inner column, or once they
            --  are all full, the outer columns' break, and the inner columns
            --  again from where that leaves the text.
            if not Whole and then Multi_Col < Multi_Count then
               Next_Column;
               return;
            end if;
            declare
               Inner : Multi_State := Current_Multi;
               Float_Inside : constant Boolean := Float_Root /= 0 and then Multi_Float = 0;
               Old_Inner_Base : constant Float := Column_Base;
               Kept_Float_X : constant Float := Float_X;
               Kept_W : constant Float := W;
            begin
               Add_Rules (Rows_Bottom);
               Pop_Multi;
               Column_X := Inner.Saved_X_Of;
               W := Inner.Saved_W_Of;
               Break_Page (Whole);
               Inner.Saved_X_Of := Column_X;
               Inner.Saved_W_Of := W;
               Push_Multi;
               Set_Multi (Inner);
               declare
                  Content : constant Float := Float'Max (1.0, W - Multi_Left_Edge - Multi_Right_Edge);
               begin
                  Multi_Step := (Content - Float (Multi_Count - 1) * Multi_Gap) / Float (Multi_Count) + Multi_Gap;
               end;
               Multi_X := Column_X + Multi_Left_Edge;
               Multi_Col := 1;
               Multi_Top := Top;
               Multi_Page_First := Result.Rows.Last_Index + 1;
               Multi_Outer_Fragment := Current_Fragment;
               Current_Fragment := New_Fragment (Multi_X, Multi_Step - Multi_Gap, Multi_Outer_Fragment);
               Column_X := Multi_X + Shift;
               if Float_Inside then
                  Float_X := Kept_Float_X + Multi_X - Old_Inner_Base;
                  W := Kept_W;
               else
                  W := Multi_Step - Multi_Gap;
               end if;
               Column_Floated := Float_Inside;
               Cap_Columns;
            end;
            return;
         end if;
         if Region_Columns and then not Whole and then Multi_Col < Multi_Count then
            Next_Column;
            return;
         elsif Region_Columns then
            Add_Rules (Rows_Bottom);
         end if;
         if Region_Root /= 0 and then Abs_Level = Region_Abs_Level then
            if Region_Bounded and then Result.Pages < Region_End_Page then
               --  On in the same region, taller than its page: on the next.
               Result.Pages := Result.Pages + 1;
               Top := Restart;
               Region_Top := Top;
               Region_Bottom := (if Result.Pages = Region_End_Page then Region_End_Top else H);
               Region_Moved;
            elsif Region_Bounded and then Measuring then
               --  The first pass: what the holding region has no room for
               --  goes on beyond it, and is not kept.
               Result.Pages := Result.Pages + 1;
               Top := Restart;
               Region_Top := Top;
               Region_Bounded := False;
               Region_Bottom := 0.0;
               Home_Left := True;
               Region_Moved;
            elsif Region_Bounded then
               --  On in the flow's next region, where it is.
               if Region_At = 1 then
                  Region_Home_Row := Result.Rows.Last_Index;
                  Region_Jump_Row := Result.Rows.Last_Index + 1;
                  Region_Jump_Box := Result.Decorations.Last_Index + 1;
                  Home_Left := True;
               else
                  Ends.Include (Region_Node_At, (Result.Pages, Top, Past => True));
               end if;
               Region_At := Region_At + 1;
               Region_Node_At := Region_Node (Region_Flow, Region_At);
               declare
                  F : constant Frame := Places (Region_Node_At);
                  Next : constant Natural := Region_Node (Region_Flow, Region_At + 1);
               begin
                  Result.Pages := F.Page;
                  Top := F.Y;
                  Region_Top := F.Y;
                  Region_X := F.X;
                  Region_W := F.Width;
                  Current_Fragment := New_Fragment (F.X, F.Width, Region_Outer_Fragment, Jumped => True);
                  Region_Bounded := F.Height > 0.0 and then Next /= 0 and then Places.Contains (Next);
                  Region_End_Page := F.Last_Page;
                  Region_End_Top := F.Last_Top;
                  Region_Bottom := (if not Region_Bounded then 0.0 elsif F.Last_Page = F.Page then F.Last_Top else H);
               end;
               Region_Moved (Jumped => True);
            elsif Abs_Root = 0 and then not Doc.Fixed then
               --  The last region grows onto the next page, where it is.
               Result.Pages := Result.Pages + 1;
               Top := Restart;
               Region_Top := Top;
               Region_Moved;
            end if;
            return;
         elsif Abs_Root /= 0 then
            --  An absolutely positioned box breaks nowhere.
            return;
         elsif Multi_Root /= 0 and then not Whole and then Multi_Col < Multi_Count then
            Next_Column;
         else
            if Multi_Root /= 0 then
               Add_Rules (Rows_Bottom);
            end if;
            Result.Pages := Result.Pages + 1;
            Top := Restart;
            if Multi_Root /= 0 then
               Multi_Col := 1;
               Current_Fragment := New_Fragment (Multi_X, Multi_Step - Multi_Gap, Multi_Outer_Fragment);
               Column_X := Multi_X + Shift;
               if Float_Root /= 0 and then Multi_Float = 0 then
                  Float_X := Float_X + Multi_X - Old_Base;
               end if;
               Multi_Top := Top;
               Multi_Page_First := Result.Rows.Last_Index + 1;
               Column_Floated := Float_Root /= 0 and then Multi_Float = 0;
               Cap_Columns;
            end if;
         end if;
      end Break_Page;

      --  Lay A's content out in columns: column-count of them, or as many of
      --  column-width as fit (at most column-count), sharing its content box
      --  with column-gap between them. Fewer than two leave it a block.
      procedure Start_Multi (A : Positive) is
         S : Computed renames Doc.Info (A).Style;
         Left_Edge : constant Float := Inset (A, True) + S.Border.Left + S.Padding.Left;
         Content : constant Float :=
           Float'Max (1.0, W - Left_Edge - Inset (A, False) - S.Border.Right - S.Padding.Right);
         Gap : constant Float := Float'Min (Content / 2.0, (if S.Column_Gap >= 0.0 then S.Column_Gap else S.Size));
         Count : Natural := S.Columns;
      begin
         if S.Column_Width > 0.0 then
            Count := Natural'Max
              (1, Natural (Float'Floor (Float'Min (64.0, (Content + Gap) / (S.Column_Width + Gap)))));
            if S.Columns > 0 then
               Count := Natural'Min (Count, S.Columns);
            end if;
         end if;
         Count := Natural'Min (Count, Natural (Float'Floor (Float'Min (64.0, (Content + Gap) / (1.0 + Gap)))));
         if Count < 2 then
            return;
         end if;
         Flush;
         if Multi_Root /= 0 then
            Push_Multi;
         end if;
         Multi_Float := Float_Root;
         Multi_Saved_Stop := Column_Stop;
         Multi_Root := A;
         Multi_Left_Edge := Left_Edge;
         Multi_Right_Edge := Inset (A, False) + S.Border.Right + S.Padding.Right;
         Multi_Count := Count;
         Multi_Col := 1;
         Multi_Gap := Gap;
         Multi_Step := (Content - Float (Count - 1) * Gap) / Float (Count) + Gap;
         Multi_X := Column_X + Left_Edge;
         Multi_Top := Top;
         Multi_Page_First := Result.Rows.Last_Index + 1;
         --  In an absolutely positioned box, which breaks nowhere, the
         --  columns are always balanced.
         Multi_Balance := not S.Fill_Auto or else Abs_Root /= 0;
         Multi_First_Float := Floats.Last_Index;
         Multi_Abs_Level := Abs_Level;
         Column_Floated := False;
         Placed_Rows.Clear;
         Saved_W := W;
         Saved_X := Column_X;
         W := Multi_Step - Gap;
         Column_X := Multi_X;
         Column_Stop := A;
         Previous_First := 0;
         Multi_Outer_Fragment := Current_Fragment;
         Current_Fragment := New_Fragment (Multi_X, W, Multi_Outer_Fragment);
         Column_Run := Column_Run + 1;
         Multi_Run := Column_Run;
         Cap_Columns;
      end Start_Multi;

      --  The columns end: balanced on their last page, the box's content
      --  ending below them.
      --  Below the floats in the columns on this page, which are left there.
      function Below_Column_Floats (Bottom : Float) return Float is
         Result_Bottom : Float := Bottom;
      begin
         for I in Multi_First_Float + 1 .. Floats.Last_Index loop
            if Floats (I).Page = Result.Pages and then Floats (I).Column /= 0 then
               Result_Bottom := Float'Max (Result_Bottom, Floats (I).Bottom);
            end if;
         end loop;
         Floats.Set_Length (Ada.Containers.Count_Type (Multi_First_Float));
         return Result_Bottom;
      end Below_Column_Floats;

      procedure End_Multi is
         Bottom : Float;
      begin
         Run := 0.0;
         Bottom := Below_Column_Floats (Balance_Columns);
         Measure_Columns (Bottom);
         Add_Rules (Bottom);
         W := Saved_W;
         Column_X := Saved_X;
         Column_Stop := Multi_Saved_Stop;
         Multi_Root := 0;
         Current_Fragment := Multi_Outer_Fragment;
         Top := Bottom;
         Previous_First := 0;
         if Multi_Depth > 0 then
            --  Back in the columns around them, which their rows now keep
            --  from being spread (they are balanced by height instead).
            Pop_Multi;
            Column_Floated := True;
         end if;
      end End_Multi;

      --  column-span: all: the columns so far end, balanced, and A takes the
      --  box's whole content width below them.
      procedure Pause_Columns (A : Positive) is
         Bottom : Float;
      begin
         Run := 0.0;
         Bottom := Below_Column_Floats (Balance_Columns);
         Measure_Columns (Bottom);
         Add_Rules (Bottom);
         Top := Bottom;
         Paused_Root := Multi_Root;
         Span_Node := A;
         Current_Fragment := Multi_Outer_Fragment;
         W := Float (Multi_Count) * Multi_Step - Multi_Gap;
         Column_X := Multi_X;
         Previous_First := 0;
         Paused_Nested := Multi_Depth > 0;
         if Paused_Nested then
            --  In the outer columns, across the inner ones' box: it breaks
            --  as they do, and the inner ones start again below it there.
            Paused_Inner := Current_Multi;
            Pop_Multi;
         else
            Multi_Root := 0;
         end if;
      end Pause_Columns;

      --  The columns start again below the spanning box.
      procedure Resume_Columns is
      begin
         Flush;
         if Paused_Nested then
            --  Where the spanning box left the text in the outer columns.
            Push_Multi;
            Set_Multi (Paused_Inner);
            Multi_X := Column_X;
            Saved_X := Column_X - Multi_Left_Edge;
            Multi_Outer_Fragment := Current_Fragment;
            Paused_Nested := False;
         end if;
         Multi_Root := Paused_Root;
         Paused_Root := 0;
         Span_Node := 0;
         Multi_Col := 1;
         Multi_Top := Top;
         Multi_Page_First := Result.Rows.Last_Index + 1;
         Multi_First_Float := Floats.Last_Index;
         Column_Floated := False;
         W := Multi_Step - Multi_Gap;
         Column_X := Multi_X;
         Previous_First := 0;
         Current_Fragment := New_Fragment (Multi_X, W, Multi_Outer_Fragment);
         Column_Run := Column_Run + 1;
         Multi_Run := Column_Run;
         Cap_Columns;
      end Resume_Columns;

      --  A region holding its flow's content lays it out in its content box,
      --  as tall as its height; what does not fit goes on in the flow's next
      --  region, where the first pass found it, and the last region grows to
      --  hold the rest. One that would not fit on its page whole starts the
      --  next.
      procedure Start_Region (A : Positive) is
         S : Computed renames Doc.Info (A).Style;
         Left : constant Float := Inset (A, True) + S.Border.Left + S.Padding.Left;
         Right : constant Float := Inset (A, False) + S.Border.Right + S.Padding.Right;
         Second : constant Natural := Region_Node (Doc.Info (A).Region, 2);
      begin
         Flush;
         Region_Height := Float'Max (0.0, Region_Want (S));
         if Abs_Root /= 0 or else Doc.Fixed then
            Region_Height := Float'Min (Region_Height, Page_End - Restart);
         end if;
         if Region_Height > 0.0 and then Abs_Root = 0 and then not Doc.Fixed and then Top > Restart
           and then Region_Height <= Page_End - Restart and then Top + Region_Height > Page_End
         then
            Result.Pages := Result.Pages + 1;
            Top := Restart;
            Open (Open_Count) := (Open (Open_Count) with delta Y => Top, Page => Result.Pages);
         end if;
         Region_Root := A;
         Region_Flow := Doc.Info (A).Region;
         Region_At := 1;
         Region_Node_At := A;
         Region_Saved_W := W;
         Region_Saved_X := Column_X;
         Region_Saved_Stop := Column_Stop;
         Region_Abs_Level := Abs_Level;
         Column_X := Column_X + Left;
         W := Float'Max (1.0, W - Left - Right);
         Region_X := Column_X;
         Region_W := W;
         Region_First_Float := Floats.Last_Index;
         Region_Start_Float := Floats.Last_Index;
         Column_Stop := A;
         Region_Outer_Fragment := Current_Fragment;
         Current_Fragment := New_Fragment (Column_X, W, Region_Outer_Fragment);
         Region_Top := Top;
         Region_Bounded := Region_Height > 0.0 and then Doc.Info (A).Region_Count > 1
           and then (Measuring or else (Second /= 0 and then Places.Contains (Second)));
         Home_Bounded := Region_Bounded;
         Span (Top, Region_Height, Home_End_Page, Home_End_Top);
         Region_End_Page := Home_End_Page;
         Region_End_Top := Home_End_Top;
         Region_Fit := S.Height <= 0.0 and then S.Max_Height > 0.0;
         Home_Left := False;
         Region_Bottom := (if not Region_Bounded then 0.0 elsif Home_End_Page = Result.Pages then Home_End_Top else H);
         Region_Home_Row := 0;
         Previous_First := 0;
      end Start_Region;

      --  The holding region is left: as tall as its height, unless it grew,
      --  and the flow's other regions keep where the flow went on in them.
      procedure End_Region is
      begin
         --  Its floats are left with it: what is after it does not wrap
         --  beside them, here or on the pages of its other regions.
         --  A region grows to hold its floats too.
         for I in Region_First_Float + 1 .. Floats.Last_Index loop
            if Floats (I).Page = Result.Pages and then Floats (I).Column = 0 then
               Top := Float'Max (Top, Floats (I).Bottom);
            end if;
         end loop;
         if Floats.Last_Index > Region_Start_Float then
            Floats.Set_Length (Ada.Containers.Count_Type (Region_Start_Float));
         end if;
         if Region_At > 1 then
            Ends.Include (Region_Node_At, (Result.Pages, Top, Past => False));
            Jumped_Rows.Append (Index_Span'(Region_Jump_Row, Result.Rows.Last_Index));
            Jumped_Boxes.Append (Index_Span'(Region_Jump_Box, Result.Decorations.Last_Index));
            Region_Box_Last := Region_Home_Row;
         end if;
         if Home_Bounded and then not (Region_Fit and then not Home_Left) then
            --  As tall as its height (or max-height, the flow going on past it).
            Result.Pages := Home_End_Page;
            Top := Home_End_Top;
            Run := 0.0;
         elsif Region_Height > 0.0 and then not Region_Fit
           and then (Result.Pages < Home_End_Page or else (Result.Pages = Home_End_Page and then Top < Home_End_Top))
         then
            --  At least as tall as its height, onto the page where that ends.
            Result.Pages := Home_End_Page;
            Top := Home_End_Top;
         end if;
         W := Region_Saved_W;
         Column_X := Region_Saved_X;
         Column_Stop := Region_Saved_Stop;
         Current_Fragment := Region_Outer_Fragment;
         Region_Root := 0;
         Region_At := 0;
         Region_Bottom := 0.0;
         Region_Bounded := False;
         Home_Bounded := False;
         Previous_First := 0;
      end End_Region;

      --  break-inside: avoid on a box: one that runs onto a later page from a
      --  page it shares with what precedes it starts the next page instead,
      --  if it fits there whole. Its rows keep their spacing; a margin a page
      --  break dropped inside it stays dropped.
      procedure Keep_Whole (E : Open_Box) is
         First : constant Positive := E.First_Row;
         Last : constant Positive := Result.Rows.Last_Index;
         Page : constant Positive := Result.Rows (First).Page;
         Above : constant Float :=
           (if E.Page = Page and then not E.Waiting then Float'Max (0.0, Result.Rows (First).Y - E.Y) else 0.0);
         Below : constant Float := Float'Max (0.0, Top - (Result.Rows (Last).Y + Result.Rows (Last).Height));
         Start : constant Float := Clone_Edge (Open_Count - 1, False);
         Total : Float := Above + Below;
         Y : Float;
         function Gap (I : Positive) return Float is
           (if I > First and then Result.Rows (I).Page = Result.Rows (I - 1).Page
            then Float'Max (0.0, Result.Rows (I).Y - (Result.Rows (I - 1).Y + Result.Rows (I - 1).Height)) else 0.0);
      begin
         if Result.Rows (Last).Page = Page or else Result.Rows (First - 1).Page /= Page or else Multi_Root /= 0
           or else Abs_Root /= 0 or else Region_Root /= 0
           or else (for some I in First .. Last => Jumped (Jumped_Rows, I))
         then
            return;
         end if;
         for I in First .. Last loop
            Total := Total + Gap (I) + Result.Rows (I).Height;
         end loop;
         if Start + Total > H - Clone_Edge (Open_Count - 1, True) then
            return;
         end if;
         Y := Start + Above;
         for I in First .. Last loop
            declare
               Row : Line renames Result.Rows (I);
               Spacing : constant Float := Gap (I);
            begin
               Y := Y + Spacing;
               Row.Page := Page + 1;
               Row.Baseline := Y + (Row.Baseline - Row.Y);
               Row.Y := Y;
               Y := Y + Row.Height;
            end;
         end loop;
         Result.Pages := Page + 1;
         Top := Y + Below;
      end Keep_Whole;

      --  The containing block of a positioned box: the padding box of the
      --  nearest positioned box around it, where it is on this page, or
      --  the page.
      procedure Containing (X, Y, Width, Height : out Float) is
      begin
         for I in reverse 1 .. Open_Count loop
            declare
               S : Computed renames Doc.Info (Open (I).Node).Style;
            begin
               if S.Position /= Static_Position then
                  X := Open (I).X + S.Border.Left;
                  Y := (if Open (I).Page = Result.Pages then Open (I).Y + S.Border.Top else 0.0);
                  Width := Float'Max (0.0, Open (I).Width - S.Border.Left - S.Border.Right);
                  Height := (if S.Height > 0.0 then S.Height + S.Padding.Top + S.Padding.Bottom
                             else Float'Max (0.0, H - Y));
                  return;
               end if;
            end;
         end loop;
         X := 0.0;
         Y := 0.0;
         Width := Page_W;
         Height := H;
      end Containing;

      --  Open the absolutely positioned box A: out of the flow, at its
      --  offsets in its containing block, or where it would have stood for
      --  those that are auto; as wide as its width, or as both horizontal
      --  offsets leave, or shrunk to its content. It does not break across
      --  pages.
      procedure Start_Absolute (A : Positive) is
         S : Computed renames Doc.Info (A).Style;
         Margins : constant Float := S.Margin.Left + S.Margin.Right;
         Edges_Of : constant Float := S.Padding.Left + S.Padding.Right + S.Border.Left + S.Border.Right;
         Static_X : Float;
         CX, CY, CW, CH, Left_Edge, Width_Of, Y : Float;
         --  The flow's top and margin, kept for it to go on from: the
         --  margins on either side of the box still collapse.
         Flow_Top : constant Float := Top;
         Flow_Run : constant Float := Run;
      begin
         Flush;
         --  Inside another: its state kept for once this one is left.
         if Abs_Root /= 0 then
            Abs_Depth := Abs_Depth + 1;
            Abs_Outer (Abs_Depth) :=
              (Abs_Root, Abs_Right, Abs_Shrinks, Abs_Saved_Avoid, Abs_Width, Abs_Saved_Top, Abs_Saved_W, Abs_Saved_X,
               Abs_Saved_Run, Abs_X, Abs_Saved_Stop, Abs_Saved_First, Abs_First_Float, Abs_First_Row, Abs_First_Box);
         end if;
         Static_X := Column_X + Inset (A, True) - S.Margin.Left;
         Containing (CX, CY, CW, CH);
         Left_Edge := (if S.Placed (Left) then CX + S.Offset.Left elsif S.Placed (Right) then CX else Static_X);
         Abs_Shrinks := S.Width <= 0.0 and then not (S.Placed (Left) and then S.Placed (Right));
         Width_Of :=
           (if S.Width > 0.0 then S.Width + Edges_Of + Margins
            elsif S.Placed (Left) and then S.Placed (Right) then CW - S.Offset.Left - S.Offset.Right
            else CX + CW - Left_Edge - (if S.Placed (Right) then S.Offset.Right else 0.0));
         --  Placed past its containing block's right edge: as wide as the
         --  page leaves it, not a pixel (its content's width, in CSS).
         if Width_Of < 1.0 and then S.Width <= 0.0 then
            Width_Of := Page_W - Left_Edge;
         end if;
         Width_Of := Float'Max (1.0, Width_Of);
         Abs_Right := S.Placed (Right) and then not S.Placed (Left);
         if Abs_Right then
            Left_Edge := CX + CW - S.Offset.Right - Width_Of;
         end if;
         Y := (if S.Placed (Styles.Top) then CY + S.Offset.Top
               elsif S.Placed (Bottom) and then S.Height > 0.0
               then CY + CH - S.Offset.Bottom - S.Height - S.Padding.Top - S.Padding.Bottom - S.Border.Top
                    - S.Border.Bottom - S.Margin.Top - S.Margin.Bottom
               else Top);
         Abs_Saved_Top := Flow_Top;
         Abs_Saved_Run := Flow_Run;
         Abs_First_Float := Floats.Last_Index;
         Abs_X := Left_Edge;
         Abs_Saved_W := W;
         Abs_Saved_X := Column_X;
         Abs_Saved_Stop := Column_Stop;
         Abs_Saved_First := Previous_First;
         Abs_Saved_Avoid := Previous_Avoid;
         Abs_Root := A;
         Abs_Width := Width_Of;
         Abs_First_Row := Result.Rows.Last_Index + 1;
         Abs_First_Box := Result.Decorations.Last_Index + 1;
         Column_Stop := Doc.Tree (A).Parent;
         Column_X := Left_Edge;
         W := Width_Of;
         Top := Y + S.Margin.Top;
         Run := 0.0;
         Previous_First := 0;
      end Start_Absolute;

      --  Close the absolutely positioned box once it is left: shrink it to
      --  its content, from its right edge when only right is set, and go on
      --  in the flow where it left off.
      procedure End_Absolute is
         S : Computed renames Doc.Info (Abs_Root).Style;
         Used, Spare : Float := 0.0;
      begin
         if Abs_Shrinks and then Abs_First_Row <= Result.Rows.Last_Index then
            for I in Abs_First_Row .. Result.Rows.Last_Index loop
               if not Jumped (Jumped_Rows, I) then
                  Used := Float'Max (Used, Result.Rows (I).X - Column_X + Result.Rows (I).Width);
               end if;
            end loop;
            Used := Used + S.Margin.Right + S.Padding.Right + S.Border.Right;
            Spare := Float'Max (0.0, Abs_Width - Used);
            for I in Abs_First_Box .. Result.Decorations.Last_Index loop
               if not Jumped (Jumped_Boxes, I) then
                  declare
                     D : Box renames Result.Decorations.Reference (I);
                  begin
                     D.Width := Float'Max (0.0, D.Width - Spare);
                     if Abs_Right then
                        D.X := D.X + Spare;
                     end if;
                  end;
               end if;
            end loop;
            if Abs_Right then
               for I in Abs_First_Row .. Result.Rows.Last_Index loop
                  if not Jumped (Jumped_Rows, I) then
                     Result.Rows.Reference (I).X := Result.Rows (I).X + Spare;
                  end if;
               end loop;
            end if;
         end if;
         Abs_Root := 0;
         Top := Abs_Saved_Top;
         W := Abs_Saved_W;
         Column_X := Abs_Saved_X;
         Column_Stop := Abs_Saved_Stop;
         Previous_First := Abs_Saved_First;
         Previous_Avoid := Abs_Saved_Avoid;
         Run := Abs_Saved_Run;
         if Multi_Root /= 0 then
            for I in Abs_First_Row .. Result.Rows.Last_Index loop
               Placed_Rows.Include (I);
            end loop;
         end if;
         --  Its floats are left with it.
         while Floats.Last_Index > Abs_First_Float loop
            Floats.Delete_Last;
         end loop;
         --  The box around it goes on.
         if Abs_Depth > 0 then
            declare
               O : constant Abs_State := Abs_Outer (Abs_Depth);
            begin
               Abs_Root := O.Root;
               Abs_Right := O.Right;
               Abs_Shrinks := O.Shrinks;
               Abs_Saved_Avoid := O.Saved_Avoid;
               Abs_Width := O.Width;
               Abs_Saved_Top := O.Saved_Top;
               Abs_Saved_W := O.Saved_W;
               Abs_Saved_X := O.Saved_X;
               Abs_Saved_Run := O.Saved_Run;
               Abs_X := O.X;
               Abs_Saved_Stop := O.Saved_Stop;
               Abs_Saved_First := O.Saved_First;
               Abs_First_Float := O.First_Float;
               Abs_First_Row := O.First_Row;
               Abs_First_Box := O.First_Box;
            end;
            Abs_Depth := Abs_Depth - 1;
         end if;
      end End_Absolute;

      --  A relatively positioned box, once laid out, moves by its offsets:
      --  its rows and the boxes inside it.
      procedure Shift_Relative (E : Open_Box) is
         S : Computed renames Doc.Info (E.Node).Style;
         DX : constant Float := (if S.Placed (Left) then S.Offset.Left
                                 elsif S.Placed (Right) then -S.Offset.Right else 0.0);
         DY : constant Float := (if S.Placed (Styles.Top) then S.Offset.Top
                                 elsif S.Placed (Bottom) then -S.Offset.Bottom else 0.0);
      begin
         if DX = 0.0 and then DY = 0.0 then
            return;
         end if;
         for I in E.First_Row .. Result.Rows.Last_Index loop
            if not Jumped (Jumped_Rows, I) then
               declare
                  R : Line renames Result.Rows.Reference (I);
               begin
                  R.X := R.X + DX;
                  R.Y := R.Y + DY;
                  R.Baseline := R.Baseline + DY;
               end;
            end if;
         end loop;
         for I in E.First_Box .. Result.Decorations.Last_Index loop
            if not Jumped (Jumped_Boxes, I) then
               Result.Decorations.Reference (I).X := Result.Decorations (I).X + DX;
            end if;
         end loop;
      end Shift_Relative;

      --  Leave the innermost open box: its padding and border below, then its
      --  bottom margin into Run.
      procedure Leave is
         E : constant Open_Box := Open (Open_Count);
         S : Computed renames Doc.Info (E.Node).Style;
         Box_Last : Natural := Result.Rows.Last_Index;
      begin
         if E.Node = Multi_Root then
            End_Multi;
         elsif E.Node = Region_Root then
            End_Region;
            if Region_Box_Last /= 0 then
               Box_Last := Region_Box_Last;
               Region_Box_Last := 0;
            end if;
         end if;
         if S.Padding.Bottom + S.Border.Bottom > 0.0 then
            Flush;
            Top := Top + S.Padding.Bottom + S.Border.Bottom;
         end if;
         if S.Avoid_Split and then E.First_Row in 2 .. Result.Rows.Last_Index then
            Keep_Whole (E);
         end if;
         if E.Index /= 0 then
            declare
               B : Box renames Result.Decorations.Reference (E.Index);
            begin
               B.Last_Row := Box_Last;
               if B.Last_Row >= B.First_Row then
                  B.Below := Float'Max (0.0, Top - (Result.Rows (B.Last_Row).Y + Result.Rows (B.Last_Row).Height));
               end if;
            end;
         end if;
         if S.Position = Relative_Position then
            Shift_Relative (E);
         end if;
         Open_Count := Open_Count - 1;
         Collapse (S.Margin.Bottom);
         if E.Node = Abs_Root then
            End_Absolute;
         elsif E.Node = Float_Root then
            End_Float;
         elsif E.Node = Span_Node then
            Resume_Columns;
         end if;
      end Leave;

      --  Enter the block boxes around Block that start with the paragraph at
      --  Start, outermost first, after leaving those that ended before it.
      procedure Enter (Block : Positive; Start : Positive) is
         Chain : array (1 .. Max_Depth) of Positive;
         Count : Natural := 0;
         N : Natural := Block;
         function Is_Open (A : Positive) return Boolean is (for some I in 1 .. Open_Count => Open (I).Node = A);
         function In_Chain (A : Positive) return Boolean is (for some I in 1 .. Count => Chain (I) = A);
      begin
         while N /= 0 and then Count < Max_Depth loop
            if Doc.Info (N).Style.Display = Block_Box or else N = Block then
               Count := Count + 1;
               Chain (Count) := N;
            end if;
            N := (if N = Root then 0 else Doc.Tree (N).Parent);
         end loop;
         while Open_Count > 0 and then not In_Chain (Open (Open_Count).Node) loop
            Leave;
         end loop;
         for K in reverse 1 .. Count loop
            declare
               A : constant Positive := Chain (K);
               S : Computed renames Doc.Info (A).Style;
            begin
               if not Is_Open (A) and then Doc.Info (A).First + 2 >= Start and then Open_Count < Max_Depth then
                  if S.Span_All and then Multi_Root /= 0 and then Paused_Root = 0 and then In_Column
                    and then Float_Root = Multi_Float
                  then
                     Pause_Columns (A);
                  end if;
                  if S.Clearing /= No_Clear and then Float_Root = 0 then
                     Clear_Past (S.Clearing);
                  end if;
                  if S.Position = Absolute_Position and then Abs_Depth < Abs_Outer'Last and then Paused_Root = 0 then
                     Start_Absolute (A);
                  elsif S.Floating /= No_Float and then Float_Root = 0 and then Paused_Root = 0 then
                     Start_Float (A);
                  end if;
                  if A /= Abs_Root then
                     Collapse (S.Margin.Top);
                  end if;
                  Open_Count := Open_Count + 1;
                  Open (Open_Count) :=
                    (Node => A, First_Row => Result.Rows.Last_Index + 1, X => Column_X + Inset (A, True),
                     Width => Float'Max (0.0, W - Inset (A, True) - Inset (A, False)),
                     First_Box => Result.Decorations.Last_Index + 1, others => <>);
                  if S.Position /= Static_Position then
                     --  Its top is where positioned boxes inside it are placed from.
                     Flush;
                  end if;
                  if Length (S.Background) > 0 or else S.Border /= (others => 0.0) then
                     Result.Decorations.Append
                       (Box'(A, Result.Rows.Last_Index + 1, 0, Column_X + Inset (A, True),
                             Float'Max (0.0, W - Inset (A, True) - Inset (A, False)), 0.0, 0.0,
                             Clone_Edge (Open_Count - 1, False), Clone_Edge (Open_Count - 1, True), Current_Fragment));
                     Open (Open_Count).Index := Result.Decorations.Last_Index;
                  end if;
                  if S.Padding.Top + S.Border.Top > 0.0 then
                     Flush;
                     Top := Top + S.Padding.Top + S.Border.Top;
                  end if;
                  if Doc.Info (A).Holds_Flow and then Region_Root = 0 and then Multi_Root = 0 and then Paused_Root = 0
                    and then Float_Root = 0
                  then
                     Start_Region (A);
                  elsif (S.Columns > 0 or else S.Column_Width > 0.0) and then Paused_Root = 0
                    and then Multi_Depth < Multi_Outer'Last
                  then
                     Start_Multi (A);
                  end if;
               end if;
            end;
         end loop;
         Flush;
      end Enter;

      --  A region the flow goes on in (it holds only its placeholder): its
      --  content box, as tall as its height or, where the flow went on in it,
      --  down to where the flow ends there; the first pass records where it is.
      procedure Region_Space (Start, Last, R : Positive) is
         S : Computed renames Doc.Info (R).Style;
         Left, Width_Of, Height_Of : Float;
         procedure Space (Height_Here : Float) is
         begin
            Result.Rows.Append (Line'(Start - 1, Natural'Min (Text'Last, Last), 1, 0, Result.Pages, Column_X + Left,
                                      Top, Top, Float'Max (0.0, Height_Here), Width_Of, Current_Fragment, False));
         end Space;
      begin
         Previous_First := 0;
         Enter (R, Start);
         Flush;
         Left := Inset (R, True) + S.Border.Left + S.Padding.Left;
         Width_Of := Float'Max (1.0, W - Left - Inset (R, False) - S.Border.Right - S.Padding.Right);
         Height_Of := Float'Max (0.0, Region_Want (S));
         if Abs_Root /= 0 or else Doc.Fixed then
            Height_Of := Float'Min (Height_Of, Page_End - Restart);
         end if;
         if Top > Fresh
           and then (New_Page or else (Height_Of <= Page_End - Restart and then Top + Height_Of > Page_End))
         then
            Break_Page (Whole => New_Page);
         end if;
         New_Page := False;
         New_Column := False;
         New_Region := False;
         declare
            Fit : constant Boolean := S.Height <= 0.0 and then S.Max_Height > 0.0;
            Own : Region_End;
            Last : Region_End;
         begin
            Span (Top, Height_Of, Own.Page, Own.Top);
            if Measuring then
               Places.Include (R, (Result.Pages, Column_X + Left, Top, Width_Of, Height_Of, Result.Rows.Last_Index + 1,
                                   Own.Page, Own.Top));
            end if;
            --  It ends where its height does or the flow does there, whichever
            --  is later; with only a max-height, where the flow ends in it (and
            --  at no height when the flow does not reach it), unless the flow
            --  went on past it.
            if not Ends.Contains (R) then
               Last := (if Fit and then not Measuring then (Result.Pages, Top, False) else Own);
            elsif Fit and then not Ends (R).Past then
               Last := Ends (R);
            elsif Ends (R).Page > Own.Page or else (Ends (R).Page = Own.Page and then Ends (R).Top > Own.Top) then
               Last := Ends (R);
            else
               Last := Own;
            end if;
            if Last.Page > Result.Pages then
               --  A later page: the region reaches each page's end until there.
               Space (Page_End - Top);
               for P in Result.Pages + 1 .. Last.Page loop
                  Result.Pages := P;
                  Top := Restart;
                  Space (if P = Last.Page then Last.Top - Top else Page_End - Top);
               end loop;
               Top := Float'Max (Top, Last.Top);
            else
               Space (Last.Top - Top);
               Top := Float'Max (Top, Last.Top);
            end if;
         end;
         while Open_Count > 0 and then Doc.Info (Open (Open_Count).Node).Limit <= Last loop
            Leave;
         end loop;
         Previous_First := 0;
      end Region_Space;

      function Supports (Point : Natural) return Boolean is (Font.Can_Draw (Point));

      --  While a block's first line is laid out, its nodes as ::first-line
      --  styles them, by node, in Result.Line_Nodes.
      package Line_Maps is new Ada.Containers.Ordered_Maps (Positive, Positive);
      Line_Mode : Boolean := False;
      Line_Map : Line_Maps.Map;
      function Node_Of (N : Positive) return Documents.Nodes.Constant_Reference_Type is
        (if Line_Mode and then Line_Map.Contains (N) then Result.Line_Nodes.Constant_Reference (Line_Map (N))
         else Doc.Info.Constant_Reference (N));

      --  Shaping fonts borrowing the bytes Doc keeps of its own faces, made
      --  once for this layout: Doc is not changed while it runs.
      Max_Book_Shapers : constant := 8;
      Book_Shapers : array (1 .. Max_Book_Shapers) of Indic_Face;
      Book_Shaper_IDs : array (1 .. Max_Book_Shapers) of Natural := [others => 0];
      function Book_Shaper (Face_ID : Natural) return Indic_Face is
      begin
         for I in Book_Shaper_IDs'Range loop
            if Book_Shaper_IDs (I) = Face_ID then
               return Book_Shapers (I);
            elsif Book_Shaper_IDs (I) = 0 then
               Book_Shaper_IDs (I) := Face_ID;
               if Face_ID /= 0 and then Doc.Fonts.Data.Contains (Face_ID) then
                  declare
                     Bytes : constant Embedded.Font_Bytes.Constant_Reference_Type :=
                       Doc.Fonts.Data.Constant_Reference (Face_ID).Constant_Reference;
                     Face : Shaping.Faces.Face;
                  begin
                     if Shaping.Results.Is_Success
                       (Shaping.Faces.From_Borrowed_Bytes (Bytes.Element.all'Unrestricted_Access, Face))
                     then
                        Book_Shapers (I).Font := Shaping.Fonts.Create (Face);
                        Book_Shapers (I).Valid := Shaping.Fonts.Is_Valid (Book_Shapers (I).Font);
                     end if;
                  end;
               end if;
               return Book_Shapers (I);
            end if;
         end loop;
         return (others => <>);
      end Book_Shaper;

      --  Where the maths face is in the chain, 0 where it is not: formulas
      --  are then set without it, as nothing could draw its glyphs.
      function Find_Math_Font return Natural is
      begin
         for N in 1 .. 64 loop
            declare
               Path : constant String := Font.Font_Path (N);
            begin
               exit when Path = "";
               if Path'Length >= Math.Face_File'Length
                 and then Path (Path'Last - Math.Face_File'Length + 1 .. Path'Last) = Math.Face_File
               then
                  return N;
               end if;
            end;
         end loop;
         return 0;
      end Find_Math_Font;
      Math_Font : constant Natural := Find_Math_Font;
      Formula_Face : constant Math.Face_Access := (if Math_Font = 0 then null else Math.Bundled);

      --  Ruby: the part of a ruby element node N's text is in: its base, or
      --  an annotation (rt, rtc) over, under or beside it, as ruby-position
      --  places the first annotation and a second (a later rtc); the ruby
      --  element (Ruby) and the rb, rt or rtc that makes its segment, else N.
      --  No_Part and 0 outside ruby. Beside (inter-character) is over in
      --  vertical text.
      type Ruby_Part is (No_Part, Base_Part, Over_Part, Under_Part, Beside_Part);
      --  Whether the chapter has ruby at all: most have none.
      Has_Ruby : constant Boolean :=
        (for some E of Doc.Tree => not E.Is_Text and then To_String (E.Name) = "ruby");
      procedure Classify (N : Positive; Ruby : out Natural; Part : out Ruby_Part; Segment : out Natural) is
         P : Natural := N;
         Note, Container, Seg : Natural := 0;
      begin
         Ruby := 0;
         Part := No_Part;
         Segment := N;
         if not Has_Ruby then
            return;
         end if;
         for Depth in 1 .. 16 loop
            exit when P = 0 or else P > Doc.Tree.Last_Index;
            if not Doc.Tree (P).Is_Text then
               declare
                  Name : constant String := To_String (Doc.Tree (P).Name);
               begin
                  if Name = "rt" then
                     Note := P;
                     Seg := (if Seg = 0 then P else Seg);
                  elsif Name = "rtc" then
                     Container := P;
                     Seg := (if Seg = 0 then P else Seg);
                  elsif Name = "rb" then
                     Seg := (if Seg = 0 then P else Seg);
                  elsif Name = "ruby" then
                     Ruby := P;
                     exit;
                  end if;
                  exit when Doc.Info (P).Style.Display = Block_Box;
               end;
            end if;
            P := Doc.Tree (P).Parent;
         end loop;
         if Ruby = 0 then
            return;
         end if;
         Segment := (if Seg /= 0 then Seg else N);
         if Note = 0 and then Container = 0 then
            Part := Base_Part;
            return;
         end if;
         declare
            Second : constant Boolean := Container /= 0 and then
              (for some K in Ruby + 1 .. Container - 1 =>
                 Doc.Tree (K).Parent = Ruby and then not Doc.Tree (K).Is_Text
                 and then To_String (Doc.Tree (K).Name) = "rtc");
         begin
            Part := (case Doc.Info (N).Style.Ruby_Side is
                        when Over_Side => Over_Part,
                        when Under_Side => Under_Part,
                        when Inter_Character => (if Vertical then Over_Part else Beside_Part),
                        when Alternate_Side => (if Second then Under_Part else Over_Part));
         end;
      end Classify;

      --  A ruby set as one: its units (clusters or glyphs) in order with
      --  their part, segment, width and place; its pairs of base and
      --  annotations, each pair's widths and how wide it is set. A ruby's
      --  bases and annotations are paired in order (rb with rt) where each
      --  annotation has as many segments as the base, unless ruby-merge is
      --  collapse; else they are one pair.
      Max_Ruby : constant := 256;
      Max_Pairs : constant := 32;
      type Unit_Info is record
         Index : Positive := 1;
         Part : Ruby_Part := No_Part;
         Segment : Natural := 0;
         Width, X : Float := 0.0;
         Pair : Natural := 1;  --  0 for an annotation spanning the pairs.
      end record;
      type Unit_Array is array (1 .. Max_Ruby) of Unit_Info;
      type Pair_Info is record
         Base, Over, Under, Beside, Whole : Float := 0.0;
      end record;
      type Pair_Array is array (1 .. Max_Pairs) of Pair_Info;

      procedure Pair_Up (Units : in out Unit_Array; Count : Natural; Collapse : Boolean;
                         Pairs : out Pair_Array; Pair_Count : out Positive) is
         type Segment_List is array (1 .. Max_Pairs) of Natural;
         Lists : array (Base_Part .. Beside_Part) of Segment_List := [others => [others => 0]];
         Counts : array (Base_Part .. Beside_Part) of Natural := [others => 0];
         Tabular : array (Base_Part .. Beside_Part) of Boolean := [others => False];
         Spans : array (Base_Part .. Beside_Part) of Float := [others => 0.0];
         Total : Float := 0.0;
         function Position (Part : Ruby_Part; Seg : Natural) return Natural is
         begin
            for K in 1 .. Counts (Part) loop
               if Lists (Part) (K) = Seg then
                  return K;
               end if;
            end loop;
            return 0;
         end Position;
      begin
         Pairs := [others => <>];
         for K in 1 .. Count loop
            declare
               U : Unit_Info renames Units (K);
            begin
               if U.Part /= No_Part and then Position (U.Part, U.Segment) = 0 and then Counts (U.Part) < Max_Pairs
               then
                  Counts (U.Part) := Counts (U.Part) + 1;
                  Lists (U.Part) (Counts (U.Part)) := U.Segment;
               end if;
            end;
         end loop;
         --  An annotation with a segment for each base is paired with them;
         --  one with another number of segments spans the whole ruby (Pair 0).
         for P in Over_Part .. Beside_Part loop
            Tabular (P) := not Collapse and then Counts (Base_Part) in 2 .. Max_Pairs - 1
              and then Counts (P) = Counts (Base_Part);
         end loop;
         Tabular (Base_Part) := (for some P in Over_Part .. Beside_Part => Tabular (P));
         Pair_Count := (if Tabular (Base_Part) then Counts (Base_Part) else 1);
         for K in 1 .. Count loop
            declare
               U : Unit_Info renames Units (K);
            begin
               if U.Part = No_Part then
                  U.Pair := 1;
               elsif Tabular (U.Part) then
                  U.Pair := Natural'Max (1, Position (U.Part, U.Segment));
               else
                  U.Pair := (if Pair_Count = 1 then 1 else 0);
               end if;
               if U.Pair = 0 then
                  Spans (U.Part) := (if U.Part = Beside_Part then Float'Max (Spans (U.Part), U.Width)
                                     else Spans (U.Part) + U.Width);
               else
                  case U.Part is
                     when Base_Part => Pairs (U.Pair).Base := Pairs (U.Pair).Base + U.Width;
                     when Over_Part => Pairs (U.Pair).Over := Pairs (U.Pair).Over + U.Width;
                     when Under_Part => Pairs (U.Pair).Under := Pairs (U.Pair).Under + U.Width;
                     when Beside_Part => Pairs (U.Pair).Beside := Float'Max (Pairs (U.Pair).Beside, U.Width);
                     when No_Part => null;
                  end case;
               end if;
            end;
         end loop;
         --  A spanning annotation beside the bases stands after the last.
         Pairs (Pair_Count).Beside := Float'Max (Pairs (Pair_Count).Beside, Spans (Beside_Part));
         for K in 1 .. Pair_Count loop
            Pairs (K).Whole := Float'Max (Pairs (K).Base + Pairs (K).Beside,
                                          Float'Max (Pairs (K).Over, Pairs (K).Under));
            Total := Total + Pairs (K).Whole;
         end loop;
         --  One wider than the pairs widens each alike.
         declare
            Need : constant Float := Float'Max (Spans (Over_Part), Spans (Under_Part));
         begin
            if Need > Total then
               for K in 1 .. Pair_Count loop
                  Pairs (K).Whole := Pairs (K).Whole + (Need - Total) / Float (Pair_Count);
               end loop;
            end if;
         end;
      end Pair_Up;

      --  Whether node N's text is set across in vertical text
      --  (text-combine-upright, which its element has).
      function Combined (N : Positive) return Boolean is
        (Doc.Info (N).Style.Combine
         or else (N <= Doc.Tree.Last_Index and then Doc.Tree (N).Is_Text and then Doc.Tree (N).Parent in 1 .. N - 1
                  and then Doc.Info (Doc.Tree (N).Parent).Style.Combine));

      --  Node N's font size and baseline shift as laid out.
      function Size_Of (N : Positive) return Float is (Node_Of (N).Style.Size);
      function Shift_Of (N : Positive) return Float is (Node_Of (N).Style.Baseline);
      function Align_Of (N : Positive) return Ruby_Alignment is (Node_Of (N).Style.Ruby_Align);

      --  Whether codepoint C of node N stands upright in vertical text.
      function Stands (C : Natural; N : Positive) return Boolean is
        (Vertical and then C > 32 and then not Combined (N)
         and then (case Node_Of (N).Style.Orientation is
                      when Upright_Orientation => True,
                      when Sideways_Orientation => False,
                      when Mixed_Orientation => Books.Vertical.Upright (C)));

      --  How far codepoint C of node N moves the pen along its line: an
      --  upright character of vertical text a whole em, unless Across.
      function Advance (Point : Natural; N : Positive; Index : Natural := 0; Font_Index : Natural := 0)
                        return Float is
         Style : Computed renames Node_Of (N).Style;
         Face : constant Textrender.Font_Style := (if Style.Italic then Textrender.Italic else Textrender.Regular);
         C : constant Natural := (if Point = 9 then 32 else Point);
         Face_ID : constant Natural := Doc.Info (N).Face;
         Key : constant Natural := Embedded.Key (Face_ID, C);
      begin
         Up := Font.Ascent;
         Down := Font.Descent;
         if Guikit.Utf8.Is_Required_Zero_Width_Codepoint (C) or else C = Soft_Hyphen then
            return 0.0;
         elsif Font_Index = Embedded.Book_Font then
            if not Doc.Fonts.Shaped.Contains (Embedded.Glyph_Key (Face_ID, Index)) then
               raise Missing_Font;
            end if;
            declare
               Entry_Data : Embedded.Character_Metrics renames Doc.Fonts.Shaped (Embedded.Glyph_Key (Face_ID, Index));
            begin
               Metric := Entry_Data.Metric;
               Up := Entry_Data.Ascent;
               Down := Entry_Data.Descent;
            end;
         elsif Index /= 0 or else Font_Index /= 0 then
            if Font.Get_Glyph_By_Index (Index, Metric, Font_Index, Face) /= Textrender.Success then
               raise Missing_Font;
            end if;
         elsif Face_ID /= 0 and then Doc.Fonts.Items.Contains (Key) then
            declare
               Entry_Data : Embedded.Character_Metrics renames Doc.Fonts.Items (Key);
            begin
               Metric := Entry_Data.Metric;
               Up := Entry_Data.Ascent;
               Down := Entry_Data.Descent;
            end;
         elsif Font.Get_Glyph (C, Metric, Face) /= Textrender.Success
           and then Font.Get_Glyph (16#FFFD#, Metric, Face) /= Textrender.Success
         then
            raise Missing_Font;
         end if;
         if not Across and then Metric.Advance_X > 0.0 and then Stands (C, N) then
            return Style.Size;
         end if;
         return Metric.Advance_X * Style.Size / Float (Raster_Size) * (if Point = 9 then 4.0 else 1.0);
      end Advance;

      --  Whether glyphs of two nodes come from one face at one size, weight,
      --  slant and baseline, so the face's pair positioning applies between them.
      function Same_Run (A, B : Positive) return Boolean is
        (Doc.Info (A).Face = Doc.Info (B).Face and then Node_Of (A).Style.Size = Node_Of (B).Style.Size
         and then Node_Of (A).Style.Italic = Node_Of (B).Style.Italic
         and then Node_Of (A).Style.Weight = Node_Of (B).Style.Weight
         and then Node_Of (A).Style.Baseline = Node_Of (B).Style.Baseline);

      --  A publisher face's recorded pair positioning, in layout units.
      function Recorded (How : Embedded.Placement; Left, Right : Natural; N : Positive;
                         Found : out Boolean) return Embedded.Offset is
         K : constant Long_Long_Integer := Embedded.Pair_Key (Doc.Info (N).Face, How, Left, Right);
         Scale : constant Float := Node_Of (N).Style.Size / Float (Embedded.Size);
      begin
         Found := Doc.Fonts.Positions.Contains (K);
         if Found then
            return (Doc.Fonts.Positions (K).DX * Scale, Doc.Fonts.Positions (K).DY * Scale);
         end if;
         return (0.0, 0.0);
      end Recorded;

      --  The glyph index of a codepoint in the bundled face, which shaped
      --  ligatures come from; 0 when another font of the chain draws it.
      function Primary_Index (C : Natural) return Natural is
        (if Font.Font_Index_For (C) = 0 then Font.Glyph_Index_For (C) else 0);

      --  Pair kerning in layout units between two codepoints, or a shaped
      --  glyph index in place of either, of node N's face.
      function Kern (Left, Right : Natural; N : Positive; Left_Index, Right_Index : Natural := 0) return Float is
         Scale : constant Float := Node_Of (N).Style.Size / Float (Raster_Size);
         Found : Boolean;
      begin
         --  Upright characters of vertical text are not kerned across.
         if Stands (Left, N) or else Stands (Right, N) then
            return 0.0;
         elsif Doc.Info (N).Face /= 0 then
            return Recorded (Embedded.Kerned, Left, Right, N, Found).DX;
         elsif Left_Index = 0 and then Right_Index = 0 then
            return Font.Kerning (Left, Right) * Scale;
         end if;
         declare
            L : constant Natural := (if Left_Index /= 0 then Left_Index else Primary_Index (Left));
            R : constant Natural := (if Right_Index /= 0 then Right_Index else Primary_Index (Right));
         begin
            return (if L = 0 or else R = 0 then 0.0 else Font.Kerning_By_Index (L, R) * Scale);
         end;
      end Kern;

      --  Where the font puts codepoint C, a mark, on what precedes it in its
      --  grapheme cluster: onto the previous mark when that is attached too
      --  and the font says so, else onto the base. Found with the offset from
      --  the base's origin in layout units, y up. Base_Index is the base's
      --  shaped glyph index, or 0 for its codepoint's.
      procedure Attach
        (Base, Base_Index, Previous : Natural; Previous_Is_Mark : Boolean; Previous_At : Embedded.Offset;
         C : Natural; N : Positive; Found : out Boolean; At_Point : out Embedded.Offset)
      is
         Scale : constant Float := Node_Of (N).Style.Size / Float (Raster_Size);
         DX, DY : Float;
         M : Embedded.Offset;
      begin
         Found := False;
         At_Point := (0.0, 0.0);
         if Doc.Info (N).Face /= 0 then
            if Previous_Is_Mark then
               M := Recorded (Embedded.On_Mark, Previous, C, N, Found);
               if Found then
                  At_Point := (Previous_At.DX + M.DX, Previous_At.DY + M.DY);
                  return;
               end if;
            end if;
            At_Point := Recorded (Embedded.On_Base, Base, C, N, Found);
            return;
         end if;
         declare
            Source : constant Natural := Font.Font_Index_For (C);
            Mark : constant Natural := Font.Glyph_Index_For (C);
            On : constant Natural := (if Base_Index /= 0 then Base_Index else Font.Glyph_Index_For (Base));
         begin
            if Mark = 0 or else Source /= (if Base_Index /= 0 then 0 else Font.Font_Index_For (Base)) then
               return;
            end if;
            if Previous_Is_Mark and then Font.Font_Index_For (Previous) = Source then
               Font.Mark_Offset (Font.Glyph_Index_For (Previous), Mark, Textrender.Mark_To_Mark, Found, DX, DY,
                                 Source);
               if Found then
                  At_Point := (Previous_At.DX + DX * Scale, Previous_At.DY + DY * Scale);
                  return;
               end if;
            end if;
            Font.Mark_Offset (On, Mark, (if Base_Index /= 0 then Textrender.Mark_To_Ligature
                                         else Textrender.Mark_To_Base), Found, DX, DY, Source);
            At_Point := (DX * Scale, DY * Scale);
         end;
      end Attach;

      --  What is drawn for codepoint C at byte Pos of node N: text-transform
      --  and small caps change the codepoint and its size, letter- and
      --  word-spacing its advance.
      type Advances is array (1 .. 3) of Float;
      type Display_Of is record
         Drawn : Styles.Drawn_Points;
         Count : Positive;
         Step, Scale : Float;
         --  Each drawn codepoint's advance.
         Steps : Advances;
      end record;
      --  In vertical text, the presentation form drawn for Code, where the
      --  fonts have it and Code does not lie on its side; otherwise Code.
      function Vertical_Form (Code : Natural; N : Positive) return Natural is
        (if Vertical and then Books.Vertical.Form (Code) /= 0 and then not Combined (N)
           and then Node_Of (N).Style.Orientation /= Sideways_Orientation and then Supports (Books.Vertical.Form (Code))
         then Books.Vertical.Form (Code) else Code);

      function Displayed (Code : Natural; N : Positive; Pos : Positive; Shaped_Index : Natural := 0)
                          return Display_Of is
         C : constant Natural := Vertical_Form (Code, N);
         Index : constant Natural := (if C /= Code then 0 else Shaped_Index);
         Style : Computed renames Node_Of (N).Style;
         Result : Display_Of := ([C, 0, 0], 1, 0.0, 1.0, [others => 0.0]);
         Word_Start : constant Boolean :=
           Pos = 1 or else Pos > Text'Last + 1
           or else (Text (Pos - 1) < Character'Val (128)
                    and then not (Ada.Characters.Handling.Is_Alphanumeric (Text (Pos - 1))
                                  or else Text (Pos - 1) in ''' | '_'));
      begin
         if not Styles.Transforms (Style) then
            Result.Step := Advance (C, N, Index);
            Result.Steps (1) := Result.Step;
            return Result;
         end if;
         Styles.Shown (Style, C, Word_Start, Result.Drawn, Result.Count, Result.Scale);
         --  Greek capital sigma lowercases to the final form at a word's end.
         if Style.Transform = Styles.Lowercase and then C = 16#3A3# and then not Word_Start
           and then (Pos + 2 > Text'Last
                     or else (Text (Pos + 2) < Character'Val (128)
                              and then not Ada.Characters.Handling.Is_Alphanumeric (Text (Pos + 2))))
         then
            Result.Drawn (1) := 16#3C2#;
         end if;
         for K in 1 .. Result.Count loop
            Result.Steps (K) := Advance (Result.Drawn (K), N, (if Result.Count = 1 then Index else 0))
              * Result.Scale;
            Result.Step := Result.Step + Result.Steps (K);
         end loop;
         if Result.Step > 0.0 or else C = 32 then
            Result.Steps (Result.Count) := Result.Steps (Result.Count) + Style.Letter_Spacing
              + (if C = 32 then Style.Word_Spacing else 0.0);
            Result.Step := Result.Step + Style.Letter_Spacing + (if C = 32 then Style.Word_Spacing else 0.0);
         end if;
         return Result;
      end Displayed;

      --  The precomposed syllable of a cluster Text (A .. B - 1) that is a
      --  modern leading and vowel jamo, and a trailing one or none, or an LV
      --  syllable and a trailing jamo; 0 for any other. Unshaped clusters are
      --  drawn as it, as the shaper composes them where it can.
      function Composed_Hangul (A, B : Positive) return Natural is
         Pos : Integer := A;
         Points : array (1 .. 3) of Natural := [others => 0];
         Count : Natural := 0;
      begin
         while Pos < B loop
            if Count = 3 then
               return 0;
            end if;
            Count := Count + 1;
            Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, Points (Count));
         end loop;
         if Count in 2 .. 3 and then Points (1) in 16#1100# .. 16#1112# and then Points (2) in 16#1161# .. 16#1175#
           and then (Count = 2 or else Points (3) in 16#11A8# .. 16#11C2#)
         then
            return 16#AC00# + ((Points (1) - 16#1100#) * 21 + Points (2) - 16#1161#) * 28
              + (if Count = 3 then Points (3) - 16#11A7# else 0);
         elsif Count = 2 and then Points (1) in 16#AC00# .. 16#D7A3# and then (Points (1) - 16#AC00#) mod 28 = 0
           and then Points (2) in 16#11A8# .. 16#11C2#
         then
            return Points (1) + Points (2) - 16#11A7#;
         end if;
         return 0;
      end Composed_Hangul;

      --  A grapheme cluster's advance: its codepoints' less the marks the
      --  font attaches, and its last spacing codepoint.
      procedure Measure (A, B : Positive; N : Positive; Step : out Float; Tail : out Natural) is
         Syllable : constant Natural := Composed_Hangul (A, B);
         Pos : Integer := A;
         C, Base, Previous : Natural := 0;
         Is_Mark, Found : Boolean := False;
         Previous_At, At_Point : Embedded.Offset := (0.0, 0.0);
         At_Byte : Positive := A;
      begin
         Step := 0.0;
         Tail := 0;
         if Syllable /= 0 then
            Step := Displayed (Syllable, N, A).Step;
            Tail := Syllable;
            return;
         end if;
         while Pos < B loop
            At_Byte := Pos;
            Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
            Found := False;
            if Base /= 0 then
               Attach (Base, 0, Previous, Is_Mark, Previous_At, C, N, Found, At_Point);
            end if;
            if Found then
               Previous_At := At_Point;
            else
               Step := Step + Displayed (C, N, At_Byte).Step;
               Base := C;
               Tail := C;
            end if;
            Is_Mark := Found;
            Previous := C;
         end loop;
      end Measure;

      --  Table columns sized by their content, as CSS's automatic table
      --  layout does: each column's widest line (max) and widest word (min),
      --  a cell's CSS width as both, and spanning cells widening the columns
      --  they span. The columns share the row's width, Space: in proportion
      --  to max when every max fits, else from min towards max; Valid is
      --  false when not even the min widths fit.
      Cell_Gap : constant Float := 6.0;
      Grid_Columns : constant := 32;
      type Column_Starts is array (1 .. Grid_Columns + 1) of Float;
      type Grid is record
         Space : Float := -1.0;
         Valid : Boolean := False;
         Starts : Column_Starts := [others => 0.0];
      end record;
      package Grids is new Ada.Containers.Ordered_Maps (Positive, Grid);
      Table_Grids : Grids.Map;

      function Grid_Of (Table : Positive; Space : Float) return Grid is
         Count : constant Natural := Natural'Min (Grid_Columns, Doc.Info (Table).Children);
         type Widths is array (1 .. Grid_Columns) of Float;
         Most, Least : Widths := [others => 0.0];
         Result : Grid := (Space => Space, others => <>);
         --  The cell holding node K, or 0.
         function Cell_Of (K : Positive) return Natural is
            P : Natural := K;
         begin
            while P /= 0 and then Doc.Info (P).Kind /= Documents.Cell loop
               P := Doc.Tree (P).Parent;
            end loop;
            return P;
         end Cell_Of;
         type Extent is record
            Line, Word : Float := 0.0;
         end record;
         package Extents is new Ada.Containers.Ordered_Maps (Positive, Extent);
         Cells : Extents.Map;
         --  The width of the last unbroken piece of the word a cell's text
         --  ended in, and the byte that text ended at: a text node starting
         --  right there continues that word, as <b>un</b>like does.
         type Carry is record
            Tail : Float := 0.0;
            Limit : Natural := 0;
         end record;
         package Carries is new Ada.Containers.Ordered_Maps (Positive, Carry);
         Carried : Carries.Map;
         procedure Widen (Into : in out Widths; First, Span : Positive; Need : Float) is
            Have : Float := 0.0;
            Last : constant Positive := Positive'Min (Count, First + Span - 1);
         begin
            for C in First .. Last loop
               Have := Have + Into (C);
            end loop;
            if Need > Have then
               for C in First .. Last loop
                  Into (C) := Into (C) + (Need - Have) / Float (Last - First + 1);
               end loop;
            end if;
         end Widen;
      begin
         if Count < 2 then
            return Result;
         end if;
         --  The table's nodes follow it in document order, up to the first
         --  whose parent comes before it.
         for K in Table + 1 .. Doc.Info.Last_Index loop
            exit when Doc.Tree (K).Parent < Table;
            declare
               N : Documents.Node renames Doc.Info (K);
               --  Thai: its words break where its patterns allow, with no hyphen.
               Silent : constant Boolean := Hyphenation.Breaks_Words (To_String (N.Language));
            begin
               if N.Kind = Documents.Text_Node and then N.Table_Node = Table and then N.Column in 1 .. Count
                 and then N.Limit > N.First
               then
                  declare
                     Cell : constant Natural := Cell_Of (K);
                     E : Extent := (if Cell /= 0 and then Cells.Contains (Cell) then Cells (Cell) else (0.0, 0.0));
                     Line_Width, Word_Width : Float := 0.0;
                     Tail : Natural;
                     Word_Start : Positive := N.First + 1;
                     --  The widest piece of the word in bytes From .. To - 1 a
                     --  line may end after: where hyphens are allowed, the word
                     --  breaks after a soft hyphen and, under hyphens: auto,
                     --  where its language's patterns allow, each piece but the
                     --  last with the hyphen it ends with.
                     --  Head is the width of its first piece, with the hyphen
                     --  after it when the word breaks, and Last that of its
                     --  last piece; Cut tells whether it breaks at all.
                     procedure Narrowest (From, To : Positive; Widest, Head, Last : out Float; Cut : out Boolean)
                     is
                        Letters : Letter_Lists.Vector;
                        Ends : Owner_Lists.Vector;  --  Where each letter's bytes end.
                        Cuts : Owner_Lists.Vector;  --  The bytes after which the word breaks.
                        Width, Hyphen : Float := 0.0;
                        Start : Positive := From;
                        Pos : Integer := From;
                        C : Natural;
                        function Letter_At (L : Positive) return Wide_Wide_Character is (Letters (L));
                        procedure Mark (L : Positive) is
                        begin
                           Cuts.Append (Ends (L));
                        end Mark;
                     begin
                        Widest := 0.0;
                        Cut := False;
                        if N.Style.Hyphens = No_Hyphens and then not Silent then
                           Measure (From, To, K, Widest, Tail);
                           Head := Widest;
                           Last := Widest;
                           return;
                        end if;
                        while Pos < To loop
                           Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
                           Letters.Append (Wide_Wide_Character'Val (Natural'Min (C, 16#10FFFF#)));
                           Ends.Append (Pos - 1);
                           if C = Soft_Hyphen and then N.Style.Hyphens /= No_Hyphens then
                              Cuts.Append (Pos - 1);
                           end if;
                        end loop;
                        if N.Style.Hyphens = Auto_Hyphens or else Silent then
                           Hyphenation.Hyphenate (To_String (N.Language), Letters.Last_Index, Letter_At'Access,
                                                  Mark'Access);
                        end if;
                        Hyphen := (if Silent then 0.0 else Displayed (Character'Pos ('-'), K, From).Step);
                        Owner_Sorting.Sort (Cuts);
                        for Cut of Cuts loop
                           if Cut >= Start and then Cut < To - 1 then
                              Measure (Start, Cut + 1, K, Width, Tail);
                              if not Narrowest.Cut then
                                 Head := Width + Hyphen;
                              end if;
                              Narrowest.Cut := True;
                              Widest := Float'Max (Widest, Width + Hyphen);
                              Start := Cut + 1;
                           end if;
                        end loop;
                        Measure (Start, To, K, Width, Tail);
                        Last := Width;
                        if not Narrowest.Cut then
                           Head := Width;
                        end if;
                        Widest := Float'Max (Widest, Width);
                     end Narrowest;
                     Before : constant Carry :=
                       (if Cell /= 0 and then Carried.Contains (Cell) then Carried (Cell) else (0.0, 0));
                     Joined : Boolean := Before.Limit = N.First and then Before.Tail > 0.0;
                     Running : Float := 0.0;  --  The trailing word's last piece so far.
                  begin
                     Measure (N.First + 1, N.Limit + 1, K, Line_Width, Tail);
                     for P in N.First + 1 .. N.Limit + 1 loop
                        if P > N.Limit or else Text (P) = ' ' then
                           if P > Word_Start then
                              declare
                                 Widest, Head, Last : Float;
                                 Cut : Boolean;
                              begin
                                 Narrowest (Word_Start, P, Widest, Head, Last, Cut);
                                 if Joined then
                                    Head := Head + Before.Tail;
                                    if not Cut then
                                       Last := Last + Before.Tail;
                                    end if;
                                 end if;
                                 Word_Width := Float'Max (Word_Width, Float'Max (Widest, Head));
                                 Running := Last;
                              end;
                           else
                              Running := 0.0;
                           end if;
                           Joined := False;
                           Word_Start := P + 1;
                        end if;
                     end loop;
                     E := (E.Line + Line_Width, Float'Max (E.Word, Word_Width));
                     if Cell /= 0 then
                        Cells.Include (Cell, E);
                        Carried.Include (Cell, (Tail => Running, Limit => N.Limit));
                     end if;
                  end;
               end if;
            end;
         end loop;
         --  Cells by span: single columns first, then the spanning cells.
         for Pass in Boolean loop
            for Position in Cells.Iterate loop
               declare
                  Cell : constant Positive := Extents.Key (Position);
                  E : constant Extent := Extents.Element (Position);
                  N : Documents.Node renames Doc.Info (Cell);
                  Span : constant Positive := Positive'Max (1, N.Span);
                  Declared : constant Float := N.Style.Width;
               begin
                  if N.Column in 1 .. Count and then (Span > 1) = Pass then
                     Widen (Most, N.Column, Span, Float'Max (E.Line, Declared) + Cell_Gap);
                     Widen (Least, N.Column, Span, Float'Max (E.Word, Declared) + Cell_Gap);
                  end if;
               end;
            end loop;
         end loop;
         declare
            Sum_Most, Sum_Least : Float := 0.0;
            Size : Widths;
         begin
            for C in 1 .. Count loop
               Most (C) := Float'Max (Most (C), Least (C));
               if Most (C) = 0.0 then
                  Most (C) := Cell_Gap;
                  Least (C) := Cell_Gap;
               end if;
               Sum_Most := Sum_Most + Most (C);
               Sum_Least := Sum_Least + Least (C);
            end loop;
            if Sum_Least > Space then
               return Result;
            end if;
            for C in 1 .. Count loop
               Size (C) :=
                 (if Sum_Most <= Space then Most (C) * Space / Sum_Most
                  elsif Sum_Most > Sum_Least
                  then Least (C) + (Space - Sum_Least) * (Most (C) - Least (C)) / (Sum_Most - Sum_Least)
                  else Least (C));
               Result.Starts (C + 1) := Result.Starts (C) + Size (C);
            end loop;
            for C in Count + 2 .. Result.Starts'Last loop
               Result.Starts (C) := Result.Starts (Count + 1);
            end loop;
            Result.Valid := True;
         end;
         return Result;
      end Grid_Of;

      --  What the layout's vectors hold so far.
      function Built return Limits.Size is
        (Limits.Size (Result.Items.Capacity) * (Glyph'Size / 8) +
         Limits.Size (Result.Rows.Capacity) * (Line'Size / 8) +
         Limits.Size (Result.Decorations.Capacity) * (Box'Size / 8) +
         Limits.Size (Result.Rules.Capacity) * (Rule'Size / 8) +
         Limits.Size (Result.Fragments.Capacity) * (Area'Size / 8));

      --  Charge the layout built so far against the reflow pool before each
      --  paragraph, when its vectors have grown (they double, so seldom):
      --  past what other layouts in progress leave, it is refused as too
      --  large. Once built, the charge moves to the layout pool.
      procedure Charge_Work is
         Now : constant Limits.Size := Built;
      begin
         if Now > Charged then
            Charged := Now;
            if not Budgets.Reserve (Work, Budgets.Reflows, Charged) then
               raise Overflow;
            end if;
         end if;
      end Charge_Work;

      procedure Paragraph (Start, Last : Positive; LF : Boolean) is
         Data : constant String (1 .. Last - Start) := Text (Start .. Last - 1);
         Boundaries : constant Seg.Offset_Array := Seg.Boundaries (Data, Seg.Grapheme);
         Opportunities : constant Seg.Offset_Array := Seg.Boundaries (Data, Seg.Line);
         Points : Clusters.Vector;
         Shaped : Glyph_Lists.Vector;
         Normal : Clusters.Vector;  --  The clusters as measured without ::first-line.
         Opportunity : Positive := 1;
         First : Positive := 1;
         Hyphen_Run : Natural := 0;  --  The lines just placed that end with a hyphen.
         Block : Natural;
         Item : Computed;
         Column_Size : Float := 0.0;
         --  The row's columns, valid when Column_Size > 0.0.
         Starts : Column_Starts := [others => 0.0];
         Initial_Row : constant Positive := Result.Rows.Last_Index + 1;
         Formulas : Math.Box_Maps.Map;  --  The paragraph's formulas as set, by math element.
         function Formula_Advance (C : Natural; N : Positive) return Float is (Advance (C, N));
         --  How far a glyph of the reader's fonts is inked above and below
         --  the baseline, in ems; the table's guess for one it lacks.
         procedure Formula_Extent (C : Natural; N : Positive; Up, Down : out Float) is
            Ink_Up, Ink_Down : Float;
         begin
            if C > 32 and then C <= 16#10FFFF#
              and then Font.Glyph_Ink (C, Ink_Up, Ink_Down) = Textrender.Success
              and then Ink_Up + Ink_Down > 0.0
            then
               Up := Float'Max (0.0, Ink_Up) / Float (Raster_Size);
               Down := Float'Max (0.0, Ink_Down) / Float (Raster_Size);
            else
               Math.Table_Extent (C, N, Up, Down);
            end if;
         end Formula_Extent;
         function Set_Formula is new Math.Typeset (Formula_Advance, Formula_Extent);

         --  Compact same-node runs of letters of one script in place. A font
         --  substitution changes only the displayed glyph and its geometry,
         --  never the source bytes.
         --  Shape the paragraph's runs. In a paragraph with bidi layout only
         --  complex-script runs are shaped: Latin ligatures are not.
         procedure Shape_Runs (Bidi : Boolean) is
            Input, Output : Positive := 1;
            Workspace : Shaping.Buffers.Shape_Workspace;
            Glyphs : Shaping.Shape_Results.Glyph_Array (1 .. 256);
            Count : Natural;

            --  The script of a cluster that is one letter the bundled face shapes.
            function Script (P : Cluster) return Shaping.Scripts.Script_ID is
               Pos : Integer := P.First + 1;
               C : Natural;
            begin
               if Doc.Info (P.Node).Face /= 0 or else Styles.Transforms (Doc.Info (P.Node).Style) then
                  return Shaping.Scripts.Unknown_Script;
               end if;
               Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
               return (if Pos /= P.Limit + 1 or else C > Last_Letter or else Service.IDs (C) = 0
                       then Shaping.Scripts.Unknown_Script else Script_Of (C));
            end Script;

            function Latin (P : Cluster) return Boolean is
              (not Bidi and then Script (P) /= Shaping.Scripts.Unknown_Script);

            function First_Of (P : Cluster) return Natural is
               Pos : Integer := P.First + 1;
               C : Natural;
            begin
               Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
               return C;
            end First_Of;

            --  The complex script of a cluster (Books.Complex_Scripts), else Unknown_Script.
            --  Text in a book's own face is shaped with it when the face's bytes were kept.
            function Indic (P : Cluster) return Shaping.Scripts.Script_ID is
              (if Doc.Info (P.Node).Face /= 0 and then not Doc.Fonts.Data.Contains (Doc.Info (P.Node).Face)
               then Shaping.Scripts.Unknown_Script
               else Complex_Scripts.Script_Of (First_Of (P)));

            procedure Emit (Part : Cluster) is
            begin
               Points.Replace_Element (Output, Part);
               Output := Output + 1;
            end Emit;

            --  The host font a complex-script cluster is shaped in: the font
            --  of last resort for one with an Old Hangul jamo, where it is
            --  loaded, so that all its jamo come from the face that composes
            --  them; otherwise the chain's font for its first codepoint.
            function Host_Source (P : Cluster) return Natural is
               Pos : Integer := P.First + 1;
               C : Natural;
               Old : constant Natural := Last_Resort.Index (Font);
            begin
               if Old /= 0 then
                  while Pos <= P.Limit loop
                     Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
                     if Last_Resort.Is_Old_Hangul (C) then
                        return Old;
                     end if;
                  end loop;
               end if;
               return Font.Font_Index_For (First_Of (P));
            end Host_Source;

            --  Shape clusters A .. B, one complex script in font Source of the
            --  chain, into one cluster per syllable or per grapheme or
            --  ligature (in logical order), and place the
            --  glyphs with the font's GPOS; unshaped when that font cannot be
            --  read or shaping fails. The empty glyphs shapers keep for joiners
            --  are dropped.
            procedure Shape_Indic (A, B : Positive; Script : Shaping.Scripts.Script_ID; Source : Natural) is
               Face : constant Indic_Face :=
                 (if Source = Embedded.Book_Font then Book_Shaper (Doc.Info (Points (A).Node).Face)
                  else Indic_Font (Font.Font_Path (Source)));
               Scalars : Shaping.Code_Point_Array (1 .. Complex_Scripts.Max_Text);
               Owner : array (1 .. Complex_Scripts.Max_Text) of Positive;
               Count, Total : Natural := 0;
               Glyphs : Shaping.Indic.Shaped_Glyph_Array (1 .. 3 * Shaping.Indic.Max_Text + 16);
               Placed : Shaping.Positioning.Positioned_Glyph_Array (1 .. 3 * Shaping.Indic.Max_Text + 16);
               Good : Boolean := Face.Valid and then
                 (Source = Embedded.Book_Font or else Font.Glyph_Index_For (First_Of (Points (A))) /= 0);
               Backward : Boolean := False;
               Units : Natural := 0;
            begin
               for J in A .. B loop
                  declare
                     Pos : Integer := Points (J).First + 1;
                     C : Natural;
                  begin
                     while Good and then Pos <= Points (J).Limit loop
                        Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
                        if Count = Scalars'Last then
                           Good := False;
                        else
                           Count := Count + 1;
                           Scalars (Count) := Shaping.Code_Point (C);
                           Owner (Count) := J;
                        end if;
                     end loop;
                  end;
               end loop;
               Good := Good and then Count > 0
                 and then Complex_Scripts.Shape (Face.Font, Scalars (1 .. Count), Script, Glyphs, Total);
               Backward := Count > 0 and then Complex_Scripts.Right_To_Left (Script, Scalars (1));
               --  Positions in design units; without GPOS, the hmtx advances.
               Good := Good and then Shaping.Results.Is_Success (Shaping.Fonts.Units_Per_Em (Face.Font, Units))
                 and then Units > 0
                 and then Complex_Scripts.Position (Face.Font, Scalars (1 .. Count), Script, Glyphs (1 .. Total),
                                                    Placed (1 .. Total));
               if Good then
                  declare
                     Kept : Natural := 0;
                  begin
                     for K in 1 .. Total loop
                        if Glyphs (K).ID /= 0 or else Scalars (Glyphs (K).Cluster) not in 16#200C# | 16#200D# then
                           Kept := Kept + 1;
                           Glyphs (Kept) := Glyphs (K);
                           Placed (Kept) := Placed (K);
                        end if;
                     end loop;
                     Total := Kept;
                  end;
               end if;
               --  A book face's glyphs are drawn only if all of them were rasterized.
               if Good and then Source = Embedded.Book_Font then
                  Good := (for all K in 1 .. Total =>
                             Doc.Fonts.Shaped.Contains
                               (Embedded.Glyph_Key (Doc.Info (Points (A).Node).Face, Natural (Glyphs (K).ID))));
               end if;
               --  Glyphs are grouped by the cluster that holds their scalar, so
               --  those clusters must come in order, the first one first.
               for K in 2 .. (if Good then Total else 0) loop
                  if Owner (Glyphs (K).Cluster) < Owner (Glyphs (K - 1).Cluster) then
                     Good := False;
                  end if;
               end loop;
               if not Good or else Total = 0 or else Owner (Glyphs (1).Cluster) /= A then
                  for J in A .. B loop
                     Emit (Points.Element (J));
                  end loop;
                  return;
               end if;
               declare
                  K : Positive := 1;
                  L : Positive;
               begin
                  while K <= Total loop
                     L := K;
                     while L < Total and then Owner (Glyphs (L + 1).Cluster) = Owner (Glyphs (K).Cluster) loop
                        L := L + 1;
                     end loop;
                     declare
                        First_Point : constant Positive := Owner (Glyphs (K).Cluster);
                        Last_Point : constant Positive := (if L = Total then B else Owner (Glyphs (L + 1).Cluster) - 1);
                        Part : Cluster := Points (First_Point);
                     begin
                        Part.Limit := Points (Last_Point).Limit;
                        Part.Allowed := Points (Last_Point).Allowed;
                        Part.Glyph_Index := 0;
                        Part.Tail := 0;
                        Part.Font_Index := Source;
                        Part.Shaped_First := Shaped.Last_Index + 1;
                        Part.Shaped_Count := L - K + 1;
                        Part.Advance := 0.0;
                        --  A right-to-left cluster's glyphs are drawn last first.
                        for J in K .. L loop
                           declare
                              G : constant Positive := (if Backward then K + L - J else J);
                              Scale : constant Float := Doc.Info (Part.Node).Style.Size / Float (Units);
                              --  Raises Missing_Font when the chain cannot load the glyph.
                              Unused : constant Float := Advance (0, Part.Node, Natural (Glyphs (G).ID), Source);
                              pragma Unreferenced (Unused);
                           begin
                              Shaped.Append (Shaped_Glyph'(Natural (Glyphs (G).ID),
                                                           Float (Placed (G).X_Advance) * Scale,
                                                           Float (Placed (G).X_Offset) * Scale,
                                                           Float (Placed (G).Y_Offset) * Scale));
                              Part.Advance := Part.Advance + Float (Placed (G).X_Advance) * Scale;
                           end;
                        end loop;
                        Emit (Part);
                     end;
                     K := L + 1;
                  end loop;
               end;
            end Shape_Indic;

            --  A character that stands upright in vertical text as its font's
            --  vertical form draws it (vert, vrt2), an em along the column;
            --  unchanged where the font has none or cannot be read.
            function Vertical_Glyph (P : Cluster) return Cluster is
               Book : constant Boolean := Doc.Info (P.Node).Face /= 0;
               Source : constant Natural := (if Book then Embedded.Book_Font else Host_Source (P));
               Face : constant Indic_Face :=
                 (if Book then Book_Shaper (Doc.Info (P.Node).Face) else Indic_Font (Font.Font_Path (Source)));
               Run : aliased Shaping.Byte_Array := [1 .. Integer'Max (0, Integer'Min (16, P.Limit - P.First)) => 0];
               Turned_ID, Plain_ID : Natural := 0;
               Result : Cluster := P;
               Drawn : Textrender.Glyph_Metric;
            begin
               if not Face.Valid or else Run'Length = 0 or else P.Limit - P.First > 16 then
                  return P;
               end if;
               for K in Run'Range loop
                  Run (K) := Character'Pos (Text (P.First + K));
               end loop;
               if not Shaping.Results.Is_Success (Shaping.Shaping.Shape_Bounded
                 (Face.Font, Shaping.Text.From_UTF_8 (Run'Unchecked_Access),
                  (Text_Direction => Shaping.Top_To_Bottom, others => <>), Vert_Settings,
                  Shaping.Shaping.Defaults, Workspace, Glyphs, Count, Compute_Advances => False))
                 or else Count /= 1
               then
                  return P;
               end if;
               Turned_ID := Natural (Glyphs (1).ID);
               if not Shaping.Results.Is_Success (Shaping.Shaping.Shape_Bounded
                 (Face.Font, Shaping.Text.From_UTF_8 (Run'Unchecked_Access),
                  (Text_Direction => Shaping.Left_To_Right, others => <>), Shaping.Features.Empty,
                  Shaping.Shaping.Defaults, Workspace, Glyphs, Count, Compute_Advances => False))
                 or else Count /= 1
               then
                  return P;
               end if;
               Plain_ID := Natural (Glyphs (1).ID);
               if Turned_ID = 0 or else Turned_ID = Plain_ID
                 or else (if Book
                          then not Doc.Fonts.Shaped.Contains (Embedded.Glyph_Key (Doc.Info (P.Node).Face, Turned_ID))
                          else Font.Get_Glyph_By_Index (Turned_ID, Drawn, Source) /= Textrender.Success)
               then
                  return P;
               end if;
               Result.Glyph_Index := 0;
               Result.Tail := 0;
               Result.Font_Index := Source;
               Result.Shaped_First := Shaped.Last_Index + 1;
               Result.Shaped_Count := 1;
               Shaped.Append (Shaped_Glyph'(Turned_ID, P.Advance, 0.0, 0.0));
               return Result;
            end Vertical_Glyph;
         begin
            while Input <= Points.Last_Index loop
               if Stop.Requested then
                  raise Cancel;
               end if;
               declare
                  Head : constant Cluster := Points (Input);
                  Finish : Positive := Input;
               begin
                  if Vertical and then Can_Vert and then Head.Shaped_Count = 0 and then Head.Formula = 0
                    and then not Doc.Pictures.Contains (Head.Node) and then Stands (First_Of (Head), Head.Node)
                  then
                     Emit (Vertical_Glyph (Head));
                     Input := Input + 1;
                     goto Next_Run;
                  elsif Indic (Head) /= Shaping.Scripts.Unknown_Script then
                     declare
                        Source : constant Natural :=
                          (if Doc.Info (Head.Node).Face /= 0 then Embedded.Book_Font else Host_Source (Head));
                     begin
                        while Finish < Points.Last_Index and then Points (Finish + 1).Limit - Head.First < 500
                          and then Points (Finish + 1).Node = Head.Node
                          and then Indic (Points (Finish + 1)) = Indic (Head)
                          and then (Source = Embedded.Book_Font or else Host_Source (Points (Finish + 1)) = Source)
                        loop
                           Finish := Finish + 1;
                        end loop;
                        Shape_Indic (Input, Finish, Indic (Head), Source);
                        Input := Finish + 1;
                        goto Next_Run;
                     end;
                  elsif Latin (Head) then
                     while Finish < Points.Last_Index and then Finish - Input < 255
                       and then Points (Finish + 1).Node = Head.Node
                       and then Script (Points (Finish + 1)) = Script (Head)
                     loop
                        Finish := Finish + 1;
                     end loop;
                  end if;
                  if Finish = Input then
                     Emit (Head);
                  else
                     declare
                        Run : aliased Shaping.Byte_Array := [1 .. Points (Finish).Limit - Head.First => 0];
                     begin
                        for K in Run'Range loop
                           Run (K) := Character'Pos (Text (Head.First + K));
                        end loop;
                        if Shaping.Results.Is_Success (Shaping.Shaping.Shape_Bounded
                          (Latin_Font, Shaping.Text.From_UTF_8 (Run'Unchecked_Access),
                           (Script => Script (Head), others => <>), Settings,
                           Shaping.Shaping.Defaults, Workspace, Glyphs, Count, Compute_Advances => False))
                        then
                           for I in 1 .. Count loop
                              declare
                                 A : constant Positive := Input + Natural (Glyphs (I).Cluster);
                                 B : constant Positive := (if I = Count then Finish
                                   else Input + Natural (Glyphs (I + 1).Cluster) - 1);
                                 Part : Cluster := Points (A);
                              begin
                                 if B > A then
                                    Part.Limit := Points (B).Limit;
                                    Part.Allowed := Points (B).Allowed;
                                    Part.Glyph_Index := Natural (Glyphs (I).ID);
                                    Part.Advance := Advance (0, Part.Node, Part.Glyph_Index);
                                 end if;
                                 Emit (Part);
                              end;
                           end loop;
                        else
                           for I in Input .. Finish loop
                              Emit (Points.Element (I));
                           end loop;
                        end if;
                     end;
                  end if;
                  Input := Finish + 1;
               end;
               <<Next_Run>>
            end loop;
            Points.Set_Length (Ada.Containers.Count_Type (Output - 1));
         end Shape_Runs;

         --  Each formula's clusters as one, as wide as the formula is set:
         --  a line breaks before or after a formula, not in it.
         procedure Join_Formulas is
            Output : Natural := 0;
            I : Positive := 1;
            --  The formula a cluster is part of: a space before it is the text's.
            function Formula_Of (P : Cluster) return Natural is
              (if Doc.Info (P.Node).Formula /= 0 and then P.First >= Doc.Info (Doc.Info (P.Node).Formula).First
               then Doc.Info (P.Node).Formula else 0);
         begin
            while I <= Points.Last_Index loop
               declare
                  P : Cluster := Points (I);
                  F : constant Natural := Formula_Of (P);
                  J : Positive := I;
               begin
                  if F /= 0 then
                     while J < Points.Last_Index and then Formula_Of (Points (J + 1)) = F loop
                        J := J + 1;
                     end loop;
                     if not Formulas.Contains (F) then
                        Formulas.Insert (F, Set_Formula (Doc, F, Float'Max (1.0, W - Item.Margin.Left
                          - Item.Margin.Right - Item.Padding.Left - Item.Padding.Right), Formula_Face));
                     end if;
                     P := (P with delta Limit => Points (J).Limit, Allowed => Points (J).Allowed,
                                        Advance => Formulas (F).Width, Glyph_Index => 0, Tail => 0,
                                        Shaped_Count => 0, Hyphen => False, Formula => F);
                  end if;
                  Output := Output + 1;
                  Points.Replace_Element (Output, P);
                  I := J + 1;
               end;
            end loop;
            Points.Set_Length (Ada.Containers.Count_Type (Output));
         end Join_Formulas;

         --  Add the kerning between neighbouring clusters of one face and size
         --  to the first one's advance, as Write_Line places them: the first
         --  one's last spacing codepoint, or its ligature glyph, with the next
         --  one's first. Pairs are kerned in stored order, which is the font's
         --  order for either direction; Arabic is measured on its stored
         --  letters rather than the forms drawn.
         procedure Kern_Clusters is
            function First_Point (P : Cluster) return Natural is
               Pos : Integer := P.First + 1;
               C : Natural;
            begin
               Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
               return C;
            end First_Point;
         begin
            for I in 1 .. Points.Last_Index - 1 loop
               declare
                  P : Cluster renames Points.Reference (I);
                  Q : constant Cluster := Points (I + 1);
               begin
                  if Same_Run (P.Node, Q.Node) and then P.Tail /= 0 and then Q.Formula = 0 then
                     P.Advance := P.Advance + Kern (P.Tail, First_Point (Q), Q.Node, P.Glyph_Index, Q.Glyph_Index);
                  end if;
               end;
            end loop;
         end Kern_Clusters;

         --  Soft hyphens take no space: where hyphens are allowed a line may
         --  end after one with a hyphen, and under hyphens: auto also where
         --  the language's patterns allow one in a word. A word is a run of
         --  letters of one language, across elements; an Indic syllable is
         --  one of its letters, so a hyphen falls only between syllables.
         --  Ruby: each base and the annotation after it measured as one
         --  piece as wide as the wider of them, which no line breaks inside.
         procedure Fit_Ruby is
            I : Positive := 1;
         begin
            if not Has_Ruby then
               return;
            end if;
            while I <= Points.Last_Index loop
               declare
                  Ruby, Other, Seg : Natural;
                  Part, Next : Ruby_Part;
                  Last : Positive := I;
                  Noted : Boolean := False;
               begin
                  Classify (Points (I).Node, Ruby, Part, Seg);
                  if Part /= Base_Part then
                     I := I + 1;
                  else
                     while Last < Points.Last_Index and then Last - I < Max_Ruby - 1 loop
                        Classify (Points (Last + 1).Node, Other, Next, Seg);
                        exit when Other /= Ruby or else Next = No_Part
                          or else (Next = Base_Part and then Noted and then not Doc.Info (Ruby).Style.Ruby_Collapse);
                        Noted := Noted or else Next /= Base_Part;
                        Last := Last + 1;
                     end loop;
                     if Noted then
                        declare
                           Units : Unit_Array;
                           Pairs : Pair_Array;
                           Pair_Count : Positive;
                           Total, Bases : Float := 0.0;
                           First_Note : Natural := 0;
                        begin
                           for K in I .. Last loop
                              Units (K - I + 1).Index := K;
                              Classify (Points (K).Node, Other, Units (K - I + 1).Part, Units (K - I + 1).Segment);
                              Units (K - I + 1).Width := Points (K).Advance;
                           end loop;
                           Pair_Up (Units, Last - I + 1, Doc.Info (Ruby).Style.Ruby_Collapse, Pairs, Pair_Count);
                           for K in 1 .. Pair_Count loop
                              Total := Total + Pairs (K).Whole;
                              Bases := Bases + Pairs (K).Base;
                           end loop;
                           for K in 1 .. Last - I + 1 loop
                              if Units (K).Part /= Base_Part then
                                 First_Note := (if First_Note = 0 then Units (K).Index else First_Note);
                                 Points.Reference (Units (K).Index).Advance := 0.0;
                              end if;
                           end loop;
                           Points.Reference (First_Note).Advance := Float'Max (0.0, Total - Bases);
                           for K in I .. Last - 1 loop
                              Points.Reference (K).Allowed := False;
                           end loop;
                        end;
                     end if;
                     I := Last + 1;
                  end if;
               end;
            end loop;
         end Fit_Ruby;

         procedure Hyphenate_Words is
            function Lead (J : Positive) return Natural is
               Pos : Integer := Points (J).First + 1;
               C : Natural;
            begin
               Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
               return C;
            end Lead;
            --  A letter of a word that may be hyphenated: a cluster led by a
            --  letter, not a formula.
            function Letter (J : Positive) return Boolean is
              (Points (J).Formula = 0 and then Lead (J) <= 16#10FFFF#
               and then Ada.Wide_Wide_Characters.Handling.Is_Letter (Wide_Wide_Character'Val (Lead (J))));
            function Auto (J : Positive) return Boolean is
              (Doc.Info (Points (J).Node).Style.Hyphens = Auto_Hyphens);
            function Language_Of (J : Positive) return Unbounded_String is (Doc.Info (Points (J).Node).Language);
            Letters : Letter_Lists.Vector;
            Owners : Owner_Lists.Vector;
            --  Whether the word's patterns mark breaks between words written
            --  without spaces (Thai): a line may end there with no hyphen.
            Silent : Boolean := False;
            function Letter_At (K : Positive) return Wide_Wide_Character is (Letters (K));
            --  A hyphen after a word's Kth character, where it ends a cluster
            --  and hyphens: auto holds on both sides; a plain break there in
            --  a language that runs its words together.
            procedure Mark (K : Positive) is
            begin
               if K < Letters.Last_Index and then Owners (K) /= Owners (K + 1) then
                  declare
                     C : constant Positive := Owners (K);
                  begin
                     if Silent then
                        Points.Reference (C).Allowed := True;
                     elsif Auto (C) and then Auto (C + 1) and then not Points (C).Allowed then
                        Points.Reference (C).Hyphen := True;
                     end if;
                  end;
               end if;
            end Mark;
            J : Positive := 1;
         begin
            for K in 1 .. Points.Last_Index loop
               if Lead (K) = Soft_Hyphen then
                  if Doc.Info (Points (K).Node).Style.Hyphens = No_Hyphens then
                     Points.Reference (K).Allowed := False;
                  else
                     Points.Reference (K).Hyphen := Points (K).Allowed;
                  end if;
               end if;
            end loop;
            while J <= Points.Last_Index loop
               if Letter (J) then
                  declare
                     Last : Positive := J;
                     Same, Any : Boolean;
                  begin
                     while Last < Points.Last_Index and then Letter (Last + 1) loop
                        Last := Last + 1;
                     end loop;
                     Same := True;
                     Any := False;
                     for K in J .. Last loop
                        Same := Same and then Language_Of (K) = Language_Of (J);
                        Any := Any or else Auto (K);
                     end loop;
                     Silent := Same and then Hyphenation.Breaks_Words (To_String (Language_Of (J)));
                     if Same and then (Any or else Silent) and then Last > J then
                        Letters.Clear;
                        Owners.Clear;
                        for K in J .. Last loop
                           declare
                              Pos : Integer := Points (K).First + 1;
                              C : Natural;
                           begin
                              while Pos <= Points (K).Limit loop
                                 Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
                                 Letters.Append (Wide_Wide_Character'Val (Natural'Min (C, 16#10FFFF#)));
                                 Owners.Append (K);
                              end loop;
                           end;
                        end loop;
                        Hyphenation.Hyphenate (To_String (Language_Of (J)), Letters.Last_Index, Letter_At'Access,
                                               Mark'Access);
                     end if;
                     J := Last + 1;
                  end;
               else
                  J := J + 1;
               end if;
            end loop;
         end Hyphenate_Words;

         --  The width of the hyphen a line ending after cluster J draws.
         function Hyphen_Step (J : Positive) return Float is
           (Displayed (Character'Pos ('-'), Points (J).Node, Points (J).Limit + 1).Step);

         procedure Align_Cells is
            Table : constant Natural := Doc.Info (Block).Table_Node;
            Column : Natural := 0;
            Used : Float := 0.0;
         begin
            if Doc.Info (Block).Kind /= Documents.Row or else Table = 0 or else
              Doc.Info (Table).Children not in 2 .. 32 or else Guikit.Bidi.Needs_Layout (Data)
            then
               return;
            end if;
            declare
               Space : constant Float := W - Item.Margin.Left - Item.Margin.Right - Item.Padding.Left
                 - Item.Padding.Right;
            begin
               if not Table_Grids.Contains (Table) or else Table_Grids (Table).Space /= Space then
                  Table_Grids.Include (Table, Grid_Of (Table, Space));
               end if;
               if not Table_Grids (Table).Valid then
                  return;
               end if;
               Starts := Table_Grids (Table).Starts;
               Column_Size := 1.0;
            end;
            for Part of Points loop
               if Doc.Info (Part.Node).Column /= Column then
                  Column := Doc.Info (Part.Node).Column;
                  Used := 0.0;
               end if;
               Used := Used + Part.Advance;
               if Column not in 1 .. Grid_Columns
                 or else Used + Cell_Gap > Starts (Natural'Min (Grid_Columns + 1, Column + Doc.Info (Part.Node).Span))
                                            - Starts (Column)
               then
                  Column_Size := 0.0;
                  return;
               end if;
            end loop;
         end Align_Cells;

         --  Move only whole measured lines. Their logical spans and horizontal
         --  hit regions stay intact. Oversized blocks still make forward progress.
         --  A page break avoided between the previous block and this one: when
         --  this block starts the page after the one the previous ends on,
         --  the previous moves to that page too, if it and this block's first
         --  page fit there. The margin between them is kept.
         procedure Keep_With_Previous is
            Final : constant Positive := Result.Rows.Last_Index;
            P : constant Natural := Previous_First;
            Moved, Shift, Total : Float;
            Page : Positive;
         begin
            if not (Previous_Avoid or else Item.Avoid_Before) or else P = 0 or else P >= Initial_Row
              or else Multi_Root /= 0 or else Abs_Root /= 0 or else Region_Root /= 0
              or else Initial_Row > Final
              or else Result.Rows (Initial_Row).Page /= Result.Rows (Initial_Row - 1).Page + 1
              or else Result.Rows (P).Page /= Result.Rows (Initial_Row - 1).Page or else Result.Rows (P).Y <= 0.0
            then
               return;
            end if;
            Moved := Result.Rows (Initial_Row - 1).Y + Result.Rows (Initial_Row - 1).Height - Result.Rows (P).Y;
            Total := Moved + Float'Max (Previous_Gap, Item.Margin.Top);
            for I in Initial_Row .. Final loop
               exit when Result.Rows (I).Page /= Result.Rows (Initial_Row).Page;
               Total := Total + Result.Rows (I).Height;
            end loop;
            if Total > H then
               return;
            end if;
            Shift := Result.Rows (P).Y;
            Page := Result.Rows (P).Page + 1;
            for I in P .. Initial_Row - 1 loop
               declare
                  Row : Line renames Result.Rows (I);
               begin
                  Row.Page := Page;
                  Row.Baseline := Row.Baseline - Shift;
                  Row.Y := Row.Y - Shift;
               end;
            end loop;
            Result.Pages := Page;
            Top := Moved + Float'Max (Previous_Gap, Item.Margin.Top);
            for I in Initial_Row .. Final loop
               declare
                  Row : Line renames Result.Rows (I);
               begin
                  if Top > Restart and then Top + Row.Height > Page_End then
                     Top := Restart;
                     Result.Pages := Result.Pages + 1;
                  end if;
                  Row.Page := Result.Pages;
                  Row.Baseline := Top + (Row.Baseline - Row.Y);
                  Row.Y := Top;
                  Top := Top + Row.Height;
               end;
            end loop;
         end Keep_With_Previous;

         procedure Balance is
            Final : constant Positive := Result.Rows.Last_Index;
            First_Page : constant Positive := Result.Rows (Initial_Row).Page;
            Split : Positive := Initial_Row;
            Total : Float := 0.0;

            procedure Place (Start_At, Page : Positive) is
            begin
               Result.Pages := Page;
               Top := Restart;
               for I in Start_At .. Final loop
                  declare
                     Row : Line renames Result.Rows (I);
                  begin
                     if Top > Restart and then Top + Row.Height > Page_End then
                        Top := Restart;
                        Result.Pages := Result.Pages + 1;
                     end if;
                     Row.Page := Result.Pages;
                     Row.Baseline := Top + (Row.Baseline - Row.Y);
                     Row.Y := Top;
                     Top := Top + Row.Height;
                  end;
               end loop;
            end Place;
         begin
            if First_Page = Result.Pages or else Multi_Root /= 0 or else Abs_Root /= 0 or else Region_Root /= 0 then
               return;
            end if;
            while Split < Final and then Result.Rows (Split).Page = First_Page loop
               Split := Split + 1;
            end loop;
            if Initial_Row > 1 and then Result.Rows (Initial_Row - 1).Page = First_Page then
               if Split - Initial_Row < Item.Orphans then
                  Place (Initial_Row, First_Page + 1);
               elsif First_Page + 1 = Result.Pages and then (Item.Avoid_Split or else Final - Split + 1 < Item.Widows)
               then
                  for I in Initial_Row .. Final loop
                     Total := Total + Result.Rows (I).Height;
                  end loop;
                  if Total <= H then
                     Place (Initial_Row, First_Page + 1);
                     return;
                  end if;
               end if;
            end if;
            --  Borrow lines from the preceding page only if both fragments fit.
            if Item.Widows > Final - Initial_Row + 1 then
               return;
            end if;
            Split := Final - Item.Widows + 1;
            if Split - Initial_Row < Item.Orphans or else Result.Rows (Split).Page /= Result.Pages - 1
              or else Result.Rows (Split - Item.Orphans).Page /= Result.Pages - 1
            then
               return;
            end if;
            Total := 0.0;
            for I in Split .. Final loop
               Total := Total + Result.Rows (I).Height;
            end loop;
            if Total <= H then
               Place (Split, Result.Pages);
            end if;
         end Balance;

         --  Inline boxes, and the cells of a table's row, with position:
         --  relative: their glyphs drawn moved by its offsets (those of the
         --  boxes around them too, up to the block), the line laid out as if
         --  they were not. Block boxes are moved by Shift_Relative.
         procedure Shift_Inline (First, Last : Positive) is
            Last_Node : Natural := 0;
            DX, DY : Float := 0.0;
         begin
            for G in First .. Last loop
               declare
                  Item_G : Glyph renames Result.Items.Reference (G);
               begin
                  if Item_G.Node /= Last_Node then
                     Last_Node := Item_G.Node;
                     DX := 0.0;
                     DY := 0.0;
                     declare
                        P : Natural := Item_G.Node;
                        Depth : Natural := 0;
                     begin
                        while P /= 0 and then P /= Block and then Depth < 64 loop
                           declare
                              S : Computed renames Doc.Info (P).Style;
                           begin
                              if S.Position = Relative_Position then
                                 DX := DX + (if S.Placed (Left) then S.Offset.Left
                                             elsif S.Placed (Right) then -S.Offset.Right else 0.0);
                                 DY := DY + (if S.Placed (Styles.Top) then S.Offset.Top
                                             elsif S.Placed (Bottom) then -S.Offset.Bottom else 0.0);
                              end if;
                           end;
                           P := Doc.Tree (P).Parent;
                           Depth := Depth + 1;
                        end loop;
                     end;
                  end if;
                  Item_G.X := Item_G.X + DX;
                  Item_G.Rise := Item_G.Rise - DY;
               end;
            end loop;
         end Shift_Inline;

         procedure Write_Line (A, B : Positive; Final : Boolean) is
            Offset : constant Natural := Points (A).First;
            Limit : constant Natural := Points (B).Limit;
            Cursor : Float := 0.0;
            Ascent, Descent, Leading : Float := 0.0;
            Row : Line := (First => Offset, Limit => Limit + Boolean'Pos (Final and then LF),
                           Start_Glyph => Result.Items.Last_Index + 1, End_Glyph => 0,
                           Page => Result.Pages, Fragment => 0, Vertical => False, others => 0.0);
            X : constant Float :=
              Item.Margin.Left + Item.Padding.Left + Line_Left + (if A = 1 then Item.Indent else 0.0);
            Available : constant Float := W - X - Item.Margin.Right - Item.Padding.Right - Line_Right;
            Content : constant String := Text (Offset + 1 .. Limit);
            Column : Natural := 0;
            --  A line drawn in stored order is kerned glyph by glyph as placed.
            Logical : constant Boolean := not Guikit.Bidi.Needs_Layout (Content);
            Previous : Natural := 0;  --  The last placed cluster, kerned against the next one.
            Previous_Point : Natural := 0;  --  Its last spacing codepoint.
            Spacing : Natural := 0;  --  The last placed glyph that takes space.
            --  The cluster being placed: its base, where the base was placed,
            --  and its last codepoint, whether attached as a mark, and where.
            Base, Base_Index, Last_Point : Natural := 0;
            Base_X : Float := 0.0;
            Last_Is_Mark : Boolean := False;
            Last_At : Embedded.Offset := (0.0, 0.0);

            --  Widen the last spacing glyph, the left one of a kerned pair.
            procedure Shift (K : Float) is
            begin
               if Spacing /= 0 then
                  Result.Items.Reference (Spacing).Advance := Result.Items (Spacing).Advance + K;
                  Cursor := Cursor + K;
               end if;
            end Shift;

            --  A shaped cluster's glyphs, each at the pen plus its offset.
            procedure Add_Shaped (J : Positive) is
               Part : Cluster renames Points (J);
               Style : Computed renames Node_Of (Part.Node).Style;
               Scale : constant Float := Style.Size / Float (Raster_Size);
               Pos : Integer := Part.First + 1;
               C : Natural;
            begin
               Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
               if Column_Size > 0.0 and then Column /= Doc.Info (Part.Node).Column then
                  Column := Doc.Info (Part.Node).Column;
                  Cursor := Starts (Column);
               end if;
               for K in Part.Shaped_First .. Part.Shaped_First + Part.Shaped_Count - 1 loop
                  declare
                     G : Shaped_Glyph renames Shaped (K);
                     --  Loads the glyph's font metrics into Up and Down.
                     Unused : constant Float := Advance (0, Part.Node, G.ID, Part.Font_Index);
                     pragma Unreferenced (Unused);
                  begin
                     if G.Advance > 0.0 then
                        Spacing := Result.Items.Last_Index + 1;
                     end if;
                     Result.Items.Append (Glyph'(C, Part.Node, Part.First, Part.Limit, Cursor + G.DX, G.Advance, G.ID,
                                                 G.DY, Part.Font_Index, 1.0, 0, False));
                     Cursor := Cursor + G.Advance;
                  end;
               end loop;
               Ascent := Float'Max (Ascent, Up * Scale - Style.Baseline);
               Descent := Float'Max (Descent, -Down * Scale + Style.Baseline);
               Leading := Float'Max (Leading, Style.Leading * Style.Size);
               --  Another font's glyphs neither kern with nor carry marks on to what follows.
               Previous := J;
               Previous_Point := 0;
               Base := 0;
            end Add_Shaped;

            --  The hyphen a line broken inside a word draws at the pen, which
            --  is not the book's text: it covers none of it.
            procedure Add_Hyphen is
               Shown : constant Display_Of := Displayed (Character'Pos ('-'), Points (B).Node, Points (B).Limit + 1);
            begin
               Result.Items.Append (Glyph'(Shown.Drawn (1), Points (B).Node, Points (B).Limit, Points (B).Limit,
                                           Cursor, Shown.Step, 0, 0.0, 0, Shown.Scale, 0, False));
               Cursor := Cursor + Shown.Step;
            end Add_Hyphen;

            --  A formula's glyphs and rules where it is set, the row as
            --  high and deep as it needs.
            procedure Add_Formula (J : Positive) is
               Part : Cluster renames Points (J);
               Style : Computed renames Node_Of (Part.Node).Style;
               Set : Math.Box renames Formulas.Constant_Reference (Part.Formula);
            begin
               if Column_Size > 0.0 and then Column /= Doc.Info (Part.Node).Column then
                  Column := Doc.Info (Part.Node).Column;
                  Cursor := Starts (Column);
               end if;
               for P of Set.Pieces loop
                  Result.Items.Append (Glyph'(P.Codepoint, P.Node, P.First, P.Limit, Cursor + P.X, P.Advance, P.Glyph,
                                              P.Rise, (if P.Glyph = 0 then 0 else Math_Font), P.Scale, 0, False));
               end loop;
               --  What it sets covers its text, even where it draws nothing.
               if Set.Pieces.Is_Empty then
                  Result.Items.Append
                    (Glyph'(32, Part.Node, Part.First, Part.Limit, Cursor, 0.0, 0, 0.0, 0, 1.0, 0, False));
               end if;
               Cursor := Cursor + Set.Width;
               Ascent := Float'Max (Ascent, Set.Height - Style.Baseline);
               Descent := Float'Max (Descent, Set.Depth + Style.Baseline);
               Leading := Float'Max (Leading, Style.Leading * Style.Size);
               Previous := 0;
               Previous_Point := 0;
               Base := 0;
               Spacing := 0;
            end Add_Formula;

            procedure Add (C : Natural; J : Positive) is
               Part : Cluster renames Points (J);
               Style : Computed renames Node_Of (Part.Node).Style;
               Shown_As : constant Display_Of := Displayed (C, Part.Node, Part.First + 1, Part.Glyph_Index);
               Step : constant Float := Shown_As.Step;
               Found : Boolean := False;
               At_Point : Embedded.Offset;
            begin
               --  A soft hyphen is not drawn; the line's end draws its hyphen.
               if C = Soft_Hyphen then
                  Result.Items.Append
                    (Glyph'(32, Part.Node, Part.First, Part.Limit, Cursor, 0.0, 0, 0.0, 0, 1.0, 0, False));
                  return;
               end if;
               if J = Previous and then Base /= 0 then
                  Attach (Base, Base_Index, Last_Point, Last_Is_Mark, Last_At, C, Part.Node, Found, At_Point);
                  Last_Point := C;
                  Last_Is_Mark := Found;
                  if Found then
                     Last_At := At_Point;
                     Result.Items.Append (Glyph'(C, Part.Node, Part.First, Part.Limit, Base_X + At_Point.DX, 0.0,
                                                 0, At_Point.DY, 0, 1.0, 0, False));
                     return;
                  end if;
               end if;
               if Column_Size > 0.0 and then Column /= Doc.Info (Part.Node).Column then
                  Column := Doc.Info (Part.Node).Column;
                  Cursor := Starts (Column);
                  Previous := 0;
                  if C = 32 then
                     Result.Items.Append
                       (Glyph'(C, Part.Node, Part.First, Part.Limit, Cursor, 0.0, 0, 0.0, 0, 1.0, 0, False));
                     return;
                  end if;
               end if;
               if Logical and then Previous /= 0 and then Previous /= J and then Previous_Point /= 0
                 and then Same_Run (Points (Previous).Node, Part.Node)
               then
                  Shift (Kern (Previous_Point, C, Part.Node, Points (Previous).Glyph_Index, Part.Glyph_Index));
               end if;
               Previous := J;
               Previous_Point := C;
               Base := C;
               Base_Index := Part.Glyph_Index;
               Base_X := Cursor;
               Last_Point := C;
               Last_Is_Mark := False;
               Spacing := Result.Items.Last_Index + 1;
               Ascent := Float'Max (Ascent, Up * Style.Size / Float (Raster_Size) - Style.Baseline);
               Descent := Float'Max (Descent, -Down * Style.Size / Float (Raster_Size) + Style.Baseline);
               Leading := Float'Max (Leading, Style.Leading * Style.Size);
               declare
                  At_X : Float := Cursor;
               begin
                  --  One glyph per drawn codepoint, all of the same text.
                  for K in 1 .. Shown_As.Count loop
                     Result.Items.Append (Glyph'(Shown_As.Drawn (K), Part.Node, Part.First, Part.Limit, At_X,
                                                 Shown_As.Steps (K),
                                                 (if Shown_As.Count = 1 then Part.Glyph_Index else 0), 0.0, 0,
                                                 Shown_As.Scale, 0, False));
                     At_X := At_X + Shown_As.Steps (K);
                  end loop;
               end;
               Cursor := Cursor + Step;
            end Add;

            --  Ruby: each annotation set over its base, centred on it, the
            --  narrower of them centred in the width of the wider; what
            --  follows moved up to its end. The line grows to hold it.
            procedure Place_Ruby is
               K : Positive := Row.Start_Glyph;
               Ruby, Other, Seg : Natural;
               Part, Next : Ruby_Part;
            begin
               if not Has_Ruby then
                  return;
               end if;
               while K <= Result.Items.Last_Index loop
                  Classify (Result.Items (K).Node, Ruby, Part, Seg);
                  if Part /= Base_Part then
                     K := K + 1;
                  else
                     declare
                        Last : Positive := K;
                        Noted : Boolean := False;
                        Collapse : constant Boolean := Doc.Info (Ruby).Style.Ruby_Collapse;
                        Units : Unit_Array;
                        Count : Natural;
                        Pairs : Pair_Array;
                        Pair_Count : Positive;
                        Start, Old_End, Pen : Float;
                        Base_Size : constant Float := Size_Of (Result.Items (K).Node);
                        Shift : constant Float := Shift_Of (Result.Items (K).Node);

                        --  The size of the first unit of a part, 0 where it has none.
                        function Size_In (P : Ruby_Part) return Float is
                        begin
                           for J in 1 .. Count loop
                              if Units (J).Part = P then
                                 return Size_Of (Result.Items (Units (J).Index).Node);
                              end if;
                           end loop;
                           return 0.0;
                        end Size_In;

                        --  Set part P of pair Pr from Left in Room, as its ruby-align
                        --  spreads it, raised by Lift: marks kept where they are on
                        --  the character before them.
                        procedure Spread (P : Ruby_Part; Pr : Natural; Left, Room, Lift : Float) is
                           Letters : Natural := 0;
                           Used, Gap, At_X, Old_Lead, New_Lead : Float := 0.0;
                           Align : Ruby_Alignment := Space_Around;
                           Found : Boolean := False;
                        begin
                           for J in 1 .. Count loop
                              if Units (J).Part = P and then Units (J).Pair = Pr then
                                 if not Found then
                                    Align := Align_Of (Result.Items (Units (J).Index).Node);
                                    Found := True;
                                 end if;
                                 if Units (J).Width > 0.0 then
                                    Letters := Letters + 1;
                                    Used := Used + Units (J).Width;
                                 end if;
                              end if;
                           end loop;
                           if not Found then
                              return;
                           end if;
                           declare
                              Slack : constant Float := Float'Max (0.0, Room - Used);
                           begin
                              case Align is
                                 when Align_Start => At_X := Left;
                                 when Align_Center => At_X := Left + Slack / 2.0;
                                 when Space_Between =>
                                    if Letters > 1 then
                                       Gap := Slack / Float (Letters - 1);
                                       At_X := Left;
                                    else
                                       At_X := Left + Slack / 2.0;
                                    end if;
                                 when Space_Around =>
                                    Gap := (if Letters > 0 then Slack / Float (Letters) else 0.0);
                                    At_X := Left + Gap / 2.0;
                              end case;
                           end;
                           Old_Lead := At_X;
                           New_Lead := At_X;
                           for J in 1 .. Count loop
                              if Units (J).Part = P and then Units (J).Pair = Pr then
                                 declare
                                    G : Glyph renames Result.Items.Reference (Units (J).Index);
                                 begin
                                    if Units (J).Width > 0.0 then
                                       Old_Lead := Units (J).X;
                                       New_Lead := At_X;
                                       G.X := At_X;
                                       At_X := At_X + Units (J).Width + Gap;
                                    else
                                       G.X := New_Lead + (Units (J).X - Old_Lead);
                                    end if;
                                    G.Rise := G.Rise + Lift;
                                 end;
                              end if;
                           end loop;
                        end Spread;

                        --  Set the annotation beside pair Pr's base (inter-character)
                        --  down a column from Left, Room wide, about the base's middle.
                        procedure Stack (Pr : Natural; Left, Room : Float) is
                           Size : constant Float := Size_In (Beside_Part);
                           Letters : Natural := 0;
                           Placed : Natural := 0;
                           Top : Float;
                           Old_Lead, New_Lead, Lead_Rise : Float := 0.0;
                        begin
                           for J in 1 .. Count loop
                              if Units (J).Part = Beside_Part and then Units (J).Pair = Pr
                                and then Units (J).Width > 0.0
                              then
                                 Letters := Letters + 1;
                              end if;
                           end loop;
                           Top := 0.38 * Base_Size + Float (Letters) * Size / 2.0;
                           for J in 1 .. Count loop
                              if Units (J).Part = Beside_Part and then Units (J).Pair = Pr then
                                 declare
                                    G : Glyph renames Result.Items.Reference (Units (J).Index);
                                 begin
                                    if Units (J).Width > 0.0 then
                                       Placed := Placed + 1;
                                       Old_Lead := Units (J).X;
                                       New_Lead := Left + (Room - Units (J).Width) / 2.0;
                                       Lead_Rise := Top - Float (Placed) * Size + 0.12 * Size;
                                       G.X := New_Lead;
                                       G.Rise := G.Rise + Lead_Rise;
                                    else
                                       G.X := New_Lead + (Units (J).X - Old_Lead);
                                       G.Rise := G.Rise + Lead_Rise;
                                    end if;
                                 end;
                              end if;
                           end loop;
                           if Letters > 0 then
                              Ascent := Float'Max (Ascent, Top - Shift);
                              Descent := Float'Max (Descent, Float (Letters) * Size - Top + Shift);
                           end if;
                        end Stack;
                     begin
                        while Last < Result.Items.Last_Index and then Last - K < Max_Ruby - 1 loop
                           Classify (Result.Items (Last + 1).Node, Other, Next, Seg);
                           exit when Other /= Ruby or else Next = No_Part
                             or else (Next = Base_Part and then Noted and then not Collapse);
                           Noted := Noted or else Next /= Base_Part;
                           Last := Last + 1;
                        end loop;
                        if Noted then
                           Count := Last - K + 1;
                           Start := Result.Items (K).X;
                           Old_End := Start;
                           for J in K .. Last loop
                              declare
                                 U : Unit_Info renames Units (J - K + 1);
                              begin
                                 U.Index := J;
                                 Classify (Result.Items (J).Node, Other, U.Part, U.Segment);
                                 U.Width := Result.Items (J).Advance;
                                 U.X := Result.Items (J).X;
                                 Start := Float'Min (Start, U.X);
                                 Old_End := Float'Max (Old_End, U.X + U.Width);
                              end;
                           end loop;
                           Pair_Up (Units, Count, Collapse, Pairs, Pair_Count);
                           declare
                              Over_Size : constant Float := Size_In (Over_Part);
                              Under_Size : constant Float := Size_In (Under_Part);
                              --  An annotation's baseline over the base's, past the
                              --  base's ascent and its own descent; one under it,
                              --  past the base's descent and its own ascent.
                              Lift : constant Float := 0.9 * Base_Size + 0.2 * Over_Size;
                              Drop : constant Float := 0.25 * Base_Size + 0.85 * Under_Size;
                              Moved : Float;
                           begin
                              Pen := Start;
                              for Pr in 1 .. Pair_Count loop
                                 Spread (Base_Part, Pr, Pen, Pairs (Pr).Whole - Pairs (Pr).Beside, 0.0);
                                 Spread (Over_Part, Pr, Pen, Pairs (Pr).Whole, Lift);
                                 Spread (Under_Part, Pr, Pen, Pairs (Pr).Whole, -Drop);
                                 Stack (Pr, Pen + Pairs (Pr).Whole - Pairs (Pr).Beside, Pairs (Pr).Beside);
                                 Pen := Pen + Pairs (Pr).Whole;
                              end loop;
                              --  Annotations spanning the pairs, across all of them.
                              Spread (Over_Part, 0, Start, Pen - Start, Lift);
                              Spread (Under_Part, 0, Start, Pen - Start, -Drop);
                              Stack (0, Pen - Pairs (Pair_Count).Beside, Pairs (Pair_Count).Beside);
                              Moved := Pen - Old_End;
                              for J in Last + 1 .. Result.Items.Last_Index loop
                                 Result.Items.Reference (J).X := Result.Items (J).X + Moved;
                              end loop;
                              Cursor := Cursor + Moved;
                              if Over_Size > 0.0 then
                                 Ascent := Float'Max (Ascent, Lift + 0.9 * Over_Size - Shift);
                              end if;
                              if Under_Size > 0.0 then
                                 Descent := Float'Max (Descent, Drop + 0.25 * Under_Size + Shift);
                              end if;
                           end;
                        end if;
                        K := Last + 1;
                     end;
                  end if;
               end loop;
            end Place_Ruby;
         begin
            if Guikit.Bidi.Needs_Layout (Content) then
               if Content'Length > 8_192 then
                  raise Overflow;
               end if;
               declare
                  --  A line broken inside a word is laid out with its hyphen,
                  --  held to the direction of the word's last strong letter
                  --  by a mark, so it stands beside the word.
                  function Hyphen_Mark return String is
                     Pos : Integer := Points (A).First + 1;
                     C : Natural;
                     Left_To_Right : Boolean := True;
                  begin
                     while Pos <= Points (B).Limit loop
                        Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
                        case Guikit.Bidi.Class_Of (C) is
                           when Guikit.Bidi.L => Left_To_Right := True;
                           when Guikit.Bidi.R | Guikit.Bidi.AL => Left_To_Right := False;
                           when others => null;
                        end case;
                     end loop;
                     --  U+200E LEFT-TO-RIGHT MARK or U+200F RIGHT-TO-LEFT MARK.
                     return "-" & Character'Val (16#E2#) & Character'Val (16#80#)
                       & Character'Val (if Left_To_Right then 16#8E# else 16#8F#);
                  end Hyphen_Mark;
                  Hyphened : constant Boolean := not Final and then Points (B).Hyphen;
                  Ordered : constant Guikit.Bidi.Line :=
                    Guikit.Bidi.Lay_Out ((if Hyphened then Content & Hyphen_Mark else Content), Supports'Access);
                  Index : array (1 .. Content'Length) of Positive;
                  Before : Guikit.Bidi.Cluster;
                  Placed : Boolean := False;
                  Last_Shaped : Natural := 0;  --  The shaped cluster last placed, from its first chunk.
               begin
                  for J in A .. B loop
                     Index (Points (J).First - Offset + 1 .. Points (J).Limit - Offset) := [others => J];
                  end loop;
                  --  Visual neighbours of one text node and one direction kern by
                  --  their base glyphs in stored order: left then right in a
                  --  left-to-right run, right then left in a right-to-left one.
                  --  The pair's left glyph takes the adjustment either way.
                  for Chunk of Ordered.Clusters loop
                     if Chunk.First >= Content'Length then
                        --  The hyphen, drawn but not the book's text; its mark is not drawn.
                        if Chunk.First = Content'Length then
                           Add_Hyphen;
                        end if;
                        Placed := False;
                        goto Next_Chunk;
                     end if;
                     declare
                        J : constant Positive := Index (Chunk.First + 1);
                        Left_Of : constant Positive := (if Placed then Index (Before.First + 1) else J);
                     begin
                        --  A shaped cluster is placed once, from its own glyphs, at
                        --  its first chunk; its scalars' chunks are not drawn.
                        if Points (J).Shaped_Count > 0 or else Points (J).Formula /= 0 then
                           if J /= Last_Shaped then
                              if Points (J).Formula /= 0 then
                                 Add_Formula (J);
                              else
                                 Add_Shaped (J);
                              end if;
                              Last_Shaped := J;
                           end if;
                           Placed := False;
                           goto Next_Chunk;
                        end if;
                        if Placed and then Left_Of /= J and then Same_Run (Points (Left_Of).Node, Points (J).Node)
                          and then Before.Right_To_Left = Chunk.Right_To_Left
                          and then Before.Glyph_Count > 0 and then Chunk.Glyph_Count > 0
                        then
                           declare
                              L : constant Natural := Ordered.Glyphs (Before.Glyph_First);
                              R : constant Natural := Ordered.Glyphs (Chunk.Glyph_First);
                           begin
                              Shift (if Chunk.Right_To_Left then Kern (R, L, Points (J).Node)
                                     else Kern (L, R, Points (J).Node));
                           end;
                        end if;
                        for K in Chunk.Glyph_First .. Chunk.Glyph_First + Chunk.Glyph_Count - 1 loop
                           Add (Ordered.Glyphs (K), J);
                        end loop;
                        if Chunk.Glyph_Count > 0 then
                           Before := Chunk;
                           Placed := True;
                        end if;
                     end;
                     <<Next_Chunk>>
                  end loop;
               end;
            else
               for J in A .. B loop
                  declare
                     Pos : Integer := Points (J).First + 1;
                     C : Natural;
                  begin
                     if Points (J).Formula /= 0 then
                        Add_Formula (J);
                     elsif Points (J).Shaped_Count > 0 then
                        Add_Shaped (J);
                     elsif Composed_Hangul (Points (J).First + 1, Points (J).Limit + 1) /= 0 then
                        Add (Composed_Hangul (Points (J).First + 1, Points (J).Limit + 1), J);
                     else
                        while Pos <= Points (J).Limit loop
                           Guikit.Utf8.Decode_Next_Codepoint (Text, Pos, C);
                           Add (C, J);
                           exit when Points (J).Glyph_Index /= 0;
                        end loop;
                     end if;
                  end;
               end loop;
            end if;
            --  A line broken inside a word ends with a hyphen; one laid out in
            --  both directions has placed it beside the word.
            if not Final and then Points (B).Hyphen and then not Guikit.Bidi.Needs_Layout (Content) then
               Add_Hyphen;
            end if;
            Place_Ruby;
            Row.End_Glyph := Result.Items.Last_Index;
            Shift_Inline (Row.Start_Glyph, Row.End_Glyph);
            Row.Height := Float'Max (1.0, Float'Max (Leading, Ascent + Descent));
            Row.Width := Cursor;
            Row.X := X;
            if Item.Align = Center then
               Row.X := X + Float'Max (0.0, (Available - Cursor) / 2.0);
            elsif Item.Align = Right or else (Item.Align = Styles.Start and then Item.Flow = RTL) then
               Row.X := X + Float'Max (0.0, Available - Cursor);
            end if;
            if Top > Fresh
              and then (New_Page or else (New_Column and then Multi_Root /= 0)
                        or else (New_Region and then Region_Bounded) or else Top + Row.Height > Page_End)
            then
               if New_Column and then Multi_Root /= 0 and then not New_Page and then Multi_Col < Multi_Count then
                  Forced_Rows.Include (Result.Rows.Last_Index + 1);
               end if;
               Break_Page (Whole => New_Page);
            end if;
            New_Page := False;
            New_Column := False;
            New_Region := False;
            Row.X := Row.X + Column_X;
            Row.Page := Result.Pages;
            Row.Y := Top;
            Row.Baseline := Top + Ascent + (Row.Height - Ascent - Descent) / 2.0;
            Row.Fragment := Current_Fragment;
            Top := Top + Row.Height;
            Result.Rows.Append (Row);
         end Write_Line;
      begin
         for J in 1 .. Boundaries'Last - 1 loop
            declare
               A : constant Positive := Start + Boundaries (J) - 1;
               B : constant Positive := Start + Boundaries (J + 1) - 1;
               Step : Float := 0.0;
               Tail : Natural;
            begin
               if Stop.Requested then
                  raise Cancel;
               end if;
               --  The node holding the text, a formula's own element where
               --  it has no text: one made of pictures (mglyph).
               while Node <= Doc.Info.Last_Index and then
                 ((Doc.Info (Node).Kind not in Documents.Text_Node | Documents.Image
                   and then Doc.Info (Node).Formula /= Node) or else Doc.Info (Node).Limit < A)
               loop
                  Node := Node + 1;
               end loop;
               if Node > Doc.Info.Last_Index then
                  raise Overflow;
               end if;
               while Opportunities (Opportunity) < Boundaries (J + 1) loop
                  Opportunity := Opportunity + 1;
               end loop;
               Measure (A, B, Node, Step, Tail);
               Points.Append (Cluster'(A - 1, B - 1, Node, Step, Opportunities (Opportunity) = Boundaries (J + 1), 0,
                                       Tail, 0, 0, 0, False, 0));
            end;
         end loop;
         if Can_Shape then
            Shape_Runs (Guikit.Bidi.Needs_Layout (Data));
         end if;
         Join_Formulas;
         Kern_Clusters;
         Hyphenate_Words;
         Fit_Ruby;
         Block := Points (1).Node;
         while Block > 1 and then Doc.Info (Block).Style.Display /= Block_Box loop
            Block := Doc.Tree (Block).Parent;
         end loop;
         Item := Doc.Info (Block).Style;
         --  Entered first: a float this paragraph opens sets the column its
         --  margins are measured in.
         New_Page := New_Page or else Item.Break_Before;
         New_Column := New_Column or else Item.Column_Before;
         New_Region := New_Region or else Item.Region_Before;
         Enter (Block, Start);
         declare
            Parent : Natural := Doc.Tree (Block).Parent;
            --  A multi-column box's own edges are outside its columns.
            Own : constant Boolean := Block /= Multi_Root;
            Left : Float := (if Own then Item.Margin.Left + Item.Padding.Left + Item.Border.Left else 0.0);
            Right : Float := (if Own then Item.Margin.Right + Item.Padding.Right + Item.Border.Right else 0.0);
            Left_Room : Float := (if Own then Extra (Block, True) else 0.0);
            Right_Room : Float := (if Own then Extra (Block, False) else 0.0);
         begin
            while Parent /= 0 and then Parent /= Column_Stop loop
               declare
                  P : Computed renames Doc.Info (Parent).Style;
               begin
                  Left := Left + P.Margin.Left + P.Padding.Left + P.Border.Left;
                  Right := Right + P.Margin.Right + P.Padding.Right + P.Border.Right;
                  Left_Room := Left_Room + Extra (Parent, True);
                  Right_Room := Right_Room + Extra (Parent, False);
                  if Doc.Info (Parent).Kind = Documents.List
                    and then (Item.Marker /= None or else (Item.Marker_Set and then Length (Item.Marker_Content) > 0))
                  then
                     Left := Left + 2.0 * Item.Size;
                  end if;
               end;
               Parent := Doc.Tree (Parent).Parent;
            end loop;
            Item.Margin.Left := Float'Max (0.0, Float'Min (Float'Min (4096.0, W * 0.4), Left)) + Left_Room;
            Item.Margin.Right := Float'Max (0.0, Float'Min (Float'Min (4096.0, W * 0.4), Right)) + Right_Room;
            Item.Padding.Left := 0.0;
            Item.Padding.Right := 0.0;
            --  A table cell's width, where Extra leaves it to the table.
            if Item.Width > 0.0 and then W <= 4096.0 and then Own
              and then Doc.Info (Block).Kind in Documents.Table | Documents.Row | Documents.Cell | Documents.Image
            then
               Item.Margin.Right := Float'Max (Item.Margin.Right, W - Item.Margin.Left - Item.Width);
            end if;
            Item.Indent := Float'Max (-Item.Margin.Left, Float'Min (Item.Indent, W * 0.2));
         end;
         Align_Cells;
         --  A block's ::first-line: its nodes restyled, the clusters measured
         --  again with those styles for its first line; the rest keep their
         --  measures. Shaped complex-script clusters keep their style.
         if Doc.Info (Block).First_Line /= 0 and then Points (1).First <= Doc.Info (Block).First
           and then not (for some P of Points => P.Shaped_Count > 0)
         then
            Line_Map.Clear;
            for N in Points.First_Element.Node .. Points.Last_Element.Node loop
               if Doc.Info (N).Kind = Documents.Text_Node then
                  declare
                     Restyled : Documents.Node := Doc.Info (N);
                  begin
                     Restyled.Style := Styles.On_First_Line
                       (Doc.Info (N).Style, Doc.Info (Block).Style, Doc.First_Lines (Doc.Info (Block).First_Line));
                     Result.Line_Nodes.Append (Restyled);
                     Line_Map.Insert (N, Result.Line_Nodes.Last_Index);
                  end;
               end if;
            end loop;
            Normal := Points;
            Line_Mode := True;
            for P of Points loop
               if P.Formula = 0 then
                  Measure (P.First + 1, P.Limit + 1, P.Node, P.Advance, P.Tail);
               end if;
            end loop;
            Kern_Clusters;
            Fit_Ruby;
         end if;
         while First <= Points.Last_Index loop
            --  Beside floats a line is shorter; one with no room for its first
            --  cluster moves below the float that is in the way.
            Line_Left := 0.0;
            Line_Right := 0.0;
            if Float_Root = 0 and then not Floats.Is_Empty then
               for Attempt in 1 .. 64 loop
                  Line_Left := Float'Max (0.0, Intrusion (Top, True) - Item.Margin.Left);
                  Line_Right := Float'Max (0.0, Intrusion (Top, False) - Item.Margin.Right);
                  exit when Line_Left + Line_Right = 0.0 or else Next_Bottom (Top) = Top
                    or else W - Item.Margin.Left - Item.Margin.Right - Line_Left - Line_Right
                              - (if First = 1 then Item.Indent else 0.0) >= Points (First).Advance;
                  Top := Next_Bottom (Top);
               end loop;
            end if;
            declare
               Available : constant Float := W - Item.Margin.Left - Item.Margin.Right
                 - Item.Padding.Left - Item.Padding.Right - (if First = 1 then Item.Indent else 0.0)
                 - Line_Left - Line_Right;
               Used : Float := 0.0;
               Break_At : Natural := 0;
               --  hyphenate-limit-lines: after as many hyphenated lines as it
               --  allows, a line ends with a hyphen only where it cannot
               --  break otherwise.
               Capped : constant Boolean := Item.Hyphen_Lines > 0 and then Hyphen_Run >= Item.Hyphen_Lines;
               Held : Natural := 0;
               Next : Positive := First;
            begin
               while Next <= Points.Last_Index loop
                  exit when Next > First and then Used + Points (Next).Advance > Available;
                  Used := Used + Points (Next).Advance;
                  --  A break with a hyphen is taken only where the hyphen fits.
                  if Points (Next).Hyphen then
                     if Used + Hyphen_Step (Next) <= Available then
                        if Capped then
                           Held := Next;
                        else
                           Break_At := Next;
                        end if;
                     end if;
                  elsif Points (Next).Allowed then
                     Break_At := Next;
                  end if;
                  Next := Next + 1;
               end loop;
               if Break_At < First then
                  Break_At := Held;
               end if;
               if Next <= Points.Last_Index and then Break_At >= First then
                  Next := Break_At + 1;
               end if;
               Hyphen_Run := (if Next <= Points.Last_Index and then Points (Next - 1).Hyphen then Hyphen_Run + 1
                              else 0);
               declare
                  Placed : constant Positive := Result.Items.Last_Index + 1;
               begin
                  Write_Line (First, Next - 1, Next > Points.Last_Index);
                  if Line_Mode then
                     --  The first line is placed: its glyphs keep their restyled
                     --  nodes, and the rest is measured as before.
                     for K in Placed .. Result.Items.Last_Index loop
                        if Line_Map.Contains (Result.Items (K).Node) then
                           Result.Items.Reference (K).Line_Style := Line_Map (Result.Items (K).Node);
                        end if;
                     end loop;
                     Line_Mode := False;
                     for K in Next .. Points.Last_Index loop
                        Points.Replace_Element (K, Normal (K));
                     end loop;
                  end if;
               end;
               First := Next;
            end;
         end loop;
         --  The space above each box opened here, now its first row is placed.
         for I in 1 .. Open_Count loop
            if Open (I).Index /= 0 and then Result.Decorations (Open (I).Index).First_Row = Initial_Row then
               Result.Decorations.Reference (Open (I).Index).Above :=
                 (if Result.Rows (Initial_Row).Page = Open (I).Page
                  then Float'Max (0.0, Result.Rows (Initial_Row).Y - Open (I).Y) else 0.0);
            end if;
         end loop;
         Balance;
         Keep_With_Previous;
         while Open_Count > 0 and then Doc.Info (Open (Open_Count).Node).Limit <= Last loop
            Leave;
         end loop;
         New_Page := Item.Break_After;
         New_Column := Item.Column_After;
         New_Region := Item.Region_After;
         Previous_First := Initial_Row;
         Previous_Avoid := Item.Avoid_After;
         Previous_Gap := Item.Margin.Bottom;
      end Paragraph;

      procedure Illustration (Start, Last : Positive) is
         P : Media.Picture renames Doc.Pictures (Node);
         Style : Computed renames Doc.Info (Node).Style;
         Block : Natural := Node;
      begin
         --  The boxes around the image open as for a paragraph: a floated
         --  image, or a float holding one, lays it out in the float's column.
         while Block > 1 and then Doc.Info (Block).Style.Display /= Block_Box loop
            Block := Doc.Tree (Block).Parent;
         end loop;
         Previous_First := 0;
         Enter (Block, Start);
         declare
            --  In vertical text a picture's height is along the line, its
            --  width across: laid out so, it is upright once turned.
            Along : constant Positive := (if Vertical then P.Height else P.Width);
            Over : constant Positive := (if Vertical then P.Width else P.Height);
            Wanted_Along : constant Float := (if Vertical then Style.Height else Style.Width);
            Wanted_Over : constant Float := (if Vertical then Style.Width else Style.Height);
            Scale : constant Float := Float'Min
              (Float'Min (W, (if Wanted_Along > 0.0 then Wanted_Along else Float (Along) * Doc.Scale))
                 / Float (Along),
               Float'Min (H, (if Wanted_Over > 0.0 then Wanted_Over else H)) / Float (Over));
            DX : constant Float := Float'Max (1.0, Float (Along) * Scale);
            DY : constant Float := Float'Max (1.0, Float (Over) * Scale);
            N : constant Positive := Result.Items.Last_Index + 1;
            X : Float;
         begin
            Flush;
            if Top > Fresh and then (New_Page or else (New_Region and then Region_Bounded) or else Top + DY > Page_End)
            then
               Break_Page (Whole => New_Page);
            end if;
            New_Page := False;
            New_Column := False;
            New_Region := False;
            --  In a float the image keeps to its content's left edge, which
            --  the float shrinks to; elsewhere it is centered.
            X := Column_X +
              (if Float_Root /= 0 then Float'Min (Inset (Node, True), Float'Max (0.0, W - DX)) else (W - DX) / 2.0);
            Result.Items.Append (Glyph'(16#FFFC#, Node, Start - 1, Last - 1, 0.0, DX, 0, 0.0, 0, 1.0, 0, False));
            Result.Rows.Append (Line'(Start - 1, Natural'Min (Text'Last, Last), N, N, Result.Pages, X, Top, Top, DY,
                                      DX, Current_Fragment, False));
            Top := Top + DY;
         end;
         while Open_Count > 0 and then Doc.Info (Open (Open_Count).Node).Limit <= Last loop
            Leave;
         end loop;
         Previous_First := 0;
      end Illustration;

      --  Elements set in another writing mode than this flow's (orthogonal
      --  flows): the outermost block box around node N whose writing mode
      --  is not the flow's, inside Root and below the root element; 0 when
      --  none.
      function Orthogonal_Root (N : Positive) return Natural is
         A : Natural := N;
         Found : Natural := 0;
      begin
         if not Mixed then
            return 0;
         end if;
         --  The root element's mode may differ from the body's, which sets
         --  the chapter's.
         while A /= 0 and then A /= Root loop
            if Doc.Info (A).Style.Writing /= Writing and then Doc.Info (A).Style.Display = Block_Box
              and then Doc.Tree (A).Parent in 1 .. Doc.Info.Last_Index
            then
               Found := A;
            end if;
            A := Doc.Tree (A).Parent;
         end loop;
         return Found;
      end Orthogonal_Root;

      --  The rows of an orthogonal flow placed in vertical text, kept until
      --  the lines are turned: they follow the row that holds their place.
      type Insert is record
         Row : Positive := 1;
         Rows : Lines.Vector;
      end record;
      package Inserts is new Ada.Containers.Vectors (Positive, Insert);
      Pending : Inserts.Vector;
      --  Their column rules, placed once the flow's own are turned.
      Pending_Rules : Rule_Vectors.Vector;

      --  Element E, set in another writing mode than this flow's, laid out
      --  on its own as wide (in vertical text, as high) as its content needs
      --  up to the page's room, and placed as one block: a slice of it for
      --  each of its pages, each on this flow's page where it fits.
      procedure Orthogonal (E : Positive; Start : Positive) is
         Block : Natural := Doc.Tree (E).Parent;
         --  Its pages: as wide as the page and as high as the line is long
         --  in vertical text; across, as wide as the line and as high as the page.
         Sub_W : Positive := Positive'Max (1, Integer (if Vertical then H else W));
         Sub_H : constant Positive := Positive'Max (1, Integer (if Vertical then W else H));
         Sub_Writing : constant Writing_Mode := Doc.Info (E).Style.Writing;
         Sub : Flow;
         Sub_Status : Code;
         Sub_Places : Frame_Maps.Map;
         Sub_Limits : Limit_Maps.Map;
         --  Its inline end, past its content (its bottom down the page).
         End_Margin : constant Float := Float'Max (0.0, Doc.Info (E).Style.Margin.Right);
         End_Inset : constant Float := End_Margin + Doc.Info (E).Style.Border.Right + Doc.Info (E).Style.Padding.Right;

         procedure Lay is
         begin
            Sub_Places.Clear;
            Sub_Limits.Clear;
            Reflow_Page (Doc, Font, Sub_W, Sub_H, Stop, Sub, Sub_Status, Sub_Places, Measuring => False,
                         Column_Limits => Sub_Limits, Root => E, Depth => Depth + 1);
            case Sub_Status is
               when OK => null;
               when Stopped => raise Cancel;
               when Layout_Error => raise Missing_Font;
               when others => raise Overflow;
            end case;
         end Lay;

         --  How far its page P reaches: along this flow's lines (Along) and
         --  across them, from the sub-page's left or top edge.
         --  Its rows past their inline end, its panels past its margin there;
         --  measured before it is narrowed, the rows alone, as its box spans
         --  the page.
         procedure Reach (P : Natural; Along, Across_Lines : out Float; Boxes : Boolean := True) is
            Low_X : Float := Float (Sub_W);
            High_X, High_Y : Float := 0.0;
            procedure Take (X, Y, Wide, High, Past : Float) is
            begin
               Low_X := Float'Min (Low_X, X);
               High_X := Float'Max (High_X, X + Wide + (if Vertical then Past else 0.0));
               High_Y := Float'Max (High_Y, Y + High + (if Vertical then 0.0 else Past));
            end Take;
         begin
            for R of Sub.Rows loop
               if P = 0 or else R.Page = P then
                  Take (R.X, R.Y, R.Width, R.Height, End_Inset);
               end if;
            end loop;
            for Q of Sub.Panels loop
               if Boxes and then (P = 0 or else Q.Page = P) then
                  Take (Q.X, Q.Y, Q.Width, Q.Height, End_Margin);
               end if;
            end loop;
            Low_X := Float'Min (Low_X, High_X);
            if Vertical then
               --  Lines across the page set in columns down this one.
               Along := High_X;
               Across_Lines := High_Y;
            else
               --  Columns down the page set in lines across this one.
               Along := High_Y;
               --  Measured from its rows, its box's block end past them.
               Across_Lines := (if Sub_Writing = Vertical_LR then High_X else Float (Sub_W) - Low_X)
                 + (if Boxes then 0.0
                    else Doc.Info (E).Style.Border.Bottom + Doc.Info (E).Style.Padding.Bottom);
            end if;
         end Reach;
      begin
         while Block > 1 and then Doc.Info (Block).Style.Display /= Block_Box loop
            Block := Doc.Tree (Block).Parent;
         end loop;
         Previous_First := 0;
         if Block /= 0 then
            Enter (Block, Start);
         end if;
         Flush;
         Lay;
         --  As narrow as its content: laid out again at that width.
         declare
            Along, Across_Lines : Float;
            Used : Float;
         begin
            Reach (0, Along, Across_Lines, Boxes => False);
            Used := (if Vertical then Along else Across_Lines);
            if Used >= 1.0 and then Used + 1.0 < Float (Sub_W) then
               Sub_W := Positive'Max (1, Integer (Float'Ceiling (Used)));
               Lay;
            end if;
         end;
         declare
            Item_Base : constant Natural := Result.Items.Last_Index;
            Style_Base : constant Natural := Result.Line_Nodes.Last_Index;
         begin
            for G of Sub.Items loop
               Result.Items.Append ((G with delta Line_Style => (if G.Line_Style = 0 then 0
                                                                 else G.Line_Style + Style_Base)));
            end loop;
            for N of Sub.Line_Nodes loop
               Result.Line_Nodes.Append (N);
            end loop;
            for P in 1 .. Sub.Pages loop
               declare
                  Along, Across_Lines : Float;
                  DX, DY : Float;
                  Moved : Lines.Vector;
               begin
                  Reach (P, Along, Across_Lines);
                  if Along > 0.0 then
                     if Top > Fresh and then (New_Page or else Top + Along > Page_End) then
                        Break_Page (Whole => New_Page);
                     end if;
                     New_Page := False;
                     New_Column := False;
                     New_Region := False;
                     if Vertical then
                        DX := (if Writing = Vertical_RL then H - (Top + Along) else Top);
                        DY := Column_X;
                     else
                        DX := Column_X;
                        DY := Top;
                     end if;
                     for R of Sub.Rows loop
                        if R.Page = P then
                           Moved.Append ((R with delta Start_Glyph => R.Start_Glyph + Item_Base,
                                                       End_Glyph => R.End_Glyph + Item_Base,
                                                       X => R.X + DX, Y => R.Y + DY, Baseline => R.Baseline + DY,
                                                       Page => Result.Pages, Fragment => 0));
                        end if;
                     end loop;
                     for Q of Sub.Panels loop
                        if Q.Page = P then
                           Result.Panels.Append ((Q with delta X => Q.X + DX, Y => Q.Y + DY, Page => Result.Pages));
                        end if;
                     end loop;
                     --  An orthogonal flow across the page keeps its boxes as
                     --  rows give them: as panels here.
                     Slice_Boxes (Sub, Float (Sub_H), Horizontal_TB, Result.Panels, DX, DY, Only => P,
                                  On => Result.Pages);
                     for R of Sub.Rules loop
                        if R.Page = P then
                           declare
                              Placed : Rule := R;
                           begin
                              Placed.Page := Result.Pages;
                              if R.Turned then
                                 Placed.X := R.X + DY;
                                 Placed.Top := R.Top + DX;
                                 Placed.Bottom := R.Bottom + DX;
                              else
                                 Placed.X := R.X + DX;
                                 Placed.Top := R.Top + DY;
                                 Placed.Bottom := R.Bottom + DY;
                              end if;
                              if Vertical then
                                 Pending_Rules.Append (Placed);
                              else
                                 Result.Rules.Append (Placed);
                              end if;
                           end;
                        end if;
                     end loop;
                     if Vertical then
                        --  Its place among the lines, turned with them; its
                        --  rows follow that column.
                        Result.Rows.Append
                          (Line'(Doc.Info (E).First, Doc.Info (E).First, Result.Items.Last_Index + 1,
                                 Result.Items.Last_Index, Result.Pages, Column_X, Top, Top, Along, Across_Lines,
                                 Current_Fragment, False));
                        Pending.Append (Insert'(Result.Rows.Last_Index, Moved));
                     else
                        Result.Rows.Append_Vector (Moved);
                     end if;
                     Top := Top + Along;
                  end if;
               end;
            end loop;
         end;
         while Open_Count > 0 and then Doc.Info (Open (Open_Count).Node).Limit <= Doc.Info (E).Limit loop
            Leave;
         end loop;
         Previous_First := 0;
      end Orthogonal;

      --  The region whose generated placeholder text node N is, 0 when none.
      function Placeholder_Of (N : Positive) return Natural is
         Box_Node : constant Natural := Doc.Tree (N).Parent;
         R : constant Natural := (if Box_Node = 0 then 0 else Doc.Tree (Box_Node).Parent);
      begin
         return (if R /= 0 and then Doc.Info (Box_Node).Generated and then Doc.Info (R).Region /= 0
                   and then not Doc.Info (R).Holds_Flow then R else 0);
      end Placeholder_Of;

      --  Vertical text: the lines laid out across a page as high as this one
      --  is wide, turned into columns down it (Flow.Vertical): each line a
      --  column, right to left (vertical-rl) or left to right, its top at
      --  the column's right; each character a cell of it, the marks on it
      --  with it, a run set across (text-combine-upright) one cell, a
      --  picture one. An upright character's em is centred in its cell;
      --  one on its side has its origin where the line's baseline turned
      --  is. Block backgrounds, borders and rules are not drawn.
      procedure Turn is
         Cells : Lines.Vector;
         Next_Insert : Positive := 1;
         function Style_Of (G : Glyph) return Computed is
           (if G.Line_Style /= 0 and then G.Line_Style <= Result.Line_Nodes.Last_Index
            then Result.Line_Nodes (G.Line_Style).Style else Doc.Info (G.Node).Style);
      begin
         --  Block boxes as panels, turned; column rules across the page.
         Slice_Boxes (Result, H, Writing, Result.Panels);
         Result.Decorations.Clear;
         for R of Result.Rules loop
            R.Turned := True;
            if Writing = Vertical_RL then
               declare
                  Top : constant Float := R.Top;
               begin
                  R.Top := H - R.Bottom;
                  R.Bottom := H - Top;
               end;
            end if;
         end loop;
         Across := True;
         for Row_Index in 1 .. Result.Rows.Last_Index loop
            declare
               R : constant Line := Result.Rows (Row_Index);
               Column : constant Float := (if Writing = Vertical_RL then H - (R.Y + R.Height) else R.Y);
               Over : constant Float := R.Baseline - R.Y;  --  The baseline below the line's top.
               K : Natural := R.Start_Glyph;
            begin
               if R.Start_Glyph > R.End_Glyph then
                  Cells.Append ((R with delta X => Column, Y => R.X, Baseline => R.X,
                                              Height => Float'Max (1.0, R.Width), Width => R.Height, Vertical => True));
               end if;
               while K in R.Start_Glyph .. R.End_Glyph loop
                  declare
                     Lead : constant Glyph := Result.Items (K);
                     Lead_Style : constant Computed := Style_Of (Lead);
                     Size : constant Float := Lead_Style.Size * Lead.Scale;
                     Picture : constant Boolean := Doc.Pictures.Contains (Lead.Node);
                     Set_Across : constant Boolean := Combined (Lead.Node) and then not Picture;
                     Last : Positive := K;
                     Top : constant Float := R.X + Lead.X;
                     Long : Float;
                     Cell : Line;
                  begin
                     while not Picture and then Last < R.End_Glyph
                       and then (Result.Items (Last + 1).Advance = 0.0
                                 or else (Set_Across and then Result.Items (Last + 1).Node = Lead.Node))
                       and then not Doc.Pictures.Contains (Result.Items (Last + 1).Node)
                     loop
                        Last := Last + 1;
                     end loop;
                     Long := Float'Max (0.0, Result.Items (Last).X + Result.Items (Last).Advance - Lead.X);
                     Cell := (First => Lead.First, Limit => (if Last = R.End_Glyph then R.Limit
                                                              else Result.Items (Last).Limit),
                              Start_Glyph => K, End_Glyph => Last, Page => R.Page, X => Column, Y => Top,
                              Baseline => Top, Height => Float'Max (1.0, Long), Width => R.Height,
                              Fragment => R.Fragment, Vertical => True);
                     if Picture then
                        --  Laid out with its height along the line: upright now.
                        Cell.Height := Float'Max (1.0, R.Width);
                        Cell.Y := R.X;
                        Result.Items.Reference (K).X := 0.0;
                     elsif Set_Across or else Stands (Lead.Codepoint, Lead.Node) then
                        declare
                           --  Across the cell, where the em's middle is; along it, the
                           --  baseline below the cell's middle, of the run set across
                           --  shrunk to an em if it is longer.
                           Middle : constant Float := R.Height - (Over + Lead_Style.Baseline - Lead.Rise) + 0.38 * Size;
                           Shrink : constant Float := (if Set_Across and then Long > Size then Size / Long else 1.0);
                           Wide : constant Float :=
                             (if Set_Across then Long
                              elsif Lead.Glyph_Index /= 0 or else Lead.Font_Index /= 0
                              then Advance (0, Lead.Node, Lead.Glyph_Index, Lead.Font_Index) * Lead.Scale
                              else Advance (Lead.Codepoint, Lead.Node) * Lead.Scale);
                           Line_At : constant Float := Top + Long / 2.0 + 0.38 * Size * Shrink;
                        begin
                           Cell.Baseline := Line_At - Lead_Style.Baseline;
                           for J in K .. Last loop
                              declare
                                 G : Glyph renames Result.Items.Reference (J);
                              begin
                                 G.X := Middle - Wide * Shrink / 2.0 + (G.X - Lead.X) * Shrink;
                                 G.Rise := (if J = K then 0.0 else G.Rise - Lead.Rise);
                                 G.Scale := G.Scale * Shrink;
                              end;
                           end loop;
                        end;
                     else
                        Cell.Baseline := Top - Lead_Style.Baseline;
                        for J in K .. Last loop
                           declare
                              G : Glyph renames Result.Items.Reference (J);
                              Shift : constant Float := Style_Of (Result.Items (J)).Baseline;
                              Pen : constant Float := R.X + G.X;
                              Raised : constant Float := G.Rise;
                           begin
                              G.Turned := True;
                              --  Its baseline turned, moved right by its rise; its pen
                              --  down the page (Rise, which the renderer takes off).
                              G.X := R.Height - (Over + Shift - Raised);
                              G.Rise := Cell.Baseline + Shift - Pen;
                           end;
                        end loop;
                     end if;
                     Cells.Append (Cell);
                     K := Last + 1;
                  end;
               end loop;
            end;
            --  An orthogonal flow's rows, after the column holding its place.
            while Next_Insert <= Pending.Last_Index and then Pending (Next_Insert).Row = Row_Index loop
               Cells.Append_Vector (Pending (Next_Insert).Rows);
               Next_Insert := Next_Insert + 1;
            end loop;
         end loop;
         Across := False;
         Result.Rows := Cells;
         Result.Rules.Append_Vector (Pending_Rules);
         Result.Vertical := True;
      end Turn;

      Start : Positive := 1;
   begin
      Result := (others => <>);
      Status := OK;
      if Stop.Requested then
         raise Cancel;
      elsif not Seg.Available then
         raise Missing_Font;
      end if;
      Start := Lo;
      for I in Lo .. Hi + 1 loop
         if I <= Skip_Until then
            --  Laid out in an orthogonal flow.
            Start := I + 1;
         elsif I - Start > 32_768 then
            raise Overflow;
         elsif I > Hi or else Text (I) = ASCII.LF then
            if I /= Start then
               Charge_Work;
               while Node <= Doc.Info.Last_Index and then
                 (Doc.Info (Node).Kind not in Documents.Text_Node | Documents.Image
                  or else Doc.Info (Node).Limit < Start)
               loop
                  Node := Node + 1;
               end loop;
               if Node <= Doc.Info.Last_Index and then Orthogonal_Root (Node) /= 0 then
                  Orthogonal (Orthogonal_Root (Node), Start);
                  Skip_Until := Doc.Info (Orthogonal_Root (Node)).Limit;
               elsif Doc.Pictures.Contains (Node) then
                  Illustration (Start, I);
               elsif Placeholder_Of (Node) /= 0 then
                  Region_Space (Start, I, Placeholder_Of (Node));
               else
                  Paragraph (Start, I, I <= Text'Last);
               end if;
            elsif I <= Hi and then (Root = 0 or else I /= Lo) and then I /= Skip_Until + 1 then
               if Top > Fresh and then Top + 20.0 > Page_End then
                  Break_Page;
               end if;
               Result.Rows.Append
                 (Line'(I - 1, I, 1, 0, Result.Pages, Column_X, Top, Top, 20.0, 0.0, Current_Fragment, False));
               Top := Top + 20.0;
            end if;
            Start := I + 1;
         end if;
      end loop;
      while Open_Count > 0 loop
         Leave;
      end loop;
      if Vertical and then not Measuring then
         Turn;
      end if;
      --  The first pass: each region where its row ended up.
      if Measuring then
         for F of Places loop
            if F.Anchor in 1 .. Result.Rows.Last_Index then
               F.Page := Result.Rows (F.Anchor).Page;
               F.X := Result.Rows (F.Anchor).X;
               F.Y := Result.Rows (F.Anchor).Y;
            end if;
         end loop;
      end if;
      if not Budgets.Reserve (Result.Reservation, Budgets.Layouts, Built) then
         raise Overflow;
      end if;
   exception
      when Cancel =>
         Result := (others => <>);
         Status := Stopped;
      when Overflow | Storage_Error =>
         Result := (others => <>);
         Status := Too_Large;
      when Missing_Font =>
         Result := (others => <>);
         Status := Layout_Error;
   end Reflow_Page;

   --  With regions a flow goes on in, a first pass finds where they are.
   procedure Reflow_Regions
     (Doc : Documents.Chapter; Font : in out Textrender.Renderer; Width, Height : Positive;
      Stop : Jobs.Cancellation; Result : out Flow; Status : out Code)
   is
      Places : Frame_Maps.Map;
      Limits : Limit_Maps.Map;
   begin
      if (for some N of Doc.Info => N.Region_Count > 1) then
         Reflow_Page (Doc, Font, Width, Height, Stop, Result, Status, Places, Measuring => True,
                      Column_Limits => Limits);
         if Status /= OK then
            return;
         end if;
      end if;
      Reflow_Page (Doc, Font, Width, Height, Stop, Result, Status, Places, Measuring => False,
                   Column_Limits => Limits);
      --  Columns with floats on their last page: bisected over passes, the
      --  last with the lowest height found high enough.
      for Pass in 1 .. 8 loop
         exit when Status /= OK or else Limits.Is_Empty;
         declare
            Searching : Boolean := False;
         begin
            for L of Limits loop
               if L.Tried then
                  if L.Over then
                     L.Low := L.Limit;
                  else
                     L.High := L.Limit;
                  end if;
               end if;
               L.Tried := False;
               L.Over := False;
               if L.High - L.Low > 1.0 and then Pass < 8 then
                  L.Limit := (L.Low + L.High) / 2.0;
                  Searching := True;
               else
                  L.Limit := L.High;
               end if;
            end loop;
            Reflow_Page (Doc, Font, Width, Height, Stop, Result, Status, Places, Measuring => False,
                         Column_Limits => Limits);
            exit when not Searching;
         end;
      end loop;
   end Reflow_Regions;

   procedure Reflow
     (Doc : Documents.Chapter; Font : in out Textrender.Renderer; Width, Height : Positive;
      Stop : Jobs.Cancellation; Result : out Flow; Status : out Code)
   is
   begin
      --  Old Hangul has its own face, loaded once a chapter needs it.
      if not Last_Resort.Wanted and then Last_Resort.Has_Old_Hangul (To_String (Doc.Visible)) then
         Last_Resort.Want;
      end if;
      Last_Resort.Sync (Font);
      if not Doc.Fixed then
         Reflow_Regions (Doc, Font, Width, Height, Stop, Result, Status);
         return;
      end if;
      --  A fixed page: laid out at its own size, clipped to that one page,
      --  and centred in its slot (Doc.Area_Width) and the page height.
      Reflow_Regions (Doc, Font, Doc.Page_Width, Doc.Page_Height, Stop, Result, Status);
      if Status /= OK then
         return;
      end if;
      declare
         DX : constant Float := Float'Max (0.0, Float (Doc.Area_Width - Integer'Min (Doc.Area_Width, Doc.Page_Width))
                                         / 2.0);
         DY : constant Float := Float'Max (0.0, Float (Height - Integer'Min (Height, Doc.Page_Height)) / 2.0);
         Kept, Last_Glyph : Natural := 0;
      begin
         while Kept < Result.Rows.Last_Index and then Result.Rows (Kept + 1).Page = 1 loop
            Kept := Kept + 1;
         end loop;
         for R in 1 .. Kept loop
            Last_Glyph := Natural'Max (Last_Glyph, Result.Rows (R).End_Glyph);
         end loop;
         Result.Items.Set_Length (Ada.Containers.Count_Type (Last_Glyph));
         Result.Rows.Set_Length (Ada.Containers.Count_Type (Kept));
         for I in reverse 1 .. Result.Decorations.Last_Index loop
            if Result.Decorations (I).First_Row > Kept then
               Result.Decorations.Delete (I);
            else
               Result.Decorations (I).Last_Row := Natural'Min (Kept, Result.Decorations (I).Last_Row);
               Result.Decorations (I).X := Result.Decorations (I).X + DX;
            end if;
         end loop;
         for I in reverse 1 .. Result.Rules.Last_Index loop
            if Result.Rules (I).Page > 1 then
               Result.Rules.Delete (I);
            else
               Result.Rules (I).X := Result.Rules (I).X + DX;
               Result.Rules (I).Top := Result.Rules (I).Top + DY;
               Result.Rules (I).Bottom := Result.Rules (I).Bottom + DY;
            end if;
         end loop;
         for R of Result.Rows loop
            R.X := R.X + DX;
            R.Y := R.Y + DY;
            R.Baseline := R.Baseline + DY;
         end loop;
         for F of Result.Fragments loop
            F.X := F.X + DX;
         end loop;
         Result.Pages := 1;
      end;
   end Reflow;
end Books.Layout;
