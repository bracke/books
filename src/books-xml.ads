with Books.Containers;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Errors;
with Books.Jobs;

--  Bounded XML for package metadata. Index zero denotes no parent.
package Books.XML is
   Max_Bytes : constant := 512 * 1_024;
   subtype Text is Ada.Strings.Unbounded.Unbounded_String;
   type Attribute is record
      Name, URI, Value : Text;
   end record;
   package Attributes is new Ada.Containers.Vectors (Positive, Attribute);
   type Element is record
      Parent : Natural := 0;
      Last, Offset : Natural := 0;
      Is_Text : Boolean := False;
      Name, URI, Content : Text;
      Fields : Attributes.Vector;
   end record;
   package Elements is new Ada.Containers.Vectors (Positive, Element);

   --  Return direct elements in opening order. Content holds direct character data.
   --  Mixed preserves interleaved text nodes. Last includes the final descendant.
   --  Offset is a zero-based byte position after transcoding to UTF-8.
   --  On failure the output is empty. DTDs and external entities are forbidden.
   procedure Parse
     (Bytes : String; Stop : Jobs.Cancellation; Tree : out Elements.Vector; Status : out Errors.Code;
      Mixed : Boolean := False);
   --  Test a case-sensitive XML whitespace-separated token.
   function Token (List, Word : String) return Boolean;
   --  Read a resource as ordered XML without extracting to a host file.
   procedure Load
     (Book : in out Containers.Source; Path : String; Stop : Jobs.Cancellation;
      Tree : out Elements.Vector; Status : out Errors.Code; Mixed : Boolean := True);
   function Get (Item : Element; Name : String; URI : String := "") return String;
end Books.XML;
