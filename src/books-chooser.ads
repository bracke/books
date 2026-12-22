with Ada.Strings.Unbounded;
with Books.Settings;

package Books.Chooser is
   type Listing is record
      Folder : Ada.Strings.Unbounded.Unbounded_String;
      Names : Settings.Paths.Vector;
      Selected : Natural := 0;
      Partial, Failed : Boolean := False;
   end record;
   --  Inspect only the requested directory. No recursion, metadata or persistent index.
   procedure Browse (Value : in out Listing; Path : String);
   function Resolve (Value : Listing; Name : String) return String;
   function First (Value : Listing; Height : Positive) return Positive;
end Books.Chooser;
