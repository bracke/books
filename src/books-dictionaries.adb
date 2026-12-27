with Ada.Calendar.Formatting;
with Ada.Containers;
with Ada.Containers.Generic_Array_Sort;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Wide_Wide_Characters.Handling;
with Hostkit.Fs;
with Books.Files;
with Zlib;
with Archive.Archives.Errors;
with Archive.Compression.Zlib;
with Archive.Types;

package body Books.Dictionaries is
   package Inflating renames Archive.Compression.Zlib;
   use Ada.Strings.Unbounded;
   use type Ada.Directories.File_Kind, Ada.Directories.File_Size, Ada.Containers.Count_Type;

   LF : constant Character := ASCII.LF;

   function Folder return String is
     (if Files.Directory = "" then "" else Files.Directory & "/dictionaries");

   function Default_Folders return Folder_Lists.Vector is
      Home : constant String := Hostkit.Fs.Home_Directory;
   begin
      return Result : Folder_Lists.Vector do
         if Folder /= "" then
            Result.Append (Folder);
         end if;
         if Home /= "" then
            Result.Append (Home & "/.stardict/dic");
         end if;
         Result.Append ("/usr/share/stardict/dic");
      end return;
   end Default_Folders;

   function Count (On : Shelf) return Natural is (Natural (On.Items.Length));
   function Name (On : Shelf; Index : Positive) return String is (To_String (On.Items (Index).Name));
   function Held (On : Shelf; Index : Positive) return Natural is (On.Items (Index).Held);

   --  Bytes From (counted from 0) .. From + Length - 1 of the file at Path,
   --  or "" when the file is shorter or cannot be read.
   function Read (Path : String; From, Length : Natural) return String is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      if Length = 0 then
         return "";
      end if;
      Open (F, In_File, Path);
      if Natural (Size (F)) < From or else Natural (Size (F)) - From < Length then
         Close (F);
         return "";
      end if;
      Set_Index (F, Positive_Count (From + 1));
      return Result : String (1 .. Length) do
         String'Read (Stream (F), Result);
         Close (F);
      end return;
   exception
      when others =>
         if Is_Open (F) then
            Close (F);
         end if;
         return "";
   end Read;

   function File_Size (Path : String) return Natural is
   begin
      if Ada.Directories.Kind (Path) /= Ada.Directories.Ordinary_File
        or else Ada.Directories.Size (Path) > Ada.Directories.File_Size (Natural'Last)
      then
         return 0;
      end if;
      return Natural (Ada.Directories.Size (Path));
   exception
      when others =>
         return 0;
   end File_Size;

   function Exists (Path : String) return Boolean is (File_Size (Path) > 0);

   function To_Bytes (S : String) return Zlib.Byte_Array is
   begin
      return Result : Zlib.Byte_Array (0 .. S'Length - 1) do
         for I in Result'Range loop
            Result (I) := Character'Pos (S (S'First + I));
         end loop;
      end return;
   end To_Bytes;

   function To_String (B : Zlib.Byte_Array) return String is
   begin
      return Result : String (1 .. B'Length) do
         for I in Result'Range loop
            Result (I) := Character'Val (B (B'First + I - 1));
         end loop;
      end return;
   end To_String;

   --  Inflate the whole of Data, a stream as Mode says, to at most Limit
   --  bytes; "" when it is not a complete stream or inflates to more.
   function Inflate (Data : String; Mode : Inflating.Stream_Mode; Limit : Natural) return String is
      use type Archive.Archives.Errors.Error_Code;
      Stream : Inflating.Inflate_Stream;
      Result : Unbounded_String;
      Fine : Boolean := True;
      procedure Take (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
      begin
         Append (Result, To_String (Bytes));
         Continue := True;
      end Take;
   begin
      Inflating.Open (Stream, Mode, (Max_Output_Bytes => Archive.Types.Uncompressed_Size (Limit),
                                     Max_Ratio => 100_000));
      declare
         Step : constant Inflating.Stream_Step_Result := Inflating.Append_Chunks (Stream, To_Bytes (Data),
                                                                                   Take'Access);
      begin
         Fine := Step.Status = Archive.Archives.Errors.Ok and then not Step.Output_Limited;
      end;
      if Fine then
         declare
            Step : constant Inflating.Stream_Step_Result := Inflating.Finish_Chunks (Stream, Take'Access);
         begin
            Fine := Step.Status = Archive.Archives.Errors.Ok and then Step.Stream_Ended
              and then not Step.Output_Limited;
         end;
      end if;
      declare
         Closed : constant Inflating.Stream_Close_Result := Inflating.Close (Stream);
         pragma Unreferenced (Closed);
      begin
         null;
      end;
      return (if Fine then To_String (Result) else "");
   exception
      when others =>
         return "";
   end Inflate;

   function Lower_ASCII (C : Character) return Character is
     (if C in 'A' .. 'Z' then Character'Val (Character'Pos (C) + 32) else C);

   function Compare (Left, Right : String) return Integer is
      N : constant Natural := Natural'Min (Left'Length, Right'Length);
   begin
      for I in 0 .. N - 1 loop
         declare
            A : constant Character := Lower_ASCII (Left (Left'First + I));
            B : constant Character := Lower_ASCII (Right (Right'First + I));
         begin
            if A /= B then
               return (if A < B then -1 else 1);
            end if;
         end;
      end loop;
      if Left'Length /= Right'Length then
         return (if Left'Length < Right'Length then -1 else 1);
      end if;
      return (if Left < Right then -1 elsif Left > Right then 1 else 0);
   end Compare;

   function Fold (S : String) return String is
      R : String := S;
   begin
      for C of R loop
         C := Lower_ASCII (C);
      end loop;
      return R;
   end Fold;

   --  An .ifo file's description: Name and Types set, False when it is not
   --  one, or names no word list.
   function Describe (Path : String; Item : in out Dictionary) return Boolean is
      Size : constant Natural := Natural'Min (File_Size (Path), 65_536);
      Data : constant String := Read (Path, 0, Size);
      Magic : constant String := "StarDict's dict ifo file";
      Base : constant String := Path (Path'First .. Path'Last - 4);
      I : Positive := Data'First;
      Words : Boolean := False;
      Blank : constant Ada.Strings.Maps.Character_Set := Ada.Strings.Maps.To_Set (" " & ASCII.CR);
   begin
      if Data'Length < Magic'Length or else Data (Data'First .. Data'First + Magic'Length - 1) /= Magic then
         return False;
      end if;
      while I <= Data'Last loop
         declare
            Last : Natural := Ada.Strings.Fixed.Index (Data (I .. Data'Last), [LF]);
         begin
            if Last = 0 then
               Last := Data'Last + 1;
            end if;
            declare
               Line : constant String := Ada.Strings.Fixed.Trim
                 (Data (I .. Last - 1), Blank, Blank);
               Eq : constant Natural := Ada.Strings.Fixed.Index (Line, "=");
            begin
               if Eq > 0 then
                  declare
                     Key : constant String := Line (Line'First .. Eq - 1);
                     Value : constant String := Line (Eq + 1 .. Line'Last);
                  begin
                     if Key = "bookname" then
                        Item.Name := To_Unbounded_String (Value);
                     elsif Key = "sametypesequence" then
                        Item.Types := To_Unbounded_String (Value);
                     elsif Key = "idxoffsetbits" then
                        Item.Wide_Offsets := Value = "64";
                     elsif Key = "wordcount" then
                        Words := Value /= "" and then Value /= "0";
                     end if;
                  end;
               end if;
            end;
            I := Last + 1;
         end;
      end loop;
      if not Words then
         return False;
      end if;
      if Length (Item.Name) = 0 then
         Item.Name := To_Unbounded_String (Ada.Directories.Base_Name (Path));
      end if;
      Item.Words.Path := To_Unbounded_String
        (if Exists (Base & ".idx") then Base & ".idx" elsif Exists (Base & ".idx.gz") then Base & ".idx.gz" else "");
      Item.Body_Path := To_Unbounded_String
        (if Exists (Base & ".dict.dz") then Base & ".dict.dz" elsif Exists (Base & ".dict") then Base & ".dict"
         else "");
      Item.Synonyms.Path := To_Unbounded_String (if Exists (Base & ".syn") then Base & ".syn" else "");
      return Length (Item.Words.Path) > 0 and then Length (Item.Body_Path) > 0;
   end Describe;

   procedure Scan (Into : in out Shelf; Folders : Folder_Lists.Vector) is
      type Name_Array is array (Positive range <>) of Unbounded_String;
      procedure Sort is new Ada.Containers.Generic_Array_Sort (Positive, Unbounded_String, Name_Array);
      Found : Folder_Lists.Vector;

      procedure Look_In (Path : String; Depth : Natural) is
         use Ada.Directories;
         Search : Search_Type;
         Item : Directory_Entry_Type;
         Names : Folder_Lists.Vector;
      begin
         if Path = "" or else Kind (Path) /= Directory then
            return;
         end if;
         Start_Search (Search, Path, "", [Ordinary_File | Directory => True, others => False]);
         while More_Entries (Search) and then Names.Length < 4_096 loop
            Get_Next_Entry (Search, Item);
            if Simple_Name (Item) /= "." and then Simple_Name (Item) /= ".." then
               Names.Append (Full_Name (Item));
            end if;
         end loop;
         End_Search (Search);
         declare
            List : Name_Array (1 .. Natural (Names.Length));
         begin
            for I in List'Range loop
               List (I) := To_Unbounded_String (Names (I));
            end loop;
            Sort (List);
            for N of List loop
               declare
                  P : constant String := Ada.Strings.Unbounded.To_String (N);
               begin
                  if Kind (P) = Directory then
                     if Depth > 0 then
                        Look_In (P, Depth - 1);
                     end if;
                  elsif P'Length > 4 and then P (P'Last - 3 .. P'Last) = ".ifo" then
                     Found.Append (P);
                  end if;
               end;
            end loop;
         end;
      exception
         when others =>
            null;
      end Look_In;
   begin
      Into.Items.Clear;
      Into.Loaded := 0;
      for F of Folders loop
         Look_In (F, 1);
      end loop;
      for P of Found loop
         exit when Natural (Into.Items.Length) = Max_Dictionaries;
         declare
            Item : Dictionary;
         begin
            if Describe (P, Item) then
               Into.Items.Append (Item);
            end if;
         end;
      end loop;
   end Scan;

   function Signature (Folders : Folder_Lists.Vector) return String is
      Result : Unbounded_String;
      Entries : Natural := 0;
      --  A dictionary's files: its .ifo, word list, synonyms and body.
      function Part (Simple : String) return Boolean is
         function Ends (Tail : String) return Boolean is
           (Simple'Length > Tail'Length and then Simple (Simple'Last - Tail'Length + 1 .. Simple'Last) = Tail);
      begin
         return Ends (".ifo") or else Ends (".idx") or else Ends (".idx.gz") or else Ends (".syn")
           or else Ends (".dict") or else Ends (".dict.dz");
      end Part;
      procedure Look_In (Path : String; Depth : Natural) is
         use Ada.Directories;
         Search : Search_Type;
         Item : Directory_Entry_Type;
      begin
         if Path = "" or else Kind (Path) /= Directory then
            return;
         end if;
         Start_Search (Search, Path, "", [Ordinary_File | Directory => True, others => False]);
         while More_Entries (Search) and then Entries < 4_096 loop
            Get_Next_Entry (Search, Item);
            Entries := Entries + 1;
            declare
               Simple : constant String := Simple_Name (Item);
            begin
               if Simple = "." or else Simple = ".." then
                  null;
               elsif Kind (Item) = Directory then
                  if Depth > 0 then
                     Look_In (Full_Name (Item), Depth - 1);
                  end if;
               elsif Part (Simple) then
                  Append (Result, Full_Name (Item) & ASCII.NUL
                          & Ada.Calendar.Formatting.Image (Modification_Time (Item), True) & Size (Item)'Image & LF);
               end if;
            end;
         end loop;
         End_Search (Search);
      exception
         when others =>
            null;
      end Look_In;
   begin
      for F of Folders loop
         Look_In (F, 1);
      end loop;
      return To_String (Result);
   end Signature;

   function Big_Endian (S : String; From : Positive; Bytes : Positive) return Long_Long_Integer is
      V : Long_Long_Integer := 0;
   begin
      for I in From .. From + Bytes - 1 loop
         V := V * 256 + Long_Long_Integer (Character'Pos (S (I)));
      end loop;
      return V;
   end Big_Endian;

   function Little (S : String; From : Positive) return Natural is
     (Character'Pos (S (From)) + 256 * Character'Pos (S (From + 1)));

   --  Bytes From (counted from 0) .. From + Length - 1 of a word list,
   --  fewer at its end; "" past it or when it cannot be read.
   function List_Bytes (L : Word_List; From, Length : Natural) return String is
   begin
      if From >= L.Size or else Length = 0 then
         return "";
      end if;
      declare
         Last : constant Natural := From + Natural'Min (L.Size - From, Length);
      begin
         return (if L.Packed then Slice (L.Data, From + 1, Last) else Read (To_String (L.Path), From, Last - From));
      end;
   end List_Bytes;

   --  Bytes read from a list at once.
   Block : constant := 1_048_576;

   --  The entries of L from entry Number, which starts at byte At_Byte, on,
   --  each given to Each with where it starts, its word and its tail, until
   --  Each stops, Limit entries have been given, or an entry is not whole
   --  (an empty word, a word of more than Max_Word bytes, or the list's end
   --  before its tail).
   procedure Parse (L : Word_List; At_Byte : Natural; Number : Positive; Limit : Natural;
                    Each : not null access procedure (Offset : Natural; Word, Tail : String; N : Positive;
                                                      Stop : in out Boolean)) is
      From : Natural := At_Byte;
      N : Positive := Number;
      Given : Natural := 0;
      Stop : Boolean := False;
   begin
      while Given < Limit and then From < L.Size loop
         declare
            Buffer : constant String := List_Bytes (L, From, Block);
            P : Positive := Buffer'First;
            At_End : constant Boolean := From + Buffer'Length >= L.Size;
         begin
            exit when Buffer'Length = 0;
            loop
               declare
                  Zero : constant Natural := Ada.Strings.Fixed.Index
                    (Buffer (P .. Natural'Min (Buffer'Last, P + Max_Word)), [ASCII.NUL]);
               begin
                  if Zero = 0 or else Buffer'Last - Zero < L.Tail then
                     --  Not whole in this buffer: whole in the next one,
                     --  unless this one already reached far enough.
                     if At_End or else Buffer'Last - P > Max_Word + L.Tail or else P = Buffer'First then
                        return;
                     end if;
                     From := From + (P - Buffer'First);
                     exit;
                  elsif Zero = P then
                     return;
                  end if;
                  Each (From + (P - Buffer'First), Buffer (P .. Zero - 1), Buffer (Zero + 1 .. Zero + L.Tail), N, Stop);
                  Given := Given + 1;
                  if Stop or else Given = Limit or else N = Positive'Last then
                     return;
                  end if;
                  N := N + 1;
                  P := Zero + L.Tail + 1;
                  if P > Buffer'Last then
                     From := From + Buffer'Length;
                     exit;
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Parse;

   --  Read L through once: its entries counted, and every Step'th sampled.
   procedure Sample (L : in out Word_List) is
      procedure Each (Offset : Natural; Word, Tail : String; N : Positive; Stop : in out Boolean) is
         pragma Unreferenced (Tail, Stop);
      begin
         if (N - 1) mod Step = 0 then
            L.Samples.Append (Offset);
            L.Sample_Words.Append (Word);
         end if;
         L.Count := N;
      end Each;
   begin
      L.Count := 0;
      L.Samples.Clear;
      L.Sample_Words.Clear;
      Parse (L, 0, 1, Natural'Last, Each'Access);
   end Sample;

   --  The bytes a list keeps.
   function Kept (L : Word_List) return Natural is
      Total : Natural := Length (L.Data);
   begin
      for W of L.Sample_Words loop
         Total := Total + W'Length + 16;
      end loop;
      return Total;
   end Kept;

   --  Inflate the gzip file at Path into Into, at most Limit bytes; False
   --  when it is not a whole stream or inflates to more.
   function Inflate_Into (Path : String; Into : out Unbounded_String; Limit : Natural) return Boolean is
      use type Archive.Archives.Errors.Error_Code;
      Stream : Inflating.Inflate_Stream;
      Total : constant Natural := File_Size (Path);
      From : Natural := 0;
      Fine : Boolean := True;
      procedure Take (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
      begin
         Append (Into, To_String (Bytes));
         Continue := True;
      end Take;
   begin
      Into := Null_Unbounded_String;
      Inflating.Open (Stream, Inflating.Auto_Wrapped,
                      (Max_Output_Bytes => Archive.Types.Uncompressed_Size (Limit), Max_Ratio => 100_000));
      while Fine and then From < Total loop
         declare
            Data : constant String := Read (Path, From, Natural'Min (Block, Total - From));
            Step_Result : constant Inflating.Stream_Step_Result :=
              Inflating.Append_Chunks (Stream, To_Bytes (Data), Take'Access);
         begin
            Fine := Data'Length > 0 and then Step_Result.Status = Archive.Archives.Errors.Ok
              and then not Step_Result.Output_Limited;
            From := From + Data'Length;
         end;
      end loop;
      if Fine then
         declare
            Step_Result : constant Inflating.Stream_Step_Result := Inflating.Finish_Chunks (Stream, Take'Access);
         begin
            Fine := Step_Result.Status = Archive.Archives.Errors.Ok and then Step_Result.Stream_Ended
              and then not Step_Result.Output_Limited;
         end;
      end if;
      declare
         Closed : constant Inflating.Stream_Close_Result := Inflating.Close (Stream);
         pragma Unreferenced (Closed);
      begin
         null;
      end;
      if not Fine then
         Into := Null_Unbounded_String;
      end if;
      return Fine;
   exception
      when others =>
         Into := Null_Unbounded_String;
         return False;
   end Inflate_Into;

   --  Bytes From .. From + Size - 1 of the gzip file at Path uncompressed,
   --  inflated from its start in blocks; "" when it ends before them.
   --  Size bytes of the gzip body at Path from From on, fewer where it ends
   --  first; "" when that is fewer than Least.
   function Inflated_Range (Path : String; From, Size, Least : Natural) return String is
      use type Archive.Archives.Errors.Error_Code;
      Stream : Inflating.Inflate_Stream;
      Total : constant Natural := File_Size (Path);
      Wanted_End : constant Long_Long_Integer := Long_Long_Integer (From) + Long_Long_Integer (Size);
      Seen : Long_Long_Integer := 0;
      Result : Unbounded_String;
      At_Byte : Natural := 0;
      procedure Take (Bytes : Zlib.Byte_Array; Continue : in out Boolean) is
         First : constant Long_Long_Integer := Seen;
         Last : constant Long_Long_Integer := Seen + Long_Long_Integer (Bytes'Length);
      begin
         if Last > Long_Long_Integer (From) and then First < Wanted_End then
            declare
               Low : constant Long_Long_Integer := Long_Long_Integer'Max (Long_Long_Integer (From), First) - First;
               High : constant Long_Long_Integer := Long_Long_Integer'Min (Wanted_End, Last) - First;
            begin
               Append (Result, To_String (Bytes (Bytes'First + Natural (Low) .. Bytes'First + Natural (High) - 1)));
            end;
         end if;
         Seen := Last;
         Continue := Seen < Wanted_End;
      end Take;
   begin
      Gzip_Passes := Gzip_Passes + 1;
      Inflating.Open (Stream, Inflating.Auto_Wrapped,
                      --  Past the entry by a block: the stream hands on whole
                      --  chunks, and Take stops it once the entry is in.
                      (Max_Output_Bytes => Archive.Types.Uncompressed_Size (Wanted_End + Block),
                       Max_Ratio => 100_000));
      while At_Byte < Total and then Length (Result) < Size loop
         declare
            Data : constant String := Read (Path, At_Byte, Natural'Min (Block, Total - At_Byte));
            Step_Result : constant Inflating.Stream_Step_Result :=
              Inflating.Append_Chunks (Stream, To_Bytes (Data), Take'Access);
         begin
            exit when Data'Length = 0 or else Step_Result.Status /= Archive.Archives.Errors.Ok
              or else Step_Result.Stream_Ended;
            At_Byte := At_Byte + Data'Length;
         end;
      end loop;
      declare
         Closed : constant Inflating.Stream_Close_Result := Inflating.Close (Stream);
         pragma Unreferenced (Closed);
      begin
         null;
      end;
      return (if Length (Result) >= Least then To_String (Result) else "");
   exception
      when others =>
         return "";
   end Inflated_Range;

   --  Read a dictionary's word and synonym lists through and, for a
   --  dictzip body, its chunk table; Broken when they cannot be used. Room
   --  says how many bytes it may keep.
   procedure Load (Item : in out Dictionary; Room : Long_Long_Integer) is
      Path : constant String := To_String (Item.Words.Path);
   begin
      Item.Loaded := True;
      Item.Words.Tail := (if Item.Wide_Offsets then 8 else 4) + 4;
      Item.Synonyms.Tail := 4;
      if Path'Length > 3 and then Path (Path'Last - 2 .. Path'Last) = ".gz" then
         Item.Words.Packed := True;
         if not Inflate_Into (Path, Item.Words.Data,
                              Natural (Long_Long_Integer'Max (0, Long_Long_Integer'Min (Room, Max_Index))))
         then
            Item.Broken := True;
            return;
         end if;
         Item.Words.Size := Length (Item.Words.Data);
      else
         Item.Words.Size := File_Size (Path);
      end if;
      Sample (Item.Words);
      if Item.Words.Count = 0 then
         Item.Broken := True;
         return;
      end if;
      if Length (Item.Synonyms.Path) > 0 then
         Item.Synonyms.Size := File_Size (To_String (Item.Synonyms.Path));
         Sample (Item.Synonyms);
      end if;
      Item.Held := Kept (Item.Words) + Kept (Item.Synonyms);
      if Long_Long_Integer (Item.Held) > Room then
         Item.Broken := True;
         return;
      end if;
      declare
         Dict : constant String := To_String (Item.Body_Path);
         Head : constant String := Read (Dict, 0, Natural'Min (File_Size (Dict), 65_536));
      begin
         Item.Compressed := Dict (Dict'Last - 2 .. Dict'Last) = ".dz";
         if not Item.Compressed then
            return;
         elsif Head'Length < 10 or else Head (1 .. 3) /= Character'Val (16#1F#) & Character'Val (16#8B#)
           & Character'Val (8)
         then
            Item.Broken := True;
            return;
         end if;
         declare
            Flags : constant Natural := Character'Pos (Head (4));
            P : Positive := 11;
         begin
            if Flags / 4 mod 2 = 1 and then Head'Length >= 12 then
               declare
                  Extra_End : constant Natural := 12 + Little (Head, 11);
                  Q : Positive := 13;
               begin
                  while Q + 3 <= Extra_End and then Extra_End <= Head'Last loop
                     declare
                        Sub_Length : constant Natural := Little (Head, Q + 2);
                     begin
                        if Head (Q .. Q + 1) = "RA" and then Sub_Length >= 6 and then Q + 3 + Sub_Length <= Extra_End
                        then
                           Item.Chunk_Length := Little (Head, Q + 6);
                           declare
                              Chunk_Count : constant Natural := Little (Head, Q + 8);
                           begin
                              if 6 + 2 * Chunk_Count <= Sub_Length then
                                 for C in 1 .. Chunk_Count loop
                                    Item.Chunks.Append (Little (Head, Q + 8 + 2 * C));
                                 end loop;
                              end if;
                           end;
                        end if;
                        Q := Q + 4 + Sub_Length;
                     end;
                  end loop;
                  P := Extra_End + 1;
               end;
            end if;
            for Flag of Natural_Vectors.Vector'[8, 16] loop
               if Flags / Flag mod 2 = 1 then
                  while P <= Head'Last and then Head (P) /= ASCII.NUL loop
                     P := P + 1;
                  end loop;
                  P := P + 1;
               end if;
            end loop;
            if Flags / 2 mod 2 = 1 then
               P := P + 2;
            end if;
            if Item.Chunk_Length = 0 or else Item.Chunks.Is_Empty then
               --  Plain gzip: inflated from its start for each entry.
               Item.Chunk_Length := 0;
               Item.Chunks.Clear;
            else
               --  Sizes into file offsets, with the end after the last.
               declare
                  At_Byte : Natural := P - 1;
               begin
                  for C in 1 .. Natural (Item.Chunks.Length) loop
                     declare
                        Size_Of : constant Natural := Item.Chunks (C);
                     begin
                        Item.Chunks (C) := At_Byte;
                        At_Byte := At_Byte + Size_Of;
                     end;
                  end loop;
                  Item.Chunks.Append (At_Byte);
               end;
            end if;
         end;
      end;
   exception
      when others =>
         Item.Broken := True;
   end Load;

   --  Bytes From .. From + Size - 1 of a dictionary's body uncompressed.
   function Entry_Bytes (Item : in out Dictionary; From, Size : Natural) return String is
   begin
      if Size = 0 or else Size > Max_Entry then
         return "";
      elsif not Item.Compressed then
         return Read (To_String (Item.Body_Path), From, Size);
      elsif Item.Chunk_Length = 0 then
         if From >= Item.Window_From
           and then Long_Long_Integer (From - Item.Window_From) + Long_Long_Integer (Size)
                    <= Long_Long_Integer (Length (Item.Window))
         then
            return Slice (Item.Window, From - Item.Window_From + 1, From - Item.Window_From + Size);
         end if;
         declare
            Got : constant String :=
              Inflated_Range (To_String (Item.Body_Path), From, Natural'Max (Size, Window_Size), Size);
         begin
            if Got = "" then
               return "";
            end if;
            Item.Window_From := From;
            Item.Window := To_Unbounded_String (Got);
            return Got (Got'First .. Got'First + Size - 1);
         end;
      end if;
      declare
         First : constant Natural := From / Item.Chunk_Length;
         Last : constant Natural := (From + Size - 1) / Item.Chunk_Length;
         Data : Unbounded_String;
         --  A chunk ends with a full flush, not a final block: one empty
         --  final stored block completes it.
         Final : constant String := Character'Val (1) & Character'Val (0) & Character'Val (0)
           & Character'Val (255) & Character'Val (255);
      begin
         if Last + 2 > Natural (Item.Chunks.Length) then
            return "";
         end if;
         for C in First .. Last loop
            declare
               Packed : constant String := Read (To_String (Item.Body_Path), Item.Chunks (C + 1),
                                                 Item.Chunks (C + 2) - Item.Chunks (C + 1));
               Plain : constant String := Inflate (Packed, Inflating.Raw_Deflate, Item.Chunk_Length);
            begin
               Append (Data, (if Plain /= "" then Plain else Inflate (Packed & Final, Inflating.Raw_Deflate,
                                                                       Item.Chunk_Length)));
            end;
         end loop;
         declare
            Start : constant Natural := From - First * Item.Chunk_Length;
         begin
            return (if Start + Size <= Length (Data) then Slice (Data, Start + 1, Start + Size) else "");
         end;
      end;
   end Entry_Bytes;

   function Plain_Text (Markup : String) return String is
      Result : Unbounded_String;
      I : Positive := Markup'First;
      Space : Boolean := False;
      procedure Put (C : Character) is
      begin
         if C in ' ' | ASCII.HT | ASCII.CR then
            Space := True;
         elsif C = LF then
            Space := False;
            if Length (Result) > 0 and then Element (Result, Length (Result)) /= LF then
               Append (Result, LF);
            end if;
         else
            if Space and then Length (Result) > 0 and then Element (Result, Length (Result)) /= LF then
               Append (Result, ' ');
            end if;
            Space := False;
            Append (Result, C);
         end if;
      end Put;
      procedure Put (S : String) is
      begin
         for C of S loop
            Put (C);
         end loop;
      end Put;
      function UTF_8 (Code : Natural) return String is
        (if Code = 0 or else Code > 16#10FFFF# or else Code in 16#D800# .. 16#DFFF# then "?"
         else Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode ([Wide_Wide_Character'Val (Code)]));
   begin
      while I <= Markup'Last loop
         if Markup (I) = '<' then
            declare
               Close : constant Natural := Ada.Strings.Fixed.Index (Markup (I .. Markup'Last), ">");
               Tag : constant String := Fold (Markup (I + 1 .. (if Close = 0 then Markup'Last else Close - 1)));
               function Is_Tag (Name : String) return Boolean is
                 (Tag'Length >= Name'Length and then Tag (Tag'First .. Tag'First + Name'Length - 1) = Name
                  and then (Tag'Length = Name'Length or else Tag (Tag'First + Name'Length) in ' ' | '/' | '>'));
            begin
               exit when Close = 0;
               if Is_Tag ("br") or else Is_Tag ("p") or else Is_Tag ("/p") or else Is_Tag ("div")
                 or else Is_Tag ("/div") or else Is_Tag ("li") or else Is_Tag ("/li") or else Is_Tag ("/tr")
                 or else Is_Tag ("/dt") or else Is_Tag ("/dd") or else Is_Tag ("/h1") or else Is_Tag ("/h2")
                 or else Is_Tag ("/h3") or else Is_Tag ("/blockquote") or else Is_Tag ("/def")
               then
                  Put (LF);
               end if;
               I := Close + 1;
            end;
         elsif Markup (I) = '&' then
            declare
               Semi : constant Natural := Ada.Strings.Fixed.Index
                 (Markup (I .. Natural'Min (Markup'Last, I + 10)), ";");
               Name : constant String := (if Semi = 0 then "" else Markup (I + 1 .. Semi - 1));
               Code : Natural := 0;
               Good : Boolean := Name'Length >= 2 and then Name (Name'First) = '#';
            begin
               if Good then
                  declare
                     Hex : constant Boolean := Name (Name'First + 1) in 'x' | 'X';
                  begin
                     Good := Name'Length > (if Hex then 2 else 1);
                     for C of Name (Name'First + (if Hex then 2 else 1) .. Name'Last) loop
                        exit when not Good;
                        if C in '0' .. '9' then
                           Code := Code * (if Hex then 16 else 10) + Character'Pos (C) - 48;
                        elsif Hex and then Lower_ASCII (C) in 'a' .. 'f' then
                           Code := Code * 16 + Character'Pos (Lower_ASCII (C)) - 87;
                        else
                           Good := False;
                        end if;
                        Good := Good and then Code <= 16#10FFFF#;
                     end loop;
                  end;
               end if;
               if Good then
                  Put (UTF_8 (Code));
               elsif Name = "lt" then
                  Put ('<');
               elsif Name = "gt" then
                  Put ('>');
               elsif Name = "amp" then
                  Put ('&');
               elsif Name = "quot" then
                  Put ('"');
               elsif Name = "apos" then
                  Put (''');
               elsif Name = "nbsp" then
                  Put (' ');
               else
                  Put ('&');
                  I := I + 1;
                  goto Next;
               end if;
               I := Semi + 1;
            end;
         else
            Put (Markup (I));
            I := I + 1;
         end if;
         <<Next>>
      end loop;
      declare
         R : constant String := To_String (Result);
         Last : Natural := R'Last;
      begin
         while Last >= R'First and then R (Last) = LF loop
            Last := Last - 1;
         end loop;
         return R (R'First .. Last);
      end;
   end Plain_Text;

   --  An entry's fields as text, by StarDict's type letters: m, l, y, k and
   --  w are plain, g, h and x are markup, t is a pronunciation; the rest
   --  (sounds, pictures, resources) are left out.
   function Entry_Text (Data, Types : String) return String is
      Result : Unbounded_String;
      I : Positive := Data'First;
      procedure Field (Kind : Character; Value : String) is
         Text : constant String :=
           (case Kind is
               when 'm' | 'l' | 'y' | 'k' | 'w' => Value,
               when 'g' | 'h' | 'x' => Plain_Text (Value),
               when 't' => "[" & Value & "]",
               when others => "");
      begin
         if Text /= "" then
            if Length (Result) > 0 then
               Append (Result, LF);
            end if;
            Append (Result, Text);
         end if;
      end Field;
      procedure Next (Kind : Character; Last_Field : Boolean) is
      begin
         if Last_Field then
            Field (Kind, Data (I .. Data'Last));
            I := Data'Last + 1;
         elsif Kind in 'a' .. 'z' then
            declare
               Zero : Natural := Ada.Strings.Fixed.Index (Data (I .. Data'Last), [ASCII.NUL]);
            begin
               if Zero = 0 then
                  Zero := Data'Last + 1;
               end if;
               Field (Kind, Data (I .. Zero - 1));
               I := Zero + 1;
            end;
         elsif Data'Last - I >= 3 then
            declare
               Size : constant Long_Long_Integer := Big_Endian (Data, I, 4);
            begin
               I := (if Size > Long_Long_Integer (Data'Last - I - 3) then Data'Last + 1
                     else I + 4 + Natural (Size));
            end;
         else
            I := Data'Last + 1;
         end if;
      end Next;
   begin
      if Types /= "" then
         for T in Types'Range loop
            exit when I > Data'Last;
            Next (Types (T), T = Types'Last);
         end loop;
      else
         while I <= Data'Last loop
            declare
               Kind : constant Character := Data (I);
            begin
               I := I + 1;
               Next (Kind, False);
            end;
         end loop;
      end if;
      return To_String (Result);
   end Entry_Text;

   function Lowered (Word : String; All_Of_It : Boolean) return String is
      use Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
   begin
      declare
         W : Wide_Wide_String := Decode (Word);
      begin
         if All_Of_It then
            W := Ada.Wide_Wide_Characters.Handling.To_Lower (W);
         elsif W'Length > 0 then
            W (W'First) := Ada.Wide_Wide_Characters.Handling.To_Lower (W (W'First));
         end if;
         return Encode (W);
      end;
   exception
      when others =>
         return Word;
   end Lowered;

   function Look_Up (On : in out Shelf; Word : String) return String is
      Result : Unbounded_String;

      --  Item, loaded.
      procedure In_One (Item : in out Dictionary) is
         Width : constant Positive := (if Item.Wide_Offsets then 8 else 4);
         --  The text of the entry a word list's tail points to.
         function Text_Of (Tail : String) return String is
            Offset : constant Long_Long_Integer := Big_Endian (Tail, Tail'First, Width);
            Size : constant Long_Long_Integer := Big_Endian (Tail, Tail'First + Width, 4);
         begin
            return (if Offset > Long_Long_Integer (Natural'Last) or else Size > Long_Long_Integer (Max_Entry) then ""
                    else Entry_Text (Entry_Bytes (Item, Natural (Offset), Natural (Size)), To_String (Item.Types)));
         end Text_Of;
         --  The number of the entry of L to start reading at for Wanted:
         --  the sample before the first whose word is not before it.
         function Start_For (L : Word_List; Wanted : String) return Positive is
            Low : Positive := 1;
            High : Natural := Natural (L.Sample_Words.Length);
         begin
            while Low <= High loop
               declare
                  Mid : constant Positive := Low + (High - Low) / 2;
               begin
                  if Compare (Fold (L.Sample_Words (Mid)), Wanted) < 0 then
                     Low := Mid + 1;
                  else
                     High := Mid - 1;
                  end if;
               end;
            end loop;
            return Natural'Max (1, Low - 1);
         end Start_For;
         --  Entries from sample K of L on, as Parse gives them.
         procedure From_Sample (L : Word_List; K : Positive;
                                Each : not null access procedure (Offset : Natural; Word, Tail : String;
                                                                  N : Positive; Stop : in out Boolean)) is
         begin
            if K <= Natural (L.Samples.Length) then
               Parse (L, L.Samples (K), (K - 1) * Step + 1, L.Count - (K - 1) * Step, Each);
            end if;
         end From_Sample;
         --  Entry N of the word list: its word, and its text.
         procedure Entry_Of (N : Positive; Word, Text : out Unbounded_String) is
            procedure Each (Offset : Natural; W, Tail : String; M : Positive; Stop : in out Boolean) is
               pragma Unreferenced (Offset);
            begin
               if M = N then
                  Word := To_Unbounded_String (W);
                  Text := To_Unbounded_String (Text_Of (Tail));
                  Stop := True;
               end if;
            end Each;
         begin
            Word := Null_Unbounded_String;
            Text := Null_Unbounded_String;
            if N <= Item.Words.Count then
               From_Sample (Item.Words, (N - 1) / Step + 1, Each'Access);
            end if;
         end Entry_Of;
         --  The entries whose word is Wanted, exactly first, then those that
         --  differ in ASCII case; else those the synonyms Wanted give; at
         --  most three.
         function Find (Wanted : String) return String is
            Key : constant String := Fold (Wanted);
            Exact, Near : Unbounded_String;
            Shown : Natural := 0;
            procedure Word (Offset : Natural; Found, Tail : String; N : Positive; Stop : in out Boolean) is
               pragma Unreferenced (Offset, N);
               Order : constant Integer := Compare (Fold (Found), Key);
            begin
               if Order > 0 or else Shown = 3 then
                  Stop := True;
               elsif Order = 0 then
                  declare
                     Text : constant String := Text_Of (Tail);
                  begin
                     if Text /= "" then
                        Shown := Shown + 1;
                        if Found = Wanted then
                           Append (Exact, Text & LF);
                        else
                           Append (Near, Found & LF & Text & LF);
                        end if;
                     end if;
                  end;
               end if;
            end Word;
            procedure Synonym (Offset : Natural; Found, Tail : String; N : Positive; Stop : in out Boolean) is
               pragma Unreferenced (Offset, N);
               Order : constant Integer := Compare (Fold (Found), Key);
               Target : constant Long_Long_Integer := Big_Endian (Tail, Tail'First, 4);
               Head, Text : Unbounded_String;
            begin
               if Order > 0 or else Shown = 3 then
                  Stop := True;
               elsif Order = 0 and then Target < Long_Long_Integer (Item.Words.Count) then
                  Entry_Of (Natural (Target) + 1, Head, Text);
                  if Length (Text) > 0 then
                     Shown := Shown + 1;
                     Append (Near, Head & LF & Text & LF);
                  end if;
               end if;
            end Synonym;
         begin
            From_Sample (Item.Words, Start_For (Item.Words, Key), Word'Access);
            if Shown = 0 then
               From_Sample (Item.Synonyms, Start_For (Item.Synonyms, Key), Synonym'Access);
            end if;
            return To_String (Exact & Near);
         end Find;
      begin
         for Candidate of Folder_Lists.Vector'[Word, Lowered (Word, False), Lowered (Word, True)] loop
            declare
               Text : constant String := Find (Candidate);
            begin
               if Text /= "" then
                  if Length (Result) > 0 then
                     Append (Result, LF);
                  end if;
                  Append (Result, Item.Name & LF & Text);
                  return;
               end if;
            end;
         end loop;
      exception
         when others =>
            Item.Broken := True;
      end In_One;
   begin
      if Word = "" then
         return "";
      end if;
      for Item of On.Items loop
         if not Item.Loaded then
            --  A dictionary that would keep more than is left is not used.
            Load (Item, Max_Loaded - Long_Long_Integer (On.Loaded));
            if Item.Broken then
               Item.Words := (others => <>);
               Item.Synonyms := (others => <>);
               Item.Held := 0;
            end if;
            On.Loaded := On.Loaded + Item.Held;
         end if;
         if not Item.Broken then
            In_One (Item);
            Item.Window := Null_Unbounded_String;
            Item.Window_From := 0;
         end if;
         exit when Length (Result) >= Max_Text;
      end loop;
      declare
         R : constant String := To_String (Result);
         Last : Natural := Natural'Min (R'Last, Max_Text);
      begin
         --  Cut at a whole UTF-8 character, without the final line break.
         while Last < R'Last and then Last >= R'First and then Character'Pos (R (Last + 1)) in 16#80# .. 16#BF# loop
            Last := Last - 1;
         end loop;
         while Last >= R'First and then R (Last) = LF loop
            Last := Last - 1;
         end loop;
         return R (R'First .. Last);
      end;
   end Look_Up;

   function Word_Of (Selection : String) return String is
      --  Quotation marks and dashes in UTF-8: ‘ ’ ‚ “ ” „ – — … « » ‹ ›, and
      --  the no-break space.
      function Mark (S : String; At_Byte : Positive; Forward : Boolean) return Natural is
         Marks : constant array (1 .. 14) of String (1 .. 3) :=
           [Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#98#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#99#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9A#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9C#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9D#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#9E#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#93#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A6#),
            ' ' & Character'Val (16#C2#) & Character'Val (16#AB#),
            ' ' & Character'Val (16#C2#) & Character'Val (16#BB#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#B9#),
            Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#BA#),
            ' ' & Character'Val (16#C2#) & Character'Val (16#A0#)];
      begin
         for M of Marks loop
            declare
               Seq : constant String := (if M (1) = ' ' then M (2 .. 3) else M);
               From : constant Integer := (if Forward then At_Byte else At_Byte - Seq'Length + 1);
            begin
               if From >= S'First and then From + Seq'Length - 1 <= S'Last
                 and then S (From .. From + Seq'Length - 1) = Seq
               then
                  return Seq'Length;
               end if;
            end;
         end loop;
         return 0;
      end Mark;
      Strip : constant String := " .,;:!?""'()[]{}<>*_-" & ASCII.LF & ASCII.HT & ASCII.CR;
      First : Positive := Selection'First;
      Last : Natural := Selection'Last;
   begin
      loop
         exit when First > Last;
         if Ada.Strings.Fixed.Index (Strip, [Selection (First)]) > 0 then
            First := First + 1;
         elsif Mark (Selection (First .. Last), First, True) > 0 then
            First := First + Mark (Selection (First .. Last), First, True);
         elsif Ada.Strings.Fixed.Index (Strip, [Selection (Last)]) > 0 then
            Last := Last - 1;
         elsif Mark (Selection (First .. Last), Last, False) > 0 then
            Last := Last - Mark (Selection (First .. Last), Last, False);
         else
            exit;
         end if;
      end loop;
      if First > Last then
         return "";
      end if;
      declare
         Cut : Natural := Natural'Min (Last, First + 99);
      begin
         while Cut < Last and then Cut >= First and then Character'Pos (Selection (Cut + 1)) in 16#80# .. 16#BF# loop
            Cut := Cut - 1;
         end loop;
         return Result : String := Selection (First .. Cut) do
            for C of Result loop
               if C in ASCII.LF | ASCII.HT | ASCII.CR then
                  C := ' ';
               end if;
            end loop;
         end return;
      end;
   end Word_Of;
end Books.Dictionaries;
