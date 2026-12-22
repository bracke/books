with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Books.Budgets;
with Books.Containers; use Books.Containers;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Limits;
with Books.Reader;
with Books.Rendering;
with Books.Types;
with Fixtures;
with Hostkit.Fs;
with Textrender;

procedure Stress_Reader is
   use type Books.Types.Publication_ID, Books.Limits.Size;
   package FS renames Hostkit.Fs;
   package D renames Ada.Directories;
   Runs : constant Positive := Positive'Value (Ada.Command_Line.Argument (1));
   Dir : constant String := FS.Create_Temporary_Directory ("books-stress");
   Font : Textrender.Renderer;

   function Count (Path : String) return Natural is
      Total : Natural := 0;
      procedure Visit (Item : D.Directory_Entry_Type) is
         pragma Unreferenced (Item);
      begin
         Total := Total + 1;
      end Visit;
   begin
      D.Search (Path, "", [others => True], Visit'Access);
      return Total;
   end Count;

   procedure Exercise (Path : String) is
      Original : constant String := Fixtures.Build;
      Alternate : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><body><p>office</p></body></html>";
      Changed : constant String := Fixtures.Build (Chapter_XML => Alternate);
      Book : Source;
      Stop : Books.Jobs.Cancellation;
      Status : Code;
      Initial, Other : Books.Types.Publication_ID;
      Invalidated, Verified : Natural := 0;
      Writer_OK : Boolean := False;
   begin
      Fixtures.Write (Path, Changed);
      Open (Book, Path, Stop, Status);
      Other := Fingerprint (Book);
      Fixtures.Write (Path, Original);
      Open (Book, Path, Stop, Status);
      Initial := Fingerprint (Book);
      declare
         task Writer;
         task body Writer is
         begin
            for I in 1 .. Runs * 4 loop
               Fixtures.Write (Path & ".new", (if I mod 2 = 0 then Original else Changed));
               if not FS.Replace_File (Path & ".new", Path) then
                  raise Program_Error;
               end if;
               delay 0.0001;
            end loop;
            Writer_OK := True;
         end Writer;
      begin
         for I in 1 .. Runs loop
            Open (Book, Path, Stop, Status);
            if Status = OK then
               declare
                  ID : constant Books.Types.Publication_ID := Fingerprint (Book);
                  Item : constant Resource := Read (Book, "one.xhtml", Stop);
               begin
                  Status := Item.Status;
                  if Status = OK then
                     if not ((ID = Initial and then Item.Data = Fixtures.Chapter)
                             or else (ID = Other and then Item.Data = Alternate))
                     then
                        raise Program_Error with "mixed source generations";
                     end if;
                     Verified := Verified + 1;
                  end if;
               end;
            end if;
            if Status = Source_Changed and then not Ready (Book) then
               Invalidated := Invalidated + 1;
            elsif Status /= OK then
               raise Program_Error with Status'Image;
            end if;
         end loop;
      end;
      if not Writer_OK or else Verified + Invalidated /= Runs then
         raise Program_Error with "replacement race";
      end if;
      Ada.Text_IO.Put_Line ("verified" & Verified'Image & " invalidated" & Invalidated'Image);
      for I in 1 .. Runs loop
         declare
            S : Books.Reader.Session;
         begin
            Books.Reader.Open (S, Path, Font, 80 + I mod 640, 120);
            Books.Reader.Resize (S, Font, 300, 240);
            if S.Status /= OK or else S.Notice /= OK or else S.Flow.Items.Is_Empty then
               raise Program_Error with "reopen" & I'Image;
            end if;
         end;
         for Pool in Books.Budgets.Pool loop
            if Books.Budgets.Used (Pool) /= 0 then
               raise Program_Error with Pool'Image & " lease retained";
            end if;
         end loop;
      end loop;
   end Exercise;
begin
   if Dir = "" or else not Books.Rendering.Initialize (Font) then
      raise Program_Error with "setup";
   end if;
   declare
      Handles : constant Natural := Count ("/proc/self/fd");
      Threads : constant Natural := Count ("/proc/self/task");
   begin
      Exercise (D.Compose (Dir, "sample.epub"));
      if Count ("/proc/self/fd") /= Handles or else Count ("/proc/self/task") /= Threads then
         raise Program_Error with "descriptor or task leak";
      end if;
      Ada.Text_IO.Put_Line ("cycles" & Runs'Image & " handles" & Handles'Image & " threads" & Threads'Image);
   end;
   D.Delete_Tree (Dir);
exception
   when others =>
      if Dir /= "" and then D.Exists (Dir) then
         D.Delete_Tree (Dir);
      end if;
      raise;
end Stress_Reader;
