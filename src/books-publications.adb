with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with Ada.Directories;
with Books.Limits;
with Ada.Characters.Handling;
with Ada.Streams;
with Books.CFI;
with Books.CSS;
with Books.URIs;
with Books.XML;
with CryptoLib.Hashes;

package body Books.Publications is
   use Books.Errors;
   OCF : constant String := "urn:oasis:names:tc:opendocument:xmlns:container";
   OPF : constant String := "http://www.idpf.org/2007/opf";
   DC : constant String := "http://purl.org/dc/elements/1.1/";
   ENC : constant String := "http://www.w3.org/2001/04/xmlenc#";
   IDPF_Method : constant String := "http://www.idpf.org/2008/embedding";
   Adobe_Method : constant String := "http://ns.adobe.com/pdf/enc#RC";

   procedure Deobfuscate (P : Publication; Path : Text; Data : in out String; Valid : out Boolean) is
      use type Ada.Streams.Stream_Element;
      use type Ada.Streams.Stream_Element_Offset;
      Kind : Obfuscation := None;
      Key : Ada.Streams.Stream_Element_Array (1 .. 20) := [others => 0];
      Length : Ada.Streams.Stream_Element_Offset := 20;
      Span : Natural := 1040;
   begin
      Valid := True;
      for M of P.Manifest loop
         if M.Path = Path then
            Kind := M.Obfuscated;
         end if;
      end loop;
      case Kind is
         when None => return;
         when IDPF =>
            declare
               Bare : Text;
            begin
               for C of To_String (P.Identifier) loop
                  if C not in ' ' | ASCII.HT | ASCII.LF | ASCII.CR then
                     Append (Bare, C);
                  end if;
               end loop;
               Key := Ada.Streams.Stream_Element_Array
                 (CryptoLib.Hashes.SHA1 ([for C of To_String (Bare) => Character'Pos (C)]));
            end;
         when Adobe =>
            declare
               Hex : Text;
               Value : Natural;
            begin
               for C of To_String (P.UUID) (10 .. Ada.Strings.Unbounded.Length (P.UUID)) loop
                  if C /= '-' then
                     Append (Hex, C);
                  end if;
               end loop;
               if Ada.Strings.Unbounded.Length (Hex) /= 32 then
                  Valid := False;
                  return;
               end if;
               for I in 1 .. 16 loop
                  Value := Natural'Value ("16#" & Slice (Hex, 2 * I - 1, 2 * I) & "#");
                  Key (Ada.Streams.Stream_Element_Offset (I)) := Ada.Streams.Stream_Element (Value);
               end loop;
               Length := 16;
               Span := 1024;
            exception
               when Constraint_Error =>
                  Valid := False;
                  return;
            end;
      end case;
      for I in 0 .. Natural'Min (Span, Data'Length) - 1 loop
         Data (Data'First + I) := Character'Val
           (Ada.Streams.Stream_Element'(Ada.Streams.Stream_Element (Character'Pos (Data (Data'First + I)))
            xor Key (1 + Ada.Streams.Stream_Element_Offset (I) mod Length)));
      end loop;
   end Deobfuscate;
   Invalid, Unsupported, Cancel : exception;
   package Paths renames Publications.Rootfiles;
   Rendition_NS : constant String := "http://www.idpf.org/2013/rendition";

   function Language_Matches (Tag, Want : String) return Boolean is
      T : constant String := Ada.Characters.Handling.To_Lower (Ada.Strings.Fixed.Trim (Tag, Ada.Strings.Both));
      W : constant String := Ada.Characters.Handling.To_Lower (Ada.Strings.Fixed.Trim (Want, Ada.Strings.Both));
   begin
      return W /= "" and then T /= ""
        and then (W = "*" or else T = W
                  or else (T'Length > W'Length and then T (T'First .. T'First + W'Length - 1) = W
                           and then T (T'First + W'Length) = '-'));
   end Language_Matches;

   function Rootfiles_Of (Tree : XML.Elements.Vector) return Paths.Vector is
      List : Paths.Vector;
      Parent : Natural := 0;
   begin
      if Tree (1).URI /= OCF or else Tree (1).Name /= "container" then
         raise Invalid;
      end if;
      for I in 2 .. Tree.Last_Index loop
         declare
            E : XML.Element renames Tree (I);
         begin
            if E.URI = OCF and then E.Name = "rootfiles" and then E.Parent = 1 then
               Parent := I;
            elsif E.URI = OCF and then E.Name = "rootfile" and then E.Parent = Parent
              and then XML.Get (E, "media-type") = "application/oebps-package+xml"
            then
               declare
                  Link : constant URIs.Target := URIs.Resolve ("", XML.Get (E, "full-path"));
               begin
                  if not Link.Valid or else Link.Fragment /= "" or else Link.Query /= ""
                    or else List.Last_Index = 16
                  then
                     raise Invalid;
                  end if;
                  declare
                     Item : Rootfile := (Path => Link.Path, others => <>);
                  begin
                     for F of E.Fields loop
                        if F.URI = Rendition_NS and then F.Name = "media" then
                           Item.Media := F.Value;
                           Item.Has_Media := True;
                        elsif F.URI = Rendition_NS and then F.Name = "language" then
                           Item.Language := F.Value;
                           Item.Has_Language := True;
                        end if;
                     end loop;
                     List.Append (Item);
                  end;
               end;
            end if;
         end;
      end loop;
      if List.Is_Empty then
         raise Invalid;
      end if;
      return List;
   end Rootfiles_Of;

   --  The points of the container's rendition mapping document (EPUB
   --  Multiple-Rendition Publications 1.1, section 5): the link of rel
   --  mapping, its body's nav of epub:type resource-map, each ul a point,
   --  each li's a one location, named by its epub:rendition package or as a
   --  CFI into a package. Empty where there is no single such link or Books
   --  cannot read the document; locations of other packages are left out.
   function Mapping_Of
     (Book : in out Containers.Source; Stop : Jobs.Cancellation; Tree : XML.Elements.Vector;
      List : Paths.Vector) return Map_Points.Vector
   is
      EPUB_NS : constant String := "http://www.idpf.org/2007/ops";
      XHTML_NS : constant String := "http://www.w3.org/1999/xhtml";
      Max_Points : constant := 65_536;
      Href : Text;
      Links : Natural := 0;
      Doc : XML.Elements.Vector;
      Status : Code;
      Result : Map_Points.Vector;
      function Known (Path : Text) return Boolean is (for some R of List => R.Path = Path);
      function Under (I, Ancestor : Natural) return Boolean is
         K : Natural := I;
      begin
         while K /= 0 loop
            if K = Ancestor then
               return True;
            end if;
            K := Doc (K).Parent;
         end loop;
         return False;
      end Under;
   begin
      for I in 2 .. Tree.Last_Index loop
         if Tree (I).URI = OCF and then Tree (I).Name = "link" and then XML.Get (Tree (I), "rel") = "mapping"
           and then XML.Get (Tree (I), "media-type") = "application/xhtml+xml"
         then
            Links := Links + 1;
            Href := To_Unbounded_String (XML.Get (Tree (I), "href"));
         end if;
      end loop;
      if Links /= 1 then
         return Result;
      end if;
      declare
         Where : constant URIs.Target := URIs.Resolve ("", To_String (Href));
      begin
         if not Where.Valid or else Where.Fragment /= "" or else Where.Query /= "" then
            return Result;
         end if;
         XML.Load (Book, To_String (Where.Path), Stop, Doc, Status, Mixed => False);
         if Status = Stopped then
            raise Cancel;
         elsif Status /= OK or else Doc.Is_Empty or else Doc (1).URI /= XHTML_NS or else Doc (1).Name /= "html" then
            return Result;
         end if;
         for N in 2 .. Doc.Last_Index loop
            if Doc (N).URI = XHTML_NS and then Doc (N).Name = "nav"
              and then Doc (Doc (N).Parent).Name = "body" and then Doc (Doc (N).Parent).Parent = 1
              and then XML.Get (Doc (N), "type", EPUB_NS) = "resource-map"
            then
               for U in N + 1 .. Doc.Last_Index loop
                  if Doc (U).URI = XHTML_NS and then Doc (U).Name = "ul" and then Doc (U).Parent = N then
                     declare
                        Point : Map_Locations.Vector;
                     begin
                        for A in U + 1 .. Doc.Last_Index loop
                           exit when not Under (A, U);
                           if Doc (A).URI = XHTML_NS and then Doc (A).Name = "a" and then Doc (A).Parent /= 0
                             and then Doc (Doc (A).Parent).Name = "li" and then Doc (Doc (A).Parent).Parent = U
                           then
                              declare
                                 Base : constant String := To_String (Where.Path);
                                 Link : constant URIs.Target := URIs.Resolve (Base, XML.Get (Doc (A), "href"));
                                 Named : constant String := XML.Get (Doc (A), "rendition", EPUB_NS);
                                 Owner : constant URIs.Target :=
                                   (if Named = "" then (Valid => False) else URIs.Resolve (Base, Named));
                              begin
                                 if not Link.Valid or else Point.Last_Index = 16 then
                                    null;
                                 elsif Owner.Valid and then Known (Owner.Path) then
                                    Point.Append (Map_Location'(Owner.Path, Link.Path, Link.Fragment));
                                 elsif Named = "" and then Known (Link.Path)
                                   and then CFI.Is_CFI (To_String (Link.Fragment))
                                 then
                                    Point.Append (Map_Location'(Link.Path, Null_Unbounded_String, Link.Fragment));
                                 end if;
                              end;
                           end if;
                        end loop;
                        if Point.Last_Index >= 2 and then Result.Last_Index < Max_Points then
                           Result.Append (Point);
                        end if;
                     end;
                  end if;
               end loop;
               return Result;
            end if;
         end loop;
      end;
      return Result;
   end Mapping_Of;

   procedure Validate_Fallbacks (P : Publication) is
   begin
      for Position in P.Manifest.Iterate loop
         declare
            ID : Text := Manifest_Maps.Key (Position);
            Depth : Natural := 0;
         begin
            while ID /= "" loop
               if not P.Manifest.Contains (ID) or else Depth = 32 then
                  raise Invalid;
               end if;
               Depth := Depth + 1;
               ID := P.Manifest (ID).Fallback;
            end loop;
         end;
      end loop;
   end Validate_Fallbacks;

   procedure Decode
     (Tree : XML.Elements.Vector; Path : Text; Book : Containers.Source;
      Stop : Jobs.Cancellation; P : out Publication; Allow_Missing_Images : Boolean)
   is
      Root : XML.Element renames Tree (1);
      UID : constant String := XML.Get (Root, "unique-identifier");
      Manifest, Spine, Metadata, Package_Children, Spine_Children : Natural := 0;
      Toc : Text;

      procedure Add_Item (E : XML.Element) is
         ID : constant Text := To_Unbounded_String (XML.Get (E, "id"));
         Href : constant String := XML.Get (E, "href");
         Target : constant URIs.Target := URIs.Resolve (To_String (Path), Href);
         Media : constant String := XML.Get (E, "media-type");
         Props : constant String := XML.Get (E, "properties");
      begin
         if ID = "" or else Media = "" or else Href = "" or else P.Manifest.Contains (ID)
           or else not Target.Valid or else Target.Fragment /= "" or else Target.Query /= ""
         then
            raise Invalid;
         elsif not Containers.Contains (Book, To_String (Target.Path)) then
            if not Allow_Missing_Images or else not Is_Image (Media)
              or else XML.Token (Props, "nav")
            then
               raise Invalid;
            end if;
            P.Missing_Images := P.Missing_Images + 1;
         end if;
         P.Manifest.Insert (ID, Item'(Target.Path, To_Unbounded_String (Media), To_Unbounded_String (Props),
                                      To_Unbounded_String (XML.Get (E, "fallback")), None, False,
                                      To_Unbounded_String (XML.Get (E, "media-overlay"))));
         if XML.Token (Props, "nav") then
            if P.Navigation /= "" then
               raise Invalid;
            end if;
            P.Navigation := Target.Path;
         end if;
      end Add_Item;

      function Side_Of (Properties : String) return Spread_Side is
        (if XML.Token (Properties, "page-spread-left") or else XML.Token (Properties, "rendition:page-spread-left")
         then Left_Side
         elsif XML.Token (Properties, "page-spread-right")
           or else XML.Token (Properties, "rendition:page-spread-right") then Right_Side
         elsif XML.Token (Properties, "rendition:page-spread-center") then Center_Side
         else Any_Side);

      function Spread_Of (Properties : String) return Spread_Rule is
        (if XML.Token (Properties, "rendition:spread-none") then Spread_None
         elsif XML.Token (Properties, "rendition:spread-landscape") then Spread_Landscape
         elsif XML.Token (Properties, "rendition:spread-both")
           or else XML.Token (Properties, "rendition:spread-portrait") then Spread_Both
         elsif XML.Token (Properties, "rendition:spread-auto") then Spread_Auto
         else P.Spread_Default);

      procedure Add_Chapter (E : XML.Element) is
         ID : Text := To_Unbounded_String (XML.Get (E, "idref"));
         Linear : constant String := XML.Get (E, "linear");
         Properties : constant String := XML.Get (E, "properties");
      begin
         if not P.Manifest.Contains (ID) or else Linear not in "" | "yes" | "no" then
            raise Invalid;
         end if;
         --  An XHTML or an SVG content document; anything else by its fallbacks.
         while To_String (P.Manifest (ID).Media_Type) not in "application/xhtml+xml" | "image/svg+xml" loop
            ID := P.Manifest (ID).Fallback;
            if ID = "" then
               raise Unsupported;
            end if;
         end loop;
         P.Spine.Append (Chapter'(Types.Occurrence_ID (P.Spine.Last_Index + 1), ID, Linear /= "no",
                                  XML.Token (Properties, "rendition:layout-pre-paginated")
                                  or else (P.Fixed_Default
                                           and then not XML.Token (Properties, "rendition:layout-reflowable")),
                                  Side_Of (Properties), Spread_Of (Properties), others => <>));
      end Add_Chapter;
      --  A version number (digits, a dot and digits, or digits alone) below
      --  4: EPUB 3 is read, and an earlier version is attempted, as reading
      --  systems must; a later major version is not.
      function Readable_Version (Value : String) return Boolean is
         Dot : constant Natural := Ada.Strings.Fixed.Index (Value, ".");
         Major : constant String := (if Dot = 0 then Value else Value (Value'First .. Dot - 1));
         Minor : constant String := (if Dot = 0 then "0" else Value (Dot + 1 .. Value'Last));
      begin
         return Major'Length in 1 .. 4 and then Minor'Length in 1 .. 4
           and then (for all C of Major => C in '0' .. '9') and then (for all C of Minor => C in '0' .. '9')
           and then Natural'Value (Major) < 4;
      end Readable_Version;
   begin
      P := (others => <>);
      P.Package_Path := Path;
      P.ID := Containers.Fingerprint (Book);
      P.Version := To_Unbounded_String (XML.Get (Root, "version"));
      if Root.Name /= "package" or else Root.URI /= OPF or else UID = "" then
         raise Invalid;
      elsif not Readable_Version (To_String (P.Version)) then
         raise Unsupported;
      end if;
      for I in 2 .. Tree.Last_Index loop
         declare
            E : XML.Element renames Tree (I);
         begin
            if E.Parent = 1 and then not E.Is_Text then
               Package_Children := Package_Children + 1;
            end if;
            if Stop.Requested then
               raise Cancel;
            elsif E.Parent = 1 and then E.URI = OPF then
               if E.Name = "metadata" and then Metadata = 0 then
                  Metadata := I;
               elsif E.Name = "manifest" and then Manifest = 0 then
                  Manifest := I;
               elsif E.Name = "spine" and then Spine = 0 then
                  Spine := I;
                  P.Spine_Step := 2 * Package_Children;
                  P.RTL := XML.Get (E, "page-progression-direction") = "rtl";
                  Toc := To_Unbounded_String (XML.Get (E, "toc"));
               elsif E.Name = "manifest" or else E.Name = "metadata" or else E.Name = "spine" then
                  raise Invalid;
               end if;
            elsif E.Parent = Metadata and then E.URI = DC then
               if E.Name = "title" and then P.Title = "" then
                  P.Title := E.Content;
               elsif E.Name = "creator" and then P.Creator = "" then
                  P.Creator := E.Content;
               elsif E.Name = "language" and then P.Language = "" then
                  P.Language := E.Content;
               elsif E.Name = "identifier" then
                  if XML.Get (E, "id") = UID then
                     P.Identifier := E.Content;
                  end if;
                  declare
                     Value : constant String :=
                       Ada.Characters.Handling.To_Lower (To_String (Trim (E.Content, Ada.Strings.Both)));
                  begin
                     if Value'Length > 9 and then Value (Value'First .. Value'First + 8) = "urn:uuid:"
                       and then (P.UUID = "" or else XML.Get (E, "id") = UID)
                     then
                        P.UUID := To_Unbounded_String (Value);
                     end if;
                  end;
               end if;
            elsif E.Parent = Metadata and then E.URI = OPF and then E.Name = "meta"
              and then XML.Get (E, "refines") = "" and then XML.Get (E, "property") = "rendition:layout"
            then
               P.Fixed_Default := XML.Token (To_String (E.Content), "pre-paginated");
            elsif E.Parent = Metadata and then E.URI = OPF and then E.Name = "meta"
              and then XML.Get (E, "refines") = "" and then XML.Get (E, "property") = "rendition:spread"
            then
               P.Spread_Default :=
                 (if XML.Token (To_String (E.Content), "none") then Spread_None
                  elsif XML.Token (To_String (E.Content), "landscape") then Spread_Landscape
                  elsif XML.Token (To_String (E.Content), "both") or else XML.Token (To_String (E.Content), "portrait")
                  then Spread_Both
                  else Spread_Auto);
            elsif E.Parent = Metadata and then E.URI = OPF and then E.Name = "meta"
              and then XML.Get (E, "refines") = "" and then XML.Get (E, "property") = "rendition:viewport"
            then
               Parse_Viewport (To_String (E.Content), P.Viewport_Width, P.Viewport_Height);
            elsif E.Parent = Metadata and then E.URI = OPF and then E.Name = "meta"
              and then XML.Get (E, "refines") = ""
              and then XML.Get (E, "property") in "media:active-class" | "media:playback-active-class"
            then
               --  One class name; the first word of anything longer.
               declare
                  Value : constant String := To_String (E.Content);
                  First : Positive := Value'First;
                  Last : Natural;
               begin
                  while First <= Value'Last and then Value (First) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR loop
                     First := First + 1;
                  end loop;
                  Last := First - 1;
                  while Last < Value'Last and then Value (Last + 1) not in ' ' | ASCII.HT | ASCII.LF | ASCII.CR loop
                     Last := Last + 1;
                  end loop;
                  if XML.Get (E, "property") = "media:active-class" then
                     P.Active_Class := To_Unbounded_String (Value (First .. Last));
                  else
                     P.Playing_Class := To_Unbounded_String (Value (First .. Last));
                  end if;
               end;
            elsif E.Parent = Manifest and then E.URI = OPF and then E.Name = "item" then
               Add_Item (E);
            end if;
         end;
      end loop;
      --  A book without dc:language, which many EPUB 2 books are, opens as
      --  one of no language: its chapters' own lang attributes still say.
      if P.Title = "" or else P.Identifier = "" or else Spine = 0 then
         raise Invalid;
      end if;
      P.Info := Books.Metadata.Read (Tree, Metadata);
      if Length (P.Info.Title) > 0 then
         P.Title := P.Info.Title;
      end if;
      if Books.Metadata.Authors (P.Info) /= "" then
         P.Creator := To_Unbounded_String (Books.Metadata.Authors (P.Info));
      end if;
      Validate_Fallbacks (P);
      if P.Manifest.Contains (Toc) then
         P.NCX := P.Manifest (Toc).Path;
      end if;
      for E of Tree loop
         if E.Parent = Spine and then not E.Is_Text then
            Spine_Children := Spine_Children + 1;
         end if;
         if E.Parent = Spine and then E.URI = OPF and then E.Name = "itemref" then
            Add_Chapter (E);
            P.Spine (P.Spine.Last_Index).Step := 2 * Spine_Children;
            P.Spine (P.Spine.Last_Index).Idref := To_Unbounded_String (XML.Get (E, "idref"));
         end if;
      end loop;
      if P.Spine.Is_Empty or else (for all C of P.Spine => not C.Linear) then
         raise Invalid;
      end if;
   end Decode;

   --  Mark the manifest's obfuscated fonts from META-INF/encryption.xml. A
   --  book Scheme protects has the resources it encrypts Locked, and each
   --  read of them is DRM_Protected (its keys are only skipped); without
   --  DRM, any other encryption, or an obfuscated resource of the manifest
   --  that is no font, is Encrypted: Books cannot read it.
   procedure Obfuscations
     (Book : in out Containers.Source; Stop : Jobs.Cancellation; P : in out Publication; Scheme : DRM_Scheme;
      Status : out Code)
   is
      Tree : XML.Elements.Vector;
   begin
      XML.Load (Book, "META-INF/encryption.xml", Stop, Tree, Status, Mixed => False);
      if Status /= OK then
         Status := (if Status in Stopped | Source_Changed | Too_Large then Status else Encrypted);
         return;
      elsif Tree (1).URI /= OCF or else Tree (1).Name /= "encryption" then
         Status := Encrypted;
         return;
      end if;
      for I in 2 .. Tree.Last_Index loop
         declare
            E : XML.Element renames Tree (I);
            Method : Obfuscation := None;
            Found : Natural := 0;
         begin
            if E.URI = ENC and then E.Name = "EncryptedKey" and then Scheme = No_DRM then
               Status := Encrypted;
               return;
            elsif E.URI = ENC and then E.Name = "EncryptedData" then
               for J in I + 1 .. E.Last loop
                  if Tree (J).URI = ENC and then Tree (J).Name = "EncryptionMethod" and then Tree (J).Parent = I then
                     declare
                        Algorithm : constant String := XML.Get (Tree (J), "Algorithm");
                     begin
                        Method := (if Algorithm = IDPF_Method then IDPF
                                   elsif Algorithm = Adobe_Method then Adobe else None);
                     end;
                  elsif Tree (J).URI = ENC and then Tree (J).Name = "CipherReference"
                    and then Tree (Tree (J).Parent).Name = "CipherData" and then Tree (Tree (J).Parent).Parent = I
                  then
                     Found := J;
                  end if;
               end loop;
               if Method = None and then Scheme /= No_DRM and then Found /= 0 then
                  declare
                     Target : constant URIs.Target := URIs.Resolve ("", XML.Get (Tree (Found), "URI"));
                  begin
                     if Target.Valid then
                        Containers.Protect (Book, To_String (Target.Path));
                        for M of P.Manifest loop
                           if M.Path = Target.Path then
                              M.Locked := True;
                           end if;
                        end loop;
                     end if;
                  end;
                  goto Next;
               elsif Method = None and then Scheme /= No_DRM then
                  goto Next;
               elsif Method = None or else Found = 0 then
                  Status := Encrypted;
                  return;
               end if;
               declare
                  Target : constant URIs.Target := URIs.Resolve ("", XML.Get (Tree (Found), "URI"));
               begin
                  if not Target.Valid then
                     Status := Encrypted;
                     return;
                  end if;
                  for M of P.Manifest loop
                     if M.Path = Target.Path then
                        if not Is_Font (To_String (M.Media_Type)) then
                           Status := Encrypted;
                           return;
                        end if;
                        M.Obfuscated := Method;
                     end if;
                  end loop;
               end;
            end if;
         end;
         <<Next>>
      end loop;
      Status := OK;
   end Obfuscations;

   --  The DRM protecting the book, if META-INF/encryption.xml names a key or
   --  encrypts with any algorithm but the two font obfuscations, as Apple
   --  FairPlay, Adobe ADEPT and Readium LCP do: found before anything else
   --  is read, since such a book's other files need not parse. Status is OK
   --  unless the read is stopped or the book changed.
   procedure Find_DRM
     (Book : in out Containers.Source; Stop : Jobs.Cancellation; Scheme : out DRM_Scheme; Status : out Code)
   is
      Tree : XML.Elements.Vector;
      function Names_License (E : XML.Element) return Boolean is
        (E.URI = "http://www.w3.org/2000/09/xmldsig#" and then E.Name = "RetrievalMethod"
         and then Ada.Strings.Fixed.Index (XML.Get (E, "URI"), "license.lcpl#") = 1);
   begin
      Scheme := No_DRM;
      Status := OK;
      if not Containers.Contains (Book, "META-INF/encryption.xml") then
         return;
      end if;
      XML.Load (Book, "META-INF/encryption.xml", Stop, Tree, Status, Mixed => False);
      if Status in Stopped | Source_Changed then
         return;
      end if;
      Status := OK;
      if (for some E of Tree =>
            E.URI = ENC and then (E.Name = "EncryptedKey"
                                  or else (E.Name = "EncryptionMethod"
                                           and then XML.Get (E, "Algorithm") not in IDPF_Method | Adobe_Method)))
      then
         Scheme := (if Containers.Contains (Book, "META-INF/license.lcpl")
                      or else (for some E of Tree => Names_License (E))
                    then Readium_LCP
                    elsif Containers.Contains (Book, "META-INF/sinf.xml") then Apple_FairPlay
                    elsif Containers.Contains (Book, "META-INF/rights.xml") then Adobe_ADEPT
                    else Unnamed_DRM);
      end if;
   end Find_DRM;

   procedure Parse_Viewport (Content : String; Width, Height : out Natural) is
      Start : Positive := Content'First;

      --  A number of CSS pixels, its fraction dropped, or zero.
      function Number (Value : String) return Natural is
         Last : Natural := Value'First - 1;
      begin
         while Last < Value'Last and then Value (Last + 1) in '0' .. '9' and then Last - Value'First < 5 loop
            Last := Last + 1;
         end loop;
         if Last < Value'First then
            return 0;
         end if;
         return Natural'Value (Value (Value'First .. Last));
      end Number;

      procedure Take (Part : String) is
         Item : constant String := Ada.Characters.Handling.To_Lower (Ada.Strings.Fixed.Trim (Part, Ada.Strings.Both));
         Equals : Natural := 0;
      begin
         for I in Item'Range loop
            if Item (I) = '=' then
               Equals := I;
               exit;
            end if;
         end loop;
         if Equals > Item'First then
            declare
               Key : constant String := Ada.Strings.Fixed.Trim (Item (Item'First .. Equals - 1), Ada.Strings.Both);
               Value : constant String := Ada.Strings.Fixed.Trim (Item (Equals + 1 .. Item'Last), Ada.Strings.Both);
            begin
               if Key = "width" then
                  Width := Number (Value);
               elsif Key = "height" then
                  Height := Number (Value);
               end if;
            end;
         end if;
      end Take;
   begin
      Width := 0;
      Height := 0;
      for I in Content'Range loop
         if Content (I) in ',' | ';' then
            Take (Content (Start .. I - 1));
            Start := I + 1;
         end if;
      end loop;
      Take (Content (Start .. Content'Last));
   end Parse_Viewport;

   --  Multiple-Rendition selection (Load): from the last rootfile back, the
   --  first whose selection attributes Books evaluates all hold; else the
   --  first rootfile, the default.
   function Select_Rendition (List : Paths.Vector; Viewport : Styles.Preferences; Language : String)
                              return Positive is
   begin
      for K in reverse 2 .. List.Last_Index loop
         declare
            R : Rootfile renames List (K);
            Conditions : Natural := 0;
            Holds : Boolean := True;
         begin
            if R.Has_Media then
               Conditions := Conditions + 1;
               Holds := CSS.Media_Holds (To_String (R.Media), Viewport);
            end if;
            if R.Has_Language and then Language /= "" then
               Conditions := Conditions + 1;
               Holds := Holds and then Language_Matches (To_String (R.Language), Language);
            end if;
            if Conditions > 0 and then Holds then
               return K;
            end if;
         end;
      end loop;
      return 1;
   end Select_Rendition;

   function Selected (P : Publication; Viewport : Styles.Preferences; Language : String) return Positive is
     (if P.Renditions.Last_Index < 2 then P.Rendition else Select_Rendition (P.Renditions, Viewport, Language));

   function Before (A, B : String) return Boolean is
      I : Natural := A'First;
      J : Natural := B'First;
      function Lower (C : Character) return Character renames Ada.Characters.Handling.To_Lower;
   begin
      while I <= A'Last and then J <= B'Last loop
         if A (I) in '0' .. '9' and then B (J) in '0' .. '9' then
            declare
               I_End : Natural := I;
               J_End : Natural := J;
            begin
               while I_End < A'Last and then A (I_End + 1) in '0' .. '9' loop
                  I_End := I_End + 1;
               end loop;
               while J_End < B'Last and then B (J_End + 1) in '0' .. '9' loop
                  J_End := J_End + 1;
               end loop;
               declare
                  --  Their values, leading zeros left out, compared by length and then digits.
                  X : constant String := Ada.Strings.Fixed.Trim (A (I .. I_End), Ada.Strings.Maps.To_Set ('0'),
                                                                 Ada.Strings.Maps.Null_Set);
                  Y : constant String := Ada.Strings.Fixed.Trim (B (J .. J_End), Ada.Strings.Maps.To_Set ('0'),
                                                                 Ada.Strings.Maps.Null_Set);
               begin
                  if X'Length /= Y'Length then
                     return X'Length < Y'Length;
                  elsif X /= Y then
                     return X < Y;
                  elsif I_End - I /= J_End - J then
                     --  Equal values: fewer leading zeros first.
                     return I_End - I < J_End - J;
                  end if;
               end;
               I := I_End + 1;
               J := J_End + 1;
            end;
         elsif Lower (A (I)) /= Lower (B (J)) then
            return Lower (A (I)) < Lower (B (J));
         else
            I := I + 1;
            J := J + 1;
         end if;
      end loop;
      if (A'Last - I) /= (B'Last - J) then
         return A'Last - I < B'Last - J;
      end if;
      return A < B;
   end Before;

   --  A comic (Containers.Is_Comic): its pictures, in the order of their
   --  names, each a fixed page; its title, series, people, language,
   --  summary and reading direction from ComicInfo.xml where it has one,
   --  else the title its file name gives.
   procedure Load_Comic (Book : in out Containers.Source; Stop : Jobs.Cancellation; Result : out Publication;
                         Status : out Code) is
      package Sorting is new Containers.Name_Lists.Generic_Sorting ("<" => Before);
      Pages : Containers.Name_Lists.Vector;
      Info_Name : Unbounded_String;
      function Media_Type (Name : String) return String is
         Lower : constant String := Ada.Characters.Handling.To_Lower (Name);
         Dot : constant Natural := Ada.Strings.Fixed.Index (Lower, ".", Ada.Strings.Backward);
         Extension : constant String := (if Dot = 0 then "" else Lower (Dot + 1 .. Lower'Last));
      begin
         return (if Extension in "jpg" | "jpeg" then "image/jpeg"
                 elsif Extension in "tif" | "tiff" then "image/tiff"
                 elsif Extension = "jxl" then "image/jxl"
                 else "image/" & Extension);
      end Media_Type;
      function Cut (Value : String) return Text is
        (To_Unbounded_String (Ada.Strings.Fixed.Trim
           (Value (Value'First .. Natural'Min (Value'Last, Value'First + Metadata.Max_Value - 1)), Ada.Strings.Both)));
   begin
      Result := (others => <>);
      Status := OK;
      for Name of Containers.Names (Book) loop
         declare
            Lower : constant String := Ada.Characters.Handling.To_Lower (Name);
         begin
            if Containers.Is_Page (Name) then
               if Natural (Pages.Length) >= Limits.Max_Comic_Pages then
                  Status := Too_Large;
                  return;
               end if;
               Pages.Append (Name);
            elsif Lower = "comicinfo.xml" or else (Lower'Length > 14
                                                   and then Lower (Lower'Last - 13 .. Lower'Last) = "/comicinfo.xml"
                                                   and then Length (Info_Name) = 0)
            then
               Info_Name := To_Unbounded_String (Name);
            end if;
         end;
      end loop;
      if Pages.Is_Empty then
         Status := Missing;
         return;
      end if;
      Sorting.Sort (Pages);
      Result.ID := Containers.Fingerprint (Book);
      Result.Version := To_Unbounded_String ("3.0");
      Result.Fixed_Default := True;
      declare
         Simple : constant String := Ada.Directories.Simple_Name (Containers.File_Path (Book));
         Dot : constant Natural := Ada.Strings.Fixed.Index (Simple, ".", Ada.Strings.Backward);
      begin
         Result.Title := Cut (if Dot > Simple'First then Simple (Simple'First .. Dot - 1) else Simple);
      end;
      if Length (Info_Name) > 0 then
         declare
            Tree : XML.Elements.Vector;
            Read : Code;
            Series, Number, Volume : Unbounded_String;
         begin
            XML.Load (Book, To_String (Info_Name), Stop, Tree, Read, Mixed => False);
            if Read in Stopped | Source_Changed then
               Status := Read;
               return;
            elsif Read = OK and then not Tree.Is_Empty and then Tree (1).Name = "ComicInfo" then
               for E of Tree loop
                  if E.Parent = 1 then
                     declare
                        Name : constant String := To_String (E.Name);
                        Value : constant Text := Cut (To_String (E.Content));
                     begin
                        if Length (Value) = 0 then
                           null;
                        elsif Name = "Title" then
                           Result.Title := Value;
                        elsif Name = "Series" then
                           Series := Value;
                        elsif Name = "Number" then
                           Number := Value;
                        elsif Name = "Volume" then
                           Volume := Value;
                        elsif Name in "Writer" | "Penciller" | "Inker" | "Colorist" | "Letterer" | "CoverArtist"
                          | "Editor" | "Translator"
                        then
                           --  A role's people, comma separated: writers the authors.
                           declare
                              List : constant String := To_String (Value);
                              From : Positive := List'First;
                              Role : constant String :=
                                (if Name = "Writer" then "aut" elsif Name = "Penciller" then "art"
                                 elsif Name = "Inker" then "ink" elsif Name = "Colorist" then "clr"
                                 elsif Name = "Letterer" then "ill" elsif Name = "CoverArtist" then "cov"
                                 elsif Name = "Editor" then "edt" else "trl");
                           begin
                              for I in List'First .. List'Last + 1 loop
                                 if I > List'Last or else List (I) = ',' then
                                    declare
                                       Person : constant Text := Cut (List (From .. I - 1));
                                    begin
                                       if Length (Person) > 0 then
                                          if Role = "aut"
                                            and then Natural (Result.Info.Creators.Length) < Metadata.Max_Entries
                                          then
                                             Result.Info.Creators.Append
                                               (Metadata.Person'(Name => Person, Role => To_Unbounded_String (Role),
                                                                 others => <>));
                                          elsif Role /= "aut"
                                            and then Natural (Result.Info.Contributors.Length) < Metadata.Max_Entries
                                          then
                                             Result.Info.Contributors.Append
                                               (Metadata.Person'(Name => Person, Role => To_Unbounded_String (Role),
                                                                 others => <>));
                                          end if;
                                       end if;
                                    end;
                                    From := I + 1;
                                 end if;
                              end loop;
                           end;
                        elsif Name = "Publisher" then
                           Result.Info.Publisher := Value;
                        elsif Name = "Summary" then
                           Result.Info.Description := Value;
                        elsif Name = "LanguageISO" then
                           Result.Language := Value;
                           Result.Info.Languages.Append (Value);
                        elsif Name = "Year" then
                           Result.Info.Date := Value;
                        elsif Name = "Manga" and then Value = "YesAndRightToLeft" then
                           Result.RTL := True;
                        end if;
                     end;
                  end if;
               end loop;
               if Length (Series) > 0 then
                  Result.Info.Series := Series;
                  Result.Info.Series_Position := (if Length (Number) > 0 then Number else Volume);
               end if;
            end if;
         end;
      end if;
      Result.Info.Title := Result.Title;
      if not Result.Info.Creators.Is_Empty then
         Result.Creator := Result.Info.Creators.First_Element.Name;
      end if;
      for I in Pages.First_Index .. Pages.Last_Index loop
         declare
            ID : constant Text := To_Unbounded_String ("page-" & Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Left));
         begin
            Result.Manifest.Insert (ID, (Path => To_Unbounded_String (Pages (I)),
                                         Media_Type => To_Unbounded_String (Media_Type (Pages (I))),
                                         others => <>));
            Result.Spine.Append (Chapter'(ID => Types.Occurrence_ID (I), Reference => ID, Linear => True, Fixed => True,
                                  Step => 2 * I, Idref => ID, others => <>));
         end;
      end loop;
   end Load_Comic;

   procedure Load
     (Book : in out Containers.Source; Stop : Jobs.Cancellation;
      Result : out Publication; Status : out Code; Allow_Missing_Images : Boolean := False;
      Viewport : Styles.Preferences := (others => <>); Language : String := "";
      Only : Natural := 0)
   is
      Tree, Tree_Of_Container : XML.Elements.Vector;
      List : Paths.Vector;
      Chosen : Positive := 1;
      Candidate : Publication;
      Scheme : DRM_Scheme;
      --  A protected book Books cannot open: for its DRM, which may be why.
      procedure Refuse is
      begin
         if Scheme /= No_DRM and then Status not in OK | Stopped | Source_Changed | Too_Large then
            Status := Refusal (Scheme);
         end if;
      end Refuse;
      procedure Read_Package;
      procedure Read_Package is
      begin
         XML.Load (Book, "META-INF/container.xml", Stop, Tree, Status, Mixed => False);
         if Status /= OK then
            return;
         end if;
         List := Rootfiles_Of (Tree);
         Tree_Of_Container := Tree;
         if Only > List.Last_Index then
            Status := Invalid_Package;
            return;
         end if;
         --  The rendition selected first, then the others in their order, the
         --  first that loads read.
         Chosen := (if Only /= 0 then Only else Select_Rendition (List, Viewport, Language));
         for Turn in 1 .. (if Only /= 0 then 1 else List.Last_Index) loop
            declare
               Index : constant Positive :=
                 (if Turn = 1 then Chosen elsif Turn <= Chosen then Turn - 1 else Turn);
            begin
               XML.Load (Book, To_String (List (Index).Path), Stop, Tree, Status, Mixed => False);
               if Status = OK then
                  begin
                     Decode (Tree, List (Index).Path, Book, Stop, Candidate, Allow_Missing_Images);
                     if Containers.Contains (Book, "META-INF/encryption.xml") then
                        Obfuscations (Book, Stop, Candidate, Scheme, Status);
                        if Status /= OK then
                           return;
                        elsif not (for some C of Candidate.Spine =>
                                     C.Linear and then not Candidate.Manifest (C.Reference).Locked)
                        then
                           --  Nothing of it to read.
                           Status := Refusal (Scheme);
                           return;
                        end if;
                     end if;
                     Candidate.DRM := Scheme;
                     Result := Candidate;
                     Result.Rendition := Index;
                     Result.Alternatives := List.Last_Index - 1;
                     Result.Renditions := List;
                     if List.Last_Index > 1 then
                        Result.Mapping := Mapping_Of (Book, Stop, Tree_Of_Container, List);
                     end if;
                     return;
                  exception
                     when Invalid => Status := Invalid_Package;
                     when Unsupported => Status := Unsupported_Content;
                  end;
               elsif Status in Stopped | Source_Changed | Too_Large then
                  return;
               end if;
            end;
         end loop;
      end Read_Package;
   begin
      Result := (others => <>);
      if Containers.Is_Comic (Book) then
         Load_Comic (Book, Stop, Result, Status);
         return;
      end if;
      Find_DRM (Book, Stop, Scheme, Status);
      if Status /= OK then
         return;
      end if;
      begin
         Read_Package;
      exception
         when Invalid => Status := Invalid_Package;
         when Storage_Error => Status := Too_Large;
      end;
      Refuse;
   exception
      when Cancel => Status := Stopped;
      when Storage_Error => Status := Too_Large;
   end Load;
end Books.Publications;
