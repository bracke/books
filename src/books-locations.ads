with Ada.Strings.Unbounded;
with Books.Documents;
with Books.Types;

package Books.Locations is
   use Ada.Strings.Unbounded;
   type Anchor is record
      Spine : Types.Occurrence_ID := 1;
      Path, ID, Prefix, Suffix : Unbounded_String;
      Node, Scalar, Offset : Natural := 0;
      --  Offset in the book's own text (Documents.Own_Text), which Prefix and
      --  Suffix quote, so generated content changing leaves it in place.
      --  Negative: captured before it was kept, Prefix and Suffix quoting
      --  Visible.
      Text_Offset : Integer := -1;
      --  Its EPUB CFI in the chapter, what follows "!" (CFI.Local).
      Local_CFI : Unbounded_String;
      Side : Types.Affinity := Types.After;
   end record;
   --  Caller supplies a UTF-8 boundary. The containing state carries the publication hash.
   function Capture (Doc : Documents.Chapter; Offset : Natural; Side : Types.Affinity := Types.After) return Anchor;
   function Resolve (Doc : Documents.Chapter; Value : Anchor) return Integer;
end Books.Locations;
