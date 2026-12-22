with Books.CSS;

package body Books.Documents is
   use Books.Errors, Books.Styles;
   use type Types.Publication_ID;
   HTML : constant String := "http://www.w3.org/1999/xhtml";
   EPUB : constant String := "http://www.idpf.org/2007/ops";

   function Anchor (Doc : Chapter; Fragment : String) return Natural is
      Key : constant Unbounded_String := To_Unbounded_String (Fragment);
   begin
      if Fragment = "" then
         return (if Doc.Info.Is_Empty then 0 else 1);
      end if;
      return (if Doc.IDs.Contains (Key) then Doc.IDs.Element (Key) else 0);
   end Anchor;

   function Semantics (E : XML.Element) return Role is
      Tag : constant String := To_String (E.Name);
      Kind : constant String := XML.Get (E, "type", EPUB);
   begin
      if E.Is_Text then
         return Text_Node;
      elsif XML.Token (Kind, "footnote") or else XML.Token (Kind, "endnote") then
         return Footnote;
      elsif Tag = "a" then
         return (if XML.Token (Kind, "noteref") then Note_Reference else Link);
      elsif Tag in "h1" | "h2" | "h3" | "h4" | "h5" | "h6" then
         return Heading;
      elsif Tag = "p" then
         return Paragraph;
      elsif Tag in "strong" | "em" | "b" | "i" then
         return Emphasis;
      elsif Tag in "ol" | "ul" | "dl" then
         return List;
      elsif Tag in "li" | "dt" | "dd" then
         return List_Item;
      elsif Tag = "table" then
         return Table;
      elsif Tag = "tr" then
         return Row;
      elsif Tag in "td" | "th" then
         return Cell;
      elsif Tag in "figure" | "figcaption" then
         return Figure;
      elsif Tag = "img" then
         return Image;
      elsif Tag in "pre" | "code" then
         return Code_Block;
      elsif Tag = "br" then
         return Line_Break;
      elsif Tag = "hr" then
         return Rule;
      end if;
      return Generic_Element;
   end Semantics;

   procedure Load
     (Book : in out Containers.Source; P : Publications.Publication; ID : Types.Occurrence_ID;
      Stop : Jobs.Cancellation; Result : out Chapter; Status : out Code;
      Options : Preferences := (others => <>); Load_Images : Boolean := False)
   is
      Sheet : Styles.Table.Vector;
      Faces : Embedded.Faces.Vector;
      Pending : Character := ASCII.NUL;
      Current, Body_Index : Natural := 0;
      Invalid : exception;
      Attempts : Natural := 0;
      Image_Bytes : Natural := 0;
      function Position return Natural is (Length (Result.Visible));

      procedure Flush is
      begin
         if Pending /= ASCII.NUL and then Position > 0 and then Element (Result.Visible, Position) /= ASCII.LF then
            Append (Result.Visible, Pending);
         end if;
         Pending := ASCII.NUL;
      end Flush;

      procedure Emit (Data : String; Mode : White_Space) is
      begin
         for C of Data loop
            if Mode /= Preserve and then C in ' ' | ASCII.LF | ASCII.CR | ASCII.HT then
               if Mode = Pre_Line and then C = ASCII.LF then
                  Flush;
                  Append (Result.Visible, C);
               elsif Pending = ASCII.NUL then
                  Pending := ' ';
               end if;
            else
               Flush;
               Append (Result.Visible, C);
            end if;
         end loop;
      end Emit;

      procedure Close is
      begin
         if not Result.Info (Current).Suppressed and then Result.Info (Current).Style.Display = Block_Box then
            Pending := ASCII.LF;
         end if;
         Result.Info (Current).Limit := Position;
         Current := Result.Tree (Current).Parent;
      end Close;

      procedure Visit (I : Positive) is
         E : XML.Element renames Result.Tree (I);
         Tag : constant String := To_String (E.Name);
         N : Node;
         Lang : constant String := XML.Get (E, "lang", "http://www.w3.org/XML/1998/namespace");
      begin
         while Current /= E.Parent loop
            Close;
         end loop;
         if Tag = "body" and then E.Parent = 1 and then E.URI = HTML then
            if Body_Index /= 0 then
               raise Invalid;
            end if;
            Body_Index := I;
         end if;
         N.Style := Sheet (I);
         N.Kind := Semantics (E);
         N.Language := (if Current = 0 then P.Language else Result.Info (Current).Language);
         if Lang /= "" then
            N.Language := To_Unbounded_String (Lang);
         elsif XML.Get (E, "lang") /= "" then
            N.Language := To_Unbounded_String (XML.Get (E, "lang"));
         end if;
         if Current /= 0 then
            N.Link_Node := Result.Info (Current).Link_Node;
            N.Column := Result.Info (Current).Column;
            N.Table_Node := Result.Info (Current).Table_Node;
         end if;
         N.Suppressed := (Current /= 0 and then Result.Info (Current).Suppressed)
           or else (E.Parent = 1 and then I /= Body_Index)
           or else (not E.Is_Text and then E.URI /= HTML)
           or else Tag in "head" | "script" | "style" | "object" | "iframe" | "embed" | "template" | "audio" | "video"
           or else (for some F of E.Fields => F.URI = "" and then F.Name = "hidden")
           or else N.Style.Display = Hidden;
         if not N.Suppressed then
            if N.Kind = Table then
               N.Table_Node := I;
               N.Column := 0;
            elsif Current /= 0 and then (Tag = "li" or else N.Kind = Cell) then
               Result.Info (Current).Children := Result.Info (Current).Children + 1;
               N.Ordinal := Result.Info (Current).Children;
               if N.Kind = Cell and then N.Table_Node /= 0 and then Result.Info (Current).Kind = Row then
                  N.Column := N.Ordinal;
                  Result.Info (N.Table_Node).Children :=
                    Natural'Max (N.Column, Result.Info (N.Table_Node).Children);
               end if;
            end if;
            if N.Style.Display = Block_Box then
               Pending := ASCII.LF;
            elsif N.Kind = Cell and then Position > 0 and then Pending = ASCII.NUL then
               Pending := ' ';
            end if;
            N.ID := To_Unbounded_String (XML.Get (E, "id"));
            if N.ID /= "" then
               if Result.IDs.Contains (N.ID) then
                  Result.IDs.Replace (N.ID, 0);
               else
                  Result.IDs.Insert (N.ID, I);
               end if;
            end if;
            if N.Kind in Link | Note_Reference | Image then
               declare
                  Ref : constant String := XML.Get (E, (if N.Kind = Image then "src" else "href"));
               begin
                  if Ref /= "" then
                     N.Reference := URIs.Resolve (To_String (Result.Path), Ref);
                     if N.Kind = Link and then URIs.Web_Link (Ref) then
                        N.Web_Address := To_Unbounded_String (Ref);
                        N.Link_Node := I;
                     elsif not N.Reference.Valid then
                        Result.Blocked := Result.Blocked + 1;
                     elsif N.Kind /= Image then
                        N.Link_Node := I;
                     end if;
                  end if;
               end;
            end if;
         end if;
         N.First := Position;
         if not N.Suppressed then
            case N.Kind is
               when Text_Node => Emit (To_String (E.Content), N.Style.Spaces);
               when Image =>
                  if N.Reference.Valid then
                     Pending := ASCII.LF;
                     Flush;
                     N.First := Position;
                     if Load_Images and then Attempts < 16 and then Image_Bytes < 12 * 1024 * 1024 then
                        Attempts := Attempts + 1;
                        if (for some M of P.Manifest => M.Path = N.Reference.Path and then
                            (M.Media_Type = "image/png" or else M.Media_Type = "image/jpeg"
                             or else M.Media_Type = "image/gif" or else M.Media_Type = "image/svg+xml"))
                        then
                           declare
                              Picture : Media.Picture;
                              Code : Errors.Code;
                           begin
                              Media.Decode (Book, To_String (N.Reference.Path), Stop, Picture, Code);
                              if Code = OK then
                                 Image_Bytes := Image_Bytes + Picture.Width * Picture.Height * 4;
                                 Result.Pictures.Insert (I, Picture);
                              elsif Code in Stopped | Source_Changed then
                                 Status := Code;
                                 return;
                              else
                                 Result.Unsupported := Result.Unsupported + 1;
                              end if;
                           end;
                        end if;
                     end if;
                  end if;
                  Emit (XML.Get (E, "alt"), Collapse);
                  if N.Reference.Valid then
                     if Position = N.First then
                        Append (Result.Visible, Character'Val (239) & Character'Val (191) & Character'Val (188));
                     end if;
                     Pending := ASCII.LF;
                  end if;
               when Line_Break | Rule =>
                  Pending := ASCII.NUL;
                  Append (Result.Visible, ASCII.LF);
               when others => null;
            end case;
         end if;
         Result.Info.Append (N);
         Current := I;
      end Visit;

      procedure Load_Faces is
         Samples : array (1 .. Faces.Last_Index) of Unbounded_String;
      begin
         for N of Result.Info loop
            if N.Kind = Text_Node and then N.Limit > N.First and then not N.Suppressed then
               for I in reverse 1 .. Faces.Last_Index loop
                  if N.Style.Family = Faces (I).Family and then N.Style.Italic = Faces (I).Italic
                    and then N.Style.Weight = Faces (I).Weight
                  then
                     N.Face := I;
                     Append (Samples (I), Slice (Result.Visible, N.First + 1, N.Limit));
                     exit;
                  end if;
               end loop;
            end if;
         end loop;
         for I in Samples'Range loop
            if Length (Samples (I)) > 0 then
               declare
                  Valid : Boolean := False;
                  Path : constant Unbounded_String := Faces (I).Path;
               begin
                  if (for some M of P.Manifest => M.Path = Path and then
                    (M.Media_Type = "font/ttf" or else M.Media_Type = "font/otf"
                     or else M.Media_Type = "application/vnd.ms-opentype"
                     or else M.Media_Type = "application/font-sfnt"))
                  then
                     declare
                        Resource : constant Containers.Resource :=
                          Containers.Read (Book, To_String (Path), Stop, 4_194_304);
                     begin
                        if Resource.Status = OK then
                           Embedded.Add (To_String (Resource.Data), To_String (Samples (I)), I, Stop,
                                         Result.Fonts, Valid);
                        elsif Resource.Status in Source_Changed | Stopped then
                           Status := Resource.Status;
                           return;
                        end if;
                     end;
                  end if;
                  if Stop.Requested then
                     Status := Stopped;
                     return;
                  elsif not Valid then
                     Result.Unsupported := Result.Unsupported + 1;
                  end if;
               end;
            end if;
         end loop;
      end Load_Faces;
   begin
      Result := (others => <>);
      if not Containers.Ready (Book) or else Containers.Fingerprint (Book) /= P.ID then
         Status := Source_Changed;
         return;
      elsif Positive (ID) > P.Spine.Last_Index then
         Status := Missing;
         return;
      end if;
      Result.Path := P.Manifest (P.Spine (Positive (ID)).Reference).Path;
      Result.Occurrence := ID;
      XML.Load (Book, To_String (Result.Path), Stop, Result.Tree, Status);
      if Status /= OK then
         Result := (others => <>);
         return;
      elsif Result.Tree (1).Name /= "html" or else Result.Tree (1).URI /= HTML then
         raise Invalid;
      end if;
      CSS.Compute (Book, Result.Path, Result.Tree, Options, Stop, Sheet, Faces, Result.Unsupported, Status);
      if Status /= OK then
         Result := (others => <>);
         return;
      end if;
      for I in 1 .. Result.Tree.Last_Index loop
         if Stop.Requested then
            Result := (others => <>);
            Status := Stopped;
            return;
         end if;
         Visit (I);
         if Status /= OK then
            Result := (others => <>);
            return;
         end if;
      end loop;
      while Current /= 0 loop
         Close;
      end loop;
      if Body_Index = 0 then
         raise Invalid;
      elsif Load_Images and then not Faces.Is_Empty then
         Load_Faces;
         if Status /= OK then
            Result := (others => <>);
         end if;
      end if;
   exception
      when Invalid =>
         Result := (others => <>);
         Status := Invalid_XML;
   end Load;
end Books.Documents;
