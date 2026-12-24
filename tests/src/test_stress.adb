with Ada.Calendar;
with Ada.Numerics.Discrete_Random;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Budgets;
with Books.Limits;
with Books.Errors; use Books.Errors;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Books.Types; use Books.Types;
with Guikit.Utf8;
with Textrender;
with Fixtures;

--  Layout and loader under load. A chapter of some 330 KiB and 17,000 nodes mixing Latin,
--  Arabic, Hebrew, Devanagari, CJK and Korean text with floats, columns,
--  tables, lists and positioned boxes is laid out at three widths, each in
--  bounded time and with every byte of it on a page. Then 600 chapter moves
--  among 24 occurrences are staged while a loader task, with its own
--  renderer as the desktop's has, lays out the chapters they ask for; some
--  are overtaken before they land. The session must end on the last move
--  asked for, with no lease left once it is closed.
procedure Test_Stress is
   use type Books.Limits.Size;
   use type Ada.Calendar.Time;
   File : constant String := "obj/stress.epub";
   Font : Textrender.Renderer;

   function Repeat (Text : String; Times : Natural) return String is (Ada.Strings.Fixed."*" (Times, Text));
   function U (C : Natural) return String renames Guikit.Utf8.Encode;

   Mixed : constant String :=
     "<p>Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt.</p>"
     & "<p dir=""rtl"">" & U (16#627#) & U (16#644#) & U (16#633#) & U (16#644#) & U (16#627#) & U (16#645#)
     & " " & U (16#5E9#) & U (16#5DC#) & U (16#5D5#) & U (16#5DD#) & " text</p>"
     & "<p>" & U (16#915#) & U (16#93F#) & U (16#924#) & U (16#93E#) & U (16#92C#) & " " & U (16#4E2D#)
     & U (16#6587#) & U (16#3042#) & " " & U (16#D55C#) & U (16#AE00#) & "</p>"
     & "<div style=""float: left; width: 30%"">A float beside the text that wraps around it.</div>"
     & "<p>" & Repeat ("Text that wraps around a float and goes on. ", 6) & "</p>"
     & "<div style=""clear: both; columns: 3"">" & Repeat ("<p>A column paragraph of a few words.</p>", 4)
     & "</div><table><tr><td>one</td><td>two words</td></tr><tr><td>three</td><td>four</td></tr></table>"
     & "<ol><li>first</li><li>second<ul><li>nested</li></ul></li></ol>"
     & "<div style=""position: relative; height: 2em""><span style=""position: absolute; right: 0"">x</span>"
     & "</div>";
   Big : constant String :=
     "<html xmlns=""http://www.w3.org/1999/xhtml""><head><title>Big</title></head><body>"
     & Repeat (Mixed, 250) & "</body></html>";

   Spine_OPF : constant String :=
     Fixtures.OPF (Fixtures.OPF'First .. Ada.Strings.Fixed.Index (Fixtures.OPF, "<spine>") + 6)
     & Repeat ("<itemref idref=""c""/>", 24) & "</spine></package>";
begin
   Assert (Books.Rendering.Initialize (Font), "renderer");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML => Big));
   for Index in 1 .. 3 loop
      declare
         Width : constant Positive := (case Index is when 1 => 240, when 2 => 640, when others => 1600);
         S : Session;
         Start : constant Ada.Calendar.Time := Ada.Calendar.Clock;
         Took : Duration;
      begin
         Open (S, File, Font, Width, 600);
         Took := Ada.Calendar.Clock - Start;
         Ada.Text_IO.Put_Line ("  stress layout at" & Width'Image & " px:" & S.Flow.Pages'Image & " pages in"
                               & Took'Image & " s");
         Assert (S.Status = OK and then S.Flow.Pages > 1, "big chapter laid out at" & Width'Image & S.Status'Image);
         Assert (Took < 20.0, "big chapter at" & Width'Image & " took" & Took'Image & " s");
         Assert (not S.Flow.Rows.Is_Empty and then S.Flow.Rows.Last_Element.Page = S.Flow.Pages,
                 "every row on a page at" & Width'Image);
      end;
   end loop;

   Fixtures.Write (File, Fixtures.Build (Package_XML => Spine_OPF,
                                         Chapter_XML => "<html xmlns=""http://www.w3.org/1999/xhtml""><head>"
                                           & "<title>c</title></head><body>" & Repeat (Mixed, 3) & "</body></html>"));
   declare
      subtype Target is Positive range 1 .. 24;
      package Pick is new Ada.Numerics.Discrete_Random (Target);
      Dice : Pick.Generator;
      S : Session;
      Last_Asked : Positive := 1;
      Landed, Overtaken : Natural := 0;

      type Session_Access is access all Session;
      task Loader is
         entry Start (Candidate : Session_Access);
         entry Done;
      end Loader;
      task body Loader is
         Own : Textrender.Renderer;
         Work : Session_Access;
      begin
         if not Books.Rendering.Initialize (Own) then
            raise Program_Error with "loader renderer";
         end if;
         loop
            select
               accept Start (Candidate : Session_Access) do
                  Work := Candidate;
               end Start;
               Process (Work.all, Own);
               accept Done;
            or
               terminate;
            end select;
         end loop;
      end Loader;
   begin
      Pick.Reset (Dice, 1_853);
      Open (S, File, Font, 400, 300);
      Assert (S.Status = OK, "spine of 24 opened");
      for Step in 1 .. 600 loop
         declare
            Next : constant Positive := Pick.Random (Dice);
            Candidate : aliased Session;
         begin
            Follow (S, Font, (Occurrence => Occurrence_ID (Next), Accessible => True, others => <>), Defer => True);
            Last_Asked := Next;
            if S.Queued then
               S.Queued := False;
               Start_Work (S, Candidate);
               Loader.Start (Candidate'Unchecked_Access);
               --  One move in three is overtaken by another before it lands.
               if Step mod 3 = 0 then
                  declare
                     Later : constant Positive := Pick.Random (Dice);
                  begin
                     Follow (S, Font, (Occurrence => Occurrence_ID (Later), Accessible => True, others => <>),
                             Defer => True);
                     Last_Asked := Later;
                     --  As the desktop does: a move staged while another is on
                     --  its way stops that one, whose result is then dropped.
                     if S.Queued then
                        Candidate.Stop.Cancel;
                     end if;
                  end;
               end if;
               Loader.Done;
               Collect (S, Candidate);
               if S.Doc.Occurrence = Occurrence_ID (Last_Asked) then
                  Landed := Landed + 1;
               else
                  Overtaken := Overtaken + 1;
               end if;
            end if;
            exit when S.Status /= OK;
         end;
      end loop;
      --  Land whatever move is still staged.
      if S.Queued or else S.Pending /= Idle then
         declare
            Candidate : aliased Session;
         begin
            S.Queued := False;
            Start_Work (S, Candidate);
            Loader.Start (Candidate'Unchecked_Access);
            Loader.Done;
            Collect (S, Candidate);
         end;
      end if;
      Ada.Text_IO.Put_Line ("  stress loader: " & Landed'Image & " moves landed," & Overtaken'Image & " overtaken");
      Assert (S.Status = OK and then S.Notice = OK and then S.Pending = Idle, "loader settled" & S.Notice'Image);
      Assert (S.Doc.Occurrence = Occurrence_ID (Last_Asked), "ends on the last move asked for:" & S.Doc.Occurrence'Image
              & Last_Asked'Image);
      Assert (Landed > 100 and then Overtaken > 50, "moves landed and overtaken");
   end;
   for Pool in Books.Budgets.Pool loop
      Assert (Books.Budgets.Used (Pool) = 0, Pool'Image & " lease kept after the sessions closed");
   end loop;
end Test_Stress;
