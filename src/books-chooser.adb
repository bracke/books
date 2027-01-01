with Ada.Characters.Handling;
with Ada.Directories;
with Guikit.Utf8;
with Hostkit.Fs;
with Hostkit.Path_Text;

package body Books.Chooser is
   use Ada.Strings.Unbounded;
   package D renames Ada.Directories;
   package Sorting is new Settings.Paths.Generic_Sorting;

   function First (Value : Listing; Height : Positive) return Positive is
     (Integer'Max (1, Value.Selected - Integer'Max (0, (Height - 164) / 28)));

   function Resolve (Value : Listing; Name : String) return String is
      Folder : constant String := To_String (Value.Folder);
   begin
      if Name = "../" then
         --  A root, as / or C:\, has no folder above it.
         return (if Folder = "" or else Hostkit.Path_Text.Root_Length (Folder) = Folder'Length then Folder
                 else D.Containing_Directory (Folder));
      elsif Folder = "" or else Name = "" or else Hostkit.Path_Text.Root_Length (Name) > 0 then
         return Name;
      end if;
      --  Folder is Full_Name's, so joined with the host's own separator.
      return Folder & (if Hostkit.Path_Text.Is_Separator_In (Folder, Folder (Folder'Last)) then ""
                       else [1 => Hostkit.Fs.Separator]) & Name;
   end Resolve;

   procedure Browse (Value : in out Listing; Path : String) is
      Search : D.Search_Type;
      Item : D.Directory_Entry_Type;
      Folders, Files : Settings.Paths.Vector;
      Count : Natural := 0;
      Started : Boolean := False;
      use type D.File_Kind;
   begin
      Value := (others => <>);
      Value.Folder := To_Unbounded_String (D.Full_Name (Path));
      D.Start_Search (Search, To_String (Value.Folder), "", [D.Directory | D.Ordinary_File => True, others => False]);
      Started := True;
      while D.More_Entries (Search) loop
         if Count = 2_048 then
            Value.Partial := True;
            exit;
         end if;
         D.Get_Next_Entry (Search, Item);
         Count := Count + 1;
         declare
            Name : constant String := D.Simple_Name (Item);
         begin
            if Name /= "" and then Name (Name'First) /= '.' and then Guikit.Utf8.Is_Valid (Name)
              and then (for all C of Name => C >= ' ' and then C /= ASCII.DEL)
              and then not Hostkit.Fs.Is_Link (D.Full_Name (Item))
            then
               if D.Kind (Item) = D.Directory then
                  Folders.Append (Name & "/");
               elsif Ada.Characters.Handling.To_Lower (D.Extension (Name)) in "epub" | "cbz" then
                  Files.Append (Name);
               end if;
            end if;
         end;
      end loop;
      D.End_Search (Search);
      Started := False;
      Sorting.Sort (Folders);
      Sorting.Sort (Files);
      if Hostkit.Path_Text.Root_Length (To_String (Value.Folder)) /= Length (Value.Folder) then
         Value.Names.Append ("../");
      end if;
      Value.Names.Append (Folders);
      Value.Names.Append (Files);
   exception
      when D.Name_Error | D.Use_Error | D.Device_Error =>
         if Started then
            D.End_Search (Search);
         end if;
         Value.Failed := True;
   end Browse;
end Books.Chooser;
