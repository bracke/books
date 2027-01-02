with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Characters.Handling;
with Books.Dictionaries;
with Books.Errors;
with Books.Jobs;
with Books.XML;
with Jsonlib.Documents; use Jsonlib.Documents;
with Jsonlib.Errors;
with Jsonlib.Parsers;

package body Books.OPDS is
   use type Books.Errors.Code;

   Atom : constant String := "http://www.w3.org/2005/Atom";
   Acquisition : constant String := "http://opds-spec.org/acquisition";

   function Lower (S : String) return String renames Ada.Characters.Handling.To_Lower;

   --  The media type without its parameters, in lower case.
   function Bare (Media : String) return String is
      Semicolon : constant Natural := Ada.Strings.Fixed.Index (Media, ";");
   begin
      return Lower (Ada.Strings.Fixed.Trim ((if Semicolon = 0 then Media else Media (Media'First .. Semicolon - 1)),
                                            Ada.Strings.Both));
   end Bare;

   --  Books' preference among the formats it opens: lower is better, 0 for
   --  one it does not open.
   function Rank (Media : String) return Natural is
      M : constant String := Bare (Media);
   begin
      if M = "application/epub+zip" then
         return 1;
      elsif M in "application/vnd.comicbook+zip" | "application/x-cbz" then
         return 2;
      elsif M in "application/vnd.comicbook-rar" | "application/x-cbr" | "application/x-cb7" | "application/x-cbt"
      then
         return 3;
      else
         return 0;
      end if;
   end Rank;

   function Readable (Media : String) return Boolean is (Rank (Media) > 0);

   function Catalog_Type (Media : String) return Boolean is
     (Bare (Media) in "application/atom+xml" | "application/opds+json");

   --  Whitespace runs made one space, and none at the ends.
   function Squeeze (S : String) return String is
      Result : Unbounded_String;
      Space : Boolean := False;
   begin
      for C of S loop
         if C in ' ' | ASCII.HT | ASCII.LF | ASCII.CR then
            Space := Length (Result) > 0;
         else
            if Space then
               Append (Result, ' ');
               Space := False;
            end if;
            Append (Result, C);
         end if;
      end loop;
      return To_String (Result);
   end Squeeze;

   --  A length in bytes as a catalogue writes it; 0 for none or nonsense.
   function Bytes (S : String) return Long_Long_Integer is
      Result : Long_Long_Integer := 0;
   begin
      if S = "" or else S'Length > 15 then
         return 0;
      end if;
      for C of S loop
         if C not in '0' .. '9' then
            return 0;
         end if;
         Result := Result * 10 + Character'Pos (C) - Character'Pos ('0');
      end loop;
      return Result;
   end Bytes;

   --  Resolution ------------------------------------------------------------

   function Has_Scheme (S : String) return Boolean is
   begin
      for I in S'Range loop
         case S (I) is
            when ':' =>
               return I > S'First;
            when 'a' .. 'z' | 'A' .. 'Z' =>
               null;
            when '0' .. '9' | '+' | '-' | '.' =>
               if I = S'First then
                  return False;
               end if;
            when others =>
               return False;
         end case;
      end loop;
      return False;
   end Has_Scheme;

   --  RFC 3986, 5.2.4, on a path alone.
   function Remove_Dots (Path : String) return String is
      Input : Unbounded_String := To_Unbounded_String (Path);
      Output : Unbounded_String;
      function Starts (Prefix : String) return Boolean is
        (Length (Input) >= Prefix'Length and then Slice (Input, 1, Prefix'Length) = Prefix);
   begin
      while Length (Input) > 0 loop
         if Starts ("../") then
            Delete (Input, 1, 3);
         elsif Starts ("./") then
            Delete (Input, 1, 2);
         elsif Starts ("/./") then
            Delete (Input, 1, 2);
         elsif To_String (Input) = "/." then
            Input := To_Unbounded_String ("/");
         elsif Starts ("/../") or else To_String (Input) = "/.." then
            Input := To_Unbounded_String ("/" & Slice (Input, (if Starts ("/../") then 5 else 4), Length (Input)));
            declare
               Cut : constant Natural := Index (Output, "/", Ada.Strings.Backward);
            begin
               Output := (if Cut = 0 then Null_Unbounded_String else Unbounded_Slice (Output, 1, Cut - 1));
            end;
         elsif To_String (Input) in "." | ".." then
            Input := Null_Unbounded_String;
         else
            declare
               Next : Natural := Index (Input, "/", (if Element (Input, 1) = '/' then 2 else 1));
            begin
               if Next = 0 then
                  Next := Length (Input) + 1;
               end if;
               Append (Output, Slice (Input, 1, Next - 1));
               Delete (Input, 1, Next - 1);
            end;
         end if;
      end loop;
      return To_String (Output);
   end Remove_Dots;

   function Resolve (Base, Reference : String) return String is
      Colon : constant Natural := Ada.Strings.Fixed.Index (Base, ":");
      --  Base's parts: scheme with its colon, //authority, path, then ?query.
      Scheme : constant String := (if Colon = 0 then "" else Base (Base'First .. Colon));
      Rest : constant String := Base (Colon + 1 .. Base'Last);
      function Cut (S : String; Set : String) return Natural is
        (Ada.Strings.Fixed.Index (S, Ada.Strings.Maps.To_Set (Set)));
      Hash : constant Natural := Cut (Rest, "#");
      Whole : constant String := (if Hash = 0 then Rest else Rest (Rest'First .. Hash - 1));
      Has_Authority : constant Boolean := Whole'Length >= 2 and then Whole (Whole'First .. Whole'First + 1) = "//";
      Path_From : constant Natural :=
        (if not Has_Authority then Whole'First
         else (if Cut (Whole (Whole'First + 2 .. Whole'Last), "/?") = 0 then Whole'Last + 1
               else Cut (Whole (Whole'First + 2 .. Whole'Last), "/?")));
      Authority : constant String := Whole (Whole'First .. Path_From - 1);
      Question : constant Natural := Cut (Whole (Path_From .. Whole'Last), "?");
      Path : constant String := Whole (Path_From .. (if Question = 0 then Whole'Last else Question - 1));
      Query : constant String := (if Question = 0 then "" else Whole (Question .. Whole'Last));
      --  Reference split into its path and what follows it.
      R_Cut : constant Natural := Cut (Reference, "?#");
      R_Path : constant String := (if R_Cut = 0 then Reference else Reference (Reference'First .. R_Cut - 1));
      R_Tail : constant String := (if R_Cut = 0 then "" else Reference (R_Cut .. Reference'Last));
   begin
      if Reference = "" then
         return Scheme & Whole;
      elsif Has_Scheme (Reference) or else Colon = 0 then
         return Reference;
      elsif Reference'Length >= 2 and then Reference (Reference'First .. Reference'First + 1) = "//" then
         return Scheme & Reference;
      elsif R_Path = "" then
         return Scheme & Authority & Path
           & (if R_Tail (R_Tail'First) = '#' then Query & R_Tail else R_Tail);
      elsif Reference (Reference'First) = '/' then
         return Scheme & Authority & Remove_Dots (R_Path) & R_Tail;
      else
         declare
            Slash : constant Natural := Ada.Strings.Fixed.Index (Path, "/", Ada.Strings.Backward);
            Merged : constant String :=
              (if Slash = 0 then (if Has_Authority then "/" else "") & R_Path
               else Path (Path'First .. Slash) & R_Path);
         begin
            return Scheme & Authority & Remove_Dots (Merged) & R_Tail;
         end;
      end if;
   end Resolve;

   --  Search ----------------------------------------------------------------

   function Encode (Terms : String) return String is
      Hex : constant String := "0123456789ABCDEF";
      Result : Unbounded_String;
   begin
      for C of Terms loop
         if C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '-' | '.' | '_' | '~' then
            Append (Result, C);
         else
            Append (Result, '%' & Hex (Character'Pos (C) / 16 + 1) & Hex (Character'Pos (C) mod 16 + 1));
         end if;
      end loop;
      return To_String (Result);
   end Encode;

   function Search_Address (Template, Terms : String) return String is
      Result : Unbounded_String;
      I : Natural := Template'First;
   begin
      while I <= Template'Last loop
         if Template (I) = '{' and then Ada.Strings.Fixed.Index (Template (I .. Template'Last), "}") > 0 then
            declare
               Close : constant Natural := Ada.Strings.Fixed.Index (Template (I .. Template'Last), "}");
               Name : constant String := Template (I + 1 .. Close - 1);
            begin
               if Name in "searchTerms" | "searchTerms?" then
                  Append (Result, Encode (Terms));
               elsif Name = "?query" then
                  Append (Result, "?query=" & Encode (Terms));
               elsif Name = "&query" then
                  Append (Result, "&query=" & Encode (Terms));
               end if;
               --  Any other parameter, optional or not, is left out.
               I := Close + 1;
            end;
         else
            Append (Result, Template (I));
            I := I + 1;
         end if;
      end loop;
      return To_String (Result);
   end Search_Address;

   function Search_Template (Description, Base : String) return String is
      Stop : Jobs.Cancellation;
      Tree : XML.Elements.Vector;
      Status : Errors.Code;
      Found : Unbounded_String;
   begin
      if Description'Length > Max_Feed then
         return "";
      end if;
      XML.Parse (Description, Stop, Tree, Status);
      if Status /= Errors.OK or else Tree.Is_Empty or else Tree (1).Name /= "OpenSearchDescription" then
         return "";
      end if;
      for E of Tree loop
         if E.Name = "Url" and then E.Parent = 1
           and then Ada.Strings.Fixed.Index (XML.Get (E, "template"), "{searchTerms") > 0
         then
            if Bare (XML.Get (E, "type")) = "application/atom+xml" then
               return Resolve (Base, XML.Get (E, "template"));
            elsif Length (Found) = 0 then
               Found := To_Unbounded_String (XML.Get (E, "template"));
            end if;
         end if;
      end loop;
      return (if Length (Found) = 0 then "" else Resolve (Base, To_String (Found)));
   end Search_Template;

   --  File names ------------------------------------------------------------

   function File_Name (Title, Address, Media : String) return String is
      Extension : constant String :=
        (case Rank (Media) is
            when 2 => ".cbz",
            when 3 => (if Bare (Media) in "application/vnd.comicbook-rar" | "application/x-cbr" then ".cbr"
                       elsif Bare (Media) = "application/x-cb7" then ".cb7" else ".cbt"),
            when others => ".epub");
      function Clean (S : String) return String is
         Result : Unbounded_String;
      begin
         for C of S loop
            Append (Result, (if C in '/' | '\' | ':' | '*' | '?' | '"' | '<' | '>' | '|'
                               or else Character'Pos (C) < 32 or else C = Character'Val (127)
                             then ' ' else C));
         end loop;
         return Ada.Strings.Fixed.Trim (Squeeze (To_String (Result)), Ada.Strings.Both);
      end Clean;
      --  At most 100 bytes, not cutting a character in two, and no dot at
      --  either end (hidden on POSIX, dropped by Windows).
      function Short (S : String) return String is
         Last : Natural := Natural'Min (S'Last, S'First + 99);
      begin
         if Last < S'Last then
            while Last >= S'First and then Character'Pos (S (Last + 1)) in 16#80# .. 16#BF# loop
               Last := Last - 1;
            end loop;
         end if;
         return Ada.Strings.Fixed.Trim (S (S'First .. Last), Ada.Strings.Maps.To_Set (". "),
                                        Ada.Strings.Maps.To_Set (". "));
      end Short;
      Path_End : constant Natural :=
        (if Ada.Strings.Fixed.Index (Address, Ada.Strings.Maps.To_Set ("?#")) = 0 then Address'Last
         else Ada.Strings.Fixed.Index (Address, Ada.Strings.Maps.To_Set ("?#")) - 1);
      Slash : constant Natural := Ada.Strings.Fixed.Index (Address (Address'First .. Path_End), "/",
                                                           Ada.Strings.Backward);
      Segment : constant String := Short (Clean (Address (Slash + 1 .. Path_End)));
      Named : constant String := Short (Clean (Title));
      Stem : constant String := (if Named /= "" then Named elsif Segment /= "" then Segment else "book");
   begin
      --  The address's own extension is not doubled.
      if Lower (Stem)'Length > Extension'Length
        and then Lower (Stem (Stem'Last - Extension'Length + 1 .. Stem'Last)) = Extension
      then
         return Stem;
      end if;
      return Stem & Extension;
   end File_Name;

   --  OPDS 1: Atom ------------------------------------------------------------

   function Read_Atom (Text, Base : String; Result : out Feed) return Boolean is
      Stop : Jobs.Cancellation;
      Tree : XML.Elements.Vector;
      Status : Errors.Code;
      function Is_Atom (I : Positive; Name : String) return Boolean is
        (Tree (I).URI = Atom and then Tree (I).Name = Name);
      --  The text under element I, in order: its own and that of every
      --  element in it.
      function Text_Under (I : Positive) return String is
         Result : Unbounded_String;
      begin
         for J in I + 1 .. Natural'Min (Tree.Last_Index, Tree (I).Last) loop
            if Tree (J).Is_Text then
               Append (Result, To_String (Tree (J).Content));
            elsif To_String (Tree (J).Name) in "p" | "div" | "br" | "li" then
               Append (Result, ' ');
            end if;
         end loop;
         return Squeeze (To_String (Result));
      end Text_Under;
      function Plain (I : Positive) return String is
        (if XML.Get (Tree (I), "type") = "html" then Squeeze (Dictionaries.Plain_Text (Text_Under (I)))
         else Text_Under (I));
      function Rel (I : Positive) return String is (XML.Get (Tree (I), "rel"));
      function Href (I : Positive) return String is (Resolve (Base, XML.Get (Tree (I), "href")));
      procedure Read_Entry (E : Positive) is
         New_Item : Item;
         Best : Natural := 0;
         Section_Link, Other_Link : Unbounded_String;
         Content : Natural := 0;
      begin
         for I in E + 1 .. Natural'Min (Tree.Last_Index, Tree (E).Last) loop
            if Tree (I).Parent = E then
               if Is_Atom (I, "title") then
                  New_Item.Title := To_Unbounded_String (Plain (I));
               elsif Is_Atom (I, "author") and then Length (New_Item.Author) = 0 then
                  for J in I + 1 .. Tree (I).Last loop
                     if Tree (J).Parent = I and then Is_Atom (J, "name") then
                        New_Item.Author := To_Unbounded_String (Text_Under (J));
                     end if;
                  end loop;
               elsif Is_Atom (I, "summary") then
                  New_Item.Summary := To_Unbounded_String (Plain (I));
               elsif Is_Atom (I, "content") then
                  Content := I;
               elsif Is_Atom (I, "link") then
                  declare
                     R : constant String := Rel (I);
                     Media : constant String := XML.Get (Tree (I), "type");
                  begin
                     if R'Length >= Acquisition'Length
                       and then R (R'First .. R'First + Acquisition'Length - 1) = Acquisition
                       and then R not in Acquisition & "/buy" | Acquisition & "/borrow" | Acquisition & "/subscribe"
                       and then Readable (Media)
                       and then (Best = 0 or else Rank (Media) < Best)
                     then
                        Best := Rank (Media);
                        New_Item.Kind := Publication;
                        New_Item.Address := To_Unbounded_String (Href (I));
                        New_Item.Media := To_Unbounded_String (Bare (Media));
                        New_Item.Size := Bytes (XML.Get (Tree (I), "length"));
                     elsif Catalog_Type (Media) and then Ada.Strings.Fixed.Index (Lower (Media), "type=entry") = 0
                       and then R /= "self"
                     then
                        if R = "subsection" or else (R = "" and then Length (Section_Link) = 0) then
                           Section_Link := To_Unbounded_String (Href (I));
                        elsif Length (Other_Link) = 0 and then R /= "alternate" then
                           Other_Link := To_Unbounded_String (Href (I));
                        end if;
                     elsif R'Length >= Acquisition'Length
                       and then R (R'First .. R'First + Acquisition'Length - 1) = Acquisition
                       and then Best = 0
                     then
                        --  Offered, but in no format Books opens.
                        New_Item.Kind := Publication;
                     end if;
                  end;
               end if;
            end if;
         end loop;
         if Length (New_Item.Summary) = 0 and then Content > 0 then
            New_Item.Summary := To_Unbounded_String (Plain (Content));
         end if;
         if New_Item.Kind = Section then
            New_Item.Address := (if Length (Section_Link) > 0 then Section_Link else Other_Link);
            if Length (New_Item.Address) = 0 then
               return;
            end if;
         end if;
         if Natural (Result.Items.Length) = Max_Items then
            Result.Truncated := True;
         else
            Result.Items.Append (New_Item);
         end if;
      end Read_Entry;
   begin
      XML.Parse (Text, Stop, Tree, Status, Mixed => True);
      if Status /= Errors.OK or else Tree.Is_Empty or else not (Is_Atom (1, "feed") or else Is_Atom (1, "entry")) then
         return False;
      end if;
      if Is_Atom (1, "entry") then
         Read_Entry (1);
         return True;
      end if;
      for I in 2 .. Tree.Last_Index loop
         if Tree (I).Parent = 1 then
            if Is_Atom (I, "title") then
               Result.Title := To_Unbounded_String (Plain (I));
            elsif Is_Atom (I, "entry") then
               Read_Entry (I);
            elsif Is_Atom (I, "link") then
               declare
                  R : constant String := Rel (I);
                  Media : constant String := Bare (XML.Get (Tree (I), "type"));
               begin
                  if R = "next" then
                     Result.Next := To_Unbounded_String (Href (I));
                  elsif R in "previous" | "prev" then
                     Result.Previous := To_Unbounded_String (Href (I));
                  elsif R = "start" then
                     Result.Start := To_Unbounded_String (Href (I));
                  elsif R = "search" and then Media = "application/opensearchdescription+xml" then
                     Result.Search_Description := To_Unbounded_String (Href (I));
                  elsif R = "search" and then Catalog_Type (Media)
                    and then Ada.Strings.Fixed.Index (XML.Get (Tree (I), "href"), "{searchTerms") > 0
                  then
                     Result.Search := To_Unbounded_String (Resolve (Base, XML.Get (Tree (I), "href")));
                  end if;
               end;
            end if;
         end if;
      end loop;
      return True;
   end Read_Atom;

   --  OPDS 2: JSON ------------------------------------------------------------

   function Read_JSON (Text, Base : String; Result : out Feed) return Boolean is
      D : Document;
      Error : Jsonlib.Errors.Error_Info;
      function Field (Obj : Node; Name : String) return Node is
        (if Is_Present (Obj) and then D.Kind (Obj) = Object_Value and then D.Has_Member (Obj, Name)
         then D.Member (Obj, Name) else No_Node);
      function Has (Obj : Node; Name : String) return Boolean is
        (Is_Present (Obj) and then D.Kind (Obj) = Object_Value and then D.Has_Member (Obj, Name));
      function Text_Of (Obj : Node; Name : String) return String is
        (if Has (Obj, Name) and then D.Kind (D.Member (Obj, Name)) = String_Value
         then D.As_String (D.Member (Obj, Name)) else "");
      function List (Obj : Node; Name : String) return Node is
        (if Has (Obj, Name) and then D.Kind (D.Member (Obj, Name)) = Array_Value then D.Member (Obj, Name)
         else No_Node);
      function Count (L : Node) return Natural is (if Is_Present (L) then D.Length (L) else 0);
      --  rel is a string or a list of them.
      function Has_Rel (Link : Node; Wanted : String; Prefix : Boolean := False) return Boolean is
         function Matches (S : String) return Boolean is
           (S = Wanted or else (Prefix and then S'Length > Wanted'Length
                                and then S (S'First .. S'First + Wanted'Length - 1) = Wanted));
      begin
         if not Has (Link, "rel") then
            return False;
         elsif D.Kind (D.Member (Link, "rel")) = String_Value then
            return Matches (D.As_String (D.Member (Link, "rel")));
         elsif D.Kind (D.Member (Link, "rel")) = Array_Value then
            for I in 1 .. D.Length (D.Member (Link, "rel")) loop
               declare
                  R : constant Node := D.Element (D.Member (Link, "rel"), I);
               begin
                  if D.Kind (R) = String_Value and then Matches (D.As_String (R)) then
                     return True;
                  end if;
               end;
            end loop;
         end if;
         return False;
      end Has_Rel;
      function Href (Link : Node) return String is (Resolve (Base, Text_Of (Link, "href")));
      procedure Add (New_Item : Item) is
      begin
         if Natural (Result.Items.Length) = Max_Items then
            Result.Truncated := True;
         else
            Result.Items.Append (New_Item);
         end if;
      end Add;
      procedure Navigation (L : Node) is
      begin
         for I in 1 .. Count (L) loop
            declare
               Link : constant Node := D.Element (L, I);
            begin
               if Text_Of (Link, "href") /= "" then
                  Add ((Kind => Section, Title => To_Unbounded_String (Text_Of (Link, "title")),
                        Address => To_Unbounded_String (Href (Link)), others => <>));
               end if;
            end;
         end loop;
      end Navigation;
      --  A contributor: a name, an object with one, or a list of either.
      function Names (Who : Node) return String is
      begin
         if not Is_Present (Who) then
            return "";
         end if;
         case D.Kind (Who) is
            when String_Value =>
               return D.As_String (Who);
            when Object_Value =>
               return Text_Of (Who, "name");
            when Array_Value =>
               declare
                  Result : Unbounded_String;
               begin
                  for I in 1 .. D.Length (Who) loop
                     declare
                        One : constant String := Names (D.Element (Who, I));
                     begin
                        if One /= "" then
                           Append (Result, (if Length (Result) > 0 then ", " else "") & One);
                        end if;
                     end;
                  end loop;
                  return To_String (Result);
               end;
            when others =>
               return "";
         end case;
      end Names;
      procedure Publications (L : Node) is
      begin
         for I in 1 .. Count (L) loop
            declare
               P : constant Node := D.Element (L, I);
               Meta : constant Node := Field (P, "metadata");
               Links : constant Node := List (P, "links");
               New_Item : Item := (Kind => Publication, others => <>);
               Best : Natural := 0;
            begin
               New_Item.Title := To_Unbounded_String (Text_Of (Meta, "title"));
               New_Item.Author := To_Unbounded_String (Names ((if Has (Meta, "author") then D.Member (Meta, "author")
                                                              else No_Node)));
               New_Item.Summary := To_Unbounded_String (Squeeze (Dictionaries.Plain_Text
                                                                   (Text_Of (Meta, "description"))));
               for J in 1 .. Count (Links) loop
                  declare
                     Link : constant Node := D.Element (Links, J);
                     Media : constant String := Text_Of (Link, "type");
                  begin
                     if Has_Rel (Link, Acquisition, Prefix => True) or else Has_Rel (Link, Acquisition) then
                        if not (Has_Rel (Link, Acquisition & "/buy") or else Has_Rel (Link, Acquisition & "/borrow")
                                or else Has_Rel (Link, Acquisition & "/subscribe"))
                          and then Readable (Media) and then (Best = 0 or else Rank (Media) < Best)
                          and then Text_Of (Link, "href") /= ""
                        then
                           Best := Rank (Media);
                           New_Item.Address := To_Unbounded_String (Href (Link));
                           New_Item.Media := To_Unbounded_String (Bare (Media));
                           New_Item.Size := 0;
                           if Has (Link, "properties") and then Has (Field (Link, "properties"), "length")
                             and then D.Kind (D.Member (Field (Link, "properties"), "length")) = Integer_Value
                           then
                              New_Item.Size := D.As_Integer (D.Member (Field (Link, "properties"), "length"));
                           end if;
                        end if;
                     end if;
                  end;
               end loop;
               Add (New_Item);
            end;
         end loop;
      end Publications;
   begin
      Jsonlib.Parsers.Parse (Text, D, Error, (Max_Depth => 32, Max_Length => Max_Feed, others => <>));
      if Jsonlib.Errors.Failed (Error) or else D.Kind (D.Root) /= Object_Value
        or else not (Has (D.Root, "metadata") or else Has (D.Root, "navigation") or else Has (D.Root, "publications"))
      then
         return False;
      end if;
      Result.Title := To_Unbounded_String (Text_Of (Field (D.Root, "metadata"), "title"));
      Navigation (List (D.Root, "navigation"));
      Publications (List (D.Root, "publications"));
      declare
         Groups : constant Node := List (D.Root, "groups");
      begin
         for I in 1 .. Count (Groups) loop
            declare
               G : constant Node := D.Element (Groups, I);
               Own : constant Node := List (G, "links");
            begin
               --  A group's own page, under the group's title.
               for J in 1 .. Count (Own) loop
                  if Has_Rel (D.Element (Own, J), "self") and then Text_Of (D.Element (Own, J), "href") /= "" then
                     Add ((Kind => Section, Title => To_Unbounded_String (Text_Of (Field (G, "metadata"), "title")),
                           Address => To_Unbounded_String (Href (D.Element (Own, J))), others => <>));
                  end if;
               end loop;
               Navigation (List (G, "navigation"));
               Publications (List (G, "publications"));
            end;
         end loop;
      end;
      declare
         Links : constant Node := List (D.Root, "links");
      begin
         for I in 1 .. Count (Links) loop
            declare
               Link : constant Node := D.Element (Links, I);
            begin
               if Has_Rel (Link, "next") then
                  Result.Next := To_Unbounded_String (Href (Link));
               elsif Has_Rel (Link, "previous") or else Has_Rel (Link, "prev") then
                  Result.Previous := To_Unbounded_String (Href (Link));
               elsif Has_Rel (Link, "start") then
                  Result.Start := To_Unbounded_String (Href (Link));
               elsif Has_Rel (Link, "search") and then Ada.Strings.Fixed.Index (Text_Of (Link, "href"), "{") > 0 then
                  Result.Search := To_Unbounded_String (Resolve (Base, Text_Of (Link, "href")));
               end if;
            end;
         end loop;
      end;
      return True;
   end Read_JSON;

   function Read (Text, Base : String; Result : out Feed) return Boolean is
      First : Natural := Text'First;
   begin
      Result := (others => <>);
      if Text'Length > Max_Feed then
         return False;
      end if;
      --  A byte order mark and whitespace before the first character.
      if Text'Length >= 3 and then Text (Text'First .. Text'First + 2) = Character'Val (16#EF#) & Character'Val (16#BB#)
        & Character'Val (16#BF#)
      then
         First := First + 3;
      end if;
      while First <= Text'Last and then Text (First) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR loop
         First := First + 1;
      end loop;
      if First <= Text'Last and then (if Text (First) = '{' then Read_JSON (Text, Base, Result)
                                      else Read_Atom (Text, Base, Result))
      then
         return True;
      end if;
      Result := (others => <>);
      return False;
   exception
      when Constraint_Error | Kind_Error =>
         Result := (others => <>);
         return False;
   end Read;

   function Origin (Address : String) return String is
      Scheme_End : constant Natural := Ada.Strings.Fixed.Index (Address, "://");
   begin
      if Scheme_End = 0 or else Lower (Address (Address'First .. Scheme_End - 1)) not in "http" | "https" then
         return "";
      end if;
      declare
         Rest : constant String := Address (Scheme_End + 3 .. Address'Last);
         Stop : Natural := Rest'Last + 1;
         At_Sign : Natural;
      begin
         for I in Rest'Range loop
            if Rest (I) in '/' | '?' | '#' then
               Stop := I;
               exit;
            end if;
         end loop;
         At_Sign := Ada.Strings.Fixed.Index (Rest (Rest'First .. Stop - 1), "@", Ada.Strings.Backward);
         declare
            Host : constant String := Rest ((if At_Sign = 0 then Rest'First else At_Sign + 1) .. Stop - 1);
         begin
            return (if Host = "" then "" else Lower (Address (Address'First .. Scheme_End + 2) & Host));
         end;
      end;
   end Origin;

   function Target (Address : String) return String is
      Scheme_End : constant Natural := Ada.Strings.Fixed.Index (Address, "://");
      First : Natural := 0;
      Last : Natural := Address'Last;
   begin
      if Scheme_End = 0 then
         return "/";
      end if;
      for I in Scheme_End + 3 .. Address'Last loop
         if Address (I) in '/' | '?' then
            First := I;
            exit;
         elsif Address (I) = '#' then
            return "/";
         end if;
      end loop;
      if First = 0 then
         return "/";
      end if;
      for I in First .. Address'Last loop
         if Address (I) = '#' then
            Last := I - 1;
            exit;
         end if;
      end loop;
      return (if Address (First) = '?' then "/" else "") & Address (First .. Last);
   end Target;

   function Is_Authentication (Media : String) return Boolean is
     (Bare (Media) in Authentication_Media | "application/vnd.opds.authentication.v1.0+json");

   function Read_Authentication (Text : String; Result : out Login_Form; Base : String := "") return Boolean is
      D : Document;
      Error : Jsonlib.Errors.Error_Info;
      Basic_Type : constant String := "http://opds-spec.org/auth/basic";
      Password_Type : constant String := "http://opds-spec.org/auth/oauth/password";
      Implicit_Type : constant String := "http://opds-spec.org/auth/oauth/implicit";
      function Has (Obj : Node; Name : String) return Boolean is
        (Is_Present (Obj) and then D.Kind (Obj) = Object_Value and then D.Has_Member (Obj, Name));
      function Text_Of (Obj : Node; Name : String) return String is
        (if Has (Obj, Name) and then D.Kind (D.Member (Obj, Name)) = String_Value
         then D.As_String (D.Member (Obj, Name)) else "");
      --  The href of Way's link of relation Rel, resolved; "" for none.
      function Link_Of (Way : Node; Rel : String) return String is
      begin
         if Has (Way, "links") and then D.Kind (D.Member (Way, "links")) = Array_Value then
            for I in 1 .. D.Length (D.Member (Way, "links")) loop
               declare
                  Link : constant Node := D.Element (D.Member (Way, "links"), I);
                  Href : constant String := Text_Of (Link, "href");
               begin
                  if Text_Of (Link, "rel") = Rel and then Href'Length in 1 .. 4_096 then
                     return (if Base = "" then Href else Resolve (Base, Href));
                  end if;
               end;
            end loop;
         end if;
         return "";
      end Link_Of;
      Root, Ways : Node;
   begin
      Result := (others => <>);
      if Text'Length = 0 or else Text'Length > 64 * 1_024 then
         return False;
      end if;
      Jsonlib.Parsers.Parse (Text, D, Error, (Max_Depth => 16, Max_Length => 64 * 1_024, others => <>));
      if Jsonlib.Errors.Failed (Error) then
         return False;
      end if;
      Root := D.Root;
      if not Is_Present (Root) or else not Has (Root, "authentication")
        or else D.Kind (D.Member (Root, "authentication")) /= Array_Value
      then
         return False;
      end if;
      Result.Title := To_Unbounded_String (Squeeze (Text_Of (Root, "title")));
      Result.Id := To_Unbounded_String (Text_Of (Root, "id"));
      Ways := D.Member (Root, "authentication");
      for I in 1 .. D.Length (Ways) loop
         declare
            Way : constant Node := D.Element (Ways, I);
            Kind : constant String := Text_Of (Way, "type");
            Sign_In : constant String := Link_Of (Way, "authenticate");
            Chosen : constant Boolean := Result.Way = No_Way;
         begin
            if Kind = Basic_Type then
               Result.Basic := True;
               if Chosen then
                  Result.Way := Basic_Way;
               end if;
            elsif Kind in Password_Type | Implicit_Type and then Chosen and then Sign_In /= "" then
               Result.Way := (if Kind = Password_Type then Token_Way else Browser_Way);
               Result.Sign_In_Address := To_Unbounded_String (Sign_In);
               Result.Refresh_Address := To_Unbounded_String (Link_Of (Way, "refresh"));
            end if;
            if Kind in Basic_Type | Password_Type and then Has (Way, "labels")
              and then Length (Result.User_Label) = 0
            then
               Result.User_Label := To_Unbounded_String (Squeeze (Text_Of (D.Member (Way, "labels"), "login")));
               Result.Password_Label := To_Unbounded_String
                 (Squeeze (Text_Of (D.Member (Way, "labels"), "password")));
            end if;
         end;
      end loop;
      return True;
   exception
      when Constraint_Error | Kind_Error =>
         Result := (others => <>);
         return False;
   end Read_Authentication;

   function Document_Link (Links, Base : String) return String is
      Rel : constant String := "rel=""http://opds-spec.org/auth/document""";
      First : Positive := Links'First;
   begin
      --  Each value a line; each link in it <address>; parameters, commas
      --  apart.
      for I in Links'First .. Links'Last + 1 loop
         if I > Links'Last or else Links (I) in ASCII.LF | ',' then
            declare
               Part : constant String := Links (First .. I - 1);
               Open : constant Natural := Ada.Strings.Fixed.Index (Part, "<");
               Close : constant Natural := Ada.Strings.Fixed.Index (Part, ">");
            begin
               if Open > 0 and then Close > Open + 1 and then Close - Open <= 4_096
                 and then Ada.Strings.Fixed.Index (Lower (Part (Close .. Part'Last)), Rel) > 0
               then
                  return Resolve (Base, Part (Open + 1 .. Close - 1));
               end if;
            end;
            First := I + 1;
         end if;
      end loop;
      return "";
   end Document_Link;

   function Read_Token (Text : String; Access_Token, Refresh_Token : out Unbounded_String) return Boolean is
      D : Document;
      Error : Jsonlib.Errors.Error_Info;
      function Text_Of (Name : String) return String is
        (if Is_Present (D.Root) and then D.Kind (D.Root) = Object_Value and then D.Has_Member (D.Root, Name)
           and then D.Kind (D.Member (D.Root, Name)) = String_Value
         then D.As_String (D.Member (D.Root, Name)) else "");
      function Fits (Value : String) return Boolean is
        (Value'Length in 1 .. 4_096 and then (for all C of Value => Character'Pos (C) in 33 .. 126));
   begin
      Access_Token := Null_Unbounded_String;
      Refresh_Token := Null_Unbounded_String;
      if Text'Length = 0 or else Text'Length > 64 * 1_024 then
         return False;
      end if;
      Jsonlib.Parsers.Parse (Text, D, Error, (Max_Depth => 8, Max_Length => 64 * 1_024, others => <>));
      if Jsonlib.Errors.Failed (Error) or else not Fits (Text_Of ("access_token"))
        or else Lower (Text_Of ("token_type")) /= "bearer"
      then
         return False;
      end if;
      Access_Token := To_Unbounded_String (Text_Of ("access_token"));
      if Fits (Text_Of ("refresh_token")) then
         Refresh_Token := To_Unbounded_String (Text_Of ("refresh_token"));
      end if;
      return True;
   exception
      when Constraint_Error | Kind_Error =>
         Access_Token := Null_Unbounded_String;
         Refresh_Token := Null_Unbounded_String;
         return False;
   end Read_Token;

   --  Text with its %XX escapes, and + for a space, decoded.
   function Decoded (Text : String) return String is
      Result : Unbounded_String;
      I : Positive := Text'First;
      function Hex (C : Character) return Natural is
        (case C is
            when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
            when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
            when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
            when others => 16);
   begin
      while I <= Text'Last loop
         if Text (I) = '%' and then I + 2 <= Text'Last and then Hex (Text (I + 1)) < 16 and then Hex (Text (I + 2)) < 16
         then
            Append (Result, Character'Val (Hex (Text (I + 1)) * 16 + Hex (Text (I + 2))));
            I := I + 3;
         else
            Append (Result, (if Text (I) = '+' then ' ' else Text (I)));
            I := I + 1;
         end if;
      end loop;
      return To_String (Result);
   end Decoded;

   function Read_Sign_In (Link : String; Id, Access_Token : out Unbounded_String) return Boolean is
      Prefix : constant String := "opds://authorize";
      Kind : Unbounded_String;
      First : Natural;
   begin
      Id := Null_Unbounded_String;
      Access_Token := Null_Unbounded_String;
      if Link'Length <= Prefix'Length or else Link'Length > 8_192
        or else Lower (Link (Link'First .. Link'First + Prefix'Length - 1)) /= Prefix
      then
         return False;
      end if;
      First := Ada.Strings.Fixed.Index (Link, "?");
      if First = 0 or else Ada.Strings.Fixed.Index (Link, "#") in 1 .. First then
         First := Ada.Strings.Fixed.Index (Link, "#");
      end if;
      if First = 0 then
         return False;
      end if;
      --  Each name=value, & or # or ? apart.
      declare
         Start : Positive := First + 1;
      begin
         for I in First + 1 .. Link'Last + 1 loop
            if I > Link'Last or else Link (I) in '&' | '#' | '?' then
               declare
                  Field : constant String := Link (Start .. I - 1);
                  Equal : constant Natural := Ada.Strings.Fixed.Index (Field, "=");
               begin
                  if Equal > Field'First then
                     declare
                        Name : constant String := Field (Field'First .. Equal - 1);
                        Value : constant String := Decoded (Field (Equal + 1 .. Field'Last));
                     begin
                        if Name = "id" then
                           Id := To_Unbounded_String (Value);
                        elsif Name = "access_token" then
                           Access_Token := To_Unbounded_String (Value);
                        elsif Name = "token_type" then
                           Kind := To_Unbounded_String (Lower (Value));
                        end if;
                     end;
                  end if;
               end;
               Start := I + 1;
            end if;
         end loop;
      end;
      if Length (Id) = 0 or else Length (Access_Token) not in 1 .. 4_096 or else To_String (Kind) /= "bearer"
        or else (for some C of To_String (Access_Token) => Character'Pos (C) not in 33 .. 126)
      then
         Id := Null_Unbounded_String;
         Access_Token := Null_Unbounded_String;
         return False;
      end if;
      return True;
   end Read_Sign_In;

   function Form_Field (Name, Value : String) return String is (Encode (Name) & "=" & Encode (Value));

end Books.OPDS;
