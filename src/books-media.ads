with Imagelib;
with Books.Budgets;
with Ada.Containers.Ordered_Maps;
with Books.Containers;
with Books.Errors;
with Books.Jobs;
with Guikit.Shared_Bytes;

package Books.Media is
   type Picture is record
      Reservation : Budgets.Lease;
      Width, Height : Natural := 0;
      Pixels : Guikit.Shared_Bytes.Bytes;
      --  An SVG drawing's links, in its pixels: what a click there follows.
      Links : Imagelib.Link_Areas.Vector;
   end record;
   package Pictures is new Ada.Containers.Ordered_Maps (Positive, Picture);
   --  Decode only publication-local bytes. The immutable RGBA output is shared with the drawing adapter.
   --  Side: the longest side it is decoded at, at most; a smaller raster
   --  keeps its size, and an SVG is drawn at that fit.
   procedure Decode
     (Book : in out Containers.Source; Path : String; Stop : Jobs.Cancellation; Result : out Picture;
      Status : out Errors.Code; Side : Positive := 768);
   --  Decode an image held in memory, at most 8 MiB of it.
   procedure Decode_Data
     (Bytes : String; Stop : Jobs.Cancellation; Result : out Picture; Status : out Errors.Code;
      Side : Positive := 768);
end Books.Media;
