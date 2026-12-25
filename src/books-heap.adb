with Interfaces.C;

with Hostkit.Allocations;
with Hostkit.Foreign_Allocations;
with Hostkit.Memory_Footprint;

package body Books.Heap is

   use type System.Address;

   function Alloc (Size : Size_T) return System.Address
     with Export, Convention => C, External_Name => "__gnat_malloc";
   procedure Free (Ptr : System.Address)
     with Export, Convention => C, External_Name => "__gnat_free";
   function Realloc (Ptr : System.Address; Size : Size_T) return System.Address
     with Export, Convention => C, External_Name => "__gnat_realloc";

   --  Bytes held, counted modulo 2 ** 64 so a block freed here that was
   --  never counted can take the count below zero and back without a check
   --  failing inside an allocator. Above Limits.Size'Last reads as below zero.
   type Count is mod 2 ** 64 with Size => 64, Atomic;

   Held  : aliased Count := 0;
   Limit : Count := Count (Limits.Max_Process);

   --  Whether the footprint is read, what it showed past Held when last read,
   --  and the allocations since, counted to time the next read.
   Watching  : Boolean := False with Atomic;
   Rest_Held : Count := 0 with Atomic;
   Calls     : aliased Count := 0;

   --  GCC's own atomics, as GNAT's run-time uses them: no call, no lock.
   function Add_Fetch (Ptr : access Count; Value : Count; Model : Integer := 5) return Count
     with Import, Convention => Intrinsic, External_Name => "__atomic_add_fetch_8";

   --  What is held, with a count below zero read as nothing.
   function Now return Count is
     (declare Value : constant Count := Held; begin (if Value > Count (Limits.Size'Last) then 0 else Value));

   function C_Malloc (Size : Size_T) return System.Address
     with Import, Convention => C, External_Name => "malloc";
   function C_Realloc (Ptr : System.Address; Size : Size_T) return System.Address
     with Import, Convention => C, External_Name => "realloc";
   procedure C_Free (Ptr : System.Address)
     with Import, Convention => C, External_Name => "free";

   --  Raising Storage_Error allocates: GNAT puts each exception occurrence on
   --  the heap. Refused again, that raise would raise, and so on until the
   --  stack ran out. So a refusal gives the task that raises it a few small
   --  blocks past the ceiling, enough for the raise and its message. Per task
   --  (thread-local), and set rather than added to, so a task that keeps
   --  asking takes no more than Grace_Blocks of Grace_Size past it at once.
   Grace_Blocks : constant := 8;
   Grace_Size   : constant := 4_096;
   Grace : Natural := 0 with Thread_Local_Storage;

   procedure Refuse (Message : String) with No_Return;
   procedure Refuse (Message : String) is
   begin
      Grace := Grace_Blocks;
      raise Storage_Error with Message;
   end Refuse;

   function Block_Size (Ptr : System.Address) return Count is
     (Count (Hostkit.Allocations.Usable_Size (Ptr)));

   --  Whether Bytes more would stay within the ceiling, with what the rest of
   --  the process held at the last read.
   function Within (Bytes : Size_T) return Boolean is
     (declare
         Taken : constant Count := Now;
         Rest  : constant Count := Rest_Held;
      begin
         Taken <= Limit and then Rest <= Limit - Taken and then Count (Bytes) <= Limit - Taken - Rest);

   --  Read the footprint again: what it shows past Held is what the rest of
   --  the process holds. Kept as it was when the host cannot tell.
   procedure Sample is
      Value : Hostkit.Memory_Footprint.Amount;
   begin
      if Hostkit.Memory_Footprint.Current (Value) then
         declare
            Mine : constant Count := Now;
         begin
            Rest_Held := (if Count (Value) > Mine then Count (Value) - Mine else 0);
         end;
      end if;
   end Sample;

   --  Read the footprint again when it is due: every Sample_Every
   --  allocations, and before each of Large_Block or more.
   procedure Sample_When_Due (Bytes : Size_T) is
   begin
      if Watching
        and then (Bytes >= Large_Block or else Add_Fetch (Calls'Access, 1) mod Sample_Every = 0)
      then
         Sample;
      end if;
   end Sample_When_Due;

   --  Whether Bytes more fit; when watching and they do not, after the C
   --  allocator has given back what it kept of freed blocks and the
   --  footprint is read again, since those still counted as held.
   function Fits (Bytes : Size_T) return Boolean is
   begin
      if Within (Bytes) then
         return True;
      elsif not Watching then
         return False;
      end if;
      Hostkit.Memory_Footprint.Give_Back;
      Sample;
      return Within (Bytes);
   end Fits;

   --  What the allocator asks before each allocation C makes, where the host
   --  lets it (Hostkit.Foreign_Allocations): within the ceiling, with no
   --  grace, since C is told no by a null and raises nothing. Not asked of
   --  this program's own, which are checked here first and reach malloc
   --  between Begin_Unasked and End_Unasked. It uses no thread-local storage:
   --  on macOS a thread's first use of it allocates, and so would come back
   --  here, as CI's windowless smokes hung there.
   function Admit (Bytes : Interfaces.C.size_t) return Boolean with Convention => C;
   function Admit (Bytes : Interfaces.C.size_t) return Boolean is
   begin
      Sample_When_Due (Size_T (Bytes));
      return Fits (Size_T (Bytes));
   end Admit;

   --  Hostkit.Foreign_Allocations asks Admit from now on, where it can.
   Guarding : Boolean := False with Atomic;

   function Room (Bytes : Size_T) return Boolean is
   begin
      Sample_When_Due (Bytes);
      if Fits (Bytes) then
         return True;
      elsif Grace > 0 and then Bytes <= Grace_Size then
         Grace := Grace - 1;
         return True;
      end if;
      return False;
   end Room;

   function Used return Limits.Size is (Limits.Size (Now));

   function Ceiling return Limits.Size is (Limits.Size (Limit));

   procedure Set_Ceiling (Bytes : Limits.Size) is
   begin
      Limit := Count (Bytes);
   end Set_Ceiling;

   procedure Watch_Footprint (On : Boolean := True) is
   begin
      Watching := On;
      if On then
         Sample;
         Guarding := Hostkit.Foreign_Allocations.Install (Admit'Access);
      else
         if Guarding then
            Guarding := not Hostkit.Foreign_Allocations.Install (null);
         end if;
         Rest_Held := 0;
      end if;
   end Watch_Footprint;

   function Others_Held return Limits.Size is (Limits.Size (Rest_Held));

   function Guards_Foreign return Boolean is (Guarding);

   function Alloc (Size : Size_T) return System.Address is
      Wanted : constant Size_T := Size_T'Max (Size, 1);
      Block  : System.Address;
      Total  : Count with Unreferenced;
   begin
      if not Room (Wanted) then
         Refuse ("heap exhausted");
      end if;
      Hostkit.Foreign_Allocations.Begin_Unasked;
      Block := C_Malloc (Wanted);
      Hostkit.Foreign_Allocations.End_Unasked;
      if Block = System.Null_Address then
         Refuse ("heap exhausted");
      end if;
      Total := Add_Fetch (Held'Access, Block_Size (Block));
      return Block;
   end Alloc;

   --  A null Ptr holds nothing (Hostkit.Allocations) and free takes it.
   procedure Free (Ptr : System.Address) is
      Total : Count with Unreferenced;
   begin
      Total := Add_Fetch (Held'Access, -Block_Size (Ptr));
      C_Free (Ptr);
   end Free;

   function Realloc (Ptr : System.Address; Size : Size_T) return System.Address is
      Wanted : constant Size_T := Size_T'Max (Size, 1);
      Before : Count;
      Block  : System.Address;
      Total  : Count with Unreferenced;
   begin
      --  A null Ptr holds nothing, and realloc of null allocates.
      Before := Block_Size (Ptr);
      --  Checked before the block moves: once realloc has moved it, raising
      --  would lose the only pointer to it.
      if Wanted > Size_T (Before) and then not Room (Wanted - Size_T (Before)) then
         Refuse ("heap exhausted");
      end if;
      Hostkit.Foreign_Allocations.Begin_Unasked;
      Block := C_Realloc (Ptr, Wanted);
      Hostkit.Foreign_Allocations.End_Unasked;
      if Block = System.Null_Address then
         Refuse ("heap exhausted");
      end if;
      Total := Add_Fetch (Held'Access, Block_Size (Block) - Before);
      return Block;
   end Realloc;

   function Allocate (Size : Size_T) return System.Address is (Alloc (Size));

   procedure Deallocate (Ptr : System.Address) is
   begin
      Free (Ptr);
   end Deallocate;

   function Reallocate (Ptr : System.Address; Size : Size_T) return System.Address is (Realloc (Ptr, Size));

end Books.Heap;
