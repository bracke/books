with Ada.Strings.Unbounded;
package Books.URIs is
   type Target (Valid : Boolean := False) is record
      case Valid is
         when True =>
            Path, Query, Fragment : Ada.Strings.Unbounded.Unbounded_String;
         when False =>
            null;
      end case;
   end record;

   --  Validate a raw UTF-8 ZIP name, including explicit directory entries.
   function Safe (Name : String) return Boolean;

   --  Only for a user-confirmed host action. Never a publication resource.
   function Web_Link (Value : String) return Boolean;

   --  Base is a canonical ZIP resource name, or empty at the root.
   --  Resolve only publication-local references. Decode escapes exactly once.
   function Resolve (Base, Reference : String) return Target;
end Books.URIs;
