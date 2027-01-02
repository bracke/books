with Ada.Text_IO;
with Ada.Streams.Stream_IO;
with Test_Media;
with Test_Video;
with Test_Math;
with Test_Damaged;
with Test_Stress;
with Test_Storage;
with Test_Exchange;
with Test_Vocabulary;
with Test_Vertical;
with Test_Comics;
with Test_OPDS;
with Test_Statistics;
with Test_Turns;
with Test_Narration;
with Test_Lookups;
with Test_Search;
with Test_Regexp;
with Test_Printing;
with Test_Reader;
with Test_Documents;
with Test_Navigation;
with Test_Publications;
with Test_XML;
with Books.URIs; use Books.URIs;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Test_Containers;
with Books.Limits; use Books.Limits;
with Books.Errors; use Books.Errors;
with Books.Types; use Books.Types;
with Ada.Command_Line;
with Ada.Directories;
with Ada.Unchecked_Deallocation;
with Books.Containers;
with Hostkit.Fs;
with Books.Files;
with Books.Budgets;
with Books.Memory;
with Books.Heap;
with System;
with GNAT.OS_Lib;
with Books.Renderer_Probe;
with Hostkit.Host;
with AUnit.Assertions; use AUnit.Assertions;
with AUnit.Reporter.Text;
with AUnit.Run;
with AUnit.Test_Caller;
with AUnit.Test_Fixtures;
with AUnit.Test_Suites;

procedure Books_Tests is
   use type AUnit.Status;
   type Context is new AUnit.Test_Fixtures.Test_Fixture with null record;
   package Caller is new AUnit.Test_Caller (Context);

   procedure Boundaries (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Assert (Fits (Size'Last - 1, 1, Size'Last), "exact");
      Assert (not Fits (Size'Last, 1, Size'Last), "overflow");
      Assert (not Fits (1, 0, 0), "overdrawn");
      for Kind in Books.Budgets.Pool loop
         declare
            use Books.Budgets;
            Max : constant Size := (case Kind is
              when Images => Image_Cache, when Fonts => Font_Cache, when Layouts => Layout_Cache,
              when Indexes => Index_Cache, when Documents => Document_Cache, when Inner_Books => Inner_Cache,
              when Snapshots => Snapshot_Cache, when Decoding => Decode_Scratch, when Reflows => Reflow_Work,
              when Searches => Search_Results, when Display => Display_Buffers);
            A, B : Lease;
         begin
            Assert (Capacity (Kind) = Max, "capacity");
            Assert (Reserve (A, Kind, Max), "exact retained budget");
            B := A;
            Assert (not Reserve (A, Kind, 1) and then Used (Kind) = Max, "shared lease lifetime");
            Assert (Reserve (B, Kind, 1) and then Used (Kind) = 1, "replace retained charge");
            Release (B);
            Assert (Used (Kind) = 0, "release gives up the charge");
         end;
         Assert (Books.Budgets.Used (Kind) = 0, "last owner releases allocation");
      end loop;
      --  The process-wide limit, in a child: a 7 GiB allocation refused once
      --  it is set, and not without it (the negative control), where the host
      --  enforces one. Windows runs only the first: committing 7 GiB without
      --  the limit depends on the runner's page file.
      if Hostkit.Host."=" (Hostkit.Host.Current, Hostkit.Host.Windows) then
         declare
            Capped : GNAT.OS_Lib.Argument_List := [new String'("--probe-memory"), new String'("capped")];
         begin
            Assert (GNAT.OS_Lib.Spawn (Ada.Command_Line.Command_Name, Capped) = 0,
                    "an allocation past the process limit refused");
            for A of Capped loop
               GNAT.OS_Lib.Free (A);
            end loop;
         end;
      elsif Hostkit.Host."=" (Hostkit.Host.Current, Hostkit.Host.Linux) then
         declare
            Self : constant String := Ada.Command_Line.Command_Name;
            Capped : GNAT.OS_Lib.Argument_List := [new String'("--probe-memory"), new String'("capped")];
            Free : GNAT.OS_Lib.Argument_List := [new String'("--probe-memory"), new String'("free")];
         begin
            Assert (GNAT.OS_Lib.Spawn (Self, Capped) = 0, "an allocation past the process limit refused");
            Assert (GNAT.OS_Lib.Spawn (Self, Free) = 0, "and made without it");
            for A of Capped loop
               GNAT.OS_Lib.Free (A);
            end loop;
            for A of Free loop
               GNAT.OS_Lib.Free (A);
            end loop;
         end;
      end if;
      Assert (Product_Fits (0, Size'Last, 0) and then Product_Fits (2, 4, 8), "product");
      Assert (not Product_Fits (2, Size'Last, Size'Last), "product overflow");
      Assert (Key (Too_Large) = "error.limit" and then Kind (Too_Large) = Limit, "diagnostic");
      Assert (not Current ((1, 1, 1), (1, 1, 2)), "stale result");
      for Value in Code loop
         declare
            Expected : constant Category :=
              (case Value is
                  when OK | Marks_Imported | Nothing_Imported => Success,
                  when Read_Error | Print_Error => IO,
                  when Unsupported_Method | Unsupported_Content | Encrypted | DRM_Protected | DRM_Adobe | DRM_LCP
                     | DRM_Apple | No_Speech | No_Sound | No_Video | Plain_Copy
                     => Unsupported,
                  when Too_Large => Limit,
                  when Stopped => Cancelled,
                  when Source_Changed => Stale,
                  when Save_Error => Persistence,
                  when Layout_Error | Window_Error => Renderer,
                  when others => Malformed);
         begin
            Assert (Kind (Value) = Expected, "category " & Key (Value));
         end;
      end loop;
   end Boundaries;

   --  Every Ada allocation is counted at what malloc gave, given back when
   --  freed, and refused past the ceiling without losing what was held.
   procedure Heap (T : in out Context) is
      pragma Unreferenced (T);
      use type System.Address;
      use type Books.Heap.Size_T;
      package H renames Books.Heap;
      type Block is array (Positive range <>) of Character;
      type Block_Access is access Block;
      MiB_1 : constant := 1_024 * 1_024;
      Kept : constant Size := H.Ceiling;
      Before : Size;
      A, B : System.Address;
      Held : Block_Access;
      Refused : Boolean;
   begin
      Assert (Kept = Max_Process, "the ceiling starts at the process limit");
      Assert (H.Used > 0, "the run-time's own allocations are counted");

      Before := H.Used;
      A := H.Allocate (MiB_1);
      Assert (A /= System.Null_Address and then H.Used >= Before + MiB_1, "an allocation is counted");
      H.Deallocate (A);
      Assert (H.Used = Before, "and given back when freed");
      H.Deallocate (System.Null_Address);
      Assert (H.Used = Before, "freeing nothing changes nothing");

      Held := new Block (1 .. MiB_1);
      Assert (H.Used >= Before + MiB_1, "an Ada allocator ends here");
      Held (1) := 'x';
      declare
         procedure Free is new Ada.Unchecked_Deallocation (Block, Block_Access);
      begin
         Free (Held);
      end;
      Assert (H.Used = Before, "and Unchecked_Deallocation gives it back");

      A := H.Allocate (0);
      Assert (A /= System.Null_Address and then H.Used > Before, "an empty block is still a block");
      H.Deallocate (A);

      begin
         A := H.Allocate (H.Size_T'Last);
         Refused := False;
      exception
         when Storage_Error => Refused := True;
      end;
      Assert (Refused and then H.Used = Before, "an object too large is refused");

      --  Past a lowered ceiling: refused, and nothing held is lost.
      H.Set_Ceiling (H.Used + 4 * MiB_1);
      begin
         Before := H.Used;
         begin
            Held := new Block (1 .. 8 * MiB_1);
            Refused := False;
         exception
            when Storage_Error => Refused := True;
         end;
         Assert (Refused and then H.Used = Before, "an allocation past the ceiling is refused");

         A := H.Allocate (MiB_1);
         Assert (H.Used >= Before + MiB_1, "one within it is made");
         A := H.Reallocate (A, 2 * MiB_1);
         Assert (A /= System.Null_Address and then H.Used >= Before + 2 * MiB_1, "a block grown within it");
         begin
            B := H.Reallocate (A, 8 * MiB_1);
            Refused := B = System.Null_Address;
         exception
            when Storage_Error => Refused := True;
         end;
         Assert (Refused and then H.Used >= Before + 2 * MiB_1, "a block grown past it is refused");
         A := H.Reallocate (A, 1_000);
         Assert (H.Used < Before + MiB_1, "a block shrunk gives back the rest");
         H.Deallocate (A);
         Assert (H.Used = Before, "and freed gives back all of it");

         A := H.Reallocate (System.Null_Address, MiB_1);
         Assert (A /= System.Null_Address and then H.Used >= Before + MiB_1, "growing nothing allocates");
         H.Deallocate (A);
         A := H.Allocate (16);
         begin
            B := H.Reallocate (A, H.Size_T'Last);
            Refused := False;
         exception
            when Storage_Error => Refused := True;
         end;
         Assert (Refused, "growing to an object too large is refused");
         H.Deallocate (A);

         --  Already past it, a block bigger than the grace is refused at once.
         H.Set_Ceiling (H.Used - 1);
         begin
            A := H.Allocate (4_097);
            Refused := False;
         exception
            when Storage_Error => Refused := True;
         end;
         Assert (Refused, "past the ceiling a block is refused");

         --  The raise that refused it took a few small blocks past the
         --  ceiling, and its task gets no more than eight; then even a byte is
         --  refused, and raising that refusal works too.
         declare
            Given : Natural := 0;
            Taken : array (1 .. 9) of System.Address := [others => System.Null_Address];
         begin
            Refused := False;
            for Index in Taken'Range loop
               begin
                  Taken (Index) := H.Allocate (1);
                  Given := Given + 1;
               exception
                  when Storage_Error =>
                     Refused := True;
                     exit;
               end;
            end loop;
            for Block of Taken loop
               H.Deallocate (Block);
            end loop;
            Assert (Refused and then Given in 1 .. 7,
                    "past the ceiling only what the raise left of the grace:" & Given'Image);
         end;
      exception
         when others =>
            H.Set_Ceiling (Kept);
            raise;
      end;
      H.Set_Ceiling (Kept);
      Assert (H.Ceiling = Kept, "the ceiling put back");

      --  Watching the footprint, as on macOS: memory C takes and writes counts
      --  against the ceiling from the next read, and stops counting once freed.
      declare
         function C_Malloc (Size : H.Size_T) return System.Address
           with Import, Convention => C, External_Name => "malloc";
         function C_Memset (Block : System.Address; Value : Integer; Size : H.Size_T) return System.Address
           with Import, Convention => C, External_Name => "memset";
         procedure C_Free (Block : System.Address)
           with Import, Convention => C, External_Name => "free";

         Outside : constant := 128 * MiB_1;
         C_Block : System.Address;

         --  Whether a block of Bytes is given now.
         function Fits (Bytes : H.Size_T) return Boolean is
            Given : System.Address;
         begin
            Given := H.Allocate (Bytes);
            H.Deallocate (Given);
            return True;
         exception
            when Storage_Error => return False;
         end Fits;

         --  Apple silicon's footprint keeps counting what C freed (CI).
         Apple_Silicon : constant Boolean :=
           Hostkit.Host."=" (Hostkit.Host.Current, Hostkit.Host.MacOS) and then Hostkit.Host.Machine_Name = "arm64";

         --  Write Bytes C took, so the host really gives them.
         procedure Take (Bytes : H.Size_T := Outside) is
         begin
            C_Block := C_Malloc (Bytes);
            Assert (C_Block /= System.Null_Address and then C_Memset (C_Block, 1, Bytes) = C_Block,
                    "C took no memory");
         end Take;
      begin
         Assert (H.Others_Held = 0, "nothing outside is counted until watched");
         if Hostkit.Host."=" (Hostkit.Host.Current, Hostkit.Host.MacOS) then
            --  macOS will not hold the process to the limit, so Books does.
            Assert (not Books.Memory.Cap and then H.Others_Held > 0,
                    "the cap turns watching on where it cannot hold");
            H.Watch_Footprint (False);
         end if;
         H.Watch_Footprint;
         Assert (H.Guards_Foreign = Hostkit.Host."=" (Hostkit.Host.Current, Hostkit.Host.MacOS),
                 "only macOS asks before each allocation C makes");

         --  C takes memory under the process limit; with the ceiling then
         --  lowered to 64 MiB past what was last read, a large block reads
         --  the footprint again and is refused.
         Take;
         H.Set_Ceiling (H.Used + H.Others_Held + 64 * MiB_1);
         Assert (not Fits (2 * MiB_1), "memory C took is counted when a large block is asked for");
         C_Free (C_Block);
         Assert (Apple_Silicon or else Fits (2 * MiB_1), "and no longer once C freed it");

         --  Small blocks read the footprint every Sample_Every allocations;
         --  the refusals above left this task a few blocks of grace past it.
         H.Set_Ceiling (Kept);
         --  Twice as much: Apple silicon's allocator would hand back the block
         --  freed above, which its footprint still counts, so no more shows.
         Take (2 * Outside);
         H.Set_Ceiling (H.Used + H.Others_Held + 64 * MiB_1);
         declare
            Taken : array (1 .. 2 * H.Sample_Every) of System.Address := [others => System.Null_Address];
            Given : Natural := 0;
         begin
            Refused := False;
            for Index in Taken'Range loop
               begin
                  Taken (Index) := H.Allocate (16);
                  Given := Given + 1;
               exception
                  when Storage_Error =>
                     Refused := True;
                     exit;
               end;
            end loop;
            for Block of Taken loop
               H.Deallocate (Block);
            end loop;
            Assert (Refused and then Given >= 1, "small blocks see memory C took within a read or two:" & Given'Image);
         end;
         C_Free (C_Block);

         --  Where C is asked first, it is refused past the ceiling itself.
         if H.Guards_Foreign then
            Assert (Apple_Silicon or else Fits (2 * MiB_1), "the footprint read again without what C freed");
            H.Set_Ceiling (H.Used + H.Others_Held + 64 * MiB_1);
            C_Block := C_Malloc (Outside);
            Assert (C_Block = System.Null_Address, "C asking past the ceiling is refused");
            C_Block := C_Malloc (MiB_1);
            Assert (C_Block /= System.Null_Address, "and given what fits");
            C_Free (C_Block);
            H.Set_Ceiling (Kept);
         end if;

         H.Watch_Footprint (False);
         Assert (H.Others_Held = 0 and then not H.Guards_Foreign, "nothing outside is counted once watching stops");
         H.Set_Ceiling (Kept);
         Take;
         Assert (Fits (2 * MiB_1), "unwatched, memory C took is not counted");
         C_Free (C_Block);
      exception
         when others =>
            H.Watch_Footprint (False);
            H.Set_Ceiling (Kept);
            raise;
      end;
   end Heap;

   procedure Archives (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Containers;
   end Archives;

   procedure References (T : in out Context) is
      pragma Unreferenced (T);
      Base : constant String := "OEBPS/text/chapter.xhtml";
      Link : constant Target := Resolve (Base, "../images/a%20b.png?v=3#p%31");
      procedure Reject (Ref : String) is
      begin
         Assert (not Resolve (Base, Ref).Valid, Ref);
      end Reject;
   begin
      Assert (Link.Valid and then Link.Path = "OEBPS/images/a b.png"
              and then Link.Query = "v=3" and then Link.Fragment = "p1", "components");
      Assert (Resolve (Base, "#p").Path = Base, "same chapter");
      Assert (Resolve ("", "content.opf").Path = "content.opf", "root");
      Assert (Resolve (Base, "../.././x").Path = "x", "parent");
      Assert (Resolve (Base, "?q").Query = "q", "query");
      --  As EPUB parses a URL against the container root: parent segments
      --  past it stay at the root, and a path-absolute one starts there.
      Assert (Resolve (Base, "../../../x").Path = "x" and then Resolve (Base, "../../../../a/x").Path = "a/x",
              "parent segments stop at the container root");
      Assert (Resolve (Base, "/x").Path = "x" and then Resolve (Base, "/a/../b/x#f").Path = "b/x"
              and then Resolve (Base, "/a/../b/x#f").Fragment = "f", "path-absolute from the container root");
      Reject ("/");
      Reject ("/a/");
      Reject ("/..");
      Reject ("//host/x");
      Reject ("%2e%2E/x");
      Reject ("a%2fb");
      Reject ("a%5Cb");
      Reject ("a%00");
      Reject ("a%FF");
      Reject ("x%");
      Reject ("x%ZZ");
      Assert (not Safe ("") and then not Safe ("\x") and then not Safe ([1 => Character'Val (255)]), "unsafe");
      Assert (not Resolve ("../book", "a").Valid and then not Resolve ("", "#").Valid, "invalid base");
      Reject ("%C0%AF");
      Reject ("file:///etc/passwd");
      Reject ("C:/x");
      Reject ("//host");
      Reject ("x//y");
      Reject ("x/");
      Reject ("..");
      Reject ("https://example.org");
      Assert (Web_Link ("https://example.org/a%20b?q=3&x=4#test") and then Web_Link ("HTTP://a-b.org"), "web");
      Assert (not Web_Link ("file:///tmp/a") and then not Web_Link ("javascript:alert(1)")
              and then not Web_Link ("https://") and then not Web_Link ("http:///x")
              and then not Web_Link ("https://example.org@bad.org") and then not Web_Link ("https://a%40b")
              and then not Web_Link ("http://a./x") and then not Web_Link ("https://a..b")
              and then not Web_Link ("https://-a") and then not Web_Link ("https://a-/x")
              and then not Web_Link ("https://a/b%xy") and then not Web_Link ("https://a/b%")
              and then not Web_Link ("https://a/b" & ASCII.LF) and then not Web_Link ("https://a/b c"),
              "only plain HTTP(S) links");
      Reject (String'(1 .. Max_Path + 1 => 'a'));
   end References;

   procedure Metadata (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_XML;
   end Metadata;

   procedure Packages (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Publications;
   end Packages;

   procedure Navigation (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Navigation;
   end Navigation;

   procedure Documents (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Documents;
   end Documents;

   procedure Reader (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Reader;
      Test_Turns;
      Test_Narration;
      Test_Vertical;
      Test_Comics;
   end Reader;

   procedure Search (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Search;
      Test_Regexp;
      Test_Lookups;
      Test_OPDS;
   end Search;

   procedure Printing (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Printing;
   end Printing;

   procedure Storage (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Storage;
      Test_Exchange;
      Test_Vocabulary;
      Test_Statistics;
   end Storage;

   procedure Media (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Media;
      Test_Video;
   end Media;

   procedure Formulas (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Math;
   end Formulas;

   procedure Damaged (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Damaged;
   end Damaged;

   procedure Stress (T : in out Context) is
      pragma Unreferenced (T);
   begin
      Test_Stress;
   end Stress;

   function Suite return AUnit.Test_Suites.Access_Test_Suite is
      S : constant AUnit.Test_Suites.Access_Test_Suite := AUnit.Test_Suites.New_Suite;
   begin
      S.Add_Test (Caller.Create ("limits", Boundaries'Access));
      S.Add_Test (Caller.Create ("heap", Heap'Access));
      S.Add_Test (Caller.Create ("EPUB containers", Archives'Access));
      S.Add_Test (Caller.Create ("internal references", References'Access));
      S.Add_Test (Caller.Create ("metadata XML", Metadata'Access));
      S.Add_Test (Caller.Create ("OPF packages", Packages'Access));
      S.Add_Test (Caller.Create ("navigation", Navigation'Access));
      S.Add_Test (Caller.Create ("XHTML and CSS", Documents'Access));
      S.Add_Test (Caller.Create ("reader and Guikit submissions", Reader'Access));
      S.Add_Test (Caller.Create ("normalized primary spine search", Search'Access));
      S.Add_Test (Caller.Create ("printing", Printing'Access));
      S.Add_Test (Caller.Create ("reading state and annotations", Storage'Access));
      S.Add_Test (Caller.Create ("image aspect and fallbacks", Media'Access));
      S.Add_Test (Caller.Create ("MathML formulas", Formulas'Access));
      S.Add_Test (Caller.Create ("damaged and hostile books", Damaged'Access));
      S.Add_Test (Caller.Create ("layout and loader stress", Stress'Access));
      return S;
   end Suite;

   function Run is new AUnit.Run.Test_Runner_With_Status (Suite);
   Reporter : AUnit.Reporter.Text.Text_Reporter;
begin
   --  Snapshots too large for memory go in the build's own folder, not the
   --  user's cache.
   Books.Containers.Set_Snapshot_Folder (Ada.Directories.Compose (Ada.Directories.Full_Name ("obj"), "snapshots"));
   if Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--probe-short-write" then
      declare
         Dir : constant String := Hostkit.Fs.Create_Temporary_Directory ("books-short-write");
         Path : constant String := Dir & "/state";
      begin
         if Dir = "" then
            raise Program_Error with "no scratch directory";
         end if;
         if not Books.Files.Write (Path, "old") or else
           Books.Files.Write (Path, String'(1 .. 4_096 => 'x'), Replace => True)
           or else Books.Files.Read (Path) /= "old"
         then
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         end if;
         Ada.Directories.Delete_File (Path);
         --  A leaked temporary file must fail this non-recursive removal.
         Ada.Directories.Delete_Directory (Dir);
      end;
   elsif Ada.Command_Line.Argument_Count = 2 and then Ada.Command_Line.Argument (1) = "--probe-memory" then
      --  Status 0 where a 7 GiB allocation is refused with the limit set
      --  (capped) and made without it (free).
      declare
         type Block is array (Long_Long_Integer range <>) of Character;
         type Block_Access is access Block;
         Capped : constant Boolean := Ada.Command_Line.Argument (2) = "capped";
         Made : Boolean;
      begin
         --  The host's ceiling alone: Books.Heap's would refuse it too.
         Books.Heap.Set_Ceiling (Size'Last);
         if Capped and then not Books.Memory.Cap then
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
         begin
            declare
               Big : constant Block_Access := new Block (1 .. 7 * 1_024 * 1_024 * 1_024);
            begin
               Made := Big'Length > 0;
            end;
         exception
            when Storage_Error => Made := False;
         end;
         if Made = Capped then
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         end if;
      end;
   elsif Ada.Command_Line.Argument_Count = 1
     and then Ada.Command_Line.Argument (1) = Books.Renderer_Probe.Probe_Argument
   then
      --  The child Books.Renderer_Probe.Safe asks, as Books itself answers.
      Books.Renderer_Probe.Run_Probe;
   elsif Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--probe-abort" then
      --  A child that ends as MoltenVK ends one on some Macs.
      GNAT.OS_Lib.OS_Abort;
   elsif Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--probe-hang" then
      --  A child whose driver never returns.
      delay 120.0;
   elsif Ada.Command_Line.Argument_Count = 2 and then Ada.Command_Line.Argument (1) = "--probe-disk-full" then
      --  In a directory of a small filesystem of its own (tools/bin/check_disk_full
      --  mounts one): saved state, the filesystem then filled, a replacement and a
      --  new file refused with the old bytes kept and nothing left behind, and a
      --  replacement saved again once there is room.
      declare
         package IO renames Ada.Streams.Stream_IO;
         Dir : constant String := Ada.Command_Line.Argument (2);
         Path : constant String := Dir & "/state";
         Filler : constant String := Dir & "/filler";
         File : IO.File_Type;
         Full : Boolean := False;
         procedure Fail (Why : String) is
         begin
            Ada.Text_IO.Put_Line ("FAIL disk-full: " & Why);
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         end Fail;
         function Entries return Natural is
            Search : Ada.Directories.Search_Type;
            Item : Ada.Directories.Directory_Entry_Type;
            Count : Natural := 0;
         begin
            Ada.Directories.Start_Search (Search, Dir, "", [Ada.Directories.Ordinary_File => True, others => False]);
            while Ada.Directories.More_Entries (Search) loop
               Ada.Directories.Get_Next_Entry (Search, Item);
               Count := Count + 1;
            end loop;
            Ada.Directories.End_Search (Search);
            return Count;
         end Entries;
      begin
         if not Books.Files.Write (Path, "old") then
            Fail ("no first save");
            return;
         end if;
         IO.Create (File, IO.Out_File, Filler);
         for Chunk in reverse 0 .. 12 loop
            loop
               begin
                  IO.Write (File, Ada.Streams.Stream_Element_Array'
                    (1 .. Ada.Streams.Stream_Element_Offset (2 ** Chunk) => 0));
                  IO.Flush (File);
               exception
                  when IO.Device_Error | IO.Use_Error =>
                     Full := True;
                     exit;
               end;
            end loop;
         end loop;
         begin
            IO.Close (File);
         exception
            when IO.Device_Error | IO.Use_Error => null;
         end;
         if not Full then
            Fail ("the filesystem never filled");
         elsif Books.Files.Write (Path, String'(1 .. 100_000 => 'x'), Replace => True) then
            Fail ("a replacement saved on a full filesystem");
         elsif Books.Files.Read (Path) /= "old" then
            Fail ("the old state lost");
         elsif Books.Files.Write (Dir & "/new", String'(1 .. 100_000 => 'x')) then
            Fail ("a new file saved on a full filesystem");
         elsif Entries /= 2 then
            Fail ("files left behind:" & Entries'Image);
         else
            Ada.Directories.Delete_File (Filler);
            if not Books.Files.Write (Path, "new", Replace => True) or else Books.Files.Read (Path) /= "new" then
               Fail ("no save once there was room");
            else
               Ada.Text_IO.Put_Line ("PASS disk-full");
            end if;
         end if;
      end;
   elsif Ada.Command_Line.Argument_Count = 2 and then Ada.Command_Line.Argument (1) = "--probe-writer" then
      declare
         Owner : Books.Files.Owner;
      begin
         if not Books.Files.Acquire (Owner, Ada.Command_Line.Argument (2)) then
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Exit_Status (73));
         end if;
      end;
   elsif Run (Reporter) /= AUnit.Success then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Books_Tests;
