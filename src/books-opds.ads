with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;

--  OPDS catalogues, 1.x (Atom) and 2.0 (JSON): a feed read into what Books
--  shows of it, every address made absolute against the feed's own. Nothing
--  here touches the network; Books.Catalogs fetches.
package Books.OPDS is
   use Ada.Strings.Unbounded;

   --  A feed larger than this is refused; entries past Max_Items are left out.
   Max_Feed : constant := 512 * 1_024;
   Max_Items : constant := 500;

   type Item_Kind is (Section, Publication);
   type Item is record
      Kind : Item_Kind := Section;
      Title, Author, Summary : Unbounded_String;
      --  A section's feed; a publication's file in a format Books opens
      --  (EPUB first, then comics), "" when the catalogue offers none, with
      --  its media type and its length in bytes (0 when not said).
      Address, Media : Unbounded_String;
      Size : Long_Long_Integer := 0;
   end record;
   package Item_Lists is new Ada.Containers.Vectors (Positive, Item);

   type Feed is record
      Title : Unbounded_String;
      Items : Item_Lists.Vector;
      --  The next and previous pages of the same list, and the catalogue's
      --  start; "" for none.
      Next, Previous, Start : Unbounded_String;
      --  A search address with {searchTerms} (OPDS 1) or {?query} (OPDS 2)
      --  in it, or where an OpenSearch description says what it is.
      Search, Search_Description : Unbounded_String;
      --  Entries past Max_Items were left out.
      Truncated : Boolean := False;
   end record;

   --  Text (Atom XML or OPDS 2 JSON, told by its first character) read
   --  from Base; False for anything else, the result then empty.
   function Read (Text, Base : String; Result : out Feed) return Boolean;

   --  The Atom search template of an OpenSearch description read from Base;
   --  "" when it has none.
   function Search_Template (Description, Base : String) return String;

   --  Template with Terms, percent-encoded, in place of {searchTerms} or
   --  {?query}, and its other optional parameters left out.
   function Search_Address (Template, Terms : String) return String;

   --  Reference made absolute against Base (RFC 3986, section 5.2).
   function Resolve (Base, Reference : String) return String;

   --  A media type Books opens, parameters ignored.
   function Readable (Media : String) return Boolean;

   --  A file name for a publication: its title with what a file name cannot
   --  hold replaced, cut to 100 bytes, else the address's last segment,
   --  and the media type's extension.
   function File_Name (Title, Address, Media : String) return String;
end Books.OPDS;
