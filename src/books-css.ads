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
   --  Active_Ink and Active_Paper are the color and background-color of the
   --  rules whose selector is the class Active alone, or an element name
   --  with it: the media:active-class a book's narration gives the element
   --  it reads (empty for none, and when Active is empty).
   --  Whether a CSS media query list holds for a page laid out at Options'
   --  width and scale (media types all and screen; an empty list holds).
   function Media_Holds (Query : String; Options : Styles.Preferences) return Boolean;

   procedure Compute
     (Book : in out Containers.Source; Path : Ada.Strings.Unbounded.Unbounded_String;
      Tree : XML.Elements.Vector; Options : Styles.Preferences; Stop : Jobs.Cancellation;
      Sheet : out Styles.Table.Vector; Fonts : out Embedded.Faces.Vector;
      Warnings : out Natural; Status : out Errors.Code; Generated : out Styles.Pseudo_Boxes.Vector;
      Active : String; Active_Ink, Active_Paper : out Ada.Strings.Unbounded.Unbounded_String);
end Books.CSS;
