with Ada.Strings.Unbounded;
with Interfaces;
with Hostkit.Secrets;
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
      --  The server wants a login (Answer.Login says for what).
      Needs_Login,
      Cancelled);

   --  A login asked for: the server (origin) it is for and what it calls
   --  itself, and the names the catalogue gives its fields ("" for none).
   type Login_Need is record
      Origin, Realm, User_Label, Password_Label : Unbounded_String;
      --  A login was sent and refused.
      Tried : Boolean := False;
      --  Only HTTP Basic is offered, over plain http: a password would be
      --  sent readable, so none is. Likewise an OAuth token over http.
      Insecure : Boolean := False;
      --  How: a user name and password (Basic_Way: HTTP Basic or Digest;
      --  Token_Way: for an OAuth token), or a sign-in in the web browser.
      Way : OPDS.Login_Way := OPDS.Basic_Way;
   end record;

   --  Whether a login just entered was kept in the system's keyring.
   type Remembering is (Not_Asked, Remembered, Not_Remembered);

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
      Login : Login_Need;
      Remembered : Remembering := Not_Asked;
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
   --  A login for Origin (OPDS.Origin), sent to it from now on: HTTP Basic
   --  over https, Digest where the server asks for it. The request of By's
   --  that needed it is made again, and once the login works it is kept
   --  in the system's keyring, where the next Books finds it.
   procedure Log_In (By : Owner; Origin, User, Password : String);
   --  The user name known for Origin, "" for none.
   function Known_User (Origin : String) return String;
   --  Whether a password is held for Origin: for HTTP Basic or Digest, not
   --  once it has been exchanged for an OAuth token.
   function Holds_Password (Origin : String) return Boolean;
   --  The sign-in page of Origin's catalogue opened in the web browser, for
   --  the request of By's that needed it; False where there is none or it
   --  cannot be opened. The browser's answer comes back as a link,
   --  opds://authorize/?..., to Signed_In.
   function Sign_In (By : Owner; Origin : String) return Boolean;
   --  Whether a sign-in in the browser is waited for.
   function Signing_In return Boolean;
   --  Link, the browser's answer to the sign-in waited for: its token sent
   --  from now on, and the request made again. False, with nothing done,
   --  for a link that answers no sign-in waited for.
   function Signed_In (Link : String) return Boolean;
   --  Link given to the Books waiting for it, as another Books started with
   --  it does: written to Handover_Folder. False where it cannot be.
   function Hand_Over (Link : String) return Boolean;
   --  The links handed over since, each given to Signed_In and removed.
   procedure Take_Handed_Over;
   --  The private folder links are handed over in: Folder, or Books' own
   --  (Books.Files.Directory) when Folder is "".
   procedure Use_Handover_Folder (Folder : String);
   function Handover_Folder return String;
   --  The login for Origin no longer sent, and removed from the keyring.
   procedure Forget_Login (Origin : String);
   --  Whether User and Password may be sent: not empty, at most 256 bytes,
   --  no control characters, and no colon in User (HTTP Basic joins them
   --  with one).
   function Valid_Login (User, Password : String) return Boolean is
     (User'Length in 1 .. 256 and then Password'Length in 1 .. 256
      and then (for all C of User => C >= ' ' and then C /= ':' and then C /= Character'Val (127))
      and then (for all C of Password => C >= ' ' and then C /= Character'Val (127)));
   Keyring_Service : constant String := "Books OPDS catalogue";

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

   --  What one request brought back: the HTTP status and what it means
   --  here (Done only for a 2xx), a page's text (also an error's, when it
   --  is an authentication document) and the address it came from after
   --  redirects, its media type, and the WWW-Authenticate challenges of a
   --  401, one a line.
   type Exchange is record
      Status : Natural := 0;
      Result : Outcome := Network_Failed;
      Text, Final, Media, Challenges : Unbounded_String;
      --  Its Link headers, one a line.
      Links : Unbounded_String;
   end record;

   --  The network, replaceable for tests: a page fetched, and a file written
   --  to Path, each with an Authorization value ("" for none).
   type Fetch_Access is access procedure (Address, Authorization : String; Reply : out Exchange);
   type Save_Access is access procedure (Address, Authorization, Path : String; Reply : out Exchange);
   procedure Use_Network (Fetch : Fetch_Access; Save : Save_Access);
   procedure Fetch (Address, Authorization : String; Reply : out Exchange);
   procedure Save (Address, Authorization, Path : String; Reply : out Exchange);
   --  A form (application/x-www-form-urlencoded) posted to Address, as an
   --  OAuth token is asked for.
   type Post_Access is access procedure (Address, Form : String; Reply : out Exchange);
   procedure Use_Poster (Post : Post_Access);
   procedure Post (Address, Form : String; Reply : out Exchange);
   --  The web browser, replaceable for tests: Address opened in it.
   type Browse_Access is access function (Address : String) return Boolean;
   procedure Use_Browser (Browse : Browse_Access);
   function Browse (Address : String) return Boolean;

   --  The keyring, replaceable for tests: a login kept, found and removed
   --  under an origin (Hostkit.Secrets under Keyring_Service).
   type Keep_Access is access function (Origin, Secret : String) return Hostkit.Secrets.Outcome;
   type Find_Access is access procedure
     (Origin : String; Secret : out Unbounded_String; Result : out Hostkit.Secrets.Outcome);
   type Drop_Access is access function (Origin : String) return Hostkit.Secrets.Outcome;
   procedure Use_Keyring (Keep : Keep_Access; Find : Find_Access; Drop : Drop_Access);
   function Keep (Origin, Secret : String) return Hostkit.Secrets.Outcome;
   procedure Find (Origin : String; Secret : out Unbounded_String; Result : out Hostkit.Secrets.Outcome);
   function Drop (Origin : String) return Hostkit.Secrets.Outcome;
end Books.Catalogs;
