with Books.Embedded;
with Ada.Strings.Unbounded;
with Books.Containers;
with Books.Errors;
with Books.Jobs;
with Books.Styles;
with Books.XML;

package Books.CSS is
   --  One computed style per XML node. Warnings count blocked or unsupported input.
   --  Generated holds the elements' ::before, ::after and ::first-letter
   --  boxes in document order, their content evaluated: counters, quotes
   --  and attributes as they stand where each box is.
   --  Active is the media:active-class a book's narration gives the element
   --  it reads, Playing the media:playback-active-class it gives the
   --  document's root while it plays ("" for none). Active_Paints holds,
   --  for each element with an id and for body, the paint of each element
   --  that class would change, by the full cascade; Playing_Paints the
   --  elements Playing would change: their colours, decoration, weight,
   --  slant, borders, outline, opacity and shadows. Active_Shapes and
   --  Playing_Shapes hold the styles of the elements whose layout those
   --  classes change (any property but those painted), which a chapter is
   --  styled again for while they hold. Sheet is cascaded as if element
   --  Pretend_Element had the class Active and, where Pretend_Root, the
   --  root the class Playing: so narration's classes reach as browsers
   --  apply them, inherited and all.
   --  Whether a CSS media query list holds for a page laid out at Options'
   --  width and scale (media types all and screen; an empty list holds).
   function Media_Holds (Query : String; Options : Styles.Preferences) return Boolean;

   procedure Compute
     (Book : in out Containers.Source; Path : Ada.Strings.Unbounded.Unbounded_String;
      Tree : XML.Elements.Vector; Options : Styles.Preferences; Stop : Jobs.Cancellation;
      Sheet : out Styles.Table.Vector; Fonts : out Embedded.Faces.Vector;
      Warnings : out Natural; Status : out Errors.Code; Generated : out Styles.Pseudo_Boxes.Vector;
      Active, Playing : String; Active_Paints : out Styles.Paint_Sets.Map; Playing_Paints : out Styles.Paints.Map;
      Active_Shapes : out Styles.Shape_Sets.Map; Playing_Shapes : out Styles.Shapes.Map;
      Pretend_Element : Natural := 0; Pretend_Root : Boolean := False);
end Books.CSS;
