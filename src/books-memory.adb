with Books.Limits;
with Hostkit.Memory_Ceiling;
package body Books.Memory is
   function Cap return Boolean is
     (Hostkit.Memory_Ceiling.Lower (Hostkit.Memory_Ceiling.Amount (Books.Limits.Max_Process)));
end Books.Memory;
