with Books.Errors;
with Books.Jobs;

package Books.Search is
   type Options is record
      Match_Case : Boolean := False;
      Match_Accents : Boolean := True;
   end record;
   type Span is record
      First, Limit : Natural := 0;
   end record;
   --  Scan logical UTF-8 once, passing over NUL bytes. Return the nearest match beyond Cursor and the
   --  first candidate after wrapping. Empty spans mean no match in that direction.
   procedure Scan
     (Content, Query : String; Cursor : Natural; Backwards : Boolean;
      Stop : Jobs.Cancellation; Result, Wrapped : out Span; Status : out Errors.Code;
      Settings : Options := (others => <>);
      On_Match : access procedure (Value : Span) := null);
end Books.Search;
