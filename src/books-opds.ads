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

   --  Where an address's server is: its scheme, host and port, in lower
   --  case, without a user name or path ("" for no http or https address).
   --  A login is kept and sent for one origin only.
   function Origin (Address : String) return String;
   --  What a request for Address asks for: its path and query, "/" for none.
   function Target (Address : String) return String;

   --  What an OPDS authentication document asks for.
   --  How a catalogue's authentication document asks to log in: HTTP Basic,
   --  an OAuth token for a user name and password, or an OAuth token from a
   --  sign-in page in the web browser (the implicit flow).
   type Login_Way is (No_Way, Basic_Way, Token_Way, Browser_Way);
   type Login_Form is record
      Title, User_Label, Password_Label : Unbounded_String;
      --  It offers HTTP Basic (http://opds-spec.org/auth/basic).
      Basic : Boolean := False;
      --  The document's identifier, which the browser's answer repeats.
      Id : Unbounded_String;
      --  The first way it offers that Books has, in the catalogue's order.
      Way : Login_Way := No_Way;
      --  Its authenticate link: where a token is asked for, or the sign-in
      --  page; and where one is refreshed.
      Sign_In_Address, Refresh_Address : Unbounded_String;
   end record;
   Authentication_Media : constant String := "application/opds-authentication+json";
   --  Whether Media (parameters ignored) is an authentication document's.
   function Is_Authentication (Media : String) return Boolean;
   --  Text read as an authentication document; False for anything else.
   function Read_Authentication (Text : String; Result : out Login_Form; Base : String := "") return Boolean;
   --  The authentication document a response's Link headers (one a line)
   --  point to (rel http://opds-spec.org/auth/document), resolved against
   --  Base; "" for none.
   function Document_Link (Links, Base : String) return String;
   --  An OAuth token response (RFC 6749 5.1): the access token, of type
   --  bearer, and any refresh token; False for anything else.
   function Read_Token (Text : String; Access_Token, Refresh_Token : out Unbounded_String) return Boolean;
   --  The browser's answer to a sign-in, opds://authorize/?id=...&access_token=...&token_type=bearer (the
   --  parameters in the query or the fragment): the document's identifier and
   --  the token; False for anything else.
   function Read_Sign_In (Link : String; Id, Access_Token : out Unbounded_String) return Boolean;
   --  Name=Value, both percent-encoded as a form's fields are.
   function Form_Field (Name, Value : String) return String;
end Books.OPDS;
