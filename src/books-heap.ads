with System;
with Books.Limits;

--  Every Ada allocation in the process, counted and capped.
--
--  This replaces GNAT's own System.Memory by exporting the three symbols the
--  run-time and every allocator call: __gnat_malloc, __gnat_free and
--  __gnat_realloc. So a decoder's tables, the shaper's buffers and the
--  toolkit's widgets are counted with everything else, by whichever library
--  allocated them, on every host -- where the host's own ceiling
--  (Books.Memory) holds only on Linux and Windows. Past the ceiling an
--  allocator raises Storage_Error, as it does when the memory is gone.
--
--  A block is counted at the size malloc really gave it
--  (Hostkit.Allocations), so freeing it takes back what was added: no header
--  is put in front, and a block that C code frees, or that came from C and is
--  freed here, is only miscounted, never corrupted.
--
--  The count is checked before each allocation and updated after it, both
--  atomically, so tasks allocating at the same instant can each pass the check
--  and go past the ceiling by what they asked for together.
--
--  Linked into a program by withing it. It has no elaboration code: the
--  run-time allocates before any package is elaborated.
package Books.Heap is

   type Size_T is mod System.Memory_Size;

   --  The bytes the process holds through these, and the ceiling on them.
   function Used return Limits.Size;
   function Ceiling return Limits.Size;

   --  Move the ceiling; Limits.Max_Process until moved. For tests: a lower
   --  ceiling refuses what is past it at once, and nothing already held is
   --  given back.
   procedure Set_Ceiling (Bytes : Limits.Size);

   --  Where the host holds the process to no ceiling of its own
   --  (Books.Memory), count against this one what the rest of the process
   --  holds too -- C libraries, the window system, the GPU driver -- as the
   --  host's footprint (Hostkit.Memory_Footprint) less what is counted here.
   --  It is read again every Sample_Every allocations and before each one of
   --  Large_Block or more, so a library's growth between two reads is seen
   --  late, by the next. Before a refusal the C allocator is asked to give
   --  back what it keeps of freed blocks, and the footprint read again.
   --  Off until turned on; Off again for tests.
   Sample_Every : constant := 1_024;
   Large_Block  : constant := 1_048_576;
   procedure Watch_Footprint (On : Boolean := True);

   --  What the rest of the process held at the last read: 0 unless watching.
   function Others_Held return Limits.Size;

   --  Where the host lets a program be asked before each allocation C makes
   --  (Hostkit.Foreign_Allocations, macOS), watching also has each one asked
   --  whether it fits under the ceiling with what is counted, and refused as
   --  out of memory when it does not: so C libraries are held to the ceiling
   --  too, not only seen at the next read.
   --
   --  @return Whether C's allocations are asked now.
   function Guards_Foreign return Boolean;

   --  What __gnat_malloc, __gnat_free and __gnat_realloc do, callable by
   --  name. The exported three are declared in the body: a unit that saw them
   --  beside System.Memory's own declarations would be refused for naming the
   --  same symbols twice.
   function Allocate (Size : Size_T) return System.Address;
   procedure Deallocate (Ptr : System.Address);
   function Reallocate (Ptr : System.Address; Size : Size_T) return System.Address;

end Books.Heap;
