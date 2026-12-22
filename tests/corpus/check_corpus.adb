with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Books.Errors;
with Books.Layout;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Textrender;

--  Run against separately packaged, unmodified W3C test publications.
procedure Check_Corpus is
   use type Books.Errors.Code;
   Font : Textrender.Renderer;
   S : Session;
   procedure Check (Condition : Boolean; Context : String) is
   begin
      if not Condition then
         raise Program_Error with Context & S.Status'Image & " " & S.Notice'Image;
      end if;
   end Check;

   procedure Load (Name : String; Count : Positive) is
   begin
      Open (S, Ada.Directories.Compose (Ada.Command_Line.Argument (1), Name, "epub"), Font, 960, 1200);
      Check (S.Status = Books.Errors.OK and then S.Pub.Spine.Last_Index = Count, Name);
   end Load;

   procedure Visit (Number : Positive; Reference : String) is
   begin
      if Number > 1 then
         Execute (S, Font, Next_Chapter);
      end if;
      Check (S.Notice = Books.Errors.OK and then Natural (S.Doc.Occurrence) = Number
             and then S.Pub.Spine (Number).Reference = Reference and then not S.Flow.Items.Is_Empty, Reference);
   end Visit;

   procedure Click_Link is
      X, Y : Float;
      Page : Positive;
   begin
      for I in 1 .. S.Flow.Rows.Last_Index loop
         declare
            R : constant Books.Layout.Line := S.Flow.Rows (I);
         begin
            for J in R.Start_Glyph .. R.End_Glyph loop
               declare
                  G : constant Books.Layout.Glyph := S.Flow.Items (J);
               begin
                  if S.Doc.Info (G.Node).Link_Node > 0 and then G.Advance > 0.0 then
                     X := R.X + G.X + G.Advance / 2.0;
                     Y := R.Y + R.Height / 2.0;
                     Page := R.Page;
                     Activate (S, Font, X, Y, Page);
                     return;
                  end if;
               end;
            end loop;
         end;
      end loop;
      raise Program_Error with "missing link";
   end Click_Link;
begin
   Check (Books.Rendering.Initialize (Font), "font");
   Load ("pkg-spine-order", 4);
   Visit (1, "d-content_001");
   Visit (2, "c-content_002");
   Visit (3, "b-content_003");
   Visit (4, "a-content_004");
   Ada.Text_IO.Put_Line ("PASS pkg-spine-order");
   Load ("pkg-spine-duplicate-item-rendering", 4);
   Visit (1, "content_001");
   for I in 2 .. 4 loop
      Visit (I, "content_002");
   end loop;
   Ada.Text_IO.Put_Line ("PASS pkg-spine-duplicate-item-rendering");
   Load ("pub-xml-non-validating_comment", 2);
   Visit (1, "content_001");
   Visit (2, "content_002");
   Ada.Text_IO.Put_Line ("PASS pub-xml-non-validating_comment");
   Load ("pkg-spine-nonlinear-activation", 2);
   Click_Link;
   Check (Natural (S.Doc.Occurrence) = 2 and then not S.Pub.Spine (2).Linear
          and then not S.Flow.Items.Is_Empty, "nonlinear link");
   Ada.Text_IO.Put_Line ("PASS pkg-spine-nonlinear-activation");
end Check_Corpus;
