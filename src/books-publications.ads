with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Containers;
with Books.Errors;
with Books.Jobs;
with Books.Types;

package Books.Publications is
   use Ada.Strings.Unbounded;
   subtype Text is Unbounded_String;
   type Item is record
      Path, Media_Type, Properties, Fallback : Text;
   end record;
   package Manifest_Maps is new Ada.Containers.Ordered_Maps (Text, Item);
   type Chapter is record
      ID : Types.Occurrence_ID;
      Reference : Text;
      Linear : Boolean;
   end record;
   package Chapters is new Ada.Containers.Vectors (Positive, Chapter);

   type Publication is record
      ID : Types.Publication_ID := [others => 0];
      Package_Path, Version, Title, Creator, Language, Identifier : Text;
      Navigation, NCX : Text;
      RTL : Boolean := False;
      Alternatives : Natural := 0;
      Missing_Images : Natural := 0;
      Manifest : Manifest_Maps.Map;
      Spine : Chapters.Vector;
   end record;

   --  Build an independent snapshot of metadata and reading order.
   --  The caller keeps Book for lazy resource reads. A failure clears Result.
   procedure Load
     (Book : in out Containers.Source; Stop : Jobs.Cancellation;
      Result : out Publication; Status : out Errors.Code; Allow_Missing_Images : Boolean := False);
end Books.Publications;
