with Ada.Calendar;
with Books.Layout;
with Books.Colors;
with Ada.Containers;
with CryptoLib.Hashes;
with Interfaces; use type Interfaces.Unsigned_8;
with Ada.Directories;
with Ada.Streams;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Budgets;
with Books.Jobs;
with Books.Limits;
with Books.Reader;
with Books.Documents;
with Books.Styles;
with Books.Media;
with Books.Files;
with Books.Embedded;
with Books.Rendering; use Books.Rendering;
with Books.Errors; use Books.Errors;
with Fixtures;
with Imagelib.Encoding;
with Guikit.Utf8;
with Guikit.Draw;
with Guikit.Shared_Bytes;
with Guikit.Vulkan;
with Textrender;
with Textrender.Fonts;

procedure Test_Media is
   Font : Textrender.Renderer;
   S : aliased Books.Reader.Session;
   File : constant String := "obj/picture.epub";
   Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>");
   Chapter : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
     & "<p>above</p><img src='image' alt='map'/><p>below</p></body></html>";
   V : View;
   Frame : Guikit.Vulkan.Submission_Batch;
   procedure Check (Data, Mime : String; Valid : Boolean; Small : Boolean := False) is
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='pic' href='image' media-type='" & Mime & "'/>");
   begin
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML => Chapter, Picture => Data));
      Books.Reader.Open (S, File, Font, 80, 320);
      Assert (S.Status = OK and then Index (S.Doc.Visible, "map") /= 0, "alt text");
      Assert (S.Doc.Pictures.Is_Empty /= Valid, "decode " & Mime);
      Draw (S'Access, V, Font, Frame);
      Assert ((Frame.Icon_Quad_Count > 0) = Valid, "submission " & Mime);
      if Small then
         Assert (S.Flow.Rows (2).Width = 2.0 and then S.Flow.Rows (2).Height = 1.0, "native small image");
      elsif Valid then
         Assert (S.Flow.Rows (2).Width = 80.0 and then S.Flow.Rows (2).Height = 40.0, "aspect");
         --  For a screen reader: an image named by its alternative text,
         --  and no text node holding the mark that stands in for it.
         declare
            use type Guikit.Draw.Accessibility_Role;
            Mark : constant String := Character'Val (16#EF#) & Character'Val (16#BF#) & Character'Val (16#BC#);
         begin
            Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Image and then N.Name = "map"
                       and then N.Width = 80 and then N.Height = 40),
                    "an image is named by its alternative text " & Mime);
            Assert ((for all D of V.Access_Details => Index (D.Content, Mark) = 0),
                    "no text node holds a picture's mark");
         end;
         V.Display := Continuous;
         V.Scroll := Natural (S.Flow.Rows (2).Y) + 20;
         Draw (S'Access, V, Font, Frame);
         Assert (Frame.Icon_Quad_Count = 1, "partly scrolled image remains visible");
         declare
            use Books.Budgets;
            use type Books.Limits.Size;
            Kept : constant Books.Limits.Size := Used (Display);
            Full : Lease;
         begin
            --  The rows left of the cut image, 160 wide, charged until the next frame.
            Assert (Kept > 0 and then Kept < Books.Limits.Size (Guikit.Shared_Bytes.Length
                                                                  (S.Doc.Pictures.First_Element.Pixels))
                    and then Kept mod Books.Limits.Size (4 * S.Doc.Pictures.First_Element.Width) = 0,
                    "cut rows charged" & Kept'Image);
            Draw (S'Access, V, Font, Frame);
            Assert (Used (Display) = Kept, "the last frame's rows given back");
            Release (V.Frame_Charge);
            Assert (Reserve (Full, Display, Capacity (Display) - Used (Display) - Kept + 1), "display pool taken");
            V.Overflow := False;
            Draw (S'Access, V, Font, Frame);
            Assert (Frame.Icon_Quad_Count = 0 and then V.Overflow, "no room: the cut image left out");
            Release (Full);
            V.Overflow := False;
            Draw (S'Access, V, Font, Frame);
            Assert (Frame.Icon_Quad_Count = 1 and then not V.Overflow and then Used (Display) = Kept, "room again");
         end;
         V.Scroll := V.Scroll + 21;
         Draw (S'Access, V, Font, Frame);
         Assert (Frame.Icon_Quad_Count = 0, "fully scrolled image disappears");
         V.Scroll := 0;
      end if;
   end Check;
   function PNG (Width : Positive := 160) return String is
      Image : Imagelib.Image := Imagelib.Blank (Width, Width / 2);
   begin
      Image.Pixels.Replace_Element (3, 255);
      declare
         Data : constant Imagelib.Byte_Array := Imagelib.Encoding.To_PNG (Image);
         Result : String (1 .. Data'Length);
         I : Positive := 1;
      begin
         for C of Data loop
            Result (I) := Character'Val (C);
            I := I + 1;
         end loop;
         return Result;
      end;
   end PNG;
   type Octets is array (Positive range <>) of Natural range 0 .. 255;
   function Bytes (Data : Octets) return String is
     ([for C of Data => Character'Val (C)]);
   --  Two pixels with a two-entry global palette and LZW clear, 0, 1, end.
   GIF : constant String := "GIF89a" & Bytes ([2, 0, 1, 0, 128, 0, 0, 0, 0, 0, 255, 255, 255,
     44, 0, 0, 0, 0, 2, 0, 1, 0, 0, 2, 2, 68, 10, 0, 59]);
   --  A single gray 8x8 block cropped by the frame header to 2x1. Each
   --  Huffman table has one one-bit code, for zero DC change and end of block.
   Codes : constant String := Bytes ([1]) & String'(1 .. 16 => ASCII.NUL);
   JPEG : constant String :=
     Bytes ([255, 216, 255, 219, 0, 67, 0]) & String'(1 .. 64 => Character'Val (1))
     & Bytes ([255, 192, 0, 11, 8, 0, 1, 0, 2, 1, 1, 17, 0])
     & Bytes ([255, 196, 0, 38, 0]) & Codes & Bytes ([16]) & Codes
     & Bytes ([255, 218, 0, 8, 1, 1, 0, 0, 63, 0, 63, 255, 217]);
begin
   Assert (Initialize (Font), "font");
   --  A frame with book fonts uploads the application atlas and the
   --  chapter's book-font sheet as one texture, which the window refuses
   --  past Max_Atlas_Bytes.
   Assert (Font.Atlas_Width = Books.Embedded.Width
           and then Font.Atlas_Width * (Font.Atlas_Height + Books.Embedded.Height) <= Guikit.Draw.Max_Atlas_Bytes,
           "combined atlas within the upload limit");
   Check (PNG, "image/png", True);
   --  An image without alternative text, inside a paragraph: for a screen
   --  reader it is an image with no name, and the paragraph's text runs on
   --  around it without the mark that stands in for it.
   declare
      use type Guikit.Draw.Accessibility_Role;
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='pic' href='image' media-type='image/png'/>");
      Mark : constant String := Character'Val (16#EF#) & Character'Val (16#BF#) & Character'Val (16#BC#);
      Para : Natural := 0;
   begin
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Picture => PNG, Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>before <img src='image'/> after</p></body></html>"));
      Books.Reader.Open (S, File, Font, 400, 320);
      Assert (S.Status = OK and then Index (S.Doc.Visible, Mark) > 0, "a picture without alt text has its mark");
      Draw (S'Access, V, Font, Frame);
      Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Image and then Length (N.Name) = 0),
              "an image without alternative text has no name");
      for I in V.Access_Details.First_Index .. V.Access_Details.Last_Index loop
         if Index (V.Access_Details (I).Content, "before") > 0 then
            Para := I;
         end if;
      end loop;
      Assert (Para > 0 and then Index (V.Access_Details (Para).Content, Mark) = 0
              and then Index (V.Access_Details (Para).Content, "after") > 0,
              "a paragraph's text leaves out a picture's mark");
      --  Its characters are counted without the mark too.
      declare
         Text : constant String := To_String (V.Access_Details (Para).Content);
         At_After : constant Natural := Index (V.Access_Details (Para).Content, "after") - 1;
         Byte : constant Natural := Books.Rendering.Byte_At (S.Doc.Visible, V.Access_Spans (Para), At_After);
      begin
         Assert (Text'Length > 0 and then Slice (S.Doc.Visible, Byte + 1, Byte + 5) = "after",
                 "a character offset skips a picture's mark");
      end;
      --  A picture as wide as the line, on a row of its own: its lines still
      --  start one after another, as a screen reader needs them.
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Picture => PNG, Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>before <img src='image' style='width:100%'/>after</p>"
        & "</body></html>"));
      Books.Reader.Open (S, File, Font, 400, 320);
      Draw (S'Access, V, Font, Frame);
      Para := 0;
      for I in V.Access_Details.First_Index .. V.Access_Details.Last_Index loop
         if Index (V.Access_Details (I).Content, "before") > 0 then
            Para := I;
         end if;
      end loop;
      declare
         Lines : Guikit.Draw.Accessibility_Line_Vectors.Vector renames V.Access_Details (Para).Lines;
      begin
         Assert (Para > 0 and then Natural (Lines.Length) >= 2 and then Lines (1).First = 0
                 and then (for all I in Lines.First_Index + 1 .. Lines.Last_Index =>
                             Lines (I).First > Lines (I - 1).First)
                 and then Lines.Last_Element.First = Index (V.Access_Details (Para).Content, "after") - 1,
                 "a picture on a row of its own keeps the lines in order" & Lines.Length'Image);
      end;
   end;
   --  The picture viewer: a picture with no link opens there from the
   --  page, is decoded again larger in the background, and is drawn as an
   --  image over the window, fitted, zoomed and moved; a linked one does
   --  not open, and opening another book closes it.
   declare
      use type Guikit.Draw.Accessibility_Role;
      use type Guikit.Vulkan.Image_Status;
      use type Books.Reader.Operation;
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='pic' href='image' media-type='image/png'/>");
      Worker : Books.Reader.Session;
      Node : Natural := 0;
      --  Where layout put the picture of Node, and the linked one's; text
      --  before them fills the first page.
      Plain_X, Plain_Y, Linked_X, Linked_Y : Float := 0.0;
      Page, Linked_Page : Positive := 1;
      Before : constant String := Ada.Strings.Fixed."*" (300, "word ");
   begin
      --  Larger than the page decodes it, so that the viewer's copy is not the page's.
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Picture => PNG (1_600), Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>text</p><p>" & Before
        & "</p><img src='image' alt='a map'/>"
        & "<p><a href='#x'><img src='image' alt='linked'/></a></p><p id='x'>end</p></body></html>"));
      Books.Reader.Open (S, File, Font, 400, 600);
      Assert (S.Status = OK and then Natural (S.Doc.Pictures.Length) = 2, "two pictures");
      for Row of S.Flow.Rows loop
         for I in Row.Start_Glyph .. Row.End_Glyph loop
            if S.Doc.Pictures.Contains (S.Flow.Items (I).Node) then
               if Node = 0 then
                  Node := S.Flow.Items (I).Node;
                  Plain_X := Row.X + S.Flow.Items (I).X + 2.0;
                  Plain_Y := Row.Y + 2.0;
                  Page := Row.Page;
               else
                  Linked_X := Row.X + S.Flow.Items (I).X + 2.0;
                  Linked_Y := Row.Y + 2.0;
                  Linked_Page := Row.Page;
               end if;
            end if;
         end loop;
      end loop;
      Assert (Books.Reader.Picture_At (S, Plain_X, Plain_Y, Page) = Node, "a click on a picture opens it");
      Assert (Books.Reader.Picture_At (S, Linked_X, Linked_Y, Linked_Page) = 0, "but not one that is a link");
      Assert (Books.Reader.Picture_At (S, 1.0, 1.0, 1) = 0, "nor on text");
      Assert (Page > 1 and then Books.Reader.First_Picture (S, Page) = Node
              and then Books.Reader.First_Picture (S, 1) = 0,
              "the keyboard opens the first on the page, none on a page with none");
      S.Pending := Books.Reader.Count_Pages;
      Assert (not Books.Reader.View_Picture (S, Node) and then Books.Reader.Viewing (S)
              and then S.Pending = Books.Reader.Count_Pages,
              "while another operation is pending, it shows at the page's size");
      S.Pending := Books.Reader.Idle;
      Assert (Books.Reader.View_Picture (S, Node) and then S.Pending = Books.Reader.Look_Picture
              and then Books.Reader.Picture_Name (S) = "a map",
              "a picture of the book is decoded again in the background");
      Assert (Books.Reader.Viewed_Picture (S).Width = S.Doc.Pictures (Node).Width
              and then S.Doc.Pictures (Node).Width = 768,
              "until then the page's is shown");
      Books.Reader.Start_Work (S, Worker);
      Books.Reader.Process (Worker, Font);
      Books.Reader.Collect (S, Worker);
      Assert (S.Pending = Books.Reader.Idle and then Worker.Large.Width = 0
              and then Books.Reader.Viewed_Picture (S).Width = 1_600,
              "collected, the larger picture is kept and shown");
      --  Drawn in the viewer, over the window.
      V.Input := Viewing;
      V.Zoom := 1.0;
      V.Pan_X := 5_000.0;
      V.Pan_Y := 0.0;
      Draw (S'Access, V, Font, Frame);
      Assert (Frame.Images = Guikit.Vulkan.Image_Ready, "the picture is an image of the frame");
      Assert (V.Pan_X = 0.0, "fitted, it cannot be moved");
      Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Image and then N.Name = "a map"),
              "a screen reader finds it by its alternative text");
      Assert (not (for some N of V.Access_Tree => To_String (N.Name) = "text"), "the page is not drawn under it");
      V.Zoom := 4.0;
      V.Pan_X := 5_000.0;
      Draw (S'Access, V, Font, Frame);
      Assert (V.Pan_X > 0.0 and then V.Pan_X < 5_000.0, "zoomed, it moves as far as keeps it in view");
      --  Pixels that do not match the picture's size are not drawn.
      declare
         Kept : constant Books.Media.Picture := S.Large;
      begin
         S.Large.Width := 1_599;
         Draw (S'Access, V, Font, Frame);
         Assert (Frame.Images = Guikit.Vulkan.No_Images, "a damaged picture is not drawn");
         S.Large := Kept;
      end;
      --  Another chapter's picture is not this one's.
      S.Viewed_Chapter := S.Viewed_Chapter + 1;
      Assert (not Books.Reader.Viewing (S), "only the chapter shown's picture is in the viewer");
      S.Viewed_Chapter := S.Viewed_Chapter - 1;
      --  A decode another view replaced is not kept.
      Assert (Books.Reader.View_Picture (S, Node), "asked again");
      Books.Reader.Start_Work (S, Worker);
      Books.Reader.Process (Worker, Font);
      S.Large_Wanted := To_Unbounded_String ("elsewhere");
      Books.Reader.Collect (S, Worker);
      Assert (S.Large.Width = 0, "a decode no longer wanted is dropped");
      Books.Reader.Open (S, File, Font, 400, 2_000);
      Assert (not Books.Reader.Viewing (S), "opening a book closes the viewer");
      V.Input := Reading;
      V.Zoom := 1.0;
      V.Pan_X := 0.0;
   end;
   --  Two images cut by the same scroll, side by side in columns: each
   --  one's rows are charged, together.
   declare
      use Books.Budgets;
      use type Books.Limits.Size;
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='pic' href='image' media-type='image/png'/>");
      Pair : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
        & "<div style='column-count:2;column-gap:0'><img src='image' alt='a'/><img src='image' alt='b'/></div>"
        & "</body></html>";
      One : Books.Limits.Size;
   begin
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML => Pair, Picture => PNG));
      Books.Reader.Open (S, File, Font, 160, 320);
      V.Display := Continuous;
      V.Scroll := Natural (S.Flow.Rows (1).Y) + 10;
      Draw (S'Access, V, Font, Frame);
      One := Books.Limits.Size (Guikit.Shared_Bytes.Length (S.Doc.Pictures.First_Element.Pixels));
      Assert (Frame.Icon_Quad_Count = 2 and then Used (Display) > One and then Used (Display) < 2 * One,
              "both cut images charged" & Frame.Icon_Quad_Count'Image & Used (Display)'Image & One'Image);
      declare
         Each : constant Books.Limits.Size := Used (Display) / 2;
         Full : Lease;
      begin
         --  Room for one: the first is drawn and stays charged, the second left out.
         Release (V.Frame_Charge);
         Assert (Reserve (Full, Display, Capacity (Display) - 2 * Each + 1), "room for one cut image");
         Draw (S'Access, V, Font, Frame);
         Assert (Frame.Icon_Quad_Count = 1 and then Used (Display) = Capacity (Display) - Each + 1,
                 "the first kept charged" & Used (Display)'Image);
      end;
      V.Scroll := 0;
      V.Display := Single;
   end;
   --  Every format Imagelib reads is drawn, the bytes deciding over the
   --  declared type: 2x1 PNM, BMP and XPM images, and a PNG declared WebP.
   declare
      LF : constant Character := ASCII.LF;
      NUL : constant Character := Character'Val (0);
      function Byte (V : Natural) return Character is (Character'Val (V));
      --  A 24-bit BMP: file header, BITMAPINFOHEADER, one row of two pixels padded to 8 bytes.
      BMP : constant String := "BM" & Byte (62) & NUL & NUL & NUL & NUL & NUL & NUL & NUL & Byte (54) & NUL & NUL & NUL
        & Byte (40) & NUL & NUL & NUL & Byte (2) & NUL & NUL & NUL & Byte (1) & NUL & NUL & NUL & Byte (1) & NUL
        & Byte (24) & NUL & NUL & NUL & NUL & NUL & Byte (8) & NUL & NUL & NUL & Byte (16#13#) & Byte (16#0B#)
        & NUL & NUL & Byte (16#13#) & Byte (16#0B#) & NUL & NUL & NUL & NUL & NUL & NUL & NUL & NUL & NUL & NUL
        & Byte (255) & NUL & NUL & NUL & Byte (255) & NUL & NUL & NUL;
   begin
      Check ("P6" & LF & "2 1" & LF & "255" & LF & Byte (255) & NUL & NUL & NUL & Byte (255) & NUL,
             "image/x-portable-pixmap", True, Small => True);
      Check (BMP, "image/bmp", True, Small => True);
      Check ("/* XPM */" & LF & "static char *x[] = {" & LF & """2 1 2 1"",""a c #FF0000"",""b c #0000FF"",""ab""};"
             & LF, "image/x-xpixmap", True, Small => True);
      Check (PNG, "image/webp", True);
   end;
   --  An image in generated content is drawn like the book's own: resolved
   --  against the style sheet, and only inside the publication.
   declare
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='pic' href='image' media-type='image/png'/><item id='css' href='theme.css' media-type='text/css'/>");
      Doc : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><head>"
        & "<link rel='stylesheet' href='theme.css'/></head><body><p class='o'>text</p></body></html>";
   begin
      Fixtures.Write (File, Fixtures.Build
        (Package_XML => OPF, Chapter_XML => Doc, Picture => PNG,
         CSS => "p.o::after {content:' see' url('image') url(../../escape.png) ' end'}"));
      Books.Reader.Open (S, File, Font, 80, 320);
      Assert (S.Status = OK and then Natural (S.Doc.Pictures.Length) = 1
              and then Index (S.Doc.Visible, "text see") /= 0 and then Index (S.Doc.Visible, "end") /= 0
              and then Index (S.Doc.Visible, "escape") = 0, "generated image " & To_String (S.Doc.Visible));
      Draw (S'Access, V, Font, Frame);
      Assert (Frame.Icon_Quad_Count = 1, "generated image drawn");
   end;
   --  A floated image sits at its side, the text wrapping beside it, the
   --  float as wide as the image (160 pixels, a 1.0 display scale).
   declare
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='pic' href='image' media-type='image/png'/>");
      Words : constant String := "aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa aaa";
      procedure Floated (Side : String) is
      begin
         Fixtures.Write (File, Fixtures.Build
           (Package_XML => OPF, Picture => PNG, Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
            & "<img src='image' alt='p' style='float:" & Side & "'/><p style='margin:0'>" & Words
            & "</p></body></html>"));
         Books.Reader.Open (S, File, Font, 450, 320);
      end Floated;
   begin
      Floated ("left");
      Assert (S.Status = OK and then S.Flow.Rows (1).X = 0.0 and then abs (S.Flow.Rows (1).Width - 160.0) < 0.5
              and then S.Flow.Rows (2).Y = S.Flow.Rows (1).Y and then S.Flow.Rows (2).X >= 160.0,
              "text beside a left image" & S.Flow.Rows (1).X'Image & S.Flow.Rows (2).X'Image);
      Floated ("right");
      Assert (abs (S.Flow.Rows (1).X - (450.0 - 160.0)) < 0.5 and then S.Flow.Rows (2).X = 0.0
              and then S.Flow.Rows (2).Width <= 290.0, "text beside a right image" & S.Flow.Rows (1).X'Image);
      Draw (S'Access, V, Font, Frame);
      Assert (Frame.Icon_Quad_Count = 1, "floated image drawn");
   end;
   Check (GIF, "image/gif", True, Small => True);
   Check (JPEG, "image/jpeg", True, Small => True);
   Check (JPEG (1 .. 35), "image/jpeg", False);
   Check ("<svg xmlns='http://www.w3.org/2000/svg' width='160' height='80'>"
          & "<rect width='160' height='80' fill='blue'/></svg>", "image/svg+xml", True);
   Check ("GIF89a", "image/gif", False);
   Check ("unknown", "image/png", False);
   declare
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='face' href='image' media-type='font/ttf'/>");
      procedure Typeface (URI, Data : String; Valid : Boolean; Encryption : String := "";
                          Media : String := "font/ttf") is
         Package_XML : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
           "<item id='face' href='image' media-type='" & Media & "'/>");
         Doc : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>"
           & "@font-face{font-family:'Example';font-weight:bold;font-style:normal;src:url('" & URI & "') "
           & "format('truetype')}p{font-family:'Example', serif;font-weight:700}</style></head>"
           & "<body><p>Wi AVA&#x301; Wi&#x10FFFD;</p><p style='font-weight:400'>plain</p></body></html>";
      begin
         Fixtures.Write (File, Fixtures.Build (Package_XML => Package_XML, Chapter_XML => Doc, Picture => Data,
                                               Encryption => Encryption));
         Books.Reader.Open (S, File, Font, 450, 320);
         Assert (S.Status = OK and then S.Flow.Rows.Last_Index = 2, "font flow " & S.Status'Image);
         Draw (S'Access, V, Font, Frame);
         Assert ((Frame.Atlas_Height = Font.Atlas_Height + Books.Embedded.Height) = Valid,
                 "font submission " & URI & " " & Media);
         if Valid then
            Assert (S.Doc.Fonts.Items.Contains (Books.Embedded.Key (1, Character'Pos ('W')))
                    and then S.Flow.Items (1).Advance > S.Flow.Items (2).Advance
                    --  The family's only face, bold, is the nearest for normal text too.
                    and then S.Doc.Info (S.Flow.Items.Last_Element.Node).Face = 1
                    and then not S.Doc.Info (S.Flow.Items.Last_Element.Node).Embolden, "family and weight");
            Assert (not S.Doc.Fonts.Items.Contains (Books.Embedded.Key (1, 16#10FFFD#)), "missing glyph fallback");
            --  The publisher face kerns A V and puts the combining acute on A.
            Assert (S.Doc.Fonts.Positions.Contains
                      (Books.Embedded.Pair_Key (1, Books.Embedded.Kerned, Character'Pos ('A'), Character'Pos ('V')))
                    and then S.Doc.Fonts.Positions.Contains
                      (Books.Embedded.Pair_Key (1, Books.Embedded.On_Base, Character'Pos ('A'), 16#301#)),
                    "publisher pairs recorded");
            Assert (S.Flow.Items (4).Codepoint = Character'Pos ('A') and then S.Flow.Items (7).Codepoint = 16#301#
                    and then S.Flow.Items (4).Advance < S.Flow.Items (6).Advance - 0.5,
                    "publisher face kerns" & S.Flow.Items (4).Advance'Image & S.Flow.Items (6).Advance'Image);
            Assert (S.Flow.Items (7).Advance = 0.0 and then S.Flow.Items (7).Rise > 1.0
                    and then S.Flow.Items (8).X = S.Flow.Items (6).X + S.Flow.Items (6).Advance,
                    "publisher face attaches the mark" & S.Flow.Items (7).Rise'Image);
            Books.Reader.Resize (S, Font, 210, 320);
            Draw (S'Access, V, Font, Frame);
            Assert (not V.Combined.Is_Empty, "font atlas after resize");
            declare
               use Books.Budgets;
               use type Books.Limits.Size;
               Atlas : constant Books.Limits.Size :=
                 Books.Limits.Size (Font.Atlas_Width) * Books.Limits.Size (Font.Atlas_Height + Books.Embedded.Height);
               Full : Lease;
            begin
               Assert (Used (Display) = Atlas, "combined atlas charged" & Used (Display)'Image);
               V.Combined.Clear;
               Release (V.Combined_Charge);
               Assert (Reserve (Full, Display, Capacity (Display) - Atlas + 1), "display pool taken");
               Draw (S'Access, V, Font, Frame);
               Assert (Frame.Atlas_Height = Font.Atlas_Height and then V.Combined.Is_Empty
                       and then Used (Display) = Capacity (Display) - Atlas + 1, "no room: the host's fonts");
               Release (Full);
               Draw (S'Access, V, Font, Frame);
               Assert (Frame.Atlas_Height = Font.Atlas_Height + Books.Embedded.Height and then Used (Display) = Atlas,
                       "room again: the book's fonts");
            end;
         else
            Assert (S.Doc.Unsupported > 0 and then V.Combined.Is_Empty
                    and then Books.Limits."=" (Books.Budgets.Used (Books.Budgets.Display), 0),
                    "font fallback, no atlas charged");
         end if;
      end Typeface;
   begin
      --  A family with only an upright face draws its italics with a slanted copy of it.
      declare
         Doc : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>"
           & "@font-face{font-family:'Example';src:url('image')}p{font-family:'Example'}</style></head>"
           & "<body><p>l</p><p style='font-style:italic'>l</p></body></html>";
         L : constant Natural := Character'Pos ('l');
      begin
         Fixtures.Write (File, Fixtures.Build
           (Package_XML => OPF, Chapter_XML => Doc,
            Picture => To_String (Books.Files.Read ("../share/fonts/DejaVuSans.ttf"))));
         Books.Reader.Open (S, File, Font, 450, 320);
         Assert (S.Status = OK and then S.Doc.Info (S.Flow.Items.First_Element.Node).Face = 1
                 and then S.Doc.Info (S.Flow.Items.Last_Element.Node).Face = 2, "synthetic italic face");
         Assert (S.Doc.Fonts.Items.Contains (Books.Embedded.Key (2, L))
                 and then S.Doc.Fonts.Items (Books.Embedded.Key (2, L)).Metric.W
                   > S.Doc.Fonts.Items (Books.Embedded.Key (1, L)).Metric.W + 2, "slanted glyph");
      end;
      --  A list marker draws what ::marker's content gives: three glyphs, the
      --  default bullet, or nothing.
      declare
         function Vertices (Rule : String) return Natural is
            Doc : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>li::marker{"
              & Rule & "}</style></head><body><ul><li>a</li></ul></body></html>";
         begin
            Fixtures.Write (File, Fixtures.Build (Chapter_XML => Doc));
            Books.Reader.Open (S, File, Font, 450, 320);
            Draw (S'Access, V, Font, Frame);
            return Frame.Glyph_Vertex_Count;
         end Vertices;
         Three : constant Natural := Vertices ("content:'xyz'");
         Bullet : constant Natural := Vertices ("color:red");
         None : constant Natural := Vertices ("content:none");
      begin
         Assert (Three > Bullet and then Bullet > None,
                 "marker content drawn" & Three'Image & Bullet'Image & None'Image);
      end;
      Typeface ("image", To_String (Books.Files.Read ("../share/fonts/DejaVuSans.ttf")), True);
      --  The same face obfuscated with the IDPF algorithm: the first 1040 bytes
      --  XOR the SHA-1 of the fixture's unique identifier.
      declare
         Plain : constant String := To_String (Books.Files.Read ("../share/fonts/DejaVuSans.ttf"));
         Key : constant CryptoLib.Hashes.SHA1_Digest :=
           CryptoLib.Hashes.SHA1 ([for C of String'("urn:example:books") => Character'Pos (C)]);
         Hidden : String := Plain;
      begin
         for I in 0 .. 1039 loop
            Hidden (Hidden'First + I) := Character'Val
              (Natural (Interfaces.Unsigned_8 (Character'Pos (Plain (Plain'First + I)))
                        xor Interfaces.Unsigned_8 (Key (1 + I mod 20))));
         end loop;
         Typeface ("image", Hidden, True, Fixtures.Encryption_XML ("image", "http://www.idpf.org/2008/embedding"));
         Typeface ("image", Hidden, False);
      end;
      --  The same face packed as WOFF, its tables stored, and as WOFF2, its
      --  tables in one uncompressed Brotli meta-block with null transforms.
      declare
         Plain : constant String := To_String (Books.Files.Read ("../share/fonts/DejaVuSans.ttf"));
         Count : constant Natural := Character'Pos (Plain (Plain'First + 4)) * 256
           + Character'Pos (Plain (Plain'First + 5));
         function Big (Value, Width : Natural) return String is
           (if Width = 0 then "" else Big (Value / 256, Width - 1) & Character'Val (Value mod 256));
         function At_32 (Offset : Natural) return Natural is
           (Character'Pos (Plain (Plain'First + Offset)) * 16#100_0000#
            + Character'Pos (Plain (Plain'First + Offset + 1)) * 16#1_0000#
            + Character'Pos (Plain (Plain'First + Offset + 2)) * 256
            + Character'Pos (Plain (Plain'First + Offset + 3)));
         function Name (I : Natural) return String is (Plain (Plain'First + 12 + 16 * I .. Plain'First + 15 + 16 * I));
         function Table (I : Natural) return String is
           (Plain (Plain'First + At_32 (20 + 16 * I) .. Plain'First + At_32 (20 + 16 * I) + At_32 (24 + 16 * I) - 1));
         function Pad (S : String) return String is (S & (1 .. (4 - S'Length mod 4) mod 4 => Character'Val (0)));
         function Tables (I : Natural) return String is (if I = Count then "" else Pad (Table (I)) & Tables (I + 1));
         function Directory (I, Offset : Natural) return String is
           (if I = Count then ""
            else Name (I) & Big (Offset, 4) & Big (Table (I)'Length, 4) & Big (Table (I)'Length, 4)
                 & Plain (Plain'First + 16 + 16 * I .. Plain'First + 19 + 16 * I)
                 & Directory (I + 1, Offset + Pad (Table (I))'Length));
         function High (Value : Natural) return String is
           (if Value < 128 then [1 => Character'Val (128 + Value)]
            else High (Value / 128) & Character'Val (128 + Value mod 128));
         function Base_128 (Value : Natural) return String is
           (if Value < 128 then [1 => Character'Val (Value)]
            else High (Value / 128) & Character'Val (Value mod 128));
         function Entries (I : Natural) return String is
           (if I = Count then ""
            else Character'Val (if Name (I) in "glyf" | "loca" then 255 else 63) & Name (I)
                 & Base_128 (Table (I)'Length) & Entries (I + 1));
         function Joined (I : Natural) return String is (if I = Count then "" else Table (I) & Joined (I + 1));
         Stream : constant String := Joined (0);
         --  WBITS 16; a meta-block, not last and uncompressed, whose length
         --  takes five nibbles (the face is under 1 MiB); then an empty last
         --  meta-block.
         Header_Bits : constant Natural := 1 * 2 ** 2 + (Stream'Length - 1) * 2 ** 4 + 2 ** 24;
         Brotli : constant String :=
           Big (Header_Bits mod 256, 1) & Big (Header_Bits / 256 mod 256, 1)
           & Big (Header_Bits / 65_536 mod 256, 1) & Big (Header_Bits / 16#100_0000#, 1)
           & Stream & Character'Val (3);
         WOFF : constant String :=
           "wOFF" & Big (16#0001_0000#, 4) & Big (44 + 20 * Count + Tables (0)'Length, 4) & Big (Count, 2)
           & Big (0, 6) & Big (1, 2) & Big (0, 22) & Directory (0, 44 + 20 * Count) & Tables (0);
         Packed_Entries : constant String := Entries (0);
         WOFF2 : constant String :=
           "wOF2" & Big (16#0001_0000#, 4) & Big (48 + Packed_Entries'Length + Brotli'Length, 4) & Big (Count, 2)
           & Big (0, 6) & Big (Brotli'Length, 4) & Big (1, 2) & Big (0, 22) & Packed_Entries & Brotli;
      begin
         Assert (Stream'Length in 2 ** 16 + 1 .. 2 ** 20, "five length nibbles");
         Typeface ("image", WOFF, True, Media => "font/woff");
         Typeface ("image", WOFF2, True, Media => "font/woff2");
         Typeface ("image", WOFF2 (1 .. WOFF2'Length - 100), False, Media => "font/woff2");
      end;
      Typeface ("image", "not a valid font file", False);
      Typeface ("https://example.org/font", "ignored", False);
      --  Indic, Khmer and Arabic text set in a book's own face is shaped with
      --  that face: ki and ke are drawn vowel sign first, and Arabic takes its
      --  joined forms.
      declare
         procedure Shaped_In_Book (Path : String; Text : String; Points : Natural; First, Second : Natural) is
            use type Textrender.Fonts.Load_Result;
            Data : constant String := To_String (Books.Files.Read (Path));
            Raw : Textrender.Fonts.Font;
            Bytes : Ada.Streams.Stream_Element_Array (1 .. Ada.Streams.Stream_Element_Offset (Data'Length));
            Nominal_First, Nominal_Second : Natural := 0;
            Doc : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>"
              & "@font-face{font-family:'Book';src:url('image')}p{font-family:'Book'}</style></head>"
              & "<body><p>" & Text & "</p></body></html>";
            Shaped : Natural := 0;
         begin
            for I in Bytes'Range loop
               Bytes (I) := Character'Pos (Data (Data'First - 1 + Natural (I)));
            end loop;
            Assert (Textrender.Fonts.Load_From_Memory (Raw, Bytes) = Textrender.Fonts.Loaded, "book face " & Path);
            Assert (Textrender.Fonts.Glyph_Index_Of (Raw, First, Nominal_First)
                    and then Textrender.Fonts.Glyph_Index_Of (Raw, Second, Nominal_Second), "nominal glyphs");
            Textrender.Fonts.Reset (Raw);
            Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML => Doc, Picture => Data));
            Books.Reader.Open (S, File, Font, 450, 320);
            Assert (S.Status = OK and then S.Doc.Fonts.Data.Contains (1) and then not S.Doc.Fonts.Shaped.Is_Empty,
                    "book face kept for shaping " & S.Status'Image);
            for G of S.Flow.Items loop
               if G.Font_Index = Books.Embedded.Book_Font then
                  Shaped := Shaped + 1;
               end if;
            end loop;
            Assert (Shaped = Points, "glyphs from the book face" & Shaped'Image);
            Draw (S'Access, V, Font, Frame);
            Assert (Frame.Atlas_Height = Font.Atlas_Height + Books.Embedded.Height
                    and then Frame.Glyph_Vertex_Count > 0, "book face glyphs drawn");
            --  With no room for the combined atlas, the host's fonts draw them.
            declare
               use Books.Budgets;
               use type Books.Limits.Size;
               Full : Lease;
            begin
               V.Combined.Clear;
               Release (V.Combined_Charge);
               Assert (Reserve (Full, Display, Capacity (Display) - Used (Display)), "display pool taken");
               Draw (S'Access, V, Font, Frame);
               Assert (Frame.Atlas_Height = Font.Atlas_Height and then V.Combined.Is_Empty,
                       "no room: shaped glyphs from the host's fonts");
            end;
            Draw (S'Access, V, Font, Frame);
            if First in 16#915# | 16#1780# then
               Assert (S.Flow.Items (1).Glyph_Index /= Nominal_First
                       and then S.Flow.Items (2).Glyph_Index = Nominal_First
                       and then S.Flow.Items (1).X < S.Flow.Items (2).X, "pre-base vowel sign drawn before ka");
            else
               --  Seen, lam alef, meem: three glyphs, the first two letters in
               --  neither their isolated form when joined.
               Assert ((for all G of S.Flow.Items => G.Glyph_Index not in Nominal_First | Nominal_Second),
                       "Arabic joined forms");
            end if;
         end Shaped_In_Book;
         Devanagari : constant String := "/usr/share/fonts/truetype/noto/NotoSansDevanagari-Regular.ttf";
         Arabic : constant String := "/usr/share/fonts/truetype/noto/NotoSansArabic-Regular.ttf";
         Khmer : constant String := "/usr/share/fonts/truetype/noto/NotoSansKhmer-Regular.ttf";
      begin
         if Ada.Directories.Exists (Khmer) then
            Shaped_In_Book (Khmer, Guikit.Utf8.Encode (16#1780#) & Guikit.Utf8.Encode (16#17C1#), 2,
                            16#1780#, 16#17C1#);
         end if;
         if Ada.Directories.Exists (Devanagari) then
            Shaped_In_Book (Devanagari, Guikit.Utf8.Encode (16#915#) & Guikit.Utf8.Encode (16#93F#), 2,
                            16#915#, 16#93F#);
         end if;
         if Ada.Directories.Exists (Arabic) then
            Shaped_In_Book (Arabic, Guikit.Utf8.Encode (16#633#) & Guikit.Utf8.Encode (16#644#)
                            & Guikit.Utf8.Encode (16#627#) & Guikit.Utf8.Encode (16#645#), 3, 16#633#, 16#644#);
         end if;
      end;
   end;
   --  A full atlas is emptied and packed again. A renderer filled short of
   --  that point by one glyph the size of text's empties it partway through
   --  the next frame (a third, filled alike, finds that point); that
   --  frame is drawn again on the refilled atlas, so it matches the next
   --  one, whose glyphs are all packed.
   declare
      use type Textrender.Status_Code;
      use type Guikit.Vulkan.Vertex_Vectors.Vector;
      First_Run, Second_Run, Probe : Textrender.Renderer;
      Metric : Textrender.Glyph_Metric;
      Packed : Natural := 0;
      Kept : Natural := 0;
      Letters : Natural := 0;
      --  Mathematical alphanumerics: letters drawn the size of text's.
      Math_First : constant := 16#1D400#;
      --  Packed less one of First_Run's glyphs, then letters: on the probe
      --  until one does not fit, counting them; else one fewer than that.
      procedure Fill (R : in out Textrender.Renderer; Probing : Boolean) is
         Before : Natural;
      begin
         Kept := 0;
         for C in 16#370# .. 16#FFFF# loop
            exit when Kept = Packed - 1;
            if C not in 16#D800# .. 16#DFFF# then
               Assert (R.Get_Glyph (C, Metric) /= Textrender.Atlas_Full, "refill");
               Kept := Kept + 1;
            end if;
         end loop;
         Before := R.Atlas_Generation;
         for C in Math_First .. Math_First + 16#3FF# loop
            exit when not Probing and then C = Math_First + Letters - 1;
            Assert (R.Get_Glyph (C, Metric) /= Textrender.Atlas_Full, "letters");
            if Probing and then R.Atlas_Generation /= Before then
               Letters := C - Math_First + 1;
               exit;
            end if;
         end loop;
      end Fill;
      Later : Guikit.Vulkan.Submission_Batch;
      Generation : Natural;
   begin
      Fixtures.Write (File, Fixtures.Build);
      Books.Reader.Open (S, File, Font, 450, 320);
      Assert (S.Status = OK and then Initialize (First_Run) and then Initialize (Second_Run)
              and then Initialize (Probe), "fresh renderers");
      Generation := First_Run.Atlas_Generation;
      for C in 16#370# .. 16#FFFF# loop
         if C not in 16#D800# .. 16#DFFF# then
            Assert (First_Run.Get_Glyph (C, Metric) /= Textrender.Atlas_Full, "no full atlas");
            exit when First_Run.Atlas_Generation /= Generation;
            Packed := Packed + 1;
         end if;
      end loop;
      Assert (First_Run.Atlas_Generation /= Generation and then Packed > 10, "atlas emptied when full");
      Fill (Probe, Probing => True);
      Assert (Letters > 1, "letters filled the atlas:" & Letters'Image);
      Fill (Second_Run, Probing => False);
      Generation := Second_Run.Atlas_Generation;
      Draw (S'Access, V, Second_Run, Frame);
      Assert (Second_Run.Atlas_Generation /= Generation and then Frame.Glyph_Vertex_Count > 0,
              "the frame emptied the atlas");
      Generation := Second_Run.Atlas_Generation;
      Draw (S'Access, V, Second_Run, Later);
      Assert (Second_Run.Atlas_Generation = Generation and then Frame.Vertices = Later.Vertices,
              "frame drawn from the refilled atlas");
   end;
   --  A fixed page: laid out at its viewport, scaled to fit the page area
   --  and centred in it, as one page; an inline SVG's image drawn as it.
   declare
      Picture_Item : constant String := "<item id='pic' href='image' media-type='image/png'/>";
      --  More text than one page holds.
      function Overflow (Count : Natural) return String is
        (if Count = 0 then "" else "<p>overflowing text</p>" & Overflow (Count - 1));
      function Fixed_Book (Package_Meta, Properties, Head : String) return String is
        (Fixtures.Build
           (Package_XML => Ada.Strings.Fixed.Replace_Slice
              (Ada.Strings.Fixed.Insert (Ada.Strings.Fixed.Replace_Slice
                 (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "</metadata>"),
                  Ada.Strings.Fixed.Index (Fixtures.OPF, "</metadata>") + 10, Package_Meta & "</metadata>"),
               Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>") + Package_Meta'Length, Picture_Item),
               Ada.Strings.Fixed.Index (Fixtures.OPF, "<itemref ") + Package_Meta'Length + Picture_Item'Length,
               Ada.Strings.Fixed.Index (Fixtures.OPF, "<itemref ") + Package_Meta'Length + Picture_Item'Length + 8,
               "<itemref " & Properties & " "),
            Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><head>" & Head & "</head>"
            & "<body style='margin:0'><svg xmlns='http://www.w3.org/2000/svg' "
            & "xmlns:xlink='http://www.w3.org/1999/xlink' width='600' height='800'>"
            & "<image width='600' height='800' xlink:href='image'/></svg>"
            & "<p>one</p><p>two</p><p>three</p><p>four</p><p>five</p><p>six</p><p>seven</p><p>eight</p>"
            & "<p>nine</p><p>ten</p><p>eleven</p><p>twelve</p><p>thirteen</p><p>fourteen</p>" & Overflow (60)
            & "</body></html>",
            Picture => PNG));
      Viewport : constant String := "<meta name='viewport' content='width=600, height=800'/>";
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.01);
   begin
      Fixtures.Write (File, Fixed_Book ("", "properties='rendition:layout-pre-paginated'", Viewport));
      Books.Reader.Open (S, File, Font, 300, 200);
      Assert (S.Status = OK and then S.Doc.Fixed and then S.Doc.Page_Width = 150 and then S.Doc.Page_Height = 200,
              "a fixed page fits its viewport into the page area" & S.Status'Image & S.Doc.Page_Width'Image);
      Assert (not S.Doc.Pictures.Is_Empty and then Near (S.Flow.Rows (1).X, 75.0) and then S.Flow.Rows (1).Y = 0.0
              and then Near (S.Flow.Rows (1).Width, 150.0) and then Near (S.Flow.Rows (1).Height, 75.0),
              "the inline SVG's image, scaled and centred" & S.Flow.Rows (1).X'Image & S.Flow.Rows (1).Width'Image);
      Assert (S.Flow.Pages = 1 and then S.Flow.Rows.Last_Index > 2
              and then (for all R of S.Flow.Rows => R.Page = 1 and then R.Y + R.Height <= 200.0 + 0.01
                                                     and then R.X >= 75.0 - 0.01)
              and then S.Flow.Rows (2).Height < 8.0, "one page, its text at the page's scale");
      Draw (S'Access, V, Font, Frame);
      Assert (Frame.Icon_Quad_Count = 1 and then Frame.Glyph_Vertex_Count > 0, "a fixed page drawn");
      --  None of the reader's text settings reach a fixed page.
      declare
         use type Books.Styles.Hyphen_Mode, Books.Styles.Alignment;
         Page : Books.Documents.Chapter;
         Loaded : Code;
         Halt : Books.Jobs.Cancellation;
      begin
         Books.Documents.Load (S.Book, S.Pub, 1, Halt, Page, Loaded,
                               (Hyphenate => Books.Styles.Hyphenation_On, Spacing => 200,
                                Align => Books.Styles.Justified, others => <>));
         Assert (Loaded = OK and then Page.Fixed
                 and then (for all N of Page.Info => N.Style.Hyphens = Books.Styles.Manual_Hyphens
                                                     and then N.Style.Leading /= 2.0
                                                     and then N.Style.Align /= Books.Styles.Justify),
                 "a fixed page keeps the book's text settings");
      end;
      Books.Reader.Resize (S, Font, 600, 200);
      Assert (S.Doc.Page_Width = 150 and then Near (S.Flow.Rows (1).X, 225.0), "fitted again when resized");
      Books.Reader.Resize (S, Font, 300, 400);
      Assert (S.Doc.Page_Width = 300 and then S.Doc.Page_Height = 400 and then S.Flow.Rows (1).X = 0.0,
              "taller page area" & S.Doc.Page_Width'Image);
      --  A fixed page fits the whole slot, not the reading column, and is
      --  drawn and hit there; a reflowable chapter keeps the column.
      declare
         Wide : View := V;
         X, Y : Float;
         Unused : Positive;
         Leftmost : Float := Float'Last;
      begin
         Wide.Width := 1200;
         Wide.Height := 600;
         Wide.Column := 320;
         Wide.Display := Single;
         Assert (Width (Wide) = 320 and then Area_Width (Wide) > 1000, "a slot wider than the column");
         Books.Reader.Resize (S, Font, Width (Wide), Height (Wide), Area_Width (Wide));
         Assert (S.Doc.Page_Height = Height (Wide) and then S.Doc.Page_Width > 320
                 and then Near (S.Flow.Rows (1).X, Float (Area_Width (Wide) - S.Doc.Page_Width) / 2.0),
                 "fitted to the slot" & S.Doc.Page_Width'Image);
         Draw (S'Access, Wide, Font, Frame);
         for I in 1 .. Frame.Vertices.Last_Index loop
            if Guikit.Vulkan."=" (Frame.Vertices (I).Texture, Guikit.Vulkan.Texture_Icon_Atlas) then
               --  Vertices are in normalized device coordinates.
               Leftmost := Float'Min (Leftmost, (Frame.Vertices (I).X + 1.0) / 2.0 * Float (Frame.Width));
            end if;
         end loop;
         X := Float (Sidebar (Wide) + Wide.Margin) + S.Flow.Rows (1).X + 1.0;
         Y := Float (Top (Wide)) + 1.0;
         Locate (Wide, S, X, Y, Unused);
         Assert (abs (Leftmost - (Float (Sidebar (Wide) + Wide.Margin) + S.Flow.Rows (1).X)) <= 1.0
                 and then abs (X - (S.Flow.Rows (1).X + 1.0)) <= 1.0,
                 "drawn and hit in the slot" & Leftmost'Image & X'Image);
      end;
      --  The package's viewport, then the page area, for a page without one.
      Fixtures.Write (File, Fixed_Book ("<meta property='rendition:layout'>pre-paginated</meta>"
                                        & "<meta property='rendition:viewport'>width=300, height=200</meta>", "", ""));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Status = OK and then S.Doc.Fixed and then S.Doc.Page_Width = 300 and then S.Doc.Page_Height = 200,
              "a fixed-layout book, sized by its package's viewport");
      Fixtures.Write (File, Fixed_Book ("<meta property='rendition:layout'>pre-paginated</meta>", "", ""));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Status = OK and then S.Doc.Page_Width = 300 and then S.Doc.Page_Height = 400,
              "a page without a viewport fills the page area");
      --  Spreads of fixed pages: a page alone on the side read second, a
      --  pair, a centred page and one never in spreads; landscape only;
      --  right to left.
      declare
         function Spine (Items, Meta : String; RTL : Boolean := False) return String is
           (Fixtures.Build
              (Package_XML => Ada.Strings.Fixed.Replace_Slice
                 (Ada.Strings.Fixed.Replace_Slice
                    (Ada.Strings.Fixed.Insert
                       (Fixtures.OPF, Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>"), Picture_Item),
                     Ada.Strings.Fixed.Index (Fixtures.OPF, "</metadata>"),
                     Ada.Strings.Fixed.Index (Fixtures.OPF, "</metadata>") + 10,
                     "<meta property='rendition:layout'>pre-paginated</meta>" & Meta & "</metadata>"),
                  Ada.Strings.Fixed.Index (Fixtures.OPF, "<spine>") + Picture_Item'Length + Meta'Length + 54,
                  Ada.Strings.Fixed.Index (Fixtures.OPF, "</spine>") + Picture_Item'Length + Meta'Length + 54 + 7,
                  "<spine" & (if RTL then " page-progression-direction='rtl'" else "") & ">" & Items & "</spine>"),
               Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><head>" & Viewport & "</head>"
               & "<body style='margin:0'><svg xmlns='http://www.w3.org/2000/svg' "
               & "xmlns:xlink='http://www.w3.org/1999/xlink' width='600' height='800'>"
               & "<image width='600' height='800' xlink:href='image'/></svg></body></html>",
               Picture => PNG));
         Pages : constant String := "<itemref idref='c' properties='page-spread-right'/><itemref idref='c'/>"
           & "<itemref idref='c'/><itemref idref='c' properties='rendition:page-spread-center'/>"
           & "<itemref idref='c' properties='rendition:spread-none'/><itemref idref='c'/>";
         Wide : View := V;
         Worker : Books.Reader.Session;
         Quads : Natural;
         Leftmost : Float;
         procedure Count is
         begin
            Draw (S'Access, Wide, Font, Frame);
            Quads := Frame.Icon_Quad_Count;
            Leftmost := Float'Last;
            for I in 1 .. Frame.Vertices.Last_Index loop
               if Guikit.Vulkan."=" (Frame.Vertices (I).Texture, Guikit.Vulkan.Texture_Icon_Atlas) then
                  Leftmost := Float'Min (Leftmost, (Frame.Vertices (I).X + 1.0) / 2.0 * Float (Frame.Width));
               end if;
            end loop;
         end Count;
         use Books.Reader;
      begin
         Fixtures.Write (File, Spine (Pages, ""));
         Open (S, File, Font, 300, 400);
         Assert (S.Status = OK and then S.Pub.Spine.Last_Index = 6, "a spine of fixed pages" & S.Status'Image);
         Assert (Alone_Second (S, 1, False) and then Partner (S, 1, False) = 0 and then Partner (S, 2, False) = 3
                 and then Spread_Start (S, 3, False) = 2 and then Spread_Start (S, 2, False) = 2
                 and then Partner (S, 3, False) = 0 and then Partner (S, 4, False) = 0
                 and then not In_Spreads (S, 5, False) and then Partner (S, 6, False) = 0
                 and then Spread_Start (S, 6, False) = 6, "spread partners");
         --  Spreads follow on from the first page: 1 alone, 2-3, 4-5.
         Fixtures.Write (File, Spine ("<itemref idref='c' properties='page-spread-right'/><itemref idref='c'/>"
                                      & "<itemref idref='c'/><itemref idref='c'/><itemref idref='c'/>", ""));
         Open (S, File, Font, 300, 400);
         Assert (Partner (S, 3, False) = 0 and then Partner (S, 4, False) = 5 and then Facing_Before (S, 3, False) = 2
                 and then Facing_Before (S, 2, False) = 0 and then Spread_Start (S, 5, False) = 4,
                 "spreads in reading order");
         Fixtures.Write (File, Spine (Pages, "<meta property='rendition:spread'>landscape</meta>"));
         Open (S, File, Font, 300, 400);
         Assert (Partner (S, 2, False) = 0 and then Partner (S, 2, True) = 3 and then not Alone_Second (S, 1, False),
                 "spreads in a landscape window only");
         Fixtures.Write (File, Spine ("<itemref idref='c' properties='page-spread-left'/><itemref idref='c'/>"
                                      & "<itemref idref='c' properties='page-spread-right'/>", "", RTL => True));
         Open (S, File, Font, 300, 400);
         Assert (Alone_Second (S, 1, False) and then Partner (S, 2, False) = 0 and then Partner (S, 3, False) = 0,
                 "right to left: left is read second");
         --  Drawn: the first page alone on the right, then a pair.
         Fixtures.Write (File, Spine (Pages, ""));
         Wide.Width := 1200;
         Wide.Height := 600;
         Wide.Display := Spread;
         Open (S, File, Font, Width (Wide), Height (Wide));
         Resize (S, Font, Width (Wide), Height (Wide), Area_Width (Wide));
         Count;
         Assert (Two (Wide) and then Quads = 1 and then Leftmost >= Float (Wide.Width / 2),
                 "alone on the second page" & Quads'Image & Leftmost'Image);
         Execute (S, Font, Next_Chapter);
         Look_Around (S, True);
         Start_Work (S, Worker);
         Process (Worker, Font);
         Collect (S, Worker);
         Assert (Natural (S.Doc.Occurrence) = 2 and then Ready (S, True), "the facing page laid out");
         Count;
         Assert (Quads = 2 and then Leftmost < Float (Wide.Width / 2), "a spread of two pages" & Quads'Image);
         --  A click on the facing page makes it the session's own, the spread unchanged.
         declare
            X : Float := Float (Wide.Width) * 0.75;
            Y : Float := Float (Top (Wide) + 10);
            On : Positive;
         begin
            Face (Wide, S, Float (Wide.Width) * 0.25);
            Assert (Natural (S.Doc.Occurrence) = 2, "a click on this page keeps it");
            Face (Wide, S, X);
            Assert (Natural (S.Doc.Occurrence) = 3 and then Ready (S, False), "the facing page adopted");
            Count;
            Assert (Quads = 2 and then Leftmost < Float (Wide.Width / 2), "the same spread" & Quads'Image);
            Locate (Wide, S, X, Y, On);
            Assert (On = 1 and then X >= 0.0 and then X < Float (Area_Width (Wide)), "located on the facing page");
            Face (Wide, S, Float (Wide.Width) * 0.25);
            Assert (Natural (S.Doc.Occurrence) = 2, "and back");
         end;
         --  Turns go by spread: past the facing page, and back to a spread's first page.
         Assert (Turn_To (S, True, True, True) = 4 and then Turn_To (S, False, True, True) = 1
                 and then Turn_To (S, True, False, True) = 3, "turns by spread");
         Execute (S, Font, Next_Chapter);
         Execute (S, Font, Next_Chapter);
         Assert (Natural (S.Doc.Occurrence) = 4 and then Turn_To (S, False, True, True) = 2
                 and then Turn_To (S, False, False, True) = 3, "back to the spread's first page");
         --  Opened on a facing page: its spread, the page before laid out to face it.
         Jump_To (S, Font, (Spine => 3, others => <>));
         Look_Around (S, False);
         Start_Work (S, Worker);
         Process (Worker, Font);
         Collect (S, Worker);
         Assert (Natural (S.Doc.Occurrence) = 3 and then Ready (S, False), "the page before laid out");
         Count;
         Assert (Quads = 2 and then Leftmost < Float (Wide.Width / 2), "opened on a facing page" & Quads'Image);
         --  A turn to the next spread slides it in over the whole of this one.
         declare
            W : Turn_Watch;
            Start : constant Ada.Calendar.Time := Ada.Calendar.Clock;
            use type Ada.Calendar.Time;
         begin
            Follow_Turn (W, Wide, S'Access, True, Start);
            S.Destination := (S.Pub.Spine (Turn_To (S, True, True, False)).ID, 0);
            S.Pending := Turn;
            Start_Work (S, Worker);
            Process (Worker, Font);
            Collect (S, Worker);
            Assert (Natural (S.Doc.Occurrence) = 4 and then Holds (S, 3) and then Holds (S, 2),
                    "the spread turned from kept");
            Follow_Turn (W, Wide, S'Access, True, Start + 0.1);
            Assert (Wide.Turn_Spread and then Wide.Turn_From = 3 and then Wide.Turn_Forward and then Sliding (Wide, S),
                    "a spread turn slides");
            Count;
            Assert (Quads = 3, "both spreads drawn as it slides" & Quads'Image);
            Follow_Turn (W, Wide, S'Access, True, Start + 1.0);
            Count;
            Assert (not Sliding (Wide, S) and then not Wide.Turn_Spread and then Quads = 1, "and then the new one");
            --  The page kept from farther away is let go on any other move.
            Adopt (S, False);
            Assert (Natural (S.Doc.Occurrence) = 3 and then not Holds (S, 2), "let go");
            Adopt (S, True);
            --  Back to the spread before: it slides the other way.
            Follow_Turn (W, Wide, S'Access, True, Start + 1.0);
            S.Destination := (S.Pub.Spine (Turn_To (S, False, True, False)).ID, Natural'Last);
            S.Pending := Turn;
            Start_Work (S, Worker);
            Process (Worker, Font);
            Collect (S, Worker);
            Follow_Turn (W, Wide, S'Access, True, Start + 1.1);
            Assert (Natural (S.Doc.Occurrence) = 2 and then Wide.Turn_Spread and then not Wide.Turn_Forward
                    and then Sliding (Wide, S), "back to the spread before" & S.Doc.Occurrence'Image);
            --  A turn to a spread not beside this one keeps none of it: no slide.
            Follow_Turn (W, Wide, S'Access, True, Start + 2.0);
            S.Destination := (S.Pub.Spine (6).ID, 0);
            S.Pending := Turn;
            Start_Work (S, Worker);
            Process (Worker, Font);
            Collect (S, Worker);
            Follow_Turn (W, Wide, S'Access, True, Start + 2.1);
            Assert (Natural (S.Doc.Occurrence) = 6 and then not Holds (S, 2) and then not Sliding (Wide, S),
                    "a jump");
            Follow_Turn (W, Wide, null, True, Start + 3.0);
         end;
      end;
      --  Reflowable in a fixed-layout package: reflowed, not fitted.
      Fixtures.Write (File, Fixed_Book ("<meta property='rendition:layout'>pre-paginated</meta>",
                                        "properties='rendition:layout-reflowable'", Viewport));
      Books.Reader.Open (S, File, Font, 300, 200);
      Assert (S.Status = OK and then not S.Doc.Fixed and then S.Flow.Pages > 1, "a reflowable page reflows");
      --  A fixed page's boxes and column rules past its one page are cut
      --  with its text; those on it moved with it.
      Fixtures.Write (File, Fixed_Book ("<meta property='rendition:layout'>pre-paginated</meta>", "",
                                        Viewport & "<style>p {background:yellow;border:1px solid}"
                                        & " body {column-count:2;column-rule:1px solid}</style>"));
      Books.Reader.Open (S, File, Font, 300, 200);
      Assert (S.Status = OK and then S.Doc.Fixed and then S.Flow.Pages = 1
              and then not S.Flow.Decorations.Is_Empty
              and then (for all D of S.Flow.Decorations => D.First_Row <= S.Flow.Rows.Last_Index
                        and then D.Last_Row <= S.Flow.Rows.Last_Index)
              and then (for all R of S.Flow.Rules => R.Page = 1), "a fixed page's boxes cut with it");
   end;
   --  Stacking: each layer of the page, back to front, drawn whole over the
   --  ones before (levels of guikit's overlay): the flow, then positioned
   --  boxes in z-index order; a negative z-index goes below the flow.
   declare
      use type Guikit.Draw.Render_Color;
      Plain : View;
      function Ink (Name : String) return Guikit.Draw.Render_Color is
        (Books.Colors.Resolve (To_Unbounded_String (Name), Plain.Theme, Guikit.Draw.Canvas_Color, True));
      --  The first vertex drawn in a colour, or 0.
      function First (Color : Guikit.Draw.Render_Color; From : Positive := 1) return Natural is
      begin
         for I in From .. Frame.Vertices.Last_Index loop
            if Frame.Vertices (I).Color = Color and then not Frame.Vertices (I).Textured then
               return I;
            end if;
         end loop;
         return 0;
      end First;
      --  Whether text is drawn between vertices A and B.
      function Text_Between (A, B : Natural) return Boolean is
        (for some I in A + 1 .. B - 1 =>
           Guikit.Vulkan."=" (Frame.Vertices (I).Texture, Guikit.Vulkan.Texture_Text_Atlas));
      Above : Natural;
   begin
      Assert (Ink ("red") /= Ink ("green"), "distinct inks");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>"
        & "<p style='margin:0;position:absolute;top:10px;left:10px;width:50px;z-index:2;background:red'>two</p>"
        & "<p style='margin:0;position:absolute;top:20px;left:20px;width:50px;z-index:1;background:green'>one</p>"
        & "<p style='margin:0'>flow</p></body></html>"));
      Books.Reader.Open (S, File, Font, Width (Plain), Height (Plain));
      Draw (S'Access, Plain, Font, Frame);
      Above := Frame.Vertices.Last_Index - Frame.Overlay_Vertex_Count + 1;
      Assert (Frame.Overlay_Vertex_Count > 0 and then First (Ink ("red")) >= Above
              and then First (Ink ("green")) >= Above, "positioned boxes over the flow");
      Assert (First (Ink ("green")) < First (Ink ("red")), "in z-index order");
      Assert (Text_Between (Above - 1, First (Ink ("green"))), "the flow's text below the first box");
      Assert (Text_Between (First (Ink ("green")), First (Ink ("red"))), "the first box's text below the second box");
      Assert (Text_Between (First (Ink ("red")), Frame.Vertices.Last_Index + 1), "the second box's text above it");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'>"
        & "<p style='margin:0;background:green'>flow</p>"
        & "<p style='margin:0;position:relative;z-index:-1;background:red'>under</p></body></html>"));
      Books.Reader.Open (S, File, Font, Width (Plain), Height (Plain));
      Draw (S'Access, Plain, Font, Frame);
      Assert (First (Ink ("red")) /= 0 and then First (Ink ("red")) < First (Ink ("green")),
              "a negative z-index below the flow");
      Assert (Text_Between (First (Ink ("red")), First (Ink ("green"))), "its text below the flow's background");
      --  An image of the flow below a box stacked over it.
      Fixtures.Write (File, Fixtures.Build
        (Package_XML => Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
                                                  "<item id='pic' href='image' media-type='image/png'/>"),
         Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><body style='margin:0'><p>flow</p>"
           & "<img src='image' alt='map'/><p style='margin:0;position:absolute;top:0;left:0;width:80px;height:80px;"
           & "z-index:1;background:red'>over</p></body></html>", Picture => PNG));
      Books.Reader.Open (S, File, Font, Width (Plain), Height (Plain));
      Draw (S'Access, Plain, Font, Frame);
      declare
         Picture : Natural := 0;
      begin
         for I in reverse 1 .. Frame.Vertices.Last_Index loop
            if Guikit.Vulkan."=" (Frame.Vertices (I).Texture, Guikit.Vulkan.Texture_Icon_Atlas) then
               Picture := I;
            end if;
         end loop;
         Assert (Natural (S.Doc.Pictures.Length) = 1 and then Picture /= 0 and then First (Ink ("red")) /= 0
                 and then Picture < First (Ink ("red")), "the image below the box" & Picture'Image);
      end;
   end;
   --  Any other inline SVG is drawn as an image of its own: shapes, text
   --  and the publication's images it draws, embedded; nothing from
   --  outside the publication.
   declare
      use type Ada.Containers.Count_Type;
      OPF : constant String := Ada.Strings.Fixed.Insert
        (Fixtures.OPF, Start, "<item id='pic' href='image' media-type='image/png'/>");
      function Drawing (Inside : String; Size : String := "width='40' height='20'") return String is
        ("<html xmlns='http://www.w3.org/1999/xhtml'><body><p>before</p><svg xmlns='http://www.w3.org/2000/svg' "
         & "xmlns:xlink='http://www.w3.org/1999/xlink' " & Size & ">" & Inside & "</svg><p>after</p></body></html>");
      function Alpha (P : Books.Media.Picture; X, Y : Natural) return Natural is
        (Natural (Guikit.Shared_Bytes.Element (P.Pixels, (Y * P.Width + X) * 4 + 4)));
      function Near (A, B : Float) return Boolean is (abs (A - B) < 0.01);
      function Red (P : Books.Media.Picture; X, Y : Natural) return Natural is
        (Natural (Guikit.Shared_Bytes.Element (P.Pixels, (Y * P.Width + X) * 4 + 1)));
   begin
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML =>
        Drawing ("<rect width='40' height='20' fill='#ff0000'/>"), Picture => PNG));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Status = OK and then S.Doc.Pictures.Length = 1, "a drawn inline SVG" & S.Doc.Pictures.Length'Image);
      declare
         P : constant Books.Media.Picture := S.Doc.Pictures.First_Element;
      begin
         Assert (P.Width = 2 * P.Height and then Alpha (P, P.Width / 2, P.Height / 2) = 255
                 and then Red (P, P.Width / 2, P.Height / 2) = 255, "its shapes" & P.Width'Image & P.Height'Image);
      end;
      Assert (Near (S.Flow.Rows (2).Width, 40.0) and then Near (S.Flow.Rows (2).Height, 20.0)
              and then Index (S.Doc.Visible, "after") /= 0, "sized by its width and height");
      --  Styled by the chapter's own style sheets.
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>svg rect.shape { fill: #0000ff }</style></head>"
        & "<body><svg xmlns='http://www.w3.org/2000/svg' width='40' height='20'>"
        & "<rect class='shape' width='40' height='20' fill='#ff0000'/></svg></body></html>", Picture => PNG));
      Books.Reader.Open (S, File, Font, 300, 400);
      declare
         P : constant Books.Media.Picture := S.Doc.Pictures.First_Element;
      begin
         Assert (Red (P, P.Width / 2, P.Height / 2) = 0 and then Alpha (P, P.Width / 2, P.Height / 2) = 255,
                 "styled by the chapter's sheets" & Red (P, P.Width / 2, P.Height / 2)'Image);
      end;
      --  A sheet holding the end of the markup it is put in, kept out of it.
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><head><style>/* ]]&gt; */ svg rect.shape { fill: #0000ff }"
        & "</style></head><body><svg xmlns='http://www.w3.org/2000/svg' width='40' height='20'>"
        & "<rect class='shape' width='40' height='20' fill='#ff0000'/></svg></body></html>", Picture => PNG));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Doc.Pictures.Length = 1 and then Red (S.Doc.Pictures.First_Element, 20, 10) = 0,
              "a sheet's ]]> kept out of the markup");
      --  A linked sheet, from the publication.
      Fixtures.Write (File, Fixtures.Build
        (Package_XML => Ada.Strings.Fixed.Insert
           (OPF, Ada.Strings.Fixed.Index (OPF, "</manifest>"),
            "<item id='css' href='theme.css' media-type='text/css'/>"),
         Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><head><link rel='stylesheet' href='theme.css'/></head>"
           & "<body><svg xmlns='http://www.w3.org/2000/svg' width='40' height='20'>"
           & "<rect class='shape' width='40' height='20' fill='#ff0000'/></svg></body></html>",
         CSS => "svg rect.shape { fill: #0000ff }", Picture => PNG));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Doc.Pictures.Length = 1 and then Red (S.Doc.Pictures.First_Element, 20, 10) = 0,
              "styled by a linked sheet");
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML =>
        Drawing ("<rect width='40' height='20' fill='#ff0000'/>"), Picture => PNG));
      --  Drawn at the page's size, past the 768 pixels of a small window.
      Books.Reader.Open (S, File, Font, 1_200, 1_000);
      Assert (S.Doc.Pictures.First_Element.Width = 1_200 and then S.Doc.Pictures.First_Element.Height = 600,
              "drawn at the page's size" & S.Doc.Pictures.First_Element.Width'Image);
      --  Its links: a click follows the one under it, the last drawn above.
      declare
         Far : Unbounded_String;
         Web : Unbounded_String;
         Row : Books.Layout.Line;
      begin
         for K in 1 .. 60 loop
            Append (Far, "<p>filler" & K'Image & "</p>");
         end loop;
         Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML =>
           "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>before</p><svg xmlns='http://www.w3.org/2000/svg' "
           & "width='40' height='20'><a href='#far' aria-label='Far away'><rect width='10' height='20'/></a>"
           & "<a href='https://example.org/drawn'><rect x='20' width='20' height='20'/></a>"
           & "<a href='#nowhere'><rect x='30' width='10' height='10'/></a></svg>" & To_String (Far)
           & "<p id='far'>far away</p></body></html>", Picture => PNG));
         Books.Reader.Open (S, File, Font, 300, 400);
         Row := S.Flow.Rows (2);
         Assert (S.Doc.Pictures.Length = 1 and then S.Doc.Pictures.First_Element.Links.Length = 3, "three links");
         --  The pointer's hand: over a link, not between them or off it.
         Assert (Books.Reader.Link_At (S, Row.X + 25.0, Row.Y + 15.0)
                 and then Books.Reader.Link_At (S, Row.X + 5.0, Row.Y + 10.0)
                 and then not Books.Reader.Link_At (S, Row.X + 15.0, Row.Y + 10.0)
                 and then not Books.Reader.Link_At (S, S.Flow.Rows (1).X + 2.0, S.Flow.Rows (1).Y + 2.0),
                 "a link under the pointer");
         --  Each a button for a screen reader: its name, else its href.
         Draw (S'Access, V, Font, Frame);
         declare
            use type Guikit.Draw.Accessibility_Role;
         begin
            Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Link and then N.Name = "Far away")
                    and then (for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Link
                              and then N.Name = "https://example.org/drawn"),
                    "a drawing's links for a screen reader");
         end;
         Books.Reader.Activate (S, Font, Row.X + 15.0, Row.Y + 10.0, 0, Web);
         Assert (S.Page = 1 and then Length (Web) = 0 and then S.Notice = OK, "between them, nothing");
         Books.Reader.Activate (S, Font, Row.X + 25.0, Row.Y + 15.0, 0, Web);
         Assert (To_String (Web) = "https://example.org/drawn" and then S.Page = 1, "a web link");
         Books.Reader.Activate (S, Font, Row.X + 35.0, Row.Y + 5.0, 0, Web);
         Assert (Length (Web) = 0 and then S.Notice = Invalid_URI, "the one drawn above: to an ID it lacks");
         S.Notice := OK;
         Books.Reader.Activate (S, Font, Row.X + 5.0, Row.Y + 10.0, 0, Web);
         Assert (Length (Web) = 0 and then S.Page > 1
                 and then S.Page = Books.Layout.Page_At (S.Flow, Index (S.Doc.Visible, "far away") - 1),
                 "into the chapter" & S.Page'Image);
      end;
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML => Drawing
        ("<image width='160' height='80' xlink:href='image'/><text x='100' y='60' font-size='20'>Hi</text>",
         "width='160' height='80' viewBox='0 0 160 80'"), Picture => PNG));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Doc.Pictures.Length = 1, "an image and text drawn together");
      declare
         P : constant Books.Media.Picture := S.Doc.Pictures.First_Element;
      begin
         Assert (Alpha (P, 0, 0) = 255 and then Alpha (P, P.Width / 4, P.Height / 4) = 0,
                 "the publication's image, embedded" & Alpha (P, 0, 0)'Image);
      end;
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML => Drawing
        ("<text x='0' y='30' font-size='30' fill='#ff0000'>WWWW</text>",
         "width='160' height='40' viewBox='0 0 160 40'"), Picture => PNG));
      Books.Reader.Open (S, File, Font, 300, 400);
      declare
         P : constant Books.Media.Picture := S.Doc.Pictures.First_Element;
         Inked : Natural := 0;
      begin
         for Y in 0 .. P.Height - 1 loop
            for X in 0 .. P.Width - 1 loop
               if Alpha (P, X, Y) > 128 then
                  Inked := Inked + 1;
               end if;
            end loop;
         end loop;
         Assert (Inked > 50, "its text" & Inked'Image);
      end;
      Fixtures.Write (File, Fixtures.Build (Package_XML => OPF, Chapter_XML => Drawing
        ("<image width='160' height='80' xlink:href='http://example.org/x.png'/><text x='100' y='60'>Hi</text>",
         "width='160' height='80' viewBox='0 0 160 80'"), Picture => PNG));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Doc.Pictures.Length = 1 and then Alpha (S.Doc.Pictures.First_Element, 0, 0) = 0,
              "nothing from outside the publication");
   end;
   --  An SVG content document in the spine: drawn as a page of its own, a
   --  fixed one sized by its viewBox.
   declare
      use type Ada.Containers.Count_Type;
      Item : constant String := "one.xhtml"" media-type=""application/xhtml+xml""";
      At_Item : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, Item);
      SVG_OPF : constant String := Ada.Strings.Fixed.Replace_Slice
        (Fixtures.OPF, At_Item, At_Item + Item'Length - 1, "one.xhtml"" media-type=""image/svg+xml""");
      Fixed_OPF : constant String := Ada.Strings.Fixed.Insert
        (SVG_OPF, Ada.Strings.Fixed.Index (SVG_OPF, "</metadata>"),
         "<meta property=""rendition:layout"">pre-paginated</meta>");
      Picture_Doc : constant String :=
        "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 200 100' width='100%' height='100%'>"
        & "<rect width='200' height='100' fill='#ff0000'/></svg>";
      function Red (P : Books.Media.Picture; X, Y : Natural) return Natural is
        (Natural (Guikit.Shared_Bytes.Element (P.Pixels, (Y * P.Width + X) * 4 + 1)));
   begin
      Fixtures.Write (File, Fixtures.Build (Package_XML => SVG_OPF, Chapter_XML => Picture_Doc));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Status = OK and then S.Doc.Pictures.Length = 1, "an SVG chapter" & S.Status'Image);
      Assert (Red (S.Doc.Pictures.First_Element, S.Doc.Pictures.First_Element.Width / 2,
                   S.Doc.Pictures.First_Element.Height / 2) = 255, "drawn");
      Fixtures.Write (File, Fixtures.Build (Package_XML => Fixed_OPF, Chapter_XML => Picture_Doc));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Status = OK and then S.Doc.Fixed and then S.Doc.Page_Width = 300 and then S.Doc.Page_Height = 150
              and then S.Doc.Pictures.Length = 1,
              "a fixed one, by its viewBox" & S.Doc.Page_Width'Image & S.Doc.Page_Height'Image);
      Fixtures.Write (File, Fixtures.Build (Package_XML => SVG_OPF, Chapter_XML =>
        "<svg viewBox='0 0 200 100'><rect width='200' height='100'/></svg>"));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Status /= OK, "an SVG chapter whose root is no SVG element" & S.Status'Image);
      Fixtures.Write (File, Fixtures.Build (Package_XML => SVG_OPF, Chapter_XML =>
        "<g xmlns='http://www.w3.org/2000/svg'><rect width='200' height='100'/></g>"));
      Books.Reader.Open (S, File, Font, 300, 400);
      Assert (S.Status /= OK, "an SVG chapter whose root is no svg" & S.Status'Image);
   end;
   --  A decode charges its encoded bytes and declared pixels while it runs,
   --  and waits while other decodes hold the pool.
   declare
      use Books.Budgets;
      use type Books.Limits.Size;
      Data : constant String := PNG;
      Need : constant Books.Limits.Size := Data'Length + 4 * 160 * 80;
      Full : Lease;
      Picture : Books.Media.Picture;
      Status : Code;
      Stop, Halt : Books.Jobs.Cancellation;
      task Releaser is
         entry Start;
      end Releaser;
      task body Releaser is
      begin
         select
            accept Start;
            delay 0.2;
            Release (Full);
         or
            terminate;
         end select;
      end Releaser;
   begin
      Books.Media.Decode_Data (Data, Stop, Picture, Status);
      Assert (Status = OK and then Picture.Width = 160 and then Used (Decoding) = 0, "scratch given back");
      Assert (Reserve (Full, Decoding, Capacity (Decoding) - Need), "all but one decode taken");
      Books.Media.Decode_Data (Data, Halt, Picture, Status);
      Assert (Status = OK and then Used (Decoding) = Capacity (Decoding) - Need, "exactly room for it");
      Assert (Reserve (Full, Decoding, Capacity (Decoding) - Need + 1), "decode pool taken");
      Halt.Cancel;
      Books.Media.Decode_Data (Data, Halt, Picture, Status);
      Assert (Status = Stopped and then Picture.Width = 0, "a waiting decode stopped" & Status'Image);
      Releaser.Start;
      Books.Media.Decode_Data (Data, Stop, Picture, Status);
      Assert (Status = OK and then Picture.Width = 160 and then Used (Decoding) = 0, "a decode waits for room");
      --  A header that declares no size (a PNG signature alone) is charged
      --  the most the bounds let through; with no room for that within ten
      --  seconds, the image is refused.
      Assert (Reserve (Full, Decoding, Capacity (Decoding) - 4 * 8_388_608), "room for a declared decode only");
      Books.Media.Decode_Data (Data (Data'First .. Data'First + 7), Stop, Picture, Status);
      Assert (Status = Too_Large and then Used (Decoding) = Capacity (Decoding) - 4 * 8_388_608,
              "no room within ten seconds" & Status'Image);
      Release (Full);
   end;
   --  Left for the smoke (as the narrated book is): a book with a picture
   --  on its first page, which it opens in the viewer.
   Fixtures.Write (File, Fixtures.Build
     (Package_XML => Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
                                               "<item id='pic' href='image' media-type='image/png'/>"),
      Picture => PNG,
      Chapter_XML => "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>before <img src='image' alt='a map'/>"
      & " after</p></body></html>"));
end Test_Media;
