with Guikit.Vulkan;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Print_Jobs;
with Books.Printing;
with Books.Reader;
with Books.Rendering;
with Fixtures;
with Books.Renderer_Probe;
with Hostkit;
with Hostkit.Host;
with Hostkit.Printing;
with Imagelib;
with Textrender;

--  Printing: the paper's pixels, lp's arguments and what lpstat says, a job
--  handed to a spooler that takes it and one that refuses it, and a book's
--  pages drawn at the paper's size.
procedure Test_Printing is
   package P renames Books.Printing;
   use type Ada.Streams.Stream_Element;
   use type Books.Print_Jobs.Outcome;
   use type Hostkit.Host.Kind;
   use type Hostkit.Printing.Paper_Orientation;
   File : constant String := "obj/printed.epub";

   function Has (Lines : Hostkit.String_Vectors.Vector; Text : String) return Boolean is
     (Lines.Contains (To_Unbounded_String (Text)));

   --  Three pages of text at least, at any size the tests draw.
   function Long_Chapter return String is
      Body_Text : Unbounded_String;
   begin
      for I in 1 .. 120 loop
         Append (Body_Text, "<p>Paragraph" & I'Image & " of a chapter long enough for several printed pages, "
                 & "with words enough on each line to fill it.</p>");
      end loop;
      return "<html xmlns=""http://www.w3.org/1999/xhtml""><head><title>One</title></head>"
        & "<body><h1 id=""one"">One</h1>" & To_String (Body_Text) & "</body></html>";
   end Long_Chapter;

   procedure Check_Lists is
      Job : P.Options;
      W, H : Positive;
      Lines : Hostkit.String_Vectors.Vector;
      Files : Hostkit.String_Vectors.Vector;
   begin
      P.Page_Pixels (Job, W, H);
      Assert (W = 1_654 and then H = 2_339, "the printer's paper laid out as A4 at 200 dpi");
      Job.Paper := Hostkit.Printing.Letter;
      Job.Orientation := Hostkit.Printing.Landscape;
      P.Page_Pixels (Job, W, H);
      Assert (W = 2_200 and then H = 1_700, "Letter turned");
      Job.Paper := Hostkit.Printing.A3;
      P.Page_Pixels (Job, W, H);
      Assert (W * H * 4 <= 33_554_432, "A3 within one frame's read-back");
      Assert (Natural (P.Destinations ("office" & ASCII.LF & "  home " & ASCII.LF & ASCII.LF & "office").Length) = 2,
              "destinations read");
      Assert (P.Default_Of ("system default destination: home" & ASCII.LF) = "home"
              and then P.Default_Of ("no system default destination" & ASCII.LF) = "", "default read");
      Job := (Printer => To_Unbounded_String ("office"), Copies => 2, Two_Sided => True,
              Paper => Hostkit.Printing.A4, Orientation => Hostkit.Printing.Landscape, others => <>);
      Files.Append (To_Unbounded_String ("-x.png"));
      Lines := P.Arguments (Job, "Book", Files);
      Assert (Has (Lines, "-d") and then Has (Lines, "office") and then Has (Lines, "2")
              and then Has (Lines, "sides=two-sided-long-edge") and then Has (Lines, "media=A4")
              and then Has (Lines, "orientation-requested=4") and then Has (Lines, "fit-to-page")
              and then Has (Lines, "Book") and then Has (Lines, "./-x.png"), "lp arguments");
      Job := (others => <>);
      Lines := P.Arguments (Job, "", Hostkit.String_Vectors.Empty_Vector);
      Assert (not Has (Lines, "-d") and then Has (Lines, "sides=one-sided")
              and then not Has (Lines, "-t"), "the default printer, one side, no title");
      Assert (P.Settings_Of (Job).Orientation = Hostkit.Printing.Portrait, "portrait for the printer's own");
   end Check_Lists;

   --  A job of one small page, handed to Spooler: True and False stand in
   --  for an lp that takes it and one that refuses it.
   procedure Check_Spool (Spooler : String; Taken : Boolean) is
      Item : P.Spool;
      Picture : constant Imagelib.Image := Imagelib.Blank (4, 4);
      Job : P.Options;
   begin
      P.Spooler := To_Unbounded_String (Spooler);
      Assert (P.Start (Item, Job, "Book", Hostkit.Host.Linux), "a job started");
      Assert (P.Put (Item, Picture) and then P.Pages (Item) = 1, "a page taken");
      Assert (P.Finish (Item) = Taken, "handed over: " & Spooler);
      Assert (not P.Finish (Item), "a job hands over once");
   end Check_Spool;

   --  The pages of the fixture book, drawn at the paper's size.
   procedure Check_Pages is
      Font : Textrender.Renderer;
      S : aliased Books.Reader.Session;
      Look : Books.Rendering.View;
      Work : Books.Print_Jobs.Job;
      Result : Books.Print_Jobs.Outcome;
      Picture : Imagelib.Image;
      Choice : P.Options;
      W, H : Positive;
      Count : Natural := 0;
      Ink, Paper : Boolean := False;
   begin
      --  Where starting a renderer without a window kills the process, as
      --  on macOS CI's Intel runners, the pages are not drawn.
      --  The probe: a child that aborts or hangs is unsafe, one that cannot
      --  be started says nothing, and the suite's own child agrees with Safe.
      declare
         Self : constant String := Ada.Command_Line.Command_Name;
      begin
         Assert (not Books.Renderer_Probe.Answers (Self, "--probe-abort"), "an aborted child is unsafe");
         Assert (not Books.Renderer_Probe.Answers (Self, "--probe-hang", Most_Seconds => 1), "a hung child is unsafe");
         Assert (Books.Renderer_Probe.Answers ("obj/no-such-program", "x"), "no child: as before the probe");
         Assert (Books.Renderer_Probe.Answers (Self, Books.Renderer_Probe.Probe_Argument) = Books.Renderer_Probe.Safe,
                 "the child's answer kept");
         Assert ((if Books.Renderer_Probe.Safe then Books.Renderer_Probe.Window_Safe),
                 "a window where the renderer is safe");
      end;
      Assert (Books.Rendering.Initialize (Font), "font");
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Long_Chapter));
      Books.Reader.Open (S, File, Font, 400, 320);
      Assert (S.Status = OK, "the book opens");
      --  Painted on the CPU, the pages come as the GPU draws them: white
      --  paper, dark text, the same pixels near enough.
      declare
         Choice : constant P.Options := (Pages => P.This_Page, others => <>);
         CPU, GPU : Imagelib.Image;
         Far, Off : Natural := 0;
         Total : Long_Long_Integer := 0;
      begin
         Books.Print_Jobs.Open (Work, S, Look, Choice, Result, Books.Print_Jobs.CPU_Only);
         Assert (Result = Books.Print_Jobs.Ready and then Books.Print_Jobs.On_CPU (Work)
                 and then Books.Print_Jobs.Next (Work, CPU) and then Books.Print_Jobs.Complete (Work),
                 "a page painted on the CPU");
         P.Page_Pixels (Choice, W, H);
         Assert (CPU.Width = W and then CPU.Height = H and then Natural (CPU.Pixels.Length) = W * H * 4,
                 "the paper's size, on the CPU");
         Paper := CPU.Pixels (0) = 255 and then CPU.Pixels (1) = 255 and then CPU.Pixels (2) = 255;
         for I in 0 .. W * H - 1 loop
            if CPU.Pixels (4 * I) < 96 and then CPU.Pixels (4 * I + 1) < 96 and then CPU.Pixels (4 * I + 2) < 96 then
               Off := Off + 1;
            end if;
         end loop;
         Assert (Paper and then Off > 2_000, "white paper, dark text, on the CPU" & Off'Image);
         Books.Print_Jobs.Close (Work);
         if Books.Renderer_Probe.Safe then
            Books.Print_Jobs.Open (Work, S, Look, Choice, Result, Books.Print_Jobs.GPU_Only);
            if Result = Books.Print_Jobs.Ready and then Books.Print_Jobs.Next (Work, GPU) then
               Assert (not Books.Print_Jobs.On_CPU (Work) and then GPU.Width = W and then GPU.Height = H,
                       "the GPU's page");
               Off := 0;
               for I in 0 .. Natural (GPU.Pixels.Length) - 1 loop
                  declare
                     D : constant Natural :=
                       abs (Integer (CPU.Pixels.Element (I))
                            - Integer (GPU.Pixels.Element (I)));
                  begin
                     Total := Total + Long_Long_Integer (D);
                     if D > 48 then
                        Far := Far + 1;
                     end if;
                     if D > 0 then
                        Off := Off + 1;
                     end if;
                  end;
               end loop;
               Ada.Text_IO.Put_Line ("CPU against GPU:" & Off'Image & " bytes differ," & Far'Image & " by more than 48,"
                                     & " mean" & Long_Long_Integer'Image (Total * 1000 / Long_Long_Integer (W * H * 4))
                                     & "/1000");
               --  They differ only where a glyph's edge falls on a texel's:
               --  under half a percent of the bytes, under half a level on
               --  average.
               Assert (Far * 200 <= W * H * 4 and then Total * 2 <= Long_Long_Integer (W * H * 4),
                       "the CPU paints the GPU's page");
            end if;
            Books.Print_Jobs.Close (Work);
         end if;
      end;
      if not Books.Renderer_Probe.Safe then
         Ada.Text_IO.Put_Line ("Pages painted on the CPU: starting a renderer without a window ends the process here");
         Books.Print_Jobs.Open (Work, S, Look, Choice, Result);
         Assert (Result = Books.Print_Jobs.Ready and then Books.Print_Jobs.On_CPU (Work),
                 "on the CPU where a renderer would end the process");
         Books.Print_Jobs.Close (Work);
         return;
      end if;
      Choice.Pages := P.Whole_Book;
      Books.Print_Jobs.Open (Work, S, Look, Choice, Result, Books.Print_Jobs.GPU_Only);
      if Result = Books.Print_Jobs.No_Renderer then
         --  No Vulkan renderer without a window here.
         --  Why, for a host where it is a surprise: the renderer's own
         --  answer, small and at the page's size.
         declare
            Small, Page : Guikit.Vulkan.Vulkan_Renderer;
            Small_Status : constant Guikit.Vulkan.Vulkan_Status := Guikit.Vulkan.Initialize_Headless (Small, 16, 16);
            Page_Status : Guikit.Vulkan.Vulkan_Status;
         begin
            Guikit.Vulkan.Shutdown (Small);
            P.Page_Pixels (Choice, W, H);
            Page_Status := Guikit.Vulkan.Initialize_Headless (Page, W, H);
            Guikit.Vulkan.Shutdown (Page);
            Ada.Text_IO.Put_Line ("SKIP printed pages: no renderer without a window ("
                                  & Small_Status'Image & ", at" & W'Image & " by" & H'Image & " "
                                  & Page_Status'Image & ")");
         end;
         return;
      end if;
      Assert (Result = Books.Print_Jobs.Ready, "the book laid out at the paper's size");
      P.Page_Pixels (Choice, W, H);
      while Books.Print_Jobs.More (Work) loop
         Assert (Books.Print_Jobs.Next (Work, Picture), "a page drawn");
         Assert (Picture.Width = W and then Picture.Height = H
                 and then Natural (Picture.Pixels.Length) = W * H * 4, "the paper's size");
         Count := Count + 1;
         exit when Count > 50;
      end loop;
      Assert (Books.Print_Jobs.Complete (Work) and then Count = Books.Print_Jobs.Drawn (Work), "every page");
      Assert (Count >= 2, "the chapter on several pages");
      --  The first page of the book: white paper in its corner, dark text on it.
      Books.Print_Jobs.Open (Work, S, Look, (Pages => P.This_Page, others => <>), Result);
      Assert (Result = Books.Print_Jobs.Ready and then Books.Print_Jobs.Next (Work, Picture), "this page");
      Assert (not Books.Print_Jobs.More (Work) and then Books.Print_Jobs.Complete (Work), "one page only");
      Paper := Picture.Pixels (0) = 255 and then Picture.Pixels (1) = 255 and then Picture.Pixels (2) = 255;
      for I in 0 .. Natural (Picture.Pixels.Length) / 4 - 1 loop
         if Picture.Pixels (4 * I) < 96 and then Picture.Pixels (4 * I + 1) < 96
           and then Picture.Pixels (4 * I + 2) < 96
         then
            Ink := True;
            exit;
         end if;
      end loop;
      Assert (Paper and then Ink, "white paper, dark text");
      Books.Print_Jobs.Close (Work);
      Ada.Text_IO.Put_Line ("Printed" & Count'Image & " pages of" & W'Image & " by" & H'Image & " pixels");
   end Check_Pages;
begin
   Check_Lists;
   if Hostkit.Host.Current /= Hostkit.Host.Windows then
      Check_Spool ("true", True);
      Check_Spool ("false", False);
      P.Spooler := To_Unbounded_String ("lp");
   end if;
   Check_Pages;
   if Ada.Directories.Exists (File) then
      Ada.Directories.Delete_File (File);
   end if;
end Test_Printing;
