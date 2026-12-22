with Books.Embedded;
with Ada.Strings.Unbounded;
with Books.Containers;
with Books.Errors;
with Books.Jobs;
with Books.Styles;
with Books.XML;

package Books.CSS is
   --  One computed style per XML node. Warnings count blocked or unsupported input.
   procedure Compute
     (Book : in out Containers.Source; Path : Ada.Strings.Unbounded.Unbounded_String;
      Tree : XML.Elements.Vector; Options : Styles.Preferences; Stop : Jobs.Cancellation;
      Sheet : out Styles.Table.Vector; Fonts : out Embedded.Faces.Vector;
      Warnings : out Natural; Status : out Errors.Code);
end Books.CSS;
