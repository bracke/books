with Books.Heap;
with Books.Limits;
with Hostkit.Memory_Ceiling;
package body Books.Memory is
   function Cap return Boolean is
   begin
      if Hostkit.Memory_Ceiling.Lower (Hostkit.Memory_Ceiling.Amount (Books.Limits.Max_Process)) then
         return True;
      end if;
      --  The host will not hold the process to it (macOS): Books.Heap holds
      --  every allocation to it, the rest of the process's counted with them.
      Books.Heap.Watch_Footprint;
      return False;
   end Cap;
end Books.Memory;
