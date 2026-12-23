package body Books.XML.Entities is
   function Lookup (Name : String) return Natural is
      Key : Entity_Name := [others => ' '];
      Low : Positive := Table'First;
      High : Natural := Table'Last;
      Middle : Positive;
   begin
      if Name'Length not in 1 .. Entity_Name'Length then
         return 0;
      end if;
      Key (1 .. Name'Length) := Name;
      while Low <= High loop
         Middle := Low + (High - Low) / 2;
         if Table (Middle).Name = Key then
            return Table (Middle).Point;
         elsif Table (Middle).Name < Key then
            Low := Middle + 1;
         else
            High := Middle - 1;
         end if;
      end loop;
      return 0;
   end Lookup;
end Books.XML.Entities;
