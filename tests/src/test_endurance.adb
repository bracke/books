with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Files;
with Books.Budgets;
with Books.Limits;
with Books.Reader;
with Fixtures;
with Textrender;

procedure Test_Endurance (Font : in out Textrender.Renderer) is
   package D renames Ada.Directories;
   File : constant String := "obj/endurance.epub";
   function Count (Path : String) return Natural is
      Result : Natural := 0;
      procedure Visit (Item : D.Directory_Entry_Type) is
         pragma Unreferenced (Item);
      begin
         Result := Result + 1;
      end Visit;
   begin
      D.Search (Path, "", [others => True], Visit'Access);
      return Result;
   end Count;
   --  Only Linux lists a process's descriptors and tasks as files, so the
   --  counts are compared there; the sessions run on every host.
   Listed : constant Boolean := D.Exists ("/proc/self/fd") and then D.Exists ("/proc/self/task");
   Handles : constant Natural := (if Listed then Count ("/proc/self/fd") else 0);
   Tasks : constant Natural := (if Listed then Count ("/proc/self/task") else 0);
   use type Books.Limits.Size;
   Before : constant Books.Limits.Size := Books.Budgets.Used (Books.Budgets.Layouts);
   Data : Unbounded_String;
   procedure Check_Ranges (S : Books.Reader.Session) is
      Offset : Natural := 0;
      Page : Positive := 1;
   begin
      for Row of S.Flow.Rows loop
         Assert (Row.First = Offset and then Row.Limit > Offset, "logical coverage");
         Assert (Row.Page in Page .. Page + 1, "monotone pagination");
         Page := Row.Page;
         Offset := Row.Limit;
      end loop;
      Assert (Offset = Length (S.Doc.Visible) and then Page = S.Flow.Pages, "complete pagination");
   end Check_Ranges;
begin
   Fixtures.Write (File, Fixtures.Build);
   for I in 1 .. 64 loop
      declare
         S : Books.Reader.Session;
      begin
         Books.Reader.Open (S, File, Font, 84 + I, 72);
         Assert (S.Status = OK, "reopen" & I'Image);
         Check_Ranges (S);
      end;
   end loop;
   Assert (Books.Files.Read (File) = Fixtures.Build, "opening preserves exact bytes");
   Append (Data, "<html xmlns='http://www.w3.org/1999/xhtml'><body>");
   for I in 1 .. 512 loop
      Append (Data, "<p>aaa aaa aaa aaa</p>");
   end loop;
   Append (Data, "</body></html>");
   Fixtures.Write (File, Fixtures.Build (Chapter_XML => To_String (Data)));
   declare
      S : Books.Reader.Session;
   begin
      Books.Reader.Open (S, File, Font, 46, 90);
      Assert (S.Status = OK and then S.Flow.Pages >= 512, "long chapter");
      Assert (Books.Budgets.Used (Books.Budgets.Layouts) > Before, "layout capacity charged");
      Check_Ranges (S);
      Books.Reader.Resize (S, Font, 640, 800);
      Assert (S.Notice = OK and then S.Flow.Pages < 512, "long chapter reflow");
      Check_Ranges (S);
   end;
   D.Delete_File (File);
   Assert (Books.Budgets.Used (Books.Budgets.Layouts) = Before, "no retained layout leak");
   if Listed then
      Assert (Count ("/proc/self/fd") = Handles, "descriptor count after repeated sessions");
      Assert (Count ("/proc/self/task") = Tasks, "task count after repeated sessions");
   end if;
end Test_Endurance;
