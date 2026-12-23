with Books.Documents;
with Books.Publications;
with Books.Types;

--  EPUB Canonical Fragment Identifiers (EPUB CFI 1.1).
--
--  A CFI names a place by its path through the package document and,
--  after "!", through a content document: element children by even
--  indices (2, 4, ...), the text between them by odd ones, and a final
--  character offset in UTF-16 code units of the DOM's text, as reading
--  systems count it. An element step carries the element's ID as an
--  assertion, which wins where the steps no longer fit.
--
--  Generated content (::before and ::after) is not in the DOM, so steps and
--  offsets pass over it; a ::first-letter box's letter is part of its text.
package Books.CFI is
   --  The content-document path, what follows "!", to Offset in Doc's
   --  Visible ("/4[body01]/10[para05]/3:10"); empty for an empty chapter.
   --  Side Before adds the side bias assertion ;s=b.
   function Local (Doc : Documents.Chapter; Offset : Natural; Side : Types.Affinity := Types.After) return String;

   --  "epubcfi(/6/4[idref]!Local)", the CFI of Local in occurrence Spine.
   function Point (P : Publications.Publication; Spine : Types.Occurrence_ID; Local : String) return String;

   --  The range "epubcfi(Parent,Start,End)" from local path First to
   --  Limit, both in occurrence Spine; the point First where they are equal.
   function Span (P : Publications.Publication; Spine : Types.Occurrence_ID; First, Limit : String) return String;

   --  Whether a fragment is a CFI: "epubcfi(...)".
   function Is_CFI (Fragment : String) return Boolean is
     (Fragment'Length > 9 and then Fragment (Fragment'First .. Fragment'First + 7) = "epubcfi("
      and then Fragment (Fragment'Last) = ')');

   --  The occurrence a CFI's package steps name (its start's, for a range),
   --  by the itemref's position or its idref assertion; 0 for none, and for
   --  a CFI without "!".
   function Occurrence (P : Publications.Publication; Fragment : String) return Natural;

   --  The offset in Doc's Visible a CFI names (its start, for a range): the
   --  steps after its last "!", or all of them when it has none. -1 where
   --  they name nothing in Doc.
   function Resolve (Doc : Documents.Chapter; Fragment : String) return Integer;
end Books.CFI;
