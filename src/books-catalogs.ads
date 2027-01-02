with Ada.Strings.Unbounded;
with Interfaces;
with Books.OPDS;

--  OPDS catalogue pages fetched, and publications downloaded, on a task of
--  their own, one request at a time: a newer request replaces the one
--  waiting and cancels the one running, and only the newest is answered.
--  Nothing is fetched but what the reader asked for.
package Books.Catalogs is
   use Ada.Strings.Unbounded;

   type Request_Kind is (Page, Search, Download);
   type Outcome is
     (Done,
      --  The answer was no catalogue page (Page, Search), or the catalogue
      --  has no search (Search).
      Not_A_Catalog,
      --  The server answered with an error (HTTP_Status) or not at all.
      Refused, Network_Failed,
      --  Larger than a page may be, or than Max_Download.
      Too_Large,
      --  The file could not be written, or every name for it was taken.
      Write_Failed,
      Cancelled);

   Max_Download : constant := 1_073_741_824;

   --  Who asked: each window its own number, so only it takes the answer.
   subtype Owner is Positive;

   type Answer is record
      Kind : Request_Kind := Page;
      Result : Outcome := Done;
      HTTP_Status : Natural := 0;
      --  The address asked for (a page's after any redirect: the one its
      --  own links are relative to).
      Address : Unbounded_String;
      Feed : OPDS.Feed;
      --  Where a download was written.
      Path : Unbounded_String;
   end record;

   --  The catalogues Books offers before any is added: free books whose
   --  catalogues need no account. Gutenberg's feed names an OpenSearch
   --  description it does not serve, so its search template is given here.
   Presets : constant := 2;
   subtype Preset is Positive range 1 .. Presets;
   function Preset_Name (Which : Preset) return String is
     (case Which is when 1 => "Project Gutenberg", when 2 => "Unglue.it");
   function Preset_Address (Which : Preset) return String is
     (case Which is when 1 => "https://www.gutenberg.org/ebooks.opds/",
                    when 2 => "https://unglue.it/api/opds/");
   function Preset_Search (Which : Preset) return String is
     (case Which is when 1 => "https://www.gutenberg.org/ebooks/search.opds/?query={searchTerms}", when 2 => "");

   --  Fetch the catalogue page at Address.
   procedure Open (By : Owner; Address : String);
   --  Search the catalogue: Template (OPDS.Feed.Search) with Terms, or, when
   --  Template is "", the template its OpenSearch Description names.
   procedure Search (By : Owner; Template, Description, Terms : String);
   --  Download the publication at Address into Folder, as Name or, when that
   --  is taken, Name (2), Name (3) and so on.
   procedure Download (By : Owner; Address, Folder, Name : String);
   --  Stop the request running, and forget the one waiting; with By, only
   --  when By made them.
   procedure Cancel;
   procedure Cancel (By : Owner);

   --  The newest request's answer, once, to the window that made it.
   function Take (By : Owner; Result : out Answer) return Boolean;
   function Busy return Boolean;
   --  By's request is not answered yet, and of what kind.
   function Waiting (By : Owner) return Boolean;
   function Waiting_Kind return Request_Kind;
   --  A download's bytes so far, and its whole size when the server said.
   procedure Progress (Written, Total : out Interfaces.Unsigned_64);

   --  Folder/Name if free, else the first free Name (N) for N in 2 .. 99,
   --  the number before the extension; "" when none is.
   function Free_Path (Folder, Name : String) return String;

   --  The network, replaceable for tests: a page's text and the address it
   --  came from after redirects, and a file written to Path.
   type Fetch_Access is access procedure
     (Address : String; Text, Final : out Unbounded_String; Status : out Natural; Result : out Outcome);
   type Save_Access is access procedure (Address, Path : String; Status : out Natural; Result : out Outcome);
   procedure Use_Network (Fetch : Fetch_Access; Save : Save_Access);
   procedure Fetch (Address : String; Text, Final : out Unbounded_String; Status : out Natural; Result : out Outcome);
   procedure Save (Address, Path : String; Status : out Natural; Result : out Outcome);
end Books.Catalogs;
