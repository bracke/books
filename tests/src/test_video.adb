with Ada.Calendar;
with Ada.Directories;
with Books.Containers;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.CFI;
with Books.Documents;
with Books.XML;
with Books.Errors; use Books.Errors;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Fixtures;
with Guikit.Draw;
with Guikit.Shared_Bytes;
with Guikit.Vulkan;
with Imagelib;
with Interfaces; use type Interfaces.Unsigned_8;
with Textrender;
with Videolib;
with Videolib.Frames;
with Videolib.Players;
with Videolib.Rendering;

--  A book's videos (HTML video elements): the source played, the still in
--  their place, their fallback, finding one under the pointer, its file
--  read in the background and played (without sound) from it. The book is
--  left in obj/video.epub for the desktop smoke.
procedure Test_Video is
   use type Videolib.Status_Code;
   use type Videolib.Players.Player_State;
   File : constant String := "obj/video.epub";
   Width : constant := 32;
   Height : constant := 16;
   Frames : constant := 8;

   --  Frames pictures of a YUV4MPEG2 clip at 10 a second, each a shade of
   --  grey a step lighter than the last.
   function Clip return String is
      Result : Unbounded_String := To_Unbounded_String
        ("YUV4MPEG2 W" & Ada.Strings.Fixed.Trim (Width'Image, Ada.Strings.Left) & " H"
         & Ada.Strings.Fixed.Trim (Height'Image, Ada.Strings.Left) & " F10:1 Ip A1:1 C420jpeg" & ASCII.LF);
   begin
      for F in 1 .. Frames loop
         Append (Result, "FRAME" & ASCII.LF);
         Append (Result, Width * Height * Character'Val (120 + 10 * F));
         Append (Result, 2 * (Width / 2) * (Height / 2) * Character'Val (128));
      end loop;
      return To_String (Result);
   end Clip;

   --  Half a second of a WAV file's silence, 8,000 samples a second.
   function Quiet return String is
      function Little (Value, Count : Natural) return String is
        (if Count = 0 then "" else Character'Val (Value mod 256) & Little (Value / 256, Count - 1));
      Data : constant := 8_000;
      --  Near silence: the lowest bit set every 7th sample.
      Samples : constant String (1 .. Data) := [for I in 1 .. Data => Character'Val (if I mod 14 = 1 then 1 else 0)];
   begin
      return "RIFF" & Little (36 + Data, 4) & "WAVEfmt " & Little (16, 4) & Little (1, 2) & Little (1, 2)
        & Little (8_000, 4) & Little (16_000, 4) & Little (2, 2) & Little (16, 2) & "data" & Little (Data, 4)
        & Samples;
   end Quiet;

   Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>");
   OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
     "<item id='clip' href='media/clip.y4m' media-type='video/x-yuv4mpeg'/>"
     & "<item id='bad' href='media/bad.webm' media-type='video/webm'/>"
     & "<item id='hevc' href='media/clip.hevc' media-type='video/x-unknown'/>"
     & "<item id='snd' href='media/tone.wav' media-type='audio/wav'/>"
     & "<item id='en' href='media/en.vtt' media-type='text/vtt'/>"
     & "<item id='de' href='media/de.srt' media-type='application/x-subrip'/>");
   Chapter : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><body>"
     & "<p>Before the clip.</p>"
     & "<video id='v' src='media/clip.y4m' loop='loop' controls='' title='A clip'><p>Fallback text</p></video>"
     & "<video id='w'><source src='media/clip.hevc' type='video/x-unknown'/><source src='media/clip.y4m'/>"
     & "No video here.</video>"
     & "<video id='b' src='media/bad.webm' width='120'/>"
     & "<video id='x'><source src='media/missing.webm'/><p>Shown instead.</p></video>"
     & "<audio id='a' controls='' src='media/tone.wav'>No sound here.</audio>"
     & "<audio id='h' src='media/tone.wav'>Hidden sound.</audio>"
     & "<video id='t' src='media/clip.y4m'><track kind='subtitles' src='media/de.srt' srclang='de'/>"
     & "<track kind='chapters' src='media/en.vtt' default=''/><track src='media/en.vtt' srclang='en-GB'/>"
     & "<track kind='descriptions' src='media/de.srt' srclang='de'/><track kind='metadata' src='media/en.vtt'/></video>"
     & "<audio id='g' autoplay='' loop='' src='media/tone.wav'/>"
     & "<audio id='m' autoplay='' muted='' src='media/tone.wav'/>"
     & "</body></html>";
   Font : Textrender.Renderer;
   S : aliased Session;
begin
   Fixtures.Write (File, Fixtures.Build
     (Package_XML => OPF, Chapter_XML => Chapter,
      Extra => Fixtures.File ("media/bad.webm", "not a video at all") & Fixtures.File ("media/clip.hevc", "nor this")
      & Fixtures.File ("media/en.vtt", "WEBVTT" & ASCII.LF & ASCII.LF & "00:00.000 --> 00:05.000" & ASCII.LF & "Hello"
                       & ASCII.LF)
      & Fixtures.File ("media/de.srt",
                       "1" & ASCII.LF & "00:00:00,000 --> 00:00:05,000" & ASCII.LF & "Hallo" & ASCII.LF),
      Binary_Name => "media/clip.y4m", Binary => Clip, Second_Binary_Name => "media/tone.wav", Second_Binary => Quiet));
   Assert (Books.Rendering.Initialize (Font), "font");
   Open (S, File, Font, 400, 300);
   Assert (S.Status = OK, "the book: " & S.Status'Image);
   declare
      V : constant Natural := Books.Documents.Anchor (S.Doc, "v");
      W : constant Natural := Books.Documents.Anchor (S.Doc, "w");
      B : constant Natural := Books.Documents.Anchor (S.Doc, "b");
      X : constant Natural := Books.Documents.Anchor (S.Doc, "x");
   begin
      --  The source each plays: the first Videolib reads.
      Assert (Natural (S.Doc.Videos.Length) = 5, "four videos and a sound play:" & S.Doc.Videos.Length'Image);
      Assert (S.Doc.Videos.Contains (V) and then S.Doc.Videos (V).Path = "media/clip.y4m"
              and then S.Doc.Videos (V).Looping and then not S.Doc.Videos (V).Muted
              and then not S.Doc.Videos (V).Autoplay, "its src, looping");
      Assert (S.Doc.Videos.Contains (W) and then S.Doc.Videos (W).Path = "media/clip.y4m"
              and then not S.Doc.Videos (W).Looping, "the first of its sources that plays");
      Assert (S.Doc.Videos.Contains (B) and then S.Doc.Videos (B).Path = "media/bad.webm",
              "a WebM by its media type");
      Assert (not S.Doc.Videos.Contains (X), "none of its sources is in the book");
      declare
         A : constant Natural := Books.Documents.Anchor (S.Doc, "a");
         T : constant Natural := Books.Documents.Anchor (S.Doc, "t");
      begin
         --  A sound with controls: its bar in its place; without controls
         --  it is not shown at all, nor its fallback.
         Assert (S.Doc.Videos.Contains (A) and then S.Doc.Videos (A).Sound_Only
                 and then S.Doc.Videos (A).Path = "media/tone.wav", "a sound with controls");
         Assert (S.Doc.Pictures.Contains (A) and then S.Doc.Pictures (A).Width = 300
                 and then S.Doc.Pictures (A).Height = 40, "its bar");
         Assert (Index (S.Doc.Visible, "No sound") = 0 and then Index (S.Doc.Visible, "Hidden sound") = 0,
                 "no fallback of a sound, shown or hidden");
         Assert (not S.Doc.Videos (V).Sound_Only and then S.Doc.Videos (V).Track = "", "no track for the first");
         --  Its text track: not one of chapters, though default; the one in
         --  the book's language (en) over the German one before it.
         Assert (S.Doc.Videos.Contains (T) and then S.Doc.Videos (T).Track = "media/en.vtt"
                 and then S.Doc.Videos (T).Track_Kind = "vtt",
                 "the track in the book's language: " & To_String (S.Doc.Videos (T).Track));
         --  Its chapters (the default one) and descriptions (the only one);
         --  no metadata track.
         Assert (S.Doc.Videos (T).Chapters = "media/en.vtt" and then S.Doc.Videos (T).Chapters_Kind = "vtt"
                 and then S.Doc.Videos (T).Descriptions = "media/de.srt"
                 and then S.Doc.Videos (T).Descriptions_Kind = "srt", "its chapters and descriptions");
         Assert (S.Doc.Videos (V).Chapters = "" and then S.Doc.Videos (V).Descriptions = "", "none for the first");
         --  A sound that plays itself, with no controls: heard while the
         --  chapter is shown, not drawn; a muted one not at all.
         Assert (S.Doc.Background_Node /= 0
                 and then Books.XML.Get (S.Doc.Tree (S.Doc.Background_Node), "id") = "g", "the background sound");
         Assert (S.Doc.Background.Path = "media/tone.wav" and then S.Doc.Background.Looping
                 and then S.Doc.Background.Sound_Only and then not S.Doc.Videos.Contains (S.Doc.Background_Node),
                 "the chapter's background sound");
      end;
      --  Their content is the fallback of readers without video.
      Assert (Index (S.Doc.Visible, "Fallback") = 0 and then Index (S.Doc.Visible, "No video") = 0,
              "the fallback of a video that plays is left out");
      Assert (Index (S.Doc.Visible, "Shown instead.") /= 0, "the fallback of one that does not is shown");
      Assert (Index (S.Doc.Visible, "Before the clip.") /= 0, "the text around");
      --  In their place a still: the clip's first picture, at its size;
      --  for a file that does not decode, a dark one of its width.
      Assert (S.Doc.Pictures.Contains (V) and then S.Doc.Pictures (V).Width = Width
              and then S.Doc.Pictures (V).Height = Height,
              "the clip's still:" & (if S.Doc.Pictures.Contains (V)
                                      then S.Doc.Pictures (V).Width'Image & S.Doc.Pictures (V).Height'Image
                                      else " none"));
      if S.Doc.Pictures.Contains (V) then
         Assert (Guikit.Shared_Bytes.Element (S.Doc.Pictures (V).Pixels, 1) in 120 .. 140,
                 "its first picture's shade:" & Guikit.Shared_Bytes.Element (S.Doc.Pictures (V).Pixels, 1)'Image);
      end if;
      Assert (S.Doc.Pictures.Contains (B) and then S.Doc.Pictures (B).Width = 120
              and then S.Doc.Pictures (B).Height = 61
              and then Guikit.Shared_Bytes.Element (S.Doc.Pictures (B).Pixels, 1) = 24,
              "a dark still where it does not decode");
      --  Found under the pointer as a video, not as a picture for the
      --  viewer; the first on the page.
      Assert (First_Video (S) = V, "the first video on the page:" & First_Video (S)'Image);
      Assert (On_Pages (S, V, 1, 1) and then not On_Pages (S, V, 2, 9) and then not On_Pages (S, X + 1_000, 1, 9),
              "the page it is shown on");
      declare
         Found : Natural := 0;
         Y : Float := 0.0;
      begin
         while Y < 300.0 and then Found = 0 loop
            for Step in 0 .. 39 loop
               if Video_At (S, Float (Step) * 10.0, Y) = V then
                  Found := V;
                  Assert (Picture_At (S, Float (Step) * 10.0, Y) = 0, "no picture there for the viewer");
                  exit;
               end if;
            end loop;
            Y := Y + 2.0;
         end loop;
         Assert (Found = V, "the video under the pointer");
         Assert (Video_At (S, 399.0, 299.0) = 0, "nothing where there is none");
      end;
      --  For a screen reader: a picture whose name says it is a video.
      declare
         use type Guikit.Draw.Accessibility_Role;
         View : Books.Rendering.View;
         Batch : Guikit.Vulkan.Submission_Batch;
         Named : Boolean := False;
      begin
         Books.Rendering.Draw (S'Access, View, Font, Batch);
         for Node of View.Access_Tree loop
            if Node.Role = Guikit.Draw.Role_Image and then Index (Node.Name, "A clip") /= 0
              and then Index (Node.Name, ":") /= 0
            then
               Named := True;
            end if;
         end loop;
         Assert (Named, "the video named for a screen reader");
         --  Playing: its picture over the still, and no badge while it plays.
         View.Video_Node := V;
         View.Video_Occurrence := Natural (S.Doc.Occurrence);
         View.Video_Width := 2;
         View.Video_Height := 1;
         View.Video_Pixels := Guikit.Shared_Bytes.To_Shared (Guikit.Shared_Bytes.Byte_Vectors.To_Vector (200, 8));
         Books.Rendering.Draw (S'Access, View, Font, Batch);
         Assert (Batch.Icon_Quad_Count > 0, "drawn while playing");
      end;
      --  Its file copied out in the background, as the window has it, and
      --  played from the copy, its pictures timed without sound.
      declare
         use type Ada.Calendar.Time;
         Worker : Session;
         Player : Videolib.Players.Player;
         Status : Videolib.Status_Code;
         Frame : Videolib.Frames.Frame;
         Picture : Imagelib.Image;
         Report : Videolib.Rendering.Render_Report;
         Until_Time : constant Ada.Calendar.Time := Ada.Calendar.Clock + 10.0;
         T : constant Natural := Books.Documents.Anchor (S.Doc, "t");
      begin
         Books.Containers.Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "media"));
         Assert (Ask_Media (S, To_String (S.Doc.Videos (T).Path), To_String (S.Doc.Videos (T).Track),
                            To_String (S.Doc.Videos (T).Chapters), To_String (S.Doc.Videos (T).Descriptions)),
                 "its file asked for");
         Start_Work (S, Worker);
         Process (Worker, Font);
         Collect (S, Worker);
         Assert (S.Media_Status = OK and then S.Media_For = "media/clip.y4m"
                 and then Natural (Ada.Directories.Size (To_String (S.Media_File))) = Clip'Length
                 and then Ada.Strings.Fixed.Index (To_String (S.Track_Data), "Hello") > 0
                 and then Ada.Strings.Fixed.Index (To_String (S.Chapters_Data), "Hello") > 0
                 and then Ada.Strings.Fixed.Index (To_String (S.Descriptions_Data), "Hallo") > 0,
                 "its copy and its tracks, read");
         Player.Play_File (To_String (S.Media_File), Status, Sound => False, Name_Shown => "Books");
         Assert (Status = Videolib.Ok, "it plays: " & Status'Image);
         while Player.Serial = 0 and then Ada.Calendar.Clock < Until_Time loop
            delay 0.01;
         end loop;
         Assert (Player.Serial > 0, "a picture shown");
         Player.Current_Frame (Frame);
         Assert (not Videolib.Frames.Is_Null (Frame), "the picture to show");
         Videolib.Rendering.Render
           (Frame, Picture, Report, Status,
            (Videolib.Rendering.Default_Options with delta
               Mode => Videolib.Rendering.Fit_Within, Width => 960, Height => 540));
         Assert (Status = Videolib.Ok and then Picture.Width = Width and then Picture.Height = Height,
                 "drawn at its size, never enlarged");
         Player.Pause;
         delay 0.1;
         Assert (Player.State = Videolib.Players.Paused, "paused: " & Player.State'Image);
         Player.Resume;
         while Player.State /= Videolib.Players.Ended and then Ada.Calendar.Clock < Until_Time loop
            delay 0.01;
         end loop;
         Assert (Player.State = Videolib.Players.Ended, "played to its end: " & Player.State'Image);
         Player.Stop;
         Assert (Player.State = Videolib.Players.Idle, "stopped");
         Books.Containers.Remove_Media (To_String (S.Media_File));
         Assert (not Ada.Directories.Exists (To_String (S.Media_File)), "its copy removed");
         S.Media_File := Null_Unbounded_String;
      end;
      --  The controls over a video's foot and over all of a sound, and the
      --  box they are found in on the page.
      declare
         View : Books.Rendering.View;
         Parts : constant Books.Rendering.Control_Parts := Books.Rendering.Controls_Of (View, 10.0, 20.0, 400.0, 300.0,
                                                                                      False);
         Sound : constant Books.Rendering.Control_Parts := Books.Rendering.Controls_Of (View, 0.0, 0.0, 300.0, 40.0,
                                                                                      True);
         BX, BY, BW, BH : Float;
         Found : Boolean;
      begin
         Assert (Parts.Top = 292.0 and then Parts.Button = 28.0 and then Parts.Bar_X > 38.0
                 and then Parts.Bar_X + Parts.Bar_Width < 410.0 - 28.0 * 3.0, "a video's strip");
         Assert (Sound.Top = 0.0 and then Sound.Button = 40.0 and then Sound.Bar_Width > 100.0, "a sound's");
         Box_Of (S, V, BX, BY, BW, BH, Found);
         Assert (Found and then BW = Float (Width) and then BH = Float (Height)
                 and then Video_At (S, BX + 1.0, BY + 1.0) = V,
                 "the video's box:" & BW'Image & BH'Image);
         Box_Of (S, V, BX, BY, BW, BH, Found, 9);
         Assert (not Found, "not on another page");
      end;
      --  A CFI's temporal offset: read in milliseconds, written for a
      --  video, and a place gone to that names one plays that video from
      --  there; a bookmark made while it plays names the time.
      declare
         use Books.CFI;
      begin
         Assert (Time_Of ("epubcfi(/6/2!/4/2~23.5)") = 23_500 and then Time_Of ("epubcfi(/6/2!/4/2~3)") = 3_000
                 and then Time_Of ("epubcfi(/6/2!/4/2~0.25)") = 250
                 and then Time_Of ("epubcfi(/6/2!/4/2~23.5@10:20)") = 23_500
                 and then Time_Of ("epubcfi(/6/2!/4/2)") = -1 and then Time_Of ("epubcfi(/6/2!/4/2~)") = -1
                 and then Time_Of ("epubcfi(/6/2!/4/2[a^~1])") = -1
                 and then Time_Of ("epubcfi(/6/2!/4,/2~1,/2~5)") = 1_000
                 and then Time_Of ("epubcfi(/6/2!/4,/2,/2~5)") = -1
                 and then Time_Of ("epubcfi(/6/2!/4/2~99999999999)") = -1, "temporal offsets read");
         Assert (Ada.Strings.Fixed.Tail (Media_Point (S.Doc, V, 23_500), 5) = "~23.5"
                 and then Ada.Strings.Fixed.Tail (Media_Point (S.Doc, V, 3_000), 2) = "~3"
                 and then Ada.Strings.Fixed.Tail (Media_Point (S.Doc, V, 1), 6) = "~0.001"
                 and then Ada.Strings.Fixed.Tail (Media_Point (S.Doc, V, 61_050), 6) = "~61.05"
                 and then Resolve (S.Doc, "epubcfi(" & Media_Point (S.Doc, V, 2_500) & ")")
                   in S.Doc.Info (V).First .. S.Doc.Info (V).Limit,
                 "temporal offsets written: " & Media_Point (S.Doc, V, 23_500));
         Go_To_CFI (S, Font, Point (S.Pub, S.Doc.Occurrence, Media_Point (S.Doc, V, 2_500)));
         Assert (S.Notice = OK and then S.Media_Start_Node = V and then S.Media_Start_Ms = 2_500,
                 "the video to play from the time gone to:" & S.Media_Start_Node'Image & S.Media_Start_Ms'Image);
         Go_To_CFI (S, Font, Point (S.Pub, S.Doc.Occurrence, Local (S.Doc, 0)));
         Assert (S.Notice = OK and then S.Media_Start_Node = 0, "no time named, none to play");
         S.Playing_Node := V;
         S.Playing_Ms := 1_500;
         Annotate (S, "", Gold, Is_Bookmark => True);
         S.Playing_Node := 0;
         Assert (S.Notice = OK and then Ada.Strings.Fixed.Tail (To_String (S.Marks.Last_Element.First.Local_CFI), 4)
                   = "~1.5", "a bookmark names the time played to");
         Jump_To (S, Font, S.Marks.Last_Element.First);
         Assert (S.Media_Start_Node = V and then S.Media_Start_Ms = 1_500, "and plays from it when followed");
         Remove (S, S.Marks.Last_Index);
      end;
   end;
end Test_Video;
