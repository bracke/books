with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Interfaces;
with Hostkit.Secrets;
with Http_Client.Auth;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Catalogs;
with Books.OPDS; use Books.OPDS;
with Books.Localization;
with Books.Rendering;
with Fixtures;

--  OPDS catalogues: Atom and JSON feeds read from tests/fixtures/opds, the
--  addresses in them made absolute, search templates filled in, file names
--  made, and the worker answering through a network that is only data.
procedure Test_OPDS is
   use type Books.Catalogs.Outcome, Books.Catalogs.Request_Kind, Books.Catalogs.Remembering;
   use type Hostkit.Secrets.Outcome;

   function Read_File (Path : String) return String is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      Open (F, In_File, Path);
      declare
         Data : String (1 .. Natural (Size (F)));
      begin
         String'Read (Stream (F), Data);
         Close (F);
         return Data;
      end;
   end Read_File;

   procedure Same (Got, Expected, Because : String) is
   begin
      Assert (Got = Expected, Because & ": got '" & Got & "', expected '" & Expected & "'");
   end Same;

   Base : constant String := "http://a/b/c/d;p?q";
begin
   --  RFC 3986, 5.4: the normal and abnormal examples.
   Same (Resolve (Base, "g:h"), "g:h", "a scheme of its own");
   Same (Resolve (Base, "g"), "http://a/b/c/g", "a name beside the base");
   Same (Resolve (Base, "./g"), "http://a/b/c/g", "./ taken off");
   Same (Resolve (Base, "g/"), "http://a/b/c/g/", "a folder");
   Same (Resolve (Base, "/g"), "http://a/g", "from the root");
   Same (Resolve (Base, "//g"), "http://g", "another host");
   Same (Resolve (Base, "?y"), "http://a/b/c/d;p?y", "a query alone");
   Same (Resolve (Base, "g?y"), "http://a/b/c/g?y", "a name and its query");
   Same (Resolve (Base, "#s"), "http://a/b/c/d;p?q#s", "a fragment alone");
   Same (Resolve (Base, "g#s"), "http://a/b/c/g#s", "a name and its fragment");
   Same (Resolve (Base, ""), "http://a/b/c/d;p?q", "nothing is the base");
   Same (Resolve (Base, "."), "http://a/b/c/", "this folder");
   Same (Resolve (Base, ".."), "http://a/b/", "the one above");
   Same (Resolve (Base, "../g"), "http://a/b/g", "beside the one above");
   Same (Resolve (Base, "../../g"), "http://a/g", "two up");
   Same (Resolve (Base, "../../../g"), "http://a/g", "never above the root");
   Same (Resolve (Base, "/./g"), "http://a/g", "a dot from the root");
   Same (Resolve (Base, "g."), "http://a/b/c/g.", "a dot in a name stays");
   Same (Resolve (Base, "./g/."), "http://a/b/c/g/", "a dot at the end");
   Same (Resolve (Base, "g/../h"), "http://a/b/c/h", "in and out again");
   Same (Resolve (Base, "g;x=1/../y"), "http://a/b/c/y", "parameters are a segment");
   Same (Resolve ("https://host", "feed.xml"), "https://host/feed.xml", "a host with no path");
   Same (Resolve ("https://host/a/", "{?query}"), "https://host/a/{?query}", "a template's braces stay");

   --  Search templates.
   Same (Search_Address ("https://x/s?q={searchTerms}&p={startPage?}", "sea & sky"),
         "https://x/s?q=sea%20%26%20sky&p=", "terms encoded, optional parameters left out");
   Same (Search_Address ("https://x/search{?query}", Character'Val (16#C3#) & Character'Val (16#85#)),
         "https://x/search?query=%C3%85", "OPDS 2's {?query}");
   Same (Search_Address ("https://x/s?a=1{&query}", "b"), "https://x/s?a=1&query=b", "{&query} after a query");
   Same (Search_Address ("https://x/s?q={searchTerms", "b"), "https://x/s?q={searchTerms", "an open brace is text");
   Same (Search_Template (Read_File ("fixtures/opds/osd.xml"), "https://search.example.org/osd.xml"),
         "https://search.example.org/find?q={searchTerms}&page={startPage?}", "the Atom template, made absolute");
   Same (Search_Template ("<OpenSearchDescription xmlns=""http://a9.com/-/spec/opensearch/1.1/"">"
                          & "<Url type=""text/html"""
                          & " template=""https://h/q={searchTerms}""/></OpenSearchDescription>", "https://h/"),
         "https://h/q={searchTerms}", "another type when there is no Atom one");
   Same (Search_Template ("<html/>", "https://h/"), "", "no description");
   Same (Search_Template ("<OpenSearchDescription/>", "https://h/"), "", "a description with no template");

   --  Formats Books opens, and names for their files.
   Assert (Readable ("application/epub+zip") and then Readable ("Application/EPUB+zip; charset=x")
           and then Readable ("application/x-cbr") and then not Readable ("application/pdf")
           and then not Readable (""), "the formats Books opens");
   Same (File_Name ("The Lighthouse: Keeper?", "https://h/get/1.epub", "application/epub+zip"),
         "The Lighthouse Keeper.epub", "what a file name cannot hold replaced");
   Same (File_Name ("", "https://h/get/keeper.cbz?x=1", "application/vnd.comicbook+zip"), "keeper.cbz",
         "the address's last segment, its extension not doubled");
   Same (File_Name ("", "https://h/", "application/x-cb7"), "book.cb7", "nothing to go by");
   Same (File_Name (".hidden.", "https://h/x", "application/x-cbt"), "hidden.cbt", "no dot at the ends");
   Same (File_Name ("Ratt", "x", "application/vnd.comicbook-rar"), "Ratt.cbr", "a RAR comic");
   declare
      A_Umlaut : constant String := Character'Val (16#C3#) & Character'Val (16#A4#);
      Long : constant String := [1 .. 99 => 'a'] & A_Umlaut & A_Umlaut;
      Name : constant String := File_Name (Long, "x", "application/epub+zip");
   begin
      Same (Name, [1 .. 99 => 'a'] & ".epub", "cut at 100 bytes, not inside a character");
      Same (File_Name ([1 .. 98 => 'a'] & A_Umlaut & A_Umlaut, "x", "application/epub+zip"),
            [1 .. 98 => 'a'] & A_Umlaut & ".epub", "a character ending at 100 bytes kept");
   end;

   --  An Atom feed.
   declare
      F : Feed;
   begin
      Assert (Read (Read_File ("fixtures/opds/root.xml"), "https://cat.example.org/opds/root.xml", F), "Atom read");
      Same (To_String (F.Title), "Harbour Library", "the feed's title");
      Same (To_String (F.Next), "https://cat.example.org/opds/root.xml?page=2&sort=new", "the next page");
      Same (To_String (F.Previous), "https://cat.example.org/opds/root.xml?page=0", "the previous page");
      Same (To_String (F.Start), "https://cat.example.org/opds/", "the start");
      Same (To_String (F.Search_Description), "https://search.example.org/osd.xml", "the search description");
      Same (To_String (F.Search), "", "no template of its own");
      Assert (Natural (F.Items.Length) = 5, "an entry leading nowhere left out, got" & F.Items.Length'Image);
      declare
         Popular : Item renames F.Items (1);
         Keeper : Item renames F.Items (2);
         Paid : Item renames F.Items (3);
         Kindle : Item renames F.Items (4);
         Related : Item renames F.Items (5);
      begin
         Assert (Popular.Kind = Section, "a subsection is a section");
         Same (To_String (Popular.Address), "https://cat.example.org/opds/popular.xml", "its feed");
         Same (To_String (Popular.Summary), "The most read books.", "its text content");
         Assert (Keeper.Kind = Publication, "acquisitions make a publication");
         Same (To_String (Keeper.Address), "https://cat.example.org/get/keeper.epub", "EPUB before a comic");
         Same (To_String (Keeper.Media), "application/epub+zip", "its type without parameters");
         Assert (Keeper.Size = 1234, "its length");
         Same (To_String (Keeper.Author), "Ada Harbour", "the first author");
         Same (To_String (Keeper.Summary), "A quiet story & a storm.", "HTML summary as plain text");
         Assert (Paid.Kind = Publication and then Length (Paid.Address) = 0, "a book to buy is not downloaded");
         Assert (Kindle.Kind = Publication and then Length (Kindle.Address) = 0, "no format Books opens");
         Same (To_String (Kindle.Summary), "First line. Second line.", "XHTML content's text");
         Assert (Related.Kind = Section, "a related feed is a section");
         Same (To_String (Related.Address), "https://cat.example.org/author/7.xml", "not the entry document");
      end;
   end;

   --  An OPDS 2 feed.
   declare
      F : Feed;
   begin
      Assert (Read (ASCII.LF & Read_File ("fixtures/opds/home.json"), "https://cat.example.org/home.json", F),
              "JSON read");
      Same (To_String (F.Title), "Harbour Catalog", "its title");
      Same (To_String (F.Next), "https://cat.example.org/home.json?page=2", "rel as a list");
      Same (To_String (F.Search), "https://cat.example.org/search{?query}", "a templated search");
      Assert (Natural (F.Items.Length) = 4, "navigation, publication, group, got" & F.Items.Length'Image);
      Assert (F.Items (1).Kind = Section, "navigation is a section");
      Same (To_String (F.Items (1).Address), "https://cat.example.org/new.json", "made absolute");
      Same (To_String (F.Items (2).Title), "Tide Tables", "a publication's title");
      Same (To_String (F.Items (2).Author), "Ada Harbour, Bo Keel", "its authors, objects and names");
      Same (To_String (F.Items (2).Address), "https://cat.example.org/get/tide.epub", "EPUB, not the one to buy");
      Assert (F.Items (2).Size = 4096, "its length from properties");
      Same (To_String (F.Items (2).Summary), "Charts & times.", "the description as plain text");
      Same (To_String (F.Items (3).Title), "Classics", "a group's page under its title");
      Same (To_String (F.Items (3).Address), "https://cat.example.org/classics.json", "the group's own page");
      Same (To_String (F.Items (4).Author), "C. Mast", "an author as a name");
      Assert (Length (F.Items (4).Address) = 0, "a PDF is not downloaded");
   end;

   --  Not feeds.
   declare
      F : Feed;
      function Refused (Text : String) return Boolean is
         G : Feed;
      begin
         G.Title := To_Unbounded_String ("old");
         return not Read (Text, "https://h/", G) and then G.Items.Is_Empty and then Length (G.Title) = 0;
      end Refused;
   begin
      Assert (Refused (Read_File ("fixtures/opds/page.html")), "an HTML page");
      Assert (Refused (""), "nothing");
      Assert (Refused ("{""title"": 1}"), "JSON that is no feed");
      Assert (Refused ("[1, 2]"), "a JSON list");
      Assert (Refused ("<rss/>"), "another kind of XML");
      Assert (Refused ([1 .. Max_Feed + 1 => ' ']), "too large");
      declare
         One : constant String := "<entry xmlns=""http://www.w3.org/2005/Atom""><title>One</title><link rel="""
           & "http://opds-spec.org/acquisition"" type=""application/epub+zip"" href=""one.epub""/></entry>";
      begin
         Assert (Read (One & [1 .. Max_Feed - One'Length => ' '], "https://h/", F), "a feed of the largest size");
         Assert (Refused (One & [1 .. Max_Feed + 1 - One'Length => ' ']), "a feed one byte larger");
      end;
      --  A section's link: subsection first, else one with no rel, else
      --  another catalogue link; never the entry's own (self).
      declare
         Cat : constant String := " type=""application/atom+xml;profile=opds-catalog;kind=navigation""";
         function Section_Of (Links : String) return String is
            G : Feed;
         begin
            Assert (Read ("<feed xmlns=""http://www.w3.org/2005/Atom""><title>T</title><entry><title>S</title>"
                          & Links & "</entry></feed>", "https://h/", G), "a feed of one section");
            return (if G.Items.Is_Empty then "none" else To_String (G.Items (1).Address));
         end Section_Of;
      begin
         Same (Section_Of ("<link" & Cat & " href=""plain.xml""/><link rel=""subsection""" & Cat
               & " href=""sub.xml""/>"), "https://h/sub.xml", "a subsection before a link with no rel");
         Same (Section_Of ("<link rel=""related""" & Cat & " href=""rel.xml""/><link" & Cat & " href=""plain.xml""/>"),
               "https://h/plain.xml", "a link with no rel before another");
         Same (Section_Of ("<link rel=""self""" & Cat & " href=""self.xml""/><link rel=""related""" & Cat
               & " href=""rel.xml""/>"), "https://h/rel.xml", "never its own link");
         Same (Section_Of ("<link rel=""self""" & Cat & " href=""self.xml""/>"), "none", "an entry only of itself");
      end;
      Assert (Read ("<entry xmlns=""http://www.w3.org/2005/Atom""><title>One</title><link rel="""
                    & "http://opds-spec.org/acquisition"" type=""application/epub+zip"" href=""one.epub""/></entry>",
                    "https://h/e/", F) and then Natural (F.Items.Length) = 1
              and then To_String (F.Items (1).Address) = "https://h/e/one.epub", "an entry document alone");
   end;

   --  Past Max_Items.
   declare
      Text : Unbounded_String := To_Unbounded_String ("<feed xmlns=""http://www.w3.org/2005/Atom"">");
      F : Feed;
   begin
      for I in 1 .. Max_Items + 3 loop
         Append (Text, "<entry><title>T</title><link rel=""subsection"" type=""application/atom+xml"" href=""s""/>"
                 & "</entry>");
      end loop;
      Append (Text, "</feed>");
      Assert (Read (To_String (Text), "https://h/", F) and then Natural (F.Items.Length) = Max_Items
              and then F.Truncated, "entries past the limit left out and said so");
   end;
   declare
      Text : Unbounded_String := To_Unbounded_String ("{""metadata"": {""title"": ""T""}, ""navigation"": [");
      F : Feed;
   begin
      for I in 1 .. Max_Items + 3 loop
         Append (Text, (if I > 1 then ", " else "") & "{""href"": ""s"", ""title"": ""S""}");
      end loop;
      Append (Text, "]}");
      Assert (Read (To_String (Text), "https://h/", F) and then Natural (F.Items.Length) = Max_Items
              and then F.Truncated, "OPDS 2 entries past the limit left out and said so");
   end;

   --  Free names in the downloads folder.
   declare
      Folder : constant String := "obj/opds-downloads";
   begin
      if Ada.Directories.Exists (Folder) then
         Ada.Directories.Delete_Tree (Folder);
      end if;
      Ada.Directories.Create_Path (Folder);
      Same (Books.Catalogs.Free_Path (Folder, "a.epub"), Folder & "/a.epub", "a free name");
      Fixtures.Write (Folder & "/a.epub", "x");
      Fixtures.Write (Folder & "/a (2).epub", "x");
      Same (Books.Catalogs.Free_Path (Folder, "a.epub"), Folder & "/a (3).epub", "the number before the extension");
      Fixtures.Write (Folder & "/plain", "x");
      Same (Books.Catalogs.Free_Path (Folder, "plain"), Folder & "/plain (2)", "a name with no extension");
      Same (Books.Catalogs.Free_Path ("", "a.epub"), "", "no folder");
      for N in 3 .. 99 loop
         Fixtures.Write (Folder & "/a (" & Ada.Strings.Unbounded.To_String
                           (Trim (To_Unbounded_String (N'Image), Ada.Strings.Left)) & ").epub", "x");
      end loop;
      Same (Books.Catalogs.Free_Path (Folder, "a.epub"), "", "every name taken");
   end;

   --  The browser's rows, and the answers it takes in.
   declare
      use type Books.Rendering.Mode;
      package R renames Books.Rendering;
      V : R.View;
      Opened : Unbounded_String;
      Got : Books.Catalogs.Answer;
      function Text (Key : String) return String renames Books.Localization.Text;
      Arrow : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#BA#);
      Dash : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#94#);
   begin
      V.Input := R.Catalog;
      Assert (R.Catalog_Listing (V) and then R.Catalog_Rows (V) = Books.Catalogs.Presets, "Books' own catalogues");
      V.Preferences.Catalogs.Append ("https://x.example/opds");
      Assert (R.Catalog_Rows (V) = Books.Catalogs.Presets + 1, "and one added");
      Same (R.Catalog_Caption (V, 1), "Project Gutenberg", "a catalogue of Books' own by its name");
      Same (R.Catalog_Caption (V, Books.Catalogs.Presets + 1), "https://x.example/opds", "one added by its address");
      Assert (Books.Catalogs.Preset_Address (2) /= "" and then Books.Catalogs.Preset_Search (2) = ""
              and then Books.Catalogs.Preset_Name (2) /= "", "the second catalogue has no search of its own");

      --  A page: shown, its search description kept, nothing opened.
      Assert (Read (Read_File ("fixtures/opds/root.xml"), "https://cat.example.org/opds/root.xml", Got.Feed), "read");
      Got.Kind := Books.Catalogs.Page;
      Got.Result := Books.Catalogs.Done;
      Got.Address := To_Unbounded_String ("https://cat.example.org/opds/root.xml");
      V.Selected := 3;
      R.Catalog_Answer (V, Got, Opened);
      Assert (not R.Catalog_Listing (V) and then Length (Opened) = 0 and then V.Selected = 1
              and then V.Catalog_Back.Is_Empty and then not V.Catalog_Failed, "a page shown");
      Same (To_String (V.Catalog_Description), "https://search.example.org/osd.xml", "its search description");
      Assert (R.Catalog_Rows (V) = 5, "its entries");
      Same (R.Catalog_Caption (V, 1), Arrow & " Popular", "a section");
      Same (R.Catalog_Caption (V, 2), "The Lighthouse Keeper  " & Dash & " Ada Harbour  "
            & Books.Localization.Text ("status.size", "kb", "2"), "a publication, its author and size");
      Same (R.Catalog_Caption (V, 3), "A Paid Book  (" & Text ("catalog.no_format") & ")", "one Books cannot fetch");

      --  Forward: the page before kept for Backspace, at most 100.
      for I in 1 .. 102 loop
         V.Catalog_Forward := True;
         R.Catalog_Answer (V, Got, Opened);
      end loop;
      Assert (V.Catalog_Back.Last_Index = 100 and then not V.Catalog_Forward, "the pages before, at most 100");

      --  A page with a search template of its own: that one is used.
      Assert (Read (Read_File ("fixtures/opds/home.json"), "https://cat.example.org/home.json", Got.Feed), "read");
      R.Catalog_Answer (V, Got, Opened);
      Same (To_String (V.Catalog_Template), "https://cat.example.org/search{?query}", "the page's own search");
      Assert (Length (V.Catalog_Description) = 0, "no description then");
      Same (R.Catalog_Caption (V, 4), "Old Sails  " & Dash & " C. Mast  (" & Text ("catalog.no_format") & ")",
            "a publication without a size");
      --  A description later does not replace a template.
      Assert (Read (Read_File ("fixtures/opds/root.xml"), "https://cat.example.org/opds/root.xml", Got.Feed), "read");
      R.Catalog_Answer (V, Got, Opened);
      Assert (Length (V.Catalog_Template) > 0 and then Length (V.Catalog_Description) = 0, "the template kept");

      --  What went wrong, said.
      declare
         procedure Says (Result : Books.Catalogs.Outcome; Kind : Books.Catalogs.Request_Kind; Expected : String) is
         begin
            Got.Result := Result;
            Got.Kind := Kind;
            Got.HTTP_Status := 404;
            V.Announcement := Null_Unbounded_String;
            R.Catalog_Answer (V, Got, Opened);
            Same (To_String (V.Catalog_Status), Expected, Result'Image & " " & Kind'Image);
            Assert (V.Catalog_Failed = (Expected /= ""), "failed when something is said");
            Assert (To_String (V.Announcement) = Expected, "told a screen reader too");
            Assert (Length (Opened) = 0, "nothing opened");
         end Says;
      begin
         Says (Books.Catalogs.Refused, Books.Catalogs.Page, Books.Localization.Text ("catalog.refused", "code", "404"));
         Says (Books.Catalogs.Network_Failed, Books.Catalogs.Page, Text ("catalog.network"));
         Says (Books.Catalogs.Too_Large, Books.Catalogs.Page, Text ("catalog.too_large"));
         Says (Books.Catalogs.Not_A_Catalog, Books.Catalogs.Page, Text ("catalog.not_catalog"));
         Says (Books.Catalogs.Not_A_Catalog, Books.Catalogs.Search, Text ("catalog.no_search"));
         Says (Books.Catalogs.Cancelled, Books.Catalogs.Page, "");
         Got.Result := Books.Catalogs.Write_Failed;
         Got.Kind := Books.Catalogs.Download;
         R.Catalog_Answer (V, Got, Opened);
         Assert (V.Catalog_Failed and then Length (V.Catalog_Status) > 0, "a book not written");
      end;

      --  A book downloaded: opened, the browser left, where it went said.
      Got.Result := Books.Catalogs.Done;
      Got.Kind := Books.Catalogs.Download;
      Got.Path := To_Unbounded_String ("/tmp/x/Keeper.epub");
      V.Input := R.Catalog_Search;
      R.Catalog_Answer (V, Got, Opened);
      Same (To_String (Opened), "/tmp/x/Keeper.epub", "the book to open");
      Assert (V.Input = R.Reading and then not V.Catalog_Failed, "back to reading");
      Same (To_String (V.Catalog_Status), Books.Localization.Text ("catalog.saved", "path", "/tmp/x/Keeper.epub"),
            "where it went");
      V.Input := R.Recents;
      R.Catalog_Answer (V, Got, Opened);
      Assert (V.Input = R.Recents, "another prompt is left as it is");

      --  The rows shown keep the selected one in view.
      V.Height := 600;
      V.Selected := 1;
      Assert (R.Catalog_First (V) = 1, "from the top");
      V.Selected := 400;
      Assert (R.Catalog_First (V) > 1 and then R.Catalog_First (V) <= 400, "scrolled to the selected one");
   end;

   --  The real network, only when BOOKS_NETWORK_TESTS is 1: the catalogues
   --  Books offers read, Project Gutenberg's searched and a book fetched.
   if Ada.Environment_Variables.Value ("BOOKS_NETWORK_TESTS", "") = "1" then
      declare
         Text, Final : Unbounded_String;
         Status : Natural;
         Result : Books.Catalogs.Outcome;
         F : Feed;
         Folder : constant String := "obj/opds-network";
         procedure Get (Address : String; Text, Final : out Unbounded_String; Status : out Natural;
                        Result : out Books.Catalogs.Outcome) is
            Reply : Books.Catalogs.Exchange;
         begin
            Books.Catalogs.Fetch (Address, "", Reply);
            Text := Reply.Text;
            Final := Reply.Final;
            Status := Reply.Status;
            Result := Reply.Result;
         end Get;
         procedure Put (Address, Path : String; Status : out Natural; Result : out Books.Catalogs.Outcome) is
            Reply : Books.Catalogs.Exchange;
         begin
            Books.Catalogs.Save (Address, "", Path, Reply);
            Status := Reply.Status;
            Result := Reply.Result;
         end Put;
      begin
         Get (Books.Catalogs.Preset_Address (1), Text, Final, Status, Result);
         Assert (Result = Books.Catalogs.Done and then Read (To_String (Text), To_String (Final), F)
                 and then not F.Items.Is_Empty, "Gutenberg's catalogue read, status" & Status'Image);
         Get (Books.Catalogs.Preset_Address (2), Text, Final, Status, Result);
         Assert (Result = Books.Catalogs.Done and then Read (To_String (Text), To_String (Final), F)
                 and then not F.Items.Is_Empty, "Unglue.it's catalogue read, status" & Status'Image
                 & Result'Image & Length (Text)'Image);
         Get (Search_Address (Books.Catalogs.Preset_Search (1), "austen pride"), Text, Final, Status, Result);
         Assert (Result = Books.Catalogs.Done and then Read (To_String (Text), To_String (Final), F)
                 and then not F.Items.Is_Empty, "searched");
         Get (To_String (F.Items (1).Address), Text, Final, Status, Result);
         Assert (Result = Books.Catalogs.Done and then Read (To_String (Text), To_String (Final), F), "a book's page");
         for It of F.Items loop
            if It.Kind = Publication and then Length (It.Address) > 0 then
               if Ada.Directories.Exists (Folder) then
                  Ada.Directories.Delete_Tree (Folder);
               end if;
               Ada.Directories.Create_Path (Folder);
               declare
                  Path : constant String := Books.Catalogs.Free_Path
                    (Folder, File_Name (To_String (It.Title), To_String (It.Address), To_String (It.Media)));
               begin
                  Put (To_String (It.Address), Path, Status, Result);
                  Assert (Result = Books.Catalogs.Done and then Natural (Ada.Directories.Size (Path)) > 1000,
                          "the book downloaded to " & Path & ", status" & Status'Image);
               end;
               exit;
            end if;
         end loop;
         Put ("https://www.gutenberg.org/no-such-book.epub", Folder & "/none.epub", Status, Result);
         Assert (Result = Books.Catalogs.Refused and then Status = 404
                 and then not Ada.Directories.Exists (Folder & "/none.epub"), "a missing book leaves nothing");
      end;
   end if;

   --  The worker, through a network that is only data.
   declare
      procedure Old_Fetch (Address : String; Text, Final : out Unbounded_String; Status : out Natural;
                           Result : out Books.Catalogs.Outcome) is
      begin
         Final := To_Unbounded_String (Address);
         Text := Null_Unbounded_String;
         Status := 200;
         Result := Books.Catalogs.Done;
         if Address = "https://cat.example.org/opds/root.xml" then
            Text := To_Unbounded_String (Read_File ("fixtures/opds/root.xml"));
         elsif Address = "https://cat.example.org/moved" then
            --  Redirected: its links are relative to where it ended.
            Final := To_Unbounded_String ("https://cat.example.org/opds/root.xml");
            Text := To_Unbounded_String (Read_File ("fixtures/opds/root.xml"));
         elsif Address = "https://search.example.org/osd.xml" then
            Text := To_Unbounded_String (Read_File ("fixtures/opds/osd.xml"));
         elsif Address = "https://search.example.org/find?q=sea%20sky&page=" then
            Text := To_Unbounded_String (Read_File ("fixtures/opds/home.json"));
         elsif Address in "https://cat.example.org/slow-a" | "https://cat.example.org/slow-b" then
            --  Slow, to be overtaken: each its own title.
            delay 0.4;
            Text := To_Unbounded_String
              ("<feed xmlns=""http://www.w3.org/2005/Atom""><title>" & Address (Address'Last) & "</title></feed>");
         elsif Address = "https://cat.example.org/page.html" then
            Text := To_Unbounded_String (Read_File ("fixtures/opds/page.html"));
         else
            Status := 404;
            Result := Books.Catalogs.Refused;
         end if;
      end Old_Fetch;
      procedure Fetch (Address, Authorization : String; Reply : out Books.Catalogs.Exchange) is
         pragma Unreferenced (Authorization);
      begin
         Reply := (others => <>);
         Old_Fetch (Address, Reply.Text, Reply.Final, Reply.Status, Reply.Result);
      end Fetch;
      procedure Old_Save (Address, Path : String; Status : out Natural; Result : out Books.Catalogs.Outcome) is
      begin
         Status := 200;
         Result := Books.Catalogs.Done;
         if Address = "https://cat.example.org/get/keeper.epub" then
            Fixtures.Write (Path, "EPUB bytes");
         else
            Status := 404;
            Result := Books.Catalogs.Refused;
         end if;
      end Old_Save;
      procedure Save (Address, Authorization, Path : String; Reply : out Books.Catalogs.Exchange) is
         pragma Unreferenced (Authorization);
      begin
         Reply := (others => <>);
         Old_Save (Address, Path, Reply.Status, Reply.Result);
      end Save;
      Folder : constant String := "obj/opds-downloads";
      A : Books.Catalogs.Answer;
      procedure Wait (Because : String) is
      begin
         for I in 1 .. 500 loop
            exit when Books.Catalogs.Take (1, A);
            delay 0.01;
            Assert (I < 500, Because & ": no answer");
         end loop;
      end Wait;
      Written, Total : Interfaces.Unsigned_64;
   begin
      Books.Catalogs.Use_Network (Fetch'Unrestricted_Access, Save'Unrestricted_Access);
      Books.Catalogs.Open (1, "https://cat.example.org/moved");
      Assert (not Books.Catalogs.Waiting (2), "no other window waits");
      Wait ("a page");
      Assert (not Books.Catalogs.Waiting (1), "answered");
      Assert (A.Kind = Books.Catalogs.Page and then A.Result = Books.Catalogs.Done, "the page read");
      Same (To_String (A.Address), "https://cat.example.org/opds/root.xml", "the address it came from");
      Same (To_String (A.Feed.Items (1).Address), "https://cat.example.org/opds/popular.xml",
            "relative to where it ended");
      Books.Catalogs.Open (1, "https://cat.example.org/page.html");
      Wait ("not a catalogue");
      Assert (A.Result = Books.Catalogs.Not_A_Catalog, "an HTML page is no catalogue");
      Books.Catalogs.Open (1, "https://cat.example.org/gone");
      Wait ("refused");
      Assert (A.Result = Books.Catalogs.Refused and then A.HTTP_Status = 404, "the server's error kept");
      Books.Catalogs.Search (1, "", "https://search.example.org/osd.xml", "sea sky");
      Wait ("a search");
      Assert (A.Kind = Books.Catalogs.Search and then A.Result = Books.Catalogs.Done
              and then To_String (A.Feed.Title) = "Harbour Catalog", "searched through the description");
      Books.Catalogs.Search (1, "", "https://cat.example.org/page.html", "x");
      Wait ("a search with no template");
      Assert (A.Result = Books.Catalogs.Not_A_Catalog, "no template in what the description was");
      Books.Catalogs.Search (1, "", "https://cat.example.org/gone", "x");
      Wait ("a search whose description is gone");
      Assert (A.Result = Books.Catalogs.Refused, "the description refused");
      Books.Catalogs.Search (1, "https://search.example.org/find?q={searchTerms}&page={startPage?}", "", "sea sky");
      Wait ("a search by its template");
      Assert (A.Result = Books.Catalogs.Done, "searched by the template given");
      Books.Catalogs.Download (1, "https://cat.example.org/get/keeper.epub", Folder, "Keeper.epub");
      Wait ("a download");
      Assert (A.Kind = Books.Catalogs.Download and then A.Result = Books.Catalogs.Done, "downloaded");
      Same (To_String (A.Path), Folder & "/Keeper.epub", "where it went");
      Same (Read_File (Folder & "/Keeper.epub"), "EPUB bytes", "what was written");
      Books.Catalogs.Download (1, "https://cat.example.org/get/keeper.epub", Folder, "Keeper.epub");
      Wait ("a second download");
      Same (To_String (A.Path), Folder & "/Keeper (2).epub", "the first copy kept");
      Books.Catalogs.Download (1, "https://cat.example.org/get/keeper.epub", Folder, "a.epub");
      Wait ("a download with no name free");
      Assert (A.Result = Books.Catalogs.Write_Failed, "no name free");
      Books.Catalogs.Download (1, "https://cat.example.org/get/missing.epub", Folder, "Missing.epub");
      Wait ("a missing download");
      Assert (A.Result = Books.Catalogs.Refused, "a missing file refused");
      --  Another window's request is not this one's to take or cancel.
      Books.Catalogs.Open (2, "https://cat.example.org/opds/root.xml");
      Books.Catalogs.Cancel (1);
      for I in 1 .. 500 loop
         exit when not Books.Catalogs.Busy;
         delay 0.01;
      end loop;
      Assert (not Books.Catalogs.Take (1, A), "not the other window's answer");
      Assert (Books.Catalogs.Take (2, A) and then A.Result = Books.Catalogs.Done, "its own, not cancelled by another");
      Assert (Books.Catalogs.Waiting_Kind = Books.Catalogs.Page, "what was asked");
      --  Overtaken: the answer to the first never comes, only the second's.
      Books.Catalogs.Open (1, "https://cat.example.org/slow-a");
      delay 0.05;
      Books.Catalogs.Open (1, "https://cat.example.org/slow-b");
      delay 0.6;
      Assert (not Books.Catalogs.Take (1, A), "the overtaken request not answered");
      Wait ("the one after it");
      Same (To_String (A.Feed.Title), "b", "the later request answered");
      --  Cancelled: the answer never comes.
      Books.Catalogs.Open (1, "https://cat.example.org/opds/root.xml");
      Books.Catalogs.Cancel;
      for I in 1 .. 100 loop
         exit when not Books.Catalogs.Busy;
         delay 0.01;
      end loop;
      Assert (not Books.Catalogs.Busy and then not Books.Catalogs.Take (1, A), "a cancelled request not answered");
      Books.Catalogs.Progress (Written, Total);
      Books.Catalogs.Use_Network (Books.Catalogs.Fetch'Access, Books.Catalogs.Save'Access);
   end;

   --  Where a login goes: the origin of an address, and what a request asks.
   Same (Origin ("https://Cat.Example.org:8443/opds/root.xml?x=1#y"), "https://cat.example.org:8443", "an origin");
   Same (Origin ("http://reader:pw@lib.example/feed"), "http://lib.example", "no user name in it");
   Same (Origin ("HTTPS://lib.example"), "https://lib.example", "a server alone");
   Same (Origin ("ftp://lib.example/x"), "", "no web address");
   Same (Origin ("https://"), "", "no server");
   Same (Target ("https://lib.example/opds/a b?x=1&y=2#frag"), "/opds/a b?x=1&y=2", "path and query");
   Same (Target ("https://lib.example"), "/", "the root");
   Same (Target ("https://lib.example?q=1"), "/?q=1", "a query alone");
   Same (Target ("https://lib.example#top"), "/", "a fragment is not asked for");
   Same (Target ("no address"), "/", "nothing");
   Assert (Is_Authentication ("application/opds-authentication+json; charset=utf-8")
           and then Is_Authentication ("application/vnd.opds.authentication.v1.0+json")
           and then not Is_Authentication ("application/json"), "authentication documents");
   declare
      Form : Login_Form;
   begin
      Assert (Read_Authentication ("{""title"": ""  Harbour   Library "", ""authentication"": [{""type"": "
              & """http://opds-spec.org/auth/oauth/implicit""}, {""type"": ""http://opds-spec.org/auth/basic"", "
              & """labels"": {""login"": ""Card number"", ""password"": ""PIN""}}]}", Form)
              and then Form.Basic, "an authentication document with Basic");
      Same (To_String (Form.Title), "Harbour Library", "its title");
      Same (To_String (Form.User_Label), "Card number", "its name for the user name");
      Same (To_String (Form.Password_Label), "PIN", "and for the password");
      Assert (Read_Authentication ("{""authentication"": [{""type"": ""http://opds-spec.org/auth/oauth/implicit""}]}",
              Form) and then not Form.Basic, "one with only another way");
      Assert (not Read_Authentication ("{""title"": ""x""}", Form) and then not Read_Authentication ("[", Form)
              and then not Read_Authentication ("", Form)
              and then not Read_Authentication ("{""authentication"": 3}", Form), "no authentication document");
      --  The first way Books has, in the catalogue's order.
      Assert (Read_Authentication
                ("{""id"": ""urn:x"", ""authentication"": [{""type"": ""http://opds-spec.org/auth/oauth/password"","
                 & " ""links"": [{""rel"": ""authenticate"", ""href"": ""token""}, {""rel"": ""refresh"", ""href"": "
                 & """https://x.example/refresh""}], ""labels"": {""login"": ""Card""}},"
                 & " {""type"": ""http://opds-spec.org/auth/basic""}]}", Form, "https://x.example/opds/auth.json")
              and then Form.Way = Token_Way and then Form.Basic, "a token way first");
      Same (To_String (Form.Id), "urn:x", "its identifier");
      Same (To_String (Form.Sign_In_Address), "https://x.example/opds/token", "its authenticate link, resolved");
      Same (To_String (Form.Refresh_Address), "https://x.example/refresh", "its refresh link");
      Same (To_String (Form.User_Label), "Card", "its labels");
      Assert (Read_Authentication
                ("{""authentication"": [{""type"": ""http://opds-spec.org/auth/oauth/implicit""},"
                 & " {""type"": ""http://opds-spec.org/auth/oauth/implicit"", ""links"": [{""rel"": ""authenticate"","
                 & " ""href"": ""https://x.example/in""}]}, {""type"": ""http://opds-spec.org/auth/basic""}]}", Form)
              and then Form.Way = Browser_Way and then To_String (Form.Sign_In_Address) = "https://x.example/in",
              "one with no authenticate link passed over");
      Assert (Read_Authentication ("{""authentication"": [{""type"": ""http://opds-spec.org/auth/basic""},"
              & " {""type"": ""http://opds-spec.org/auth/oauth/implicit"", ""links"": [{""rel"": ""authenticate"","
              & " ""href"": ""https://x.example/in""}]}]}", Form) and then Form.Way = Basic_Way
              and then Length (Form.Sign_In_Address) = 0, "Basic first");
      Assert (Read_Authentication ("{""authentication"": []}", Form) and then Form.Way = No_Way, "no way");
   end;
   Same (Document_Link ("<a.json>; rel=""http://opds-spec.org/auth/document""", "https://x.example/opds/feed"),
         "https://x.example/opds/a.json", "a document's link, resolved");
   Same (Document_Link ("<https://x.example/p>; rel=""next"", <https://x.example/d>; REL=""http://opds-spec.org/"
         & "auth/document""" & ASCII.LF, "https://x.example/"), "https://x.example/d", "among others");
   Same (Document_Link ("<https://x.example/p>; rel=""next""", "https://x.example/"), "", "none");
   Same (Document_Link ("", "https://x.example/"), "", "no links");
   declare
      Access_Token, Refresh_Token : Unbounded_String;
   begin
      Assert (Read_Token ("{""access_token"": ""a1"", ""token_type"": ""BEARER"", ""expires_in"": 3600,"
              & " ""refresh_token"": ""r1""}", Access_Token, Refresh_Token), "a token response");
      Same (To_String (Access_Token), "a1", "its token");
      Same (To_String (Refresh_Token), "r1", "its refresh token");
      Assert (Read_Token ("{""access_token"": ""a2"", ""token_type"": ""bearer""}", Access_Token, Refresh_Token)
              and then Length (Refresh_Token) = 0, "one with no refresh token");
      Assert (not Read_Token ("{""access_token"": ""a1"", ""token_type"": ""mac""}", Access_Token, Refresh_Token)
              and then not Read_Token ("{""access_token"": ""a b"", ""token_type"": ""bearer""}", Access_Token,
                                       Refresh_Token)
              and then not Read_Token ("{""token_type"": ""bearer""}", Access_Token, Refresh_Token)
              and then not Read_Token ("{""error"": ""invalid_grant""}", Access_Token, Refresh_Token)
              and then not Read_Token ("[", Access_Token, Refresh_Token)
              and then not Read_Token ("", Access_Token, Refresh_Token)
              and then Length (Access_Token) = 0, "no token");
   end;
   declare
      Id, Access_Token : Unbounded_String;
   begin
      Assert (Read_Sign_In ("opds://authorize/?id=http%3A%2F%2Fexample.org%2Fauth.json&access_token=9b3dc428-df5f"
              & "&token_type=bearer", Id, Access_Token), "the browser's answer, as the spec shows it");
      Same (To_String (Id), "http://example.org/auth.json", "its identifier, decoded");
      Same (To_String (Access_Token), "9b3dc428-df5f", "its token");
      Assert (Read_Sign_In ("OPDS://authorize#id=urn:x&token_type=Bearer&access_token=t%2Bz&state=s", Id,
              Access_Token) and then To_String (Access_Token) = "t+z", "in the fragment, as RFC 6749 puts it");
      Assert (Read_Sign_In ("opds://authorize/#id=f&access_token=t&token_type=bearer&next=?x", Id, Access_Token)
              and then To_String (Id) = "f", "the fragment first, a question mark in it");
      Assert (Read_Sign_In ("opds://authorize/?id=a+b&access_token=t&token_type=bearer", Id, Access_Token)
              and then To_String (Id) = "a b", "a plus a space");
      Assert (not Read_Sign_In ("opds://authorize/?id=x&access_token=t", Id, Access_Token)
              and then not Read_Sign_In ("opds://authorize/?access_token=t&token_type=bearer", Id, Access_Token)
              and then not Read_Sign_In ("opds://authorize/?id=x&token_type=bearer", Id, Access_Token)
              and then not Read_Sign_In ("opds://authorize/?id=x&access_token=a%20b&token_type=bearer", Id,
                                         Access_Token)
              and then not Read_Sign_In ("opds://authorize/", Id, Access_Token)
              and then not Read_Sign_In ("opds:", Id, Access_Token)
              and then not Read_Sign_In ("https://authorize/?id=x&access_token=t&token_type=bearer", Id,
                                         Access_Token)
              and then Length (Id) = 0 and then Length (Access_Token) = 0, "no answer");
   end;
   Same (Form_Field ("user name", "a&b=c"), "user%20name=a%26b%3Dc", "a form's field");

   --  Logins, through a network and a keyring that are only data.
   declare
      Good_Basic : constant String := Http_Client.Auth.Basic_Authorization_Value ("reader", "secret");
      Feed_Text : constant String := "<feed xmlns=""http://www.w3.org/2005/Atom""><title>Shelf</title></feed>";
      Last_Authorization : Unbounded_String;
      Kept_Origin, Kept_Secret : Unbounded_String;
      Kept_Count, Dropped_Count, Stale_Count, Documents_Fetched, Posts : Natural := 0;
      Good_Token : Unbounded_String := To_Unbounded_String ("tok1");
      Last_Form, Last_Post, Browsed : Unbounded_String;
      Token_Reply : Unbounded_String :=
        To_Unbounded_String ("{""access_token"": ""tok1"", ""token_type"": ""Bearer"", ""refresh_token"": ""ref1""}");
      Keyring_Works : Boolean := True;
      procedure Fetch (Address, Authorization : String; Reply : out Books.Catalogs.Exchange) is
      begin
         Last_Authorization := To_Unbounded_String (Authorization);
         Reply := (Final => To_Unbounded_String (Address), others => <>);
         if Origin (Address) = "https://locked.example" or else Origin (Address) = "https://kept.example" then
            if Authorization = Good_Basic then
               Reply.Status := 200;
               Reply.Result := Books.Catalogs.Done;
               Reply.Text := To_Unbounded_String (Feed_Text);
            else
               Reply.Status := 401;
               Reply.Result := Books.Catalogs.Refused;
               Reply.Challenges := To_Unbounded_String ("Basic realm=""Shelf""" & ASCII.LF);
            end if;
         elsif Origin (Address) = "http://plain.example" then
            Reply.Status := 401;
            Reply.Result := Books.Catalogs.Refused;
            Reply.Challenges := To_Unbounded_String ("Basic realm=""Plain""" & ASCII.LF);
         elsif Origin (Address) = "http://calibre.example" then
            declare
               A : constant String := Authorization;
               function Has (Part : String) return Boolean is (Index (To_Unbounded_String (A), Part) > 0);
            begin
               if A'Length > 7 and then A (A'First .. A'First + 6) = "Digest " and then Has ("username=""reader""")
                 and then Has ("realm=""calibre""") and then Has ("nonce=""n1""") and then Has ("uri=""/opds?x=1""")
               then
                  Reply.Status := 200;
                  Reply.Result := Books.Catalogs.Done;
                  Reply.Text := To_Unbounded_String (Feed_Text);
               else
                  Reply.Status := 401;
                  Reply.Result := Books.Catalogs.Refused;
                  Reply.Challenges := To_Unbounded_String
                    ("Basic realm=""calibre""" & ASCII.LF
                     & "Digest realm=""calibre"", nonce=""n1"", qop=""auth"", algorithm=""MD5""" & ASCII.LF);
               end if;
            end;
         elsif Origin (Address) = "https://stale.example" then
            --  Every answer a stale nonce: asked again, but not for ever.
            Stale_Count := Stale_Count + 1;
            Reply.Status := 401;
            Reply.Result := Books.Catalogs.Refused;
            Reply.Challenges := To_Unbounded_String
              ("Digest realm=""stale"", nonce=""n" & Stale_Count'Image (2 .. Stale_Count'Image'Last)
               & """, qop=""auth"", stale=true" & ASCII.LF);
         elsif Origin (Address) = "https://token.example" then
            if Authorization = "Bearer " & To_String (Good_Token) then
               Reply.Status := 200;
               Reply.Result := Books.Catalogs.Done;
               Reply.Text := To_Unbounded_String (Feed_Text);
            else
               Reply.Status := 401;
               Reply.Result := Books.Catalogs.Refused;
               Reply.Media := To_Unbounded_String (Authentication_Media & "; charset=utf-8");
               Reply.Text := To_Unbounded_String
                 ("{""id"": ""urn:token"", ""title"": ""Token Shelf"", ""authentication"": [{""type"": "
                  & """http://opds-spec.org/auth/oauth/password"", ""links"": [{""rel"": ""authenticate"", "
                  & """href"": ""/oauth/token""}, {""rel"": ""refresh"", ""href"": ""/oauth/refresh""}]}]}");
            end if;
         elsif Origin (Address) = "https://browser.example" and then Address /= "https://browser.example/auth.json"
         then
            if Authorization = "Bearer signed-in" then
               Reply.Status := 200;
               Reply.Result := Books.Catalogs.Done;
               Reply.Text := To_Unbounded_String (Feed_Text);
            else
               --  The document only linked to.
               Reply.Status := 401;
               Reply.Result := Books.Catalogs.Refused;
               Reply.Links := To_Unbounded_String
                 ("<https://docs.example/logo.png>; rel=""logo"", </auth.json>; rel=""http://opds-spec.org/auth/"
                  & "document""; type=""application/opds-authentication+json""" & ASCII.LF);
            end if;
         elsif Address = "https://docs.example/auth.json" or else Address = "https://browser.example/auth.json" then
            Documents_Fetched := Documents_Fetched + 1;
            Assert (Authorization = "", "a document fetched with no login");
            Reply.Status := 200;
            Reply.Result := Books.Catalogs.Done;
            Reply.Media := To_Unbounded_String (Authentication_Media);
            Reply.Text := To_Unbounded_String
              ("{""id"": ""urn:browser"", ""title"": ""Browser Shelf"", ""authentication"": [{""type"": "
               & """http://opds-spec.org/auth/oauth/implicit"", ""links"": [{""rel"": ""authenticate"", "
               & """href"": ""https://browser.example/sign-in""}]}, {""type"": ""http://opds-spec.org/auth/basic""}]}");
         elsif Origin (Address) = "http://plain-token.example" then
            Reply.Status := 401;
            Reply.Result := Books.Catalogs.Refused;
            Reply.Media := To_Unbounded_String (Authentication_Media);
            Reply.Text := To_Unbounded_String
              ("{""id"": ""urn:plain"", ""title"": ""Plain"", ""authentication"": [{""type"": "
               & """http://opds-spec.org/auth/oauth/password"", ""links"": [{""rel"": ""authenticate"", "
               & """href"": ""http://plain-token.example/token""}]}]}");
         elsif Origin (Address) = "https://library.example" then
            Reply.Status := 401;
            Reply.Result := Books.Catalogs.Refused;
            Reply.Media := To_Unbounded_String (Authentication_Media);
            Reply.Text := To_Unbounded_String
              ("{""title"": ""Harbour Library"", ""authentication"": [{""type"": ""http://opds-spec.org/auth/basic"","
               & " ""labels"": {""login"": ""Card"", ""password"": ""PIN""}}]}");
         else
            Reply.Status := 404;
            Reply.Result := Books.Catalogs.Refused;
         end if;
      end Fetch;
      procedure Save (Address, Authorization, Path : String; Reply : out Books.Catalogs.Exchange) is
      begin
         Reply := (Final => To_Unbounded_String (Address), others => <>);
         if Authorization = Good_Basic then
            Fixtures.Write (Path, "EPUB bytes");
            Reply.Status := 200;
            Reply.Result := Books.Catalogs.Done;
         else
            Reply.Status := 401;
            Reply.Result := Books.Catalogs.Refused;
            Reply.Challenges := To_Unbounded_String ("Basic realm=""Shelf""" & ASCII.LF);
         end if;
      end Save;
      procedure Post (Address, Form : String; Reply : out Books.Catalogs.Exchange) is
      begin
         Posts := Posts + 1;
         Last_Post := To_Unbounded_String (Address);
         Last_Form := To_Unbounded_String (Form);
         Reply := (Final => To_Unbounded_String (Address), others => <>);
         if Form = "grant_type=password&username=reader&password=se%20cret"
           or else (Form = "grant_type=refresh_token&refresh_token=ref1" and then Length (Token_Reply) > 0)
         then
            Reply.Status := 200;
            Reply.Result := Books.Catalogs.Done;
            Reply.Text := Token_Reply;
         else
            Reply.Status := 400;
            Reply.Result := Books.Catalogs.Refused;
            Reply.Text := To_Unbounded_String ("{""error"": ""invalid_grant""}");
         end if;
      end Post;
      Browser_Works : Boolean := True;
      function Browse (Address : String) return Boolean is
      begin
         Browsed := To_Unbounded_String (Address);
         return Browser_Works;
      end Browse;
      function Keep (Server, Secret : String) return Hostkit.Secrets.Outcome is
      begin
         Kept_Count := Kept_Count + 1;
         if not Keyring_Works then
            return Hostkit.Secrets.Unavailable;
         end if;
         Kept_Origin := To_Unbounded_String (Server);
         Kept_Secret := To_Unbounded_String (Secret);
         return Hostkit.Secrets.Done;
      end Keep;
      procedure Find (Server : String; Secret : out Unbounded_String; Result : out Hostkit.Secrets.Outcome) is
      begin
         if Server = "https://kept.example" then
            Secret := To_Unbounded_String ("reader" & ASCII.LF & "secret");
            Result := Hostkit.Secrets.Done;
         elsif Server in "https://kept-token.example" | "http://kept-plain.example" then
            Secret := To_Unbounded_String (Character'Val (1) & "bearer" & ASCII.LF & "tok1" & ASCII.LF & "ref1");
            Result := Hostkit.Secrets.Done;
         else
            Secret := Null_Unbounded_String;
            Result := Hostkit.Secrets.Not_Found;
         end if;
      end Find;
      function Drop (Server : String) return Hostkit.Secrets.Outcome is
      begin
         Dropped_Count := Dropped_Count + 1;
         Kept_Origin := To_Unbounded_String ("dropped " & Server);
         return Hostkit.Secrets.Done;
      end Drop;
      A : Books.Catalogs.Answer;
      procedure Wait (By : Books.Catalogs.Owner; Because : String) is
      begin
         for I in 1 .. 500 loop
            exit when Books.Catalogs.Take (By, A);
            delay 0.01;
            Assert (I < 500, Because & ": no answer");
         end loop;
      end Wait;
      Folder : constant String := "obj/opds-downloads";
   begin
      Books.Catalogs.Use_Network (Fetch'Unrestricted_Access, Save'Unrestricted_Access);
      Books.Catalogs.Use_Keyring (Keep'Unrestricted_Access, Find'Unrestricted_Access, Drop'Unrestricted_Access);
      Books.Catalogs.Use_Poster (Post'Unrestricted_Access);
      Books.Catalogs.Use_Browser (Browse'Unrestricted_Access);
      --  Basic over https: asked for, refused, then logged in and kept.
      Books.Catalogs.Open (1, "https://locked.example/opds");
      Wait (1, "a locked catalogue");
      Assert (A.Result = Books.Catalogs.Needs_Login and then not A.Login.Tried and then not A.Login.Insecure,
              "a login asked for:" & A.Result'Image);
      Same (To_String (A.Login.Origin), "https://locked.example", "for its server");
      Same (To_String (A.Login.Realm), "Shelf", "by the name it gives");
      Same (To_String (Last_Authorization), "", "nothing sent before one is given");
      Books.Catalogs.Log_In (1, "https://locked.example", "rea:der", "secret");
      Books.Catalogs.Log_In (1, "https://locked.example", "reader", "");
      delay 0.1;
      Assert (not Books.Catalogs.Take (1, A) and then not Books.Catalogs.Busy, "a login that cannot be is not sent");
      Books.Catalogs.Log_In (2, "https://locked.example", "reader", "secret");
      delay 0.1;
      Assert (not Books.Catalogs.Take (2, A) and then not Books.Catalogs.Busy, "another window's login asks nothing");
      Books.Catalogs.Log_In (1, "https://locked.example", "reader", "wrong");
      Wait (1, "a wrong password");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Tried, "refused, and said so");
      Assert (Kept_Count = 0, "a login that does not work is not kept");
      Same (Books.Catalogs.Known_User ("https://locked.example"), "", "nor sent again");
      Books.Catalogs.Log_In (1, "https://locked.example", "reader", "secret");
      Wait (1, "the right password");
      Assert (A.Result = Books.Catalogs.Done and then A.Kind = Books.Catalogs.Page
              and then To_String (A.Feed.Title) = "Shelf", "the page, once logged in");
      Assert (A.Remembered = Books.Catalogs.Remembered and then Kept_Count = 1, "the login kept");
      Same (To_String (Kept_Origin), "https://locked.example", "under its server");
      Same (To_String (Kept_Secret), "reader" & ASCII.LF & "secret", "its user name and password");
      Same (Books.Catalogs.Known_User ("https://locked.example"), "reader", "the user name known");
      Books.Catalogs.Open (1, "https://locked.example/opds/next");
      Wait (1, "the next page");
      Assert (A.Result = Books.Catalogs.Done and then A.Remembered = Books.Catalogs.Not_Asked and then Kept_Count = 1,
              "sent again without asking, and not kept twice");
      --  A book downloaded with the login.
      if not Ada.Directories.Exists (Folder) then
         Ada.Directories.Create_Path (Folder);
      end if;
      Books.Catalogs.Download (1, "https://locked.example/get/locked.epub", Folder, "Locked.epub");
      Wait (1, "a download that needs the login");
      Assert (A.Result = Books.Catalogs.Done, "downloaded with the login:" & A.Result'Image);
      Same (Read_File (To_String (A.Path)), "EPUB bytes", "what was written");
      --  Never sent to another server.
      Books.Catalogs.Open (1, "https://elsewhere.example/opds");
      Wait (1, "another server");
      Same (To_String (Last_Authorization), "", "the login is for its own server only");
      --  Forgotten: not sent again, and removed from the keyring.
      Books.Catalogs.Forget_Login ("https://locked.example");
      for I in 1 .. 200 loop
         exit when Dropped_Count > 0;
         delay 0.01;
      end loop;
      Assert (Dropped_Count = 1, "removed from the keyring");
      Same (To_String (Kept_Origin), "dropped https://locked.example", "under its server");
      Same (Books.Catalogs.Known_User ("https://locked.example"), "", "and not known");
      Books.Catalogs.Open (1, "https://locked.example/opds");
      Wait (1, "a forgotten login");
      Assert (A.Result = Books.Catalogs.Needs_Login and then not A.Login.Tried, "asked for again");
      --  One an earlier Books kept is found and sent.
      Books.Catalogs.Open (1, "https://kept.example/opds");
      Wait (1, "a login kept before");
      Assert (A.Result = Books.Catalogs.Done and then A.Remembered = Books.Catalogs.Not_Asked,
              "logged in with what the keyring had:" & A.Result'Image);
      --  Basic over plain http: never sent.
      Books.Catalogs.Open (1, "http://plain.example/opds");
      Wait (1, "Basic over http");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Insecure, "said to be unsafe");
      Books.Catalogs.Log_In (1, "http://plain.example", "reader", "secret");
      Wait (1, "Basic over http, with a login");
      Same (To_String (Last_Authorization), "", "the password not sent readable");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Insecure, "still unsafe");
      --  Digest, over http, as a Calibre server asks; a keyring that does
      --  not answer keeps nothing.
      Keyring_Works := False;
      Books.Catalogs.Open (1, "http://calibre.example/opds?x=1");
      Wait (1, "Digest");
      Assert (A.Result = Books.Catalogs.Needs_Login and then not A.Login.Insecure, "Digest is safe to ask for");
      Same (To_String (A.Login.Realm), "calibre", "its realm");
      Books.Catalogs.Log_In (1, "http://calibre.example", "reader", "secret");
      Wait (1, "Digest with a login");
      Assert (A.Result = Books.Catalogs.Done, "answered with Digest:" & A.Result'Image);
      Assert (Index (Last_Authorization, "nc=00000001") > 0, "the first use of its nonce: "
              & To_String (Last_Authorization));
      Assert (A.Remembered = Books.Catalogs.Not_Remembered, "no keyring kept it");
      Books.Catalogs.Open (1, "http://calibre.example/opds?x=1");
      Wait (1, "Digest again");
      Assert (A.Result = Books.Catalogs.Done and then Index (Last_Authorization, "nc=00000002") > 0,
              "its nonce used again, counted: " & To_String (Last_Authorization));
      --  A server that never takes the login: given up after three requests.
      Books.Catalogs.Open (1, "https://stale.example/opds");
      Wait (1, "a stale nonce");
      Books.Catalogs.Log_In (1, "https://stale.example", "reader", "secret");
      Wait (1, "a stale nonce, with a login");
      Assert (A.Result = Books.Catalogs.Needs_Login, "asked for again:" & A.Result'Image);
      Assert (Stale_Count = 4, "three requests with the login, not more:" & Stale_Count'Image);
      --  OAuth, a token for a user name and password: asked for at the
      --  document's authenticate link, sent as Bearer, refreshed, kept.
      Keyring_Works := True;
      Books.Catalogs.Open (1, "https://token.example/opds");
      Wait (1, "a token catalogue");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Way = Books.OPDS.Token_Way
              and then not A.Login.Insecure and then not A.Login.Tried, "a user name and password asked for");
      Same (To_String (A.Login.Realm), "Token Shelf", "its title");
      Books.Catalogs.Log_In (1, "https://token.example", "reader", "wrong");
      Wait (1, "a refused password");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Tried and then A.Login.Way = Books.OPDS.Token_Way,
              "refused, and said so:" & A.Result'Image);
      Same (To_String (A.Login.Realm), "Token Shelf", "by its title still");
      Same (To_String (Last_Post), "https://token.example/oauth/token", "asked at its authenticate link");
      Same (To_String (Last_Form), "grant_type=password&username=reader&password=wrong", "as a password grant");
      Kept_Count := 0;
      Books.Catalogs.Log_In (1, "https://token.example", "reader", "se cret");
      Wait (1, "a token");
      Assert (A.Result = Books.Catalogs.Done and then To_String (A.Feed.Title) = "Shelf", "the page, with the token:"
              & A.Result'Image);
      Same (To_String (Last_Authorization), "Bearer tok1", "sent as a bearer token");
      Assert (A.Remembered = Books.Catalogs.Remembered and then Kept_Count = 1, "the token kept");
      Same (To_String (Kept_Secret), Character'Val (1) & "bearer" & ASCII.LF & "tok1" & ASCII.LF & "ref1",
            "the token and its refresh token, not the password");
      Assert (not Books.Catalogs.Holds_Password ("https://token.example")
              and then Books.Catalogs.Holds_Password ("https://kept.example")
              and then Books.Catalogs.Known_User ("https://token.example") = "reader",
              "the password not held once exchanged, the user name is");
      --  The token expires: refreshed once, at the refresh link.
      Good_Token := To_Unbounded_String ("tok2");
      Token_Reply := To_Unbounded_String ("{""access_token"": ""tok2"", ""token_type"": ""bearer""}");
      Posts := 0;
      Books.Catalogs.Open (1, "https://token.example/opds/next");
      Wait (1, "an expired token");
      Assert (A.Result = Books.Catalogs.Done and then Posts = 1, "refreshed and sent again:" & A.Result'Image);
      Same (To_String (Last_Post), "https://token.example/oauth/refresh", "at the refresh link");
      Same (To_String (Last_Authorization), "Bearer tok2", "the new token");
      --  Again: its refresh token kept though the last answer had none.
      Good_Token := To_Unbounded_String ("tok3");
      Token_Reply := To_Unbounded_String ("{""access_token"": ""tok3"", ""token_type"": ""bearer""}");
      Books.Catalogs.Open (1, "https://token.example/opds");
      Wait (1, "expired again");
      Assert (A.Result = Books.Catalogs.Done, "refreshed with the first refresh token:" & A.Result'Image);
      Same (To_String (Last_Form), "grant_type=refresh_token&refresh_token=ref1", "the refresh token kept");
      --  Expired with no refresh that works: asked for again.
      Good_Token := To_Unbounded_String ("tok4");
      Token_Reply := Null_Unbounded_String;
      Books.Catalogs.Open (1, "https://token.example/opds");
      Wait (1, "a token refused for good");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Tried, "asked for again:" & A.Result'Image);
      --  One an earlier Books kept.
      Good_Token := To_Unbounded_String ("tok1");
      Books.Catalogs.Open (1, "https://kept-token.example/opds");
      Wait (1, "a kept token");
      Same (To_String (Last_Authorization), "Bearer tok1", "the kept token sent");
      --  Over plain http: not asked for.
      Books.Catalogs.Open (1, "http://plain-token.example/opds");
      Wait (1, "a token over http");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Insecure, "unsafe over http");
      Posts := 0;
      Books.Catalogs.Log_In (1, "http://plain-token.example", "reader", "se cret");
      Wait (1, "a login for a token over http");
      Assert (A.Result = Books.Catalogs.Needs_Login and then Posts = 0, "the password not posted over http");
      Assert (not Books.Catalogs.Holds_Password ("http://plain-token.example"), "nor held");
      --  A token kept for a server over http is not sent there.
      Books.Catalogs.Open (1, "http://kept-plain.example/opds");
      Wait (1, "a kept token over http");
      Same (To_String (Last_Authorization), "", "no token over http");

      --  OAuth in the web browser: the document found through a Link header;
      --  the browser's answer handed over by another Books.
      Books.Catalogs.Open (1, "https://browser.example/opds");
      Wait (1, "a browser catalogue");
      Assert (A.Result = Books.Catalogs.Needs_Login and then A.Login.Way = Books.OPDS.Browser_Way
              and then not A.Login.Insecure, "a sign-in asked for:" & A.Result'Image & A.Login.Way'Image);
      Assert (Documents_Fetched = 1, "its document fetched where the Link header said");
      Same (To_String (A.Login.Realm), "Browser Shelf", "its title");
      Assert (not Books.Catalogs.Signing_In, "nothing opened before asked");
      Browser_Works := False;
      Assert (not Books.Catalogs.Sign_In (1, "https://browser.example") and then not Books.Catalogs.Signing_In,
              "a browser that does not open");
      Browser_Works := True;
      Assert (not Books.Catalogs.Sign_In (1, "https://token.example"), "no sign-in page where none is offered");
      Assert (Books.Catalogs.Sign_In (1, "https://browser.example") and then Books.Catalogs.Signing_In,
              "the sign-in page opened");
      Same (To_String (Browsed), "https://browser.example/sign-in", "at its authenticate link");
      Assert (not Books.Catalogs.Signed_In ("opds://authorize/?id=urn%3Aother&access_token=x&token_type=bearer")
              and then not Books.Catalogs.Signed_In ("opds://authorize/?id=urn%3Abrowser&access_token=x")
              and then not Books.Catalogs.Signed_In ("https://authorize/?id=urn%3Abrowser&access_token=x&token_type=bearer")
              and then Books.Catalogs.Signing_In, "answers for no sign-in waited for are not taken");
      declare
         --  As Books' own, in a folder that may not be there yet.
         Folder : constant String := "obj/opds-handover/sign-in";
      begin
         if Ada.Directories.Exists ("obj/opds-handover") then
            Ada.Directories.Delete_Tree ("obj/opds-handover");
         end if;
         Books.Catalogs.Use_Handover_Folder (Folder);
         Same (Books.Catalogs.Handover_Folder, Folder, "the folder links are handed over in");
         Assert (Books.Catalogs.Hand_Over ("opds://authorize/?id=urn%3Aother&access_token=x&token_type=bearer")
                 and then Books.Catalogs.Hand_Over
                   ("opds://authorize/?id=urn%3Abrowser&access_token=signed-in&token_type=bearer")
                 and then not Books.Catalogs.Hand_Over (""), "links handed over");
         Books.Catalogs.Take_Handed_Over;
         Wait (1, "signed in");
         Assert (A.Result = Books.Catalogs.Done and then To_String (A.Feed.Title) = "Shelf",
                 "the page, with the browser's token:" & A.Result'Image);
         Same (To_String (Last_Authorization), "Bearer signed-in", "sent as a bearer token");
         Assert (not Books.Catalogs.Signing_In, "no sign-in waited for");
         declare
            Left : Natural := 0;
            Search : Ada.Directories.Search_Type;
            Each : Ada.Directories.Directory_Entry_Type;
         begin
            Ada.Directories.Start_Search (Search, Folder, "*.link");
            while Ada.Directories.More_Entries (Search) loop
               Ada.Directories.Get_Next_Entry (Search, Each);
               Left := Left + 1;
            end loop;
            Ada.Directories.End_Search (Search);
            Assert (Left = 1, "the one taken removed, the other kept for the Books it is for:" & Left'Image);
         end;
         Books.Catalogs.Use_Handover_Folder ("");
      end;
      --  An OPDS authentication document: what the catalogue calls itself.
      Books.Catalogs.Open (1, "https://library.example/opds");
      Wait (1, "an authentication document");
      Assert (A.Result = Books.Catalogs.Needs_Login and then not A.Login.Insecure, "a login asked for");
      Same (To_String (A.Login.Realm), "Harbour Library", "its title");
      Same (To_String (A.Login.User_Label), "Card", "its name for the user name");
      Books.Catalogs.Use_Network (Books.Catalogs.Fetch'Access, Books.Catalogs.Save'Access);
      Books.Catalogs.Use_Keyring (Books.Catalogs.Keep'Access, Books.Catalogs.Find'Access, Books.Catalogs.Drop'Access);
      Books.Catalogs.Use_Poster (Books.Catalogs.Post'Access);
      Books.Catalogs.Use_Browser (Books.Catalogs.Browse'Access);
   end;
   Assert (Books.Catalogs.Valid_Login ("reader", "pass word") and then not Books.Catalogs.Valid_Login ("", "x")
           and then not Books.Catalogs.Valid_Login ("a:b", "x") and then not Books.Catalogs.Valid_Login ("a", "")
           and then not Books.Catalogs.Valid_Login ("a", "x" & ASCII.LF)
           and then not Books.Catalogs.Valid_Login ([1 .. 257 => 'a'], "x"), "what a login may be");

   --  The browser asks for the login, and says what came of it.
   declare
      use type Books.Rendering.Mode;
      package R renames Books.Rendering;
      V : R.View;
      Opened : Unbounded_String;
      Got : Books.Catalogs.Answer;
   begin
      V.Input := R.Catalog;
      V.Catalog_User_Name := To_Unbounded_String ("reader");
      Got.Result := Books.Catalogs.Needs_Login;
      Got.Login.Origin := To_Unbounded_String ("https://locked.example");
      V.Catalog_Forward := True;
      R.Catalog_Answer (V, Got, Opened);
      Assert (V.Input = R.Catalog_User and then To_String (V.Buffer) = "reader" and then V.Caret = 6
              and then V.Origin = 6 and then not V.Catalog_Failed and then V.Catalog_Forward,
              "the user name asked for, the last one offered");
      Same (To_String (V.Catalog_Status), Books.Localization.Text ("catalog.login", "realm", "https://locked.example"),
            "for the server, when it has no name");
      Got.Login.Realm := To_Unbounded_String ("Shelf");
      Got.Login.Tried := True;
      R.Catalog_Answer (V, Got, Opened);
      Same (To_String (V.Catalog_Status), Books.Localization.Text ("catalog.login_refused", "realm", "Shelf"),
            "a login refused");
      Assert (V.Catalog_Failed and then To_String (V.Announcement) = To_String (V.Catalog_Status), "said as failed");
      Same (R.Catalog_Realm (V), "Shelf", "the name it gives");
      V.Input := R.Catalog;
      Got.Login.Insecure := True;
      R.Catalog_Answer (V, Got, Opened);
      Assert (V.Input = R.Catalog and then V.Catalog_Failed, "an unsafe login not asked for");
      Same (To_String (V.Catalog_Status), Books.Localization.Text ("catalog.insecure_login"), "and why");
      Got.Login := (Origin => To_Unbounded_String ("https://browser.example"),
                    Realm => To_Unbounded_String ("Browser Shelf"), Way => Books.OPDS.Browser_Way, others => <>);
      V.Input := R.Catalog;
      R.Catalog_Answer (V, Got, Opened);
      Assert (V.Input = R.Catalog_Sign_In and then not V.Catalog_Failed, "asked before the browser is opened");
      Same (To_String (V.Catalog_Status), Books.Localization.Text ("catalog.login", "realm", "Browser Shelf"),
            "for what");
      Got := (Result => Books.Catalogs.Done, Remembered => Books.Catalogs.Remembered, others => <>);
      R.Catalog_Answer (V, Got, Opened);
      Same (To_String (V.Catalog_Status), Books.Localization.Text ("catalog.remembered"), "a login kept");
      Assert (not V.Catalog_Failed, "which is no failure");
      Got.Remembered := Books.Catalogs.Not_Remembered;
      R.Catalog_Answer (V, Got, Opened);
      Same (To_String (V.Catalog_Status), Books.Localization.Text ("catalog.not_remembered"), "one not kept");
   end;
end Test_OPDS;
