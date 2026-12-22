with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Publications;
with Books.Jobs;
with Books.Containers;
with Books.Errors;
with Books.Types;

package Books.Navigation is
   type Section is (Contents, Landmarks, Pages);
   type Link is record
      Parent : Natural := 0;
      Label, Path, Fragment : Ada.Strings.Unbounded.Unbounded_String;
      Occurrence : Types.Occurrence_ID := 1;
      Accessible : Boolean := False;
   end record;
   package Links is new Ada.Containers.Vectors (Positive, Link);
   type Sections is array (Section) of Links.Vector;
   type Guide is record
      Lists : Sections;
      Broken : Natural := 0;
      Used_Spine : Boolean := False;
      Warning : Errors.Code := Errors.OK;
   end record;

   --  Read nested links in source order. Parent indexes the same list, zero at the root.
   --  A repeated target chooses its first occurrence, including non-linear chapters.
   procedure Load
     (Book : in out Containers.Source; P : Publications.Publication; Stop : Jobs.Cancellation;
      Result : out Guide; Status : out Errors.Code);
end Books.Navigation;
