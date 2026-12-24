with Books.Limits;
with Hostkit.Limits;
package body Books.Memory is
   function Cap return Boolean is
      use Hostkit.Limits;
      use type Amount;
      Wanted : constant Amount := Amount (Books.Limits.Max_Process);
      Current : Amount;
   begin
      if not Applies (Data_Size) or else not Limit (Data_Size, Soft, Current) then
         return False;
      elsif Current <= Wanted then
         return True;
      end if;
      return Set_Limit (Data_Size, Soft, Wanted) and then Limit (Data_Size, Soft, Current) and then Current <= Wanted;
   end Cap;
end Books.Memory;
