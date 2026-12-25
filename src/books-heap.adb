with Hostkit.Allocations;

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

   --  Whether Bytes more would stay within the ceiling.
   function Within (Bytes : Size_T) return Boolean is
     (declare Taken : constant Count := Now; begin Taken <= Limit and then Count (Bytes) <= Limit - Taken);

   function Room (Bytes : Size_T) return Boolean is
   begin
      if Within (Bytes) then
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

   function Alloc (Size : Size_T) return System.Address is
      Wanted : constant Size_T := Size_T'Max (Size, 1);
      Block  : System.Address;
      Total  : Count with Unreferenced;
   begin
      if not Room (Wanted) then
         Refuse ("heap exhausted");
      end if;
      Block := C_Malloc (Wanted);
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
      Block := C_Realloc (Ptr, Wanted);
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
