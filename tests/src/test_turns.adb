with Ada.Calendar;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Localization;
with Books.Reader; use Books.Reader;
with Books.Rendering; use Books.Rendering;
with Books.Settings;
with Guikit.Draw;
with Guikit.Vulkan;
with Textrender;
with Fixtures;

--  Page turns sliding: which turns slide, where the pages are drawn, and
--  what a screen reader finds meanwhile.
procedure Test_Turns is
   use type Guikit.Draw.Accessibility_Role;
   File : constant String := "obj/turns.epub";
   Font : Textrender.Renderer;
   S : aliased Session;
   V : View;
   Frame : Guikit.Vulkan.Submission_Batch;
   Body_Text : Unbounded_String := To_Unbounded_String ("<html xmlns='http://www.w3.org/1999/xhtml'><body>");
   type Shot is record
      Texts : Unbounded_String;  --  The text nodes' names, one a line.
      X : Integer := -1;  --  Where the first text node is.
   end record;
   function Take return Shot is
      Result : Shot;
   begin
      Draw (S'Access, V, Font, Frame);
      for N of V.Access_Tree loop
         if N.Role = Guikit.Draw.Role_Static_Text and then Ada.Strings.Fixed.Index (To_String (N.Name), "Line") > 0
         then
            if Result.X < 0 then
               Result.X := N.X;
            end if;
            Append (Result.Texts, N.Name & ASCII.LF);
         end if;
      end loop;
      Assert (Natural (V.Access_Details.Length) = Natural (V.Access_Tree.Length)
              and then Natural (V.Access_Spans.Length) = Natural (V.Access_Tree.Length), "details for each node");
      return Result;
   end Take;
   procedure Slide (From : Natural; Forward : Boolean; Progress : Float) is
   begin
      V.Turn_From := From;
      V.Turn_Forward := Forward;
      V.Turn_Progress := Progress;
   end Slide;
   procedure Still is
   begin
      Slide (0, True, 1.0);
   end Still;
   Shift : constant Integer := Integer (1000.0 * (1.0 - Eased (0.5)));
begin
   --  How far a turn has come.
   Assert (Eased (0.0) = 0.0 and then Eased (1.0) = 1.0 and then Eased (0.5) = 0.875 and then Eased (2.0) = 1.0
           and then Eased (-1.0) = 0.0, "easing");
   --  Which turns slide.
   Assert (Books.Settings.Slides (Books.Settings.System_Turn, False)
           and then not Books.Settings.Slides (Books.Settings.System_Turn, True)
           and then Books.Settings.Slides (Books.Settings.Slide_Turn, True)
           and then not Books.Settings.Slides (Books.Settings.Instant_Turn, False), "the setting");
   for K in 1 .. 60 loop
      Append (Body_Text, "<p>Line" & K'Image & " of the chapter.</p>");
   end loop;
   Append (Body_Text, "</body></html>");
   Assert (Initialize (Font), "font");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML => To_String (Body_Text)));
   Open (S, File, Font, 400, 300);
   Assert (S.Status = OK and then S.Flow.Pages > 3, "pages" & S.Flow.Pages'Image);
   V.Width := 1000;
   V.Height := 380;
   V.Display := Single;
   Books.Localization.Select_Language (Books.Localization.English);
   Assert (Typeset_Value (V, S, Turn_Row) = "As the system", "the panel row");
   V.Preferences.Turns := Books.Settings.Instant_Turn;
   Assert (Typeset_Value (V, S, Turn_Row) = "At once", "the panel row at once");
   V.Preferences.Turns := Books.Settings.System_Turn;
   declare
      First : constant Shot := Take;
      Second, Covered, Uncovered, Mirrored : Shot;
   begin
      Execute (S, Font, Next);
      Second := Take;
      Assert (First.X >= 0 and then Second.X = First.X and then Second.Texts /= First.Texts, "two pages");
      --  Forward: the new page slides in over the old one.
      Slide (1, True, 0.5);
      Assert (Sliding (V, S), "sliding");
      Covered := Take;
      Assert (Covered.Texts = Second.Texts, "the screen reader finds the new page alone");
      Assert (Covered.X = Second.X + Shift, "the new page on its way in" & Covered.X'Image & Second.X'Image);
      Slide (1, True, 0.0);
      Assert (Take.X = Second.X + 1000, "at the start, beyond the window's edge");
      --  Back: the old page slides away from over the new one.
      Execute (S, Font, Previous);
      Slide (2, False, 0.5);
      Uncovered := Take;
      Assert (Uncovered.Texts = First.Texts and then Uncovered.X = First.X, "the new page stays in place");
      --  A book read right to left turns the other way.
      Execute (S, Font, Next);
      S.Pub.RTL := True;
      Slide (1, True, 0.5);
      Mirrored := Take;
      Assert (Mirrored.Texts = Second.Texts and then Mirrored.X = Second.X, "right to left: the old page slides");
      S.Pub.RTL := False;
      --  With the sidebar open, the slide spans the page area beside it.
      V.Panel := True;
      Still;
      declare
         Beside : constant Shot := Take;
      begin
         Slide (1, True, 0.5);
         Assert (Take.X = Beside.X + Integer (Float (1000 - Sidebar (V)) * (1.0 - Eased (0.5))),
                 "beside the sidebar");
      end;
      V.Panel := False;
      --  Two pages side by side slide together.
      V.Display := Spread;
      V.Width := 1400;
      Still;
      Execute (S, Font, Books.Reader.First);
      Execute (S, Font, Next);
      Execute (S, Font, Next);
      declare
         Pair : constant Shot := Take;
      begin
         Assert (Two (V) and then S.Page = 3, "a spread" & S.Page'Image);
         Slide (1, True, 0.5);
         Assert (Take.Texts = Pair.Texts, "the spread slides in whole, and alone");
      end;
      V.Display := Single;
      V.Width := 1000;
      Still;
   end;
   --  Following the turns as they come.
   declare
      use type Ada.Calendar.Time;
      Start : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      W : Turn_Watch := (Start => Start, others => <>);
      Other : aliased Session;
   begin
      Execute (S, Font, First);
      Follow_Turn (W, V, S'Access, True, Start);
      Assert (V.Turn_From = 0 and then V.Turn_Progress = 1.0, "the first page drawn is no turn");
      Execute (S, Font, Next);
      Follow_Turn (W, V, S'Access, True, Start + 1.0);
      Assert (V.Turn_From = 1 and then V.Turn_Forward and then V.Turn_Progress = 0.0, "a turn begins");
      Follow_Turn (W, V, S'Access, True, Start + 1.1);
      Assert (V.Turn_From = 1 and then abs (V.Turn_Progress - 0.4) < 0.001, "and goes on");
      Follow_Turn (W, V, S'Access, True, Start + 0.5);
      Assert (V.Turn_Progress = 0.0, "a clock set back holds it at the start");
      Follow_Turn (W, V, S'Access, True, Start + 1.0 + Turn_Time);
      Assert (V.Turn_From = 0 and then V.Turn_Progress = 1.0, "and it ends");
      Execute (S, Font, Previous);
      Follow_Turn (W, V, S'Access, True, Start + 2.0);
      Assert (V.Turn_From = 2 and then not V.Turn_Forward, "back");
      Execute (S, Font, Next);
      Follow_Turn (W, V, S'Access, False, Start + 2.1);
      Assert (V.Turn_From = 2 and then not V.Turn_Forward, "a turn set to be at once starts none");
      Follow_Turn (W, V, S'Access, False, Start + 3.0);
      Assert (V.Turn_From = 0, "and the one under way ends");
      Execute (S, Font, Next);
      Follow_Turn (W, V, S'Access, True, Start + 4.0);
      Assert (V.Turn_From /= 0, "a turn under way");
      Follow_Turn (W, V, null, True, Start + 4.0);
      Assert (V.Turn_From = 0 and then V.Turn_Progress = 1.0, "no book");
      Follow_Turn (W, V, S'Access, True, Start + 4.0);
      Assert (V.Turn_From = 0, "a book after none");
      Open (Other, File, Font, 400, 300);
      Execute (Other, Font, Next);
      Follow_Turn (W, V, Other'Access, True, Start + 5.0);
      Assert (V.Turn_From = 0, "another tab is no turn");
      Open (Other, File, Font, 400, 150);
      Assert (Other.Flow.Pages /= W.Pages, "laid out again" & Other.Flow.Pages'Image);
      Follow_Turn (W, V, Other'Access, True, Start + 5.0);
      Assert (V.Turn_From = 0 and then W.Pages = Other.Flow.Pages, "laid out again is no turn");
      Execute (Other, Font, Next);
      Follow_Turn (W, V, Other'Access, True, Start + 6.0);
      Assert (V.Turn_From = 1, "but the next one is");
      Follow_Turn (W, V, null, True, Start + 6.0);
   end;
   --  What does not slide.
   Slide (1, True, 1.0);
   Assert (not Sliding (V, S), "done");
   Slide (S.Page, True, 0.5);
   Assert (not Sliding (V, S), "no turn");
   Slide (0, True, 0.5);
   Assert (not Sliding (V, S), "from no page");
   Slide (S.Flow.Pages + 1, True, 0.5);
   Assert (not Sliding (V, S), "from a page the chapter no longer has");
   Slide (1, True, 0.5);
   V.Display := Continuous;
   Assert (not Sliding (V, S), "scrolling");
   V.Display := Single;
   Assert (Sliding (V, S), "but paged");
   Still;
end Test_Turns;
