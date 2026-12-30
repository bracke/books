with Books.Containers;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Documents;
with Books.Layout;
with Books.Styles;
with Books.Overlays; use Books.Overlays;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Guikit.Vulkan;
with Textrender;
with Fixtures;

--  A book's own narration (EPUB Media Overlays): SMIL clock values, a SMIL
--  document read into clips, and the reader narrating a chapter from them.
procedure Test_Narration is
   Stop : Books.Jobs.Cancellation;
   function Trim (Value : Integer) return String is (Ada.Strings.Fixed.Trim (Value'Image, Ada.Strings.Left));
   --  Value as Count bytes, least significant first.
   function Little (Value, Count : Natural) return String is
      Result : String (1 .. Count);
      Rest : Natural := Value;
   begin
      for C of Result loop
         C := Character'Val (Rest mod 256);
         Rest := Rest / 256;
      end loop;
      return Result;
   end Little;
   --  Seconds of near silence as a WAV file, 8 kHz mono 16-bit: what the
   --  window's narration smoke plays, heard as nothing. Each sample is a
   --  random one of -16 .. 15 out of 32 768, as the fixture deflater is slow
   --  on long runs of one byte.
   function Silence (Seconds : Positive) return String is
      Data : constant Natural := Seconds * 16_000;
      Samples : String (1 .. Data);
      Seed : Natural := 12_345;
   begin
      for I in 1 .. Data / 2 loop
         Seed := (Seed * 1_103 + 12_347) mod 65_536;
         declare
            Value : constant Natural := (Seed / 256 mod 32 + 65_536 - 16) mod 65_536;
         begin
            Samples (2 * I - 1) := Character'Val (Value mod 256);
            Samples (2 * I) := Character'Val (Value / 256);
         end;
      end loop;
      return "RIFF" & Little (36 + Data, 4) & "WAVEfmt " & Little (16, 4) & Little (1, 2) & Little (1, 2)
        & Little (8_000, 4) & Little (16_000, 4) & Little (2, 2) & Little (16, 2) & "data" & Little (Data, 4)
        & Samples;
   end Silence;
   function Ms_Of (Value : String) return Integer is
      Ms : Natural;
   begin
      return (if Clock (Value, Ms) then Ms else -1);
   end Ms_Of;
   NS : constant String := "<smil xmlns='http://www.w3.org/ns/SMIL' xmlns:epub='http://www.idpf.org/2007/ops' "
     & "version='3.0'><body epub:textref='../one.xhtml'>";
   Clips_Read, Typed : Clips.Vector;
   Status : Code;
begin
   --  Clock values.
   Assert (Ms_Of ("0:00:01.5") = 1_500 and then Ms_Of ("1:02:03") = 3_723_000
           and then Ms_Of ("12:34.5") = 754_500 and then Ms_Of ("00:05") = 5_000, "full and partial clocks");
   Assert (Ms_Of ("123:00:00.25") = 442_800_250, "hours of any length");
   Assert (Ms_Of ("1.5s") = 1_500 and then Ms_Of ("1500ms") = 1_500 and then Ms_Of ("2min") = 120_000
           and then Ms_Of ("1h") = 3_600_000 and then Ms_Of ("3.25") = 3_250 and then Ms_Of ("0.0004") = 0,
           "counts, in seconds where nothing follows");
   Assert (Ms_Of ("") = -1 and then Ms_Of ("abc") = -1 and then Ms_Of ("1.2.3") = -1 and then Ms_Of ("-1") = -1
           and then Ms_Of ("5:3") = -1 and then Ms_Of ("1:60:00") = -1 and then Ms_Of ("00:60") = -1
           and then Ms_Of ("0:0:01") = -1 and then Ms_Of ("1:2:3:4") = -1 and then Ms_Of ("s") = -1
           and then Ms_Of ("00:05x") = -1 and then Ms_Of ("00:05.") = 5_000 and then Ms_Of ("5:03") = -1
           and then Ms_Of ("00:055") = -1,
           "not clocks: " & Ms_Of ("00:05.")'Image);
   Assert (Ms_Of ("999999999h") = -1 and then Ms_Of ("99999999999") = -1 and then Ms_Of ("999999:00:00") = -1,
           "past what fits");

   --  A SMIL document: pars inside nested seqs, in document order; a par
   --  with no audio (of its own), one for another document, one whose clock does not read
   --  and one ending before it starts are left out; a path climbing out of
   --  the publication stays inside it.
   Parse (NS & "<seq epub:textref='../one.xhtml#s'>"
          & "<par id='a'><text src='../one.xhtml#p1'/><audio src='../audio/one.mp3' clipBegin='0:00:00' "
          & "clipEnd='0:00:02.5'/></par>"
          & "<seq><par><text src='../one.xhtml#p2'/><audio src='../audio/one.mp3' clipBegin='2.5s' "
          & "clipEnd='4s'/></par></seq>"
          & "<par><text src='../one.xhtml#p3'/></par>"
          & "<par><text src='../one.xhtml#p7'/><seq><audio src='../audio/one.mp3'/></seq></par>"
          & "<par><text src='../two.xhtml#p1'/><audio src='../audio/two.mp3'/></par>"
          & "<par><text src='../one.xhtml#p4'/><audio src='../../out.mp3'/></par>"
          & "<par><text src='../one.xhtml#p5'/><audio src='../audio/one.mp3' clipBegin='soon'/></par>"
          & "<par><text src='../one.xhtml#p6'/><audio src='../audio/one.mp3' clipBegin='9s' clipEnd='8s'/></par>"
          & "</seq><par><text src='../one.xhtml'/><audio src='../audio/end.mp3' clipBegin='10s'/></par>"
          & "</body></smil>", "smil/one.smil", "one.xhtml", Stop, Clips_Read, Status);
   declare
      Names : Unbounded_String;
   begin
      for C of Clips_Read loop
         Append (Names, " " & To_String (C.Fragment) & "=" & To_String (C.Audio));
      end loop;
      Assert (Status = OK and then Natural (Clips_Read.Length) = 4, "four clips:" & To_String (Names));
   end;
   if Natural (Clips_Read.Length) = 4 then
      Assert (Clips_Read (1).Fragment = "p1" and then Clips_Read (1).Audio = "audio/one.mp3"
              and then Clips_Read (1).First_Ms = 0 and then Clips_Read (1).Last_Ms = 2_500, "the first");
      Assert (Clips_Read (2).Fragment = "p2" and then Clips_Read (2).First_Ms = 2_500
              and then Clips_Read (2).Last_Ms = 4_000, "the second, in a seq of its own");
      Assert (Clips_Read (3).Fragment = "p4" and then Clips_Read (3).Audio = "out.mp3", "kept inside");
      Assert (Clips_Read (4).Fragment = "" and then Clips_Read (4).Audio = "audio/end.mp3"
              and then Clips_Read (4).First_Ms = 10_000 and then Clips_Read (4).Last_Ms = Natural'Last,
              "the whole chapter, to its file's end");
      Assert (Follows (Clips_Read (1), Clips_Read (2)) and then not Follows (Clips_Read (2), Clips_Read (4))
              and then not Follows (Clips_Read (4), Clips_Read (1)), "which clip plays on from which");
   end if;
   declare
      A : constant Clip := (To_Unbounded_String ("x"), To_Unbounded_String ("a.mp3"), 0, 1_000, others => <>);
   begin
      Assert (Follows (A, (A.Fragment, A.Audio, 1_050, 2_000, others => <>))
              and then not Follows (A, (A.Fragment, A.Audio, 1_051, 2_000, others => <>))
              and then Follows (A, (A.Fragment, A.Audio, 950, 2_000, others => <>))
              and then not Follows (A, (A.Fragment, A.Audio, 949, 2_000, others => <>)), "within 50 ms, either way");
   end;
   --  Skippable and escapable structures, by the epub:type of the par and
   --  of every seq or par around it.
   Parse (NS & "<seq epub:type='table'><par epub:type='table-row'><text src='../one.xhtml#p1'/>"
          & "<audio src='../audio/one.wav'/></par><par><text src='../one.xhtml#p2'/><audio src='../audio/one.wav'/>"
          & "</par></seq><par epub:type='pagebreak'><text src='../one.xhtml#p3'/><audio src='../audio/one.wav'/>"
          & "</par><par epub:type='footnote'><text src='../one.xhtml#p4'/><audio src='../audio/one.wav'/></par>"
          & "<seq epub:type='aside'><seq epub:type='sidebar'><par><text src='../one.xhtml#p5'/>"
          & "<audio src='../audio/one.wav'/></par></seq></seq>"
          & "<par epub:type='bodymatter'><text src='../one.xhtml#p6'/><audio src='../audio/one.wav'/></par>"
          & "</body></smil>", "smil/one.smil", "one.xhtml", Stop, Clips_Read, Status);
   Assert (Status = OK and then Natural (Clips_Read.Length) = 6, "six typed clips:" & Clips_Read.Length'Image);
   if Natural (Clips_Read.Length) = 6 then
      Assert (Clips_Read (1).Kinds = Kind_Set'[Tables_Lists => True, others => False]
              and then Clips_Read (2).Kinds = Kind_Set'[Tables_Lists => True, others => False]
              and then Clips_Read (3).Kinds = Kind_Set'[Page_Numbers => True, others => False]
              and then Clips_Read (4).Kinds = Kind_Set'[Notes => True, others => False]
              and then Clips_Read (5).Kinds = Kind_Set'[Sidebars => True, others => False]
              and then Clips_Read (6).Kinds = No_Kinds, "what each is part of");
      Assert (Clips_Read (1).Escape_End /= 0 and then Clips_Read (1).Escape_End = Clips_Read (2).Escape_End
              and then Clips_Read (2).Escape_End < Clips_Read (3).Par
              and then Clips_Read (3).Escape_End = 0 and then Clips_Read (4).Escape_End = 0
              and then Clips_Read (5).Escape_End > Clips_Read (5).Par
              and then Clips_Read (5).Escape_End < Clips_Read (6).Par and then Clips_Read (6).Escape_End = 0,
              "the escapable table and aside");
      Assert (Skipped (Clips_Read (3), [Page_Numbers => True, others => False])
              and then not Skipped (Clips_Read (3), [Notes => True, others => False])
              and then not Skipped (Clips_Read (6), [others => True]), "skipped by kind");
   end if;
   Typed := Clips_Read;
   Parse ("<smil>", "one.smil", "one.xhtml", Stop, Clips_Read, Status);
   Assert (Status /= OK and then Clips_Read.Is_Empty, "a broken document");
   Parse ("<smil xmlns='http://www.w3.org/ns/SMIL'><body/></smil>", "one.smil", "one.xhtml", Stop, Clips_Read, Status);
   Assert (Status = OK and then Clips_Read.Is_Empty, "a document with no pars");
   Parse ("<smil xmlns='urn:other'><body><par><text src='one.xhtml#p1'/><audio src='a.mp3'/></par></body></smil>",
          "one.smil", "one.xhtml", Stop, Clips_Read, Status);
   Assert (Status = OK and then Clips_Read.Is_Empty, "elements of another namespace");
   declare
      Many : Unbounded_String := To_Unbounded_String ("<smil xmlns='http://www.w3.org/ns/SMIL'><body>");
   begin
      for I in 1 .. 7_000 loop
         Append (Many, "<par><text src='one.xhtml'/><audio src='a.mp3'/></par>");
      end loop;
      Append (Many, "</body></smil>");
      Parse (To_String (Many), "one.smil", "one.xhtml", Stop, Clips_Read, Status);
      Assert (Status = Too_Large and then Clips_Read.Is_Empty, "too many pars");
   end;

   --  The reader narrating a chapter of a narrated book.
   declare
      OPF : constant String :=
        "<package xmlns='http://www.idpf.org/2007/opf' version='3.0' unique-identifier='id'>"
        & "<metadata xmlns:dc='http://purl.org/dc/elements/1.1/'><dc:title>Narrated</dc:title>"
        & "<dc:identifier id='id'>urn:example:narrated</dc:identifier><dc:language>en</dc:language>"
        & "<meta property='dcterms:modified'>2026-01-01T00:00:00Z</meta>"
        & "<meta property='media:duration'>0:01:00</meta>"
        & "<meta property='media:active-class'> -epub-media-overlay-active  extra</meta>"
        & "<meta property='media:playback-active-class'>-epub-media-overlay-playing</meta></metadata><manifest>"
        & "<item id='n' href='nav.xhtml' media-type='application/xhtml+xml' properties='nav'/>"
        & "<item id='c' href='one.xhtml' media-type='application/xhtml+xml' media-overlay='s'/>"
        & "<item id='t' href='two.xhtml' media-type='application/xhtml+xml' media-overlay='w'/>"
        & "<item id='h' href='three.xhtml' media-type='application/xhtml+xml'/>"
        & "<item id='s' href='smil/one.smil' media-type='application/smil+xml'/>"
        & "<item id='w' href='two.css' media-type='text/css'/>"
        & "<item id='a' href='audio/one.wav' media-type='audio/wav'/>"
        & "</manifest><spine><itemref idref='c'/><itemref idref='t'/><itemref idref='h'/></spine></package>";
      Chapter : Unbounded_String := To_Unbounded_String
        ("<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'><head><style>"
         & ".-epub-media-overlay-active { background-color: #ffff00; color: #000080 }"
         & " p.-epub-media-overlay-active { color: #800000 }"
         & " .other .-epub-media-overlay-active { color: #008000 } .-epub-media-overlay-active:first-child"
         & " { background-color: #00ff00 } .-epub-media-overlay-active b { font-weight: bold;"
         & " text-decoration: underline } .-epub-media-overlay-playing p { color: #808080; opacity: 0.5 }"
         & " .-epub-media-overlay-active + p { font-style: italic; border: 2px solid #ff0000;"
         & " outline: #0000ff dashed thick; text-shadow: 1px 2px 3px rgb(0, 0, 0), 4px 4px red;"
         & " box-shadow: 2px 3px 4px 1px #00ff00, inset 1px 1px blue }"
         & " #p3.-epub-media-overlay-active { font-size: 40px; letter-spacing: 3px }</style></head><body>");
      Smil : Unbounded_String := To_Unbounded_String (NS);
      Plain : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>Plain.</p></body></html>";
      Font : Textrender.Renderer;
      S : aliased Session;
      First : Natural;
   begin
      for I in 1 .. 40 loop
         --  Marked in the chapter only: the 37th a page number, the 38th
         --  and 39th in an aside.
         Append (Chapter, (if I = 38 then "<aside>" else "") & "<p id='p" & Trim (I) & "'"
                 & (if I = 37 then " epub:type='pagebreak'" else "") & ">" & (if I = 3 then "<b>" else "")
                 & "Paragraph" & I'Image & (if I = 3 then "</b>" else "")
                 & " is read aloud by the narrator of this book.</p>"
                 & (if I = 39 then "</aside>" else ""));
         Append (Smil, "<par><text src='../one.xhtml#p" & Trim (I) & "'/><audio src='../audio/one.wav' clipBegin='"
                 & Trim (50 * (I - 1)) & "ms' clipEnd='" & Trim (50 * I) & "ms'/></par>");
      end loop;
      Append (Chapter, "</body></html>");
      Append (Smil, "<par><text src='../one.xhtml#nowhere'/><audio src='../audio/one.wav' clipBegin='2.5s'/></par>"
              & "<par><text src='../one.xhtml#p1'/><audio src='../audio/gone.mp3'/></par></body></smil>");
      Fixtures.Write ("obj/narrated.epub", Fixtures.Build
        (Package_XML => OPF, Chapter_XML => To_String (Chapter),
         Extra => Fixtures.File ("two.xhtml", Plain) & Fixtures.File ("three.xhtml", Plain)
         & Fixtures.File ("two.css", "p {}")
         & Fixtures.File ("smil/one.smil", To_String (Smil)),
         Binary_Name => "audio/one.wav", Binary => Silence (3)));
      Assert (Books.Rendering.Initialize (Font), "font");
      Open (S, "obj/narrated.epub", Font, 400, 300);
      Assert (S.Status = OK and then S.Flow.Pages > 2,
              "the narrated book, of several pages: " & S.Status'Image & S.Flow.Pages'Image);
      Assert (Narration_Path (S) = "smil/one.smil", "its chapter's narration: " & Narration_Path (S));
      Assert (S.Pub.Manifest (To_Unbounded_String ("c")).Overlay = "s", "the manifest's media-overlay");
      Assert (Narrate_From (S, 0) = 0, "nothing narrated before it is loaded");
      --  The book's narration classes, through the cascade: what each would
      --  change, for each element that could be read.
      Assert (S.Pub.Active_Class = "-epub-media-overlay-active", "the active class: " & To_String (S.Pub.Active_Class));
      Assert (S.Pub.Playing_Class = "-epub-media-overlay-playing",
              "the playback class: " & To_String (S.Pub.Playing_Class));
      Assert (S.Doc.Active_Paints.Contains (Books.Documents.Anchor (S.Doc, "p1"))
              and then not S.Doc.Playing_Paints.Is_Empty, "the elements they would paint");
      --  Its audio, copied out in the background as the window has it, a
      --  piece at a time, to a private file it plays from.
      declare
         Worker : Session;
      begin
         Books.Containers.Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "media"));
         Assert (Ask_Media (S, "audio/one.wav") and then S.Pending = Load_Media, "the audio asked for");
         Assert (not Ask_Media (S, "audio/one.wav"), "not twice while it is pending");
         Start_Work (S, Worker);
         Process (Worker, Font);
         Collect (S, Worker);
         Assert (S.Pending = Idle and then S.Media_Status = OK and then S.Media_For = "audio/one.wav"
                 and then Length (S.Media_File) > 0 and then Length (Worker.Media_File) = 0, "its copy, handed over");
         declare
            Copy : constant String := To_String (S.Media_File);
         begin
            Assert (Ada.Directories.Exists (Copy) and then Ada.Strings.Fixed.Tail (Copy, 4) = ".wav"
                    and then Natural (Ada.Directories.Size (Copy)) = Silence (3)'Length, "the file's bytes, copied");
            Assert (Ask_Media (S, "audio/gone.mp3"), "a file the book lacks");
            Start_Work (S, Worker);
            Process (Worker, Font);
            Collect (S, Worker);
            Assert (S.Media_Status = Missing and then Length (S.Media_File) = 0 and then S.Media_For = "audio/gone.mp3"
                    and then not Ada.Directories.Exists (Copy), "is missing, and the copy before it removed: "
                    & S.Media_Status'Image);
         end;
         --  Stopped before it is collected: nothing taken, nothing left.
         Assert (Ask_Media (S, "audio/one.wav"), "asked again");
         Start_Work (S, Worker);
         Worker.Stop.Cancel;
         Process (Worker, Font);
         Collect (S, Worker);
         Assert (S.Media_For = "audio/gone.mp3" and then Length (Worker.Media_File) = 0, "a stopped copy is not taken");
         S.Pending := Idle;
      end;
      Load_Narration (S, Stop, Status);
      Assert (Status = OK and then Natural (S.Narration.Length) = 41,
              "41 clips, the one whose audio the book lacks left out:" & S.Narration.Length'Image);
      --  What the chapter says of them, where the narration file does not:
      --  a page number; an aside, escaped past its last clip.
      Assert (S.Narration (37).Kinds (Page_Numbers) and then not S.Narration (36).Kinds (Page_Numbers),
              "a page number, by the chapter's epub:type");
      Assert (S.Narration (38).Kinds (Sidebars) and then S.Narration (39).Kinds (Sidebars)
              and then not S.Narration (40).Kinds (Sidebars), "an aside, as a sidebar");
      Assert (S.Narration (38).Escape_End = S.Narration (39).Par
              and then S.Narration (39).Escape_End = S.Narration (39).Par
              and then S.Narration (40).Escape_End = 0 and then S.Narration (37).Escape_End = 0,
              "the aside escaped past its last clip");
      --  From the start: the first paragraph, highlighted.
      Assert (Narrate_From (S, 0) = 1 and then S.Narrated = 1 and then S.Spoken_End > S.Spoken
              and then Ada.Strings.Fixed.Index (Slice (S.Doc.Visible, S.Spoken + 1, S.Spoken_End), "Paragraph 1 ") = 1
              and then Speaking_Over (S, S.Spoken, S.Spoken + 1) and then not Moved_Away (S),
              "from the start: " & Slice (S.Doc.Visible, S.Spoken + 1, S.Spoken_End));
      First := S.Spoken_End;
      declare
         function Paint (Id : String; Down : Natural := 0) return Books.Styles.Narration_Paint is
           (Narration_Paint (S, Books.Documents.Anchor (S.Doc, Id) + Down));
         function Show (P : Books.Styles.Narration_Paint) return String is
           (To_String (P.Ink) & "/" & To_String (P.Paper) & P.Bold'Image & P.Underline'Image);
      begin
         --  The first paragraph read: the more specific rule's colour, and
         --  :first-child's background; its text takes them too.
         Assert (Paint ("p1").Ink = "#800000" and then Paint ("p1").Paper = "#00ff00"
                 and then Paint ("p1", 1).Ink = "#800000", "the element read: " & Show (Paint ("p1")));
         --  Another, while it plays: the playback class's colour.
         Assert (Paint ("p5").Ink = "#808080" and then Length (Paint ("p5").Paper) = 0,
                 "the rest, while it plays: " & Show (Paint ("p5")));
         Assert (Paint ("p5").Faded_Set and then Paint ("p5").Opacity = 0.5, "and half seen");
         Narrate (S, 2);
         Assert (Paint ("p2").Ink = "#800000" and then Paint ("p2").Paper = "#ffff00",
                 "the second: " & Show (Paint ("p2")));
         --  The paragraph after it, reached by +: italic, in a border of its
         --  own, and its bold text inside that border.
         Assert (Paint ("p3").Slanted and then Paint ("p3").Italic and then Paint ("p3").Bordered
                 and then Paint ("p3").Border_Width = 2 and then Paint ("p3").Border_Ink = "#ff0000"
                 and then Paint ("p3", 1).Bordered, "the next, by +: " & Paint ("p3").Border_Width'Image);
         Assert (not Paint ("p2").Slanted and then not Paint ("p4").Bordered, "not the one read, nor one past");
         --  Its outline (thick: 5 pixels), its first shadow with its blur,
         --  and the first shadow under its box, spread.
         Assert (Paint ("p3").Outline_Width = 5 and then Paint ("p3").Outline_Ink = "#0000ff",
                 "the outline:" & Paint ("p3").Outline_Width'Image);
         Assert (Paint ("p3").Shadow_Set and then Paint ("p3").Shadowed and then Paint ("p3").Shadow_X = 1
                 and then Paint ("p3").Shadow_Y = 2 and then Paint ("p3").Shadow_Blur = 3
                 and then Paint ("p3").Shadow_Ink = "rgb(0, 0, 0)",
                 "the shadow:" & Paint ("p3").Shadow_X'Image & Paint ("p3").Shadow_Y'Image & " "
                 & To_String (Paint ("p3").Shadow_Ink));
         Assert (Paint ("p3").Box_Set and then Paint ("p3").Box_Shadowed and then Paint ("p3").Box_X = 2
                 and then Paint ("p3").Box_Y = 3 and then Paint ("p3").Box_Blur = 4
                 and then Paint ("p3").Box_Spread = 1 and then Paint ("p3").Box_Ink = "#00ff00",
                 "the box's shadow:" & Paint ("p3").Box_X'Image & Paint ("p3").Box_Blur'Image);
         Assert (not Paint ("p2").Box_Set, "none on the one read");
         --  Drawn: the shadows' blur, a picture under the text for each of
         --  the next one's glyphs and its row; none once reading stops.
         declare
            V : Books.Rendering.View;
            Frame : Guikit.Vulkan.Submission_Batch;
            function Pictures return Natural is
               Count : Natural := 0;
               use type Guikit.Vulkan.Texture_Source;
            begin
               for Item of Frame.Vertices loop
                  if Item.Texture = Guikit.Vulkan.Texture_Icon_Atlas then
                     Count := Count + 1;
                  end if;
               end loop;
               return Count / 6;
            end Pictures;
            Shadowed : Natural;
         begin
            V.Width := 400;
            V.Height := 300;
            V.Focus_Mode := True;
            S.Page := Books.Layout.Page_At (S.Flow, S.Spoken);
            Books.Rendering.Draw (S'Access, V, Font, Frame);
            Shadowed := Pictures;
            Assert (Shadowed > 10, "the blurred shadows, drawn:" & Shadowed'Image);
            Books.Rendering.Draw (S'Access, V, Font, Frame);
            Assert (Pictures = Shadowed, "again alike, from what was kept");
            Stop_Speaking (S);
            Books.Rendering.Draw (S'Access, V, Font, Frame);
            Assert (Pictures < Shadowed, "none once it stops:" & Pictures'Image);
            Narrate (S, 2);
         end;
         --  A descendant reached by its own rule: bold and underlined, in
         --  the colours of the element around it.
         Narrate (S, 3);
         Assert (Paint ("p3", 1).Weighted and then Paint ("p3", 1).Bold and then Paint ("p3", 1).Decorated
                 and then Paint ("p3", 1).Underline and then Paint ("p3", 1).Ink = "#800000"
                 and then Paint ("p3", 1).Paper = "#ffff00", "its bold text: " & Show (Paint ("p3", 1)));
         Assert (not Paint ("p3").Weighted, "the element itself not bold");
         Stop_Speaking (S);
         Assert (Length (Paint ("p3").Ink) = 0 and then Length (Paint ("p5").Ink) = 0, "nothing once it stops");
      end;
      --  A class making what it reads larger and spaced: the chapter styled
      --  again with it while that is read, in the background as the window
      --  has it, its bold text inheriting the size through the cascade; and
      --  as the book has it once reading moves on, or stops.
      declare
         P3 : constant Natural := Books.Documents.Anchor (S.Doc, "p3");
         Bold : Natural := 0;
         Size : constant Float := S.Doc.Info (P3).Style.Size;
         Before : constant Positive := S.Flow.Pages;
         Worker : Session;
         procedure Restyle_Now is
         begin
            S.Pending := Restyle;
            S.Target_Width := S.Options.Width;
            S.Target_Height := S.Height;
            S.Target_Area := S.Options.Area;
            Start_Work (S, Worker);
            Process (Worker, Font);
            Collect (S, Worker);
         end Restyle_Now;
      begin
         for I in P3 + 1 .. S.Doc.Tree (P3).Last loop
            if not S.Doc.Tree (I).Is_Text and then S.Doc.Tree (I).Name = "b" then
               Bold := I;
            end if;
         end loop;
         Assert (S.Doc.Active_Shapes.Contains (P3) and then Natural (S.Doc.Active_Shapes.Length) = 1
                 and then S.Doc.Playing_Shapes.Is_Empty, "the one element the class restyles");
         Assert (not Narration_Restyle (S), "nothing while nothing is read");
         Narrate (S, 3);
         Assert (Narration_Restyle (S) and then S.Target_Options.Narration.Element = P3, "styled again for it");
         Restyle_Now;
         Assert (S.Pending = Idle and then S.Doc.Info (P3).Style.Size = 40.0
                 and then S.Doc.Info (P3).Style.Letter_Spacing = 3.0,
                 "laid out larger:" & S.Doc.Info (P3).Style.Size'Image & S.Doc.Info (P3).Style.Letter_Spacing'Image);
         Assert (Bold /= 0 and then S.Doc.Info (Bold).Style.Size = 40.0, "its bold text too");
         Assert (S.Page = Books.Layout.Page_At (S.Flow, S.Spoken) and then S.Spoken = S.Doc.Info (P3).First,
                 "the page holding it shown");
         Assert (not Narration_Restyle (S), "once");
         Narrate (S, 4);
         Assert (Narration_Restyle (S) and then S.Target_Options.Narration.Element = 0, "the next one read");
         Restyle_Now;
         Assert (S.Doc.Info (P3).Style.Size = Size and then S.Doc.Info (Bold).Style.Size = Size
                 and then S.Flow.Pages = Before, "as the book has it");
         Narrate (S, 3);
         Assert (Narration_Restyle (S), "the third again");
         Restyle_Now;
         Stop_Speaking (S);
         Assert (Narration_Restyle (S), "stopped");
         Restyle_Now;
         Assert (S.Doc.Info (P3).Style.Size = Size and then S.Flow.Pages = Before and then not Narration_Restyle (S),
                 "and once reading stops");
      end;
      Narrate (S, 1);
      --  From inside the tenth paragraph: that one.
      Narrate (S, 10);
      declare
         Tenth : constant Natural := S.Spoken;
      begin
         Assert (Narrate_From (S, Tenth + 3) = 10 and then S.Spoken = Tenth, "from inside a paragraph, that one");
         Assert (Narrate_From (S, First) = 2, "from between two, the next");
      end;
      --  The last paragraph is on a later page, shown when narrated.
      Narrate (S, 40);
      Assert (S.Page = Books.Layout.Page_At (S.Flow, S.Spoken) and then S.Page > 1, "its page shown");
      Assert (Narrate_From (S, S.Spoken_End + 1) = 41, "past the last element, the last clip");
      Assert (S.Spoken_End = 0 and then S.Narrated = 41 and then not Moved_Away (S),
              "an element not in the chapter: nothing highlighted");
      S.Page := 1;
      Narrate (S, 40);
      S.Page := 1;
      Assert (Moved_Away (S), "a page turned to by hand");
      --  A clip for the chapter as a whole highlights all of it.
      S.Narration.Append (Clip'(Null_Unbounded_String, To_Unbounded_String ("audio/one.wav"), 0, Natural'Last,
                                others => <>));
      Narrate (S, S.Narration.Last_Index);
      Assert (S.Spoken = 0 and then S.Spoken_End = Length (S.Doc.Visible), "the whole chapter");
      S.Narration.Delete_Last;
      --  Skipping what the reader leaves out, and escaping a table or aside.
      S.Narration := Typed;
      S.Skip := [Page_Numbers | Notes => True, others => False];
      Assert (Narrate_From (S, 0) = 1 and then Next_Clip (S, 2) = 5 and then Next_Clip (S, 6) = 0,
              "page numbers and notes skipped");
      Assert (Escape_Clip (S) = 5, "out of the table, past what is skipped:" & Escape_Clip (S)'Image);
      Narrate (S, 5);
      Assert (Escape_Clip (S) = 6, "out of the aside");
      Narrate (S, 6);
      Assert (Escape_Clip (S) = Natural'Last, "nothing to escape");
      S.Skip := [Tables_Lists | Sidebars => True, others => False];
      Assert (Narrate_From (S, 0) = 3, "tables and sidebars skipped");
      Narrate (S, 2);
      Assert (Escape_Clip (S) = 3, "escaped to what is not skipped");
      S.Skip := [others => True];
      S.Narration.Delete_Last;
      Narrate (S, 1);
      Assert (Narrate_From (S, 0) = 0 and then Escape_Clip (S) = 0, "everything left out");
      S.Skip := No_Kinds;
      --  A chapter whose media-overlay is no SMIL document has no narration;
      --  nor has one without media-overlay.
      Execute (S, Font, Next_Chapter);
      Assert (Narration_Path (S) = "", "a media-overlay that is no SMIL document");
      Assert (Narrate_From (S, 0) = 0, "nor is the last chapter's narration this one's");
      Load_Narration (S, Stop, Status);
      Assert (Status = Missing and then S.Narration.Is_Empty and then Narrate_From (S, 0) = 0, "so no narration");
      Execute (S, Font, Next_Chapter);
      Assert (Narration_Path (S) = "", "no media-overlay");
   end;
end Test_Narration;
