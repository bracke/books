with Books.Desktop;
with Books.Heap;
pragma Unreferenced (Books.Heap);
with Books.Memory;
with Books_Config;
with Hostkit.Host;
with Ada.Characters.Handling;
with Ada.Command_Line; use Ada.Command_Line;
with Books.Catalogs;
with Ada.Text_IO;
with Books.Containers;
with Books.Errors; use Books.Errors;
with Books.Jobs;
with Books.Publications;
with Books.Renderer_Probe;
with Books.Localization; use Books.Localization;

procedure Books_Main is

   procedure Inspect (Path : String) is
      Book : Books.Containers.Source;
      Stop : Books.Jobs.Cancellation;
      Status : Code;
      Publication : Books.Publications.Publication;
   begin
      Books.Containers.Open (Book, Path, Stop, Status);
      if Status = OK then
         Books.Publications.Load (Book, Stop, Publication, Status);
      end if;
      Ada.Text_IO.Put_Line (Text (Key (Status)));
      if Status /= OK then
         Set_Exit_Status (Failure);
      end if;
   end Inspect;
   Capped : constant Boolean := Books.Memory.Cap with Unreferenced;
begin
   if Argument_Count = 1 and then Argument (1) = Books.Renderer_Probe.Probe_Argument then
      Books.Renderer_Probe.Run_Probe;
   elsif Argument_Count = 1 and then Argument (1) = "--version" then
      Ada.Text_IO.Put_Line (Text ("title") & " " & Books_Config.Crate_Version);
   elsif Argument_Count = 1 and then Argument (1) = "--headless-smoke" then
      if not Complete then
         Ada.Text_IO.Put_Line ("FAIL books.catalog");
         Set_Exit_Status (Failure);
         return;
      end if;
      for Value in Code loop
         if Text (Key (Value)) = Key (Value) then
            Ada.Text_IO.Put_Line ("FAIL " & Key (Value));
            Set_Exit_Status (Failure);
            return;
         end if;
      end loop;
      Ada.Text_IO.Put_Line ("PASS");
   elsif Argument_Count > 1 and then Argument (1) = "--check" then
      for I in 2 .. Argument_Count loop
         Inspect (Argument (I));
      end loop;
   elsif Argument_Count = 1 and then Argument (1)'Length > 5
     and then Ada.Characters.Handling.To_Lower (Argument (1) (Argument (1)'First .. Argument (1)'First + 4)) = "opds:"
   then
      --  A catalogue's answer to a sign-in in the web browser, for the Books
      --  that waits for it.
      if not Books.Catalogs.Hand_Over (Argument (1)) then
         Set_Exit_Status (Failure);
      end if;
   elsif Argument_Count = 1 and then Argument (1) = "--help" then
      Ada.Text_IO.Put_Line (Text ("help"));
      Ada.Text_IO.Put_Line (Text ("scope"));
   else
      Headless_Or_Live :
      declare
         Headless : constant Boolean := Argument_Count > 0 and then Argument (1) in
           "--headless-gui" | "--headless-smoke";
         Live : constant Boolean := Argument_Count > 0 and then Argument (1) = "--live-smoke";
         --  Whether it draws with the GPU: a window, or the smoke that draws
         --  without one.
         Draws : constant Boolean := not Headless or else Argument (1) = "--headless-smoke";
         Status : Code;
      begin
         if Live and then not Hostkit.Host.Has_Window_Server then
            Ada.Text_IO.Put_Line ("SKIP " & Text ("error.window"));
            Set_Exit_Status (Exit_Status (77));
         elsif Draws and then not Books.Renderer_Probe.Window_Safe then
            --  MoltenVK ends the process where Metal lacks what it needs, as on
            --  virtual Macs: say so instead. A smoke without a window skips.
            if Headless then
               Ada.Text_IO.Put_Line ("SKIP " & Text ("error.window"));
            else
               Ada.Text_IO.Put_Line (Text ("error.window"));
               Set_Exit_Status (if Live then Exit_Status (77) else Failure);
            end if;
         elsif not Headless and then not Live and then Argument_Count > 0 and then Argument (1)'Length > 0
                    and then Argument (1) (1) = '-'
         then
            Ada.Text_IO.Put_Line (Text ("help"));
            Set_Exit_Status (Failure);
         else
            Books.Containers.Remove_Leftover_Snapshots;
            Status := Books.Desktop.Run ((if Headless or else Live then 2 else 1), Headless,
                                         Live or else (Headless and then Argument (1) = "--headless-smoke"));
            if Status /= OK then
               Ada.Text_IO.Put_Line ((if Live or else Headless then "FAIL " else "") & Text (Key (Status)));
               Set_Exit_Status (Failure);
            elsif Live or else Headless then
               Ada.Text_IO.Put_Line ("PASS");
            end if;
         end if;
      end Headless_Or_Live;
   end if;
end Books_Main;
