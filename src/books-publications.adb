with Books.URIs;
with Books.XML;

package body Books.Publications is
   use Books.Errors;
   OCF : constant String := "urn:oasis:names:tc:opendocument:xmlns:container";
   OPF : constant String := "http://www.idpf.org/2007/opf";
   DC : constant String := "http://purl.org/dc/elements/1.1/";
   Invalid, Fixed_Page, Unsupported, Cancel : exception;
   package Paths is new Ada.Containers.Vectors (Positive, Text);

   function Rootfiles (Tree : XML.Elements.Vector) return Paths.Vector is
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
                  List.Append (Link.Path);
               end;
            end if;
         end;
      end loop;
      if List.Is_Empty then
         raise Invalid;
      end if;
      return List;
   end Rootfiles;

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
      Manifest, Spine, Metadata : Natural := 0;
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
            if not Allow_Missing_Images or else Media not in "image/png" | "image/jpeg" | "image/gif" | "image/svg+xml"
              or else XML.Token (Props, "nav")
            then
               raise Invalid;
            end if;
            P.Missing_Images := P.Missing_Images + 1;
         end if;
         P.Manifest.Insert (ID, Item'(Target.Path, To_Unbounded_String (Media), To_Unbounded_String (Props),
                                      To_Unbounded_String (XML.Get (E, "fallback"))));
         if XML.Token (Props, "nav") then
            if P.Navigation /= "" then
               raise Invalid;
            end if;
            P.Navigation := Target.Path;
         end if;
      end Add_Item;

      procedure Add_Chapter (E : XML.Element) is
         ID : Text := To_Unbounded_String (XML.Get (E, "idref"));
         Linear : constant String := XML.Get (E, "linear");
      begin
         if XML.Token (XML.Get (E, "properties"), "rendition:layout-pre-paginated") then
            raise Fixed_Page;
         elsif not P.Manifest.Contains (ID) or else Linear not in "" | "yes" | "no" then
            raise Invalid;
         end if;
         while P.Manifest (ID).Media_Type /= "application/xhtml+xml" loop
            ID := P.Manifest (ID).Fallback;
            if ID = "" then
               raise Unsupported;
            end if;
         end loop;
         P.Spine.Append (Chapter'(Types.Occurrence_ID (P.Spine.Last_Index + 1), ID, Linear /= "no"));
      end Add_Chapter;
   begin
      P := (others => <>);
      P.Package_Path := Path;
      P.ID := Containers.Fingerprint (Book);
      P.Version := To_Unbounded_String (XML.Get (Root, "version"));
      if Root.Name /= "package" or else Root.URI /= OPF or else UID = "" then
         raise Invalid;
      elsif P.Version /= "2.0" and then P.Version /= "3.0" then
         raise Unsupported;
      end if;
      for I in 2 .. Tree.Last_Index loop
         declare
            E : XML.Element renames Tree (I);
         begin
            if Stop.Requested then
               raise Cancel;
            elsif E.Parent = 1 and then E.URI = OPF then
               if E.Name = "metadata" and then Metadata = 0 then
                  Metadata := I;
               elsif E.Name = "manifest" and then Manifest = 0 then
                  Manifest := I;
               elsif E.Name = "spine" and then Spine = 0 then
                  Spine := I;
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
               elsif E.Name = "identifier" and then XML.Get (E, "id") = UID then
                  P.Identifier := E.Content;
               end if;
            elsif E.Parent = Metadata and then E.URI = OPF and then E.Name = "meta"
              and then XML.Get (E, "property") = "rendition:layout"
              and then XML.Token (To_String (E.Content), "pre-paginated")
            then
               raise Fixed_Page;
            elsif E.Parent = Manifest and then E.URI = OPF and then E.Name = "item" then
               Add_Item (E);
            end if;
         end;
      end loop;
      if P.Title = "" or else P.Language = "" or else P.Identifier = "" or else Spine = 0 then
         raise Invalid;
      end if;
      Validate_Fallbacks (P);
      if P.Manifest.Contains (Toc) then
         P.NCX := P.Manifest (Toc).Path;
      end if;
      for E of Tree loop
         if E.Parent = Spine and then E.URI = OPF and then E.Name = "itemref" then
            Add_Chapter (E);
         end if;
      end loop;
      if P.Spine.Is_Empty or else (for all C of P.Spine => not C.Linear) then
         raise Invalid;
      end if;
   end Decode;

   procedure Load
     (Book : in out Containers.Source; Stop : Jobs.Cancellation;
      Result : out Publication; Status : out Code; Allow_Missing_Images : Boolean := False)
   is
      Tree : XML.Elements.Vector;
      List : Paths.Vector;
      Candidate : Publication;
   begin
      Result := (others => <>);
      if Containers.Contains (Book, "META-INF/encryption.xml") then
         Status := Encrypted;
         return;
      end if;
      XML.Load (Book, "META-INF/container.xml", Stop, Tree, Status, Mixed => False);
      if Status /= OK then
         return;
      end if;
      List := Rootfiles (Tree);
      for File of List loop
         XML.Load (Book, To_String (File), Stop, Tree, Status, Mixed => False);
         if Status = OK then
            begin
               Decode (Tree, File, Book, Stop, Candidate, Allow_Missing_Images);
               Result := Candidate;
               Result.Alternatives := List.Last_Index - 1;
               return;
            exception
               when Fixed_Page => Status := Fixed_Layout;
               when Invalid => Status := Invalid_Package;
               when Unsupported => Status := Unsupported_Content;
            end;
         elsif Status in Stopped | Source_Changed | Too_Large then
            return;
         end if;
      end loop;
   exception
      when Invalid => Status := Invalid_Package;
      when Cancel => Status := Stopped;
      when Storage_Error => Status := Too_Large;
   end Load;
end Books.Publications;
