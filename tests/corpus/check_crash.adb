with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Text_IO;
with Books.Files;
with GNAT.OS_Lib;
with Hostkit.Fs;

--  Interrupt a child writing its own private test state. The old or the new
--  generation must be readable in full, and the OS must release the writer lock.
procedure Check_Crash is
   package OS renames GNAT.OS_Lib;
   package D renames Ada.Directories;
   package CLI renames Ada.Command_Line;
   use type OS.Process_Id;
   Size : constant := 512 * 1_024;
   Owner : Books.Files.Owner;

   procedure Worker (Dir : String) is
      Payload : constant String (1 .. Size) := [others => 'x'];
   begin
      if Books.Files.Read (Dir & "/crash-test.state") /= "old" or else not Books.Files.Acquire (Owner, Dir) then
         raise Program_Error with "child lock";
      end if;
      for I in 1 .. 128 loop
         if not Books.Files.Write (Dir & "/crash-test.state", Payload, Replace => True) then
            raise Program_Error with "write";
         end if;
      end loop;
   end Worker;

   procedure Trial is
      Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("books-crash");
      Path : constant String := Dir & "/crash-test.state";
      Args : OS.Argument_List := [new String'(Dir)];
      Child, Finished : OS.Process_Id := OS.Invalid_Pid;
      Success : Boolean;
      Seen : Boolean := False;
      procedure Found (Item : D.Directory_Entry_Type) is
         pragma Unreferenced (Item);
      begin
         Seen := True;
      end Found;
   begin
      if Dir = "" or else not Books.Files.Write (Path, "old") then
         raise Program_Error with "scratch";
      end if;
      Child := OS.Non_Blocking_Spawn (D.Full_Name (CLI.Command_Name), Args);
      OS.Free (Args (1));
      if Child = OS.Invalid_Pid then
         raise Program_Error with "child startup";
      end if;
      for I in 1 .. 10_000 loop
         D.Search (Dir, ".books-*", [D.Ordinary_File => True, others => False], Found'Access);
         exit when Seen;
         delay 0.0002;
      end loop;
      OS.Kill (Child);
      OS.Wait_Process (Finished, Success);
      if Finished /= Child or else Success or else not Seen or else not Books.Files.Acquire (Owner, Dir) then
         raise Program_Error with "interruption or lock recovery";
      end if;
      declare
         State : constant Unbounded_String := Books.Files.Read (Path);
      begin
         if State /= "old" and then State /= String'(1 .. Size => 'x') then
            raise Program_Error with "partial state";
         end if;
      end;
      if not Books.Files.Write (Path, "recovered", Replace => True) or else Books.Files.Read (Path) /= "recovered" then
         raise Program_Error with "post-crash save";
      end if;
      D.Delete_Tree (Dir);
   exception
      when others =>
         if Child /= OS.Invalid_Pid and then Finished = OS.Invalid_Pid then
            OS.Kill (Child);
            OS.Wait_Process (Finished, Success);
         end if;
         if Dir /= "" and then D.Exists (Dir) then
            D.Delete_Tree (Dir);
         end if;
         raise;
   end Trial;
begin
   if CLI.Argument_Count = 1 then
      Worker (CLI.Argument (1));
   else
      for I in 1 .. 10 loop
         Trial;
      end loop;
      Ada.Text_IO.Put_Line ("PASS 10 writer interruptions and recoveries");
   end if;
end Check_Crash;
