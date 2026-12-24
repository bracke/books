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
   --  Whether a CSS media query list holds for a page laid out at Options'
   --  width and scale (media types all and screen; an empty list holds).
   function Media_Holds (Query : String; Options : Styles.Preferences) return Boolean;

   procedure Compute
     (Book : in out Containers.Source; Path : Ada.Strings.Unbounded.Unbounded_String;
      Tree : XML.Elements.Vector; Options : Styles.Preferences; Stop : Jobs.Cancellation;
      Sheet : out Styles.Table.Vector; Fonts : out Embedded.Faces.Vector;
      Warnings : out Natural; Status : out Errors.Code; Generated : out Styles.Pseudo_Boxes.Vector);
end Books.CSS;
