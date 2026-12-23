with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Guikit.Utf8;
with Books.CSS;
with Books.Limits;

package body Books.Documents is
   use Books.Errors, Books.Styles;
   use type Types.Publication_ID;
   HTML : constant String := "http://www.w3.org/1999/xhtml";
   --  Books' own attributes on elements it rewrites.
   Inline_URI : constant String := "urn:books:inline";
   EPUB : constant String := "http://www.idpf.org/2007/ops";

   function Searchable (Doc : Chapter) return String is
      Text : String := To_String (Doc.Visible);
   begin
      for G of Doc.Generated loop
         for I in G.First + 1 .. Natural'Min (G.Limit, Text'Last) loop
            Text (I) := ASCII.NUL;
         end loop;
      end loop;
      return Text;
   end Searchable;

   function Own_Text (Doc : Chapter; First, Limit : Natural) return Unbounded_String is
      Result : Unbounded_String;
      From : Natural := First;
      Last : constant Natural := Natural'Min (Limit, Length (Doc.Visible));
   begin
      for G of Doc.Generated loop
         exit when G.First >= Last;
         if G.Limit > From then
            if G.First > From then
               Append (Result, Unbounded_Slice (Doc.Visible, From + 1, G.First));
            end if;
            From := G.Limit;
         end if;
      end loop;
      if Last > From then
         Append (Result, Unbounded_Slice (Doc.Visible, From + 1, Last));
      end if;
      return Result;
   end Own_Text;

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
      --  The ::first-line styles, each with its element in Result.Tree.
      Line_Boxes : Styles.Pseudo_Boxes.Vector;
      Pending : Character := ASCII.NUL;
      Current, Body_Index : Natural := 0;
      Invalid : exception;
      Attempts : Natural := 0;
      Image_Bytes : Natural := 0;
      --  The preferences the chapter is styled at: Options, or a fixed
      --  page's (Fit_Page).
      Styled : Preferences := Options;
      --  Pictures are decoded at the size they can be shown at, the page's
      --  in pixels (at least 768, at most 2048), so a fixed page's artwork
      --  and drawings stay sharp.
      Picture_Side : constant Positive := Integer'Min (2_048, Integer'Max
        (768, Integer'Max (Options.Area, Integer'Max (Options.Width, Options.Height))));
      function Position return Natural is (Length (Result.Visible));

      --  Table columns are placed in a grid of up to Max_Columns: a cell
      --  takes the first column of its row that no cell above still covers
      --  with its rowspan, and covers colspan columns.
      Max_Columns : constant := 32;
      type Column_Counts is array (1 .. Max_Columns) of Natural;
      type Grid is record
         Below : Column_Counts := [others => 0];  --  Further rows a column is covered for.
         Taken : Column_Counts := [others => 0];  --  Nonzero for columns taken in the current row.
      end record;
      package Grids is new Ada.Containers.Ordered_Maps (Positive, Grid);
      Tables : Grids.Map;

      function Span_Of (E : XML.Element; Name : String; Limit : Positive) return Positive is
         Raw : constant String := XML.Get (E, Name);
      begin
         if Raw'Length in 1 .. 4 and then (for all C of Raw => C in '0' .. '9') then
            return Positive'Max (1, Natural'Min (Limit, Natural'Value (Raw)));
         end if;
         return 1;
      end Span_Of;

      procedure Start_Row (Table : Positive) is
         G : Grid := (if Tables.Contains (Table) then Tables (Table) else (others => <>));
      begin
         for C in G.Below'Range loop
            G.Taken (C) := (if G.Below (C) > 0 then 1 else 0);
            G.Below (C) := (if G.Below (C) > 0 then G.Below (C) - 1 else 0);
         end loop;
         Tables.Include (Table, G);
      end Start_Row;

      --  The first column of a cell spanning Columns and Rows.
      function Place_Cell (Table : Positive; Columns, Rows : Positive) return Positive is
         G : Grid := (if Tables.Contains (Table) then Tables (Table) else (others => <>));
         Column : Positive := 1;
      begin
         while Column < Max_Columns and then G.Taken (Column) /= 0 loop
            Column := Column + 1;
         end loop;
         for C in Column .. Natural'Min (Max_Columns, Column + Columns - 1) loop
            G.Taken (C) := 1;
            G.Below (C) := Natural'Max (G.Below (C), Rows - 1);
         end loop;
         Tables.Include (Table, G);
         return Column;
      end Place_Cell;

      --  Whether what is emitted is generated content (Chapter.Generated),
      --  and whether the space pending is.
      In_Generated, Pending_Generated : Boolean := False;
      procedure Put (C : Character; Generated : Boolean := In_Generated) is
      begin
         if Generated then
            if not Result.Generated.Is_Empty and then Result.Generated.Last_Element.Limit = Position then
               Result.Generated.Reference (Result.Generated.Last_Index).Limit := Position + 1;
            else
               Result.Generated.Append (Text_Span'(Position, Position + 1));
            end if;
         end if;
         Append (Result.Visible, C);
      end Put;

      procedure Flush is
      begin
         if Pending /= ASCII.NUL and then Position > 0 and then Element (Result.Visible, Position) /= ASCII.LF then
            Put (Pending, Pending = ' ' and then Pending_Generated);
         end if;
         Pending := ASCII.NUL;
         Pending_Generated := False;
      end Flush;

      procedure Emit (Data : String; Mode : White_Space) is
      begin
         for C of Data loop
            if Mode /= Preserve and then C in ' ' | ASCII.LF | ASCII.CR | ASCII.HT then
               if Mode = Pre_Line and then C = ASCII.LF then
                  Flush;
                  Put (C);
               elsif Pending = ASCII.NUL then
                  Pending := ' ';
                  Pending_Generated := In_Generated;
               end if;
            else
               Flush;
               Put (C);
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

      --  The generated boxes as elements of the tree, with Sheet in step:
      --  ::before as an element's first child and ::after as its last, each
      --  holding its text, and ::first-letter around the first letter (with
      --  any punctuation before it) of the element's first text.
      --  A family without an italic face gets a slanted copy of each of its
      --  upright faces, so font-synthesis' default draws its italics.
      procedure Synthesize_Italics is
         Declared : constant Natural := Faces.Last_Index;
      begin
         for I in 1 .. Declared loop
            if not Faces (I).Italic
              and then not (for some J in 1 .. Declared =>
                              Faces (J).Italic and then Faces (J).Family = Faces (I).Family)
            then
               declare
                  Copy : Embedded.Descriptor := Faces (I);
               begin
                  Copy.Italic := True;
                  Copy.Synthetic := True;
                  Faces.Append (Copy);
               end;
            end if;
         end loop;
      end Synthesize_Italics;

      --  Each element's last descendant, from the parents.
      procedure Recompute_Last is
      begin
         for J in 1 .. Result.Tree.Last_Index loop
            Result.Tree (J).Last := J;
         end loop;
         for J in reverse 2 .. Result.Tree.Last_Index loop
            declare
               P : constant Natural := Result.Tree (J).Parent;
            begin
               if P /= 0 then
                  Result.Tree (P).Last := Natural'Max (Result.Tree (P).Last, Result.Tree (J).Last);
               end if;
            end;
         end loop;
      end Recompute_Last;

      procedure Insert_Generated (Generated : Styles.Pseudo_Boxes.Vector) is
         Old_Tree : constant XML.Elements.Vector := Result.Tree;
         Old_Sheet : constant Styles.Table.Vector := Sheet;
         New_Index : array (0 .. Old_Tree.Last_Index) of Natural := [others => 0];
         Letter_For : array (1 .. Old_Tree.Last_Index) of Natural := [others => 0];
         G : Positive := 1;
         Text_Element : XML.Element;

         procedure Add (E : XML.Element; Style : Styles.Computed) is
         begin
            Result.Tree.Append (E);
            Sheet.Append (Style);
         end Add;

         --  Path, a percent-encoded publication path, as a reference from the chapter.
         function From_Chapter (Path : String) return String is
            Chapter : constant String := To_String (Result.Path);
            Common : Natural := 0;  --  The length of their common folders.
            Result_Ref : Unbounded_String;
         begin
            for K in 1 .. Natural'Min (Chapter'Length, Path'Length) loop
               exit when Chapter (Chapter'First + K - 1) /= Path (Path'First + K - 1);
               if Path (Path'First + K - 1) = '/' then
                  Common := K;
               end if;
            end loop;
            for K in Chapter'First + Common .. Chapter'Last loop
               if Chapter (K) = '/' then
                  Append (Result_Ref, "../");
               end if;
            end loop;
            for C of Path (Path'First + Common .. Path'Last) loop
               if C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '/' | '.' | '-' | '_' | '~' | '%' then
                  Append (Result_Ref, C);
               else
                  declare
                     Hex : constant String := "0123456789ABCDEF";
                  begin
                     Append (Result_Ref, '%' & Hex (Character'Pos (C) / 16 + 1) & Hex (Character'Pos (C) mod 16 + 1));
                  end;
               end if;
            end loop;
            return To_String (Result_Ref);
         end From_Chapter;

         --  A generated element and its content, a child of Parent: text, and
         --  images, their publication paths between NULs.
         procedure Add_Box (Parent : Positive; Name, Content : String; Style : Styles.Computed) is
            E : XML.Element;
            Box : Positive;
            I : Positive := Content'First;
            J : Natural;
         begin
            E.Parent := Parent;
            E.Name := To_Unbounded_String (Name);
            E.URI := To_Unbounded_String (HTML);
            E.Offset := Result.Tree (Parent).Offset;
            Add (E, Style);
            Box := Result.Tree.Last_Index;
            while I <= Content'Last loop
               J := Ada.Strings.Fixed.Index (Content (I .. Content'Last), "" & ASCII.NUL);
               if J /= I then
                  declare
                     Child : XML.Element;
                     Last : constant Natural := (if J = 0 then Content'Last else J - 1);
                  begin
                     Child.Parent := Box;
                     Child.Offset := E.Offset;
                     Child.Is_Text := True;
                     Child.Content := To_Unbounded_String (Content (I .. Last));
                     Add (Child, Styles.Defaults (Text_Element, Style));
                  end;
               end if;
               exit when J = 0;
               declare
                  Close : constant Natural := Ada.Strings.Fixed.Index (Content (J + 1 .. Content'Last), "" & ASCII.NUL);
                  Child : XML.Element;
               begin
                  exit when Close = 0;
                  Child.Parent := Box;
                  Child.Offset := E.Offset;
                  Child.Name := To_Unbounded_String ("img");
                  Child.URI := To_Unbounded_String (HTML);
                  Child.Fields.Append (XML.Attribute'(Name => To_Unbounded_String ("src"), URI => Null_Unbounded_String,
                                        Value => To_Unbounded_String (From_Chapter (Content (J + 1 .. Close - 1)))));
                  Child.Fields.Append (XML.Attribute'(Name => To_Unbounded_String ("alt"), URI => Null_Unbounded_String,
                                        Value => Null_Unbounded_String));
                  Add (Child, Styles.Defaults (Child, Style));
                  I := Close + 1;
               end;
            end loop;
         end Add_Box;

         --  The first text of K's subtree that is not only white space.
         function First_Text (K : Positive) return Natural is
         begin
            for J in K + 1 .. Natural'Max (K, Old_Tree (K).Last) loop
               if Old_Tree (J).Is_Text
                 and then (for some C of To_String (Old_Tree (J).Content) =>
                             C not in ' ' | ASCII.LF | ASCII.HT | ASCII.CR)
               then
                  return J;
               end if;
            end loop;
            return 0;
         end First_Text;

         --  Text node K split into its first letter with the punctuation and
         --  white space before it, in the ::first-letter box, and the rest.
         procedure Split_Letter (K : Positive; Box : Styles.Pseudo_Box) is
            Text : constant String := To_String (Old_Tree (K).Content);
            Parent : constant Natural := New_Index (Old_Tree (K).Parent);
            I : Positive := Text'First;
            Letter_End : Natural;
            C : Natural;
            Next : Integer;
            function Punctuation (C : Natural) return Boolean is
              (C in 16#21# .. 16#2F# | 16#3A# .. 16#40# | 16#5B# .. 16#60# | 16#7B# .. 16#7E# | 16#A1# | 16#AB#
                  | 16#BB# | 16#BF# | 16#2018# .. 16#201F# | 16#2039# | 16#203A#);
            procedure Piece (Content : String) is
               E : XML.Element := Old_Tree (K);
            begin
               if Content /= "" then
                  E.Parent := Parent;
                  E.Content := To_Unbounded_String (Content);
                  Add (E, Old_Sheet (K));
               end if;
            end Piece;
         begin
            while I <= Text'Last and then Text (I) in ' ' | ASCII.LF | ASCII.HT | ASCII.CR loop
               I := I + 1;
            end loop;
            --  Punctuation, one letter, then the marks on it.
            loop
               exit when I > Text'Last;
               Next := I;
               Guikit.Utf8.Decode_Next_Codepoint (Text, Next, C);
               I := Next;
               exit when not Punctuation (C);
            end loop;
            loop
               exit when I > Text'Last;
               Next := I;
               Guikit.Utf8.Decode_Next_Codepoint (Text, Next, C);
               exit when C not in 16#300# .. 16#36F#;
               I := Next;
            end loop;
            Letter_End := I - 1;
            --  Leading white space stays with the letter, to collapse as it did.
            Add_Box (Parent, "::first-letter", Text (Text'First .. Letter_End), Box.Style);
            Piece (Text (Letter_End + 1 .. Text'Last));
         end Split_Letter;
      begin
         if Generated.Is_Empty then
            return;
         end if;
         Text_Element.Is_Text := True;
         Result.Tree.Clear;
         Sheet.Clear;
         for K in 1 .. Old_Tree.Last_Index loop
            if Letter_For (K) /= 0 then
               Split_Letter (K, Generated (Letter_For (K)));
               New_Index (K) := Result.Tree.Last_Index;
            else
               declare
                  E : XML.Element := Old_Tree (K);
               begin
                  E.Parent := New_Index (E.Parent);
                  Add (E, Old_Sheet (K));
                  New_Index (K) := Result.Tree.Last_Index;
               end;
            end if;
            --  The boxes appear in the order the walk met them: an element's
            --  ::before and ::first-letter after it, ::after boxes where their
            --  element's subtree ends, innermost first.
            while G <= Generated.Last_Index and then Generated (G).Element = K
              and then Generated (G).Part /= Styles.After
            loop
               if Generated (G).Part = Styles.Before then
                  Add_Box (New_Index (K), "::before", To_String (Generated (G).Text), Generated (G).Style);
               elsif Generated (G).Part = Styles.First_Line then
                  Line_Boxes.Append (Generated (G));
                  Line_Boxes.Reference (Line_Boxes.Last_Index).Element := New_Index (K);
               else
                  declare
                     T : constant Natural := First_Text (K);
                  begin
                     if T /= 0 and then Letter_For (T) = 0 then
                        Letter_For (T) := G;
                     end if;
                  end;
               end if;
               G := G + 1;
            end loop;
            while G <= Generated.Last_Index and then Generated (G).Part = Styles.After
              and then Natural'Max (Generated (G).Element, Old_Tree (Generated (G).Element).Last) <= K
            loop
               Add_Box (New_Index (Generated (G).Element), "::after", To_String (Generated (G).Text),
                        Generated (G).Style);
               G := G + 1;
            end loop;
         end loop;
         Recompute_Last;
      end Insert_Generated;

      procedure Visit (I : Positive) is
         E : XML.Element renames Result.Tree (I);
         Tag : constant String := To_String (E.Name);
         N : Node;
         Lang : constant String := XML.Get (E, "lang", "http://www.w3.org/XML/1998/namespace");

         --  A list's counter before its first item: ol's start, or for a
         --  reversed list its number of items, less the step, then
         --  counter-reset and counter-set of list-item.
         procedure Start_List is
            Step : constant Integer :=
              (if N.Style.Count_Increment /= Styles.No_Count then N.Style.Count_Increment
               elsif Tag = "ol" and then (for some F of E.Fields => F.URI = "" and then F.Name = "reversed") then -1
               else 1);
            Raw : constant String := (if Tag = "ol" then XML.Get (E, "start") else "");
            Items : Natural := 0;
            First_Value : Integer := 1;
         begin
            if Step < 0 then
               for J in I + 1 .. E.Last loop
                  if Result.Tree (J).Parent = I and then Result.Tree (J).Name = "li" then
                     Items := Items + 1;
                  end if;
               end loop;
               First_Value := Items;
            end if;
            if Raw'Length in 1 .. 9 and then (for all C of Raw (Raw'First + (if Raw (Raw'First) = '-' then 1 else 0)
                                                     .. Raw'Last) => C in '0' .. '9')
              and then Raw /= "-"
            then
               First_Value := Integer'Value (Raw);
            end if;
            N.Counter := First_Value - Step;
            if N.Style.Count_Reset /= Styles.No_Count then
               N.Counter := N.Style.Count_Reset;
            end if;
            if N.Style.Count_Set /= Styles.No_Count then
               N.Counter := N.Style.Count_Set;
            end if;
         end Start_List;

         --  An item's value: its value attribute, or its list's counter
         --  stepped by its counter-increment (the list's step by default),
         --  then its counter-set; the list's counter follows it.
         procedure Count_Item (List_Node : Positive) is
            Raw : constant String := XML.Get (E, "value");
            Owner : Node renames Result.Info (List_Node);
            Step : constant Integer :=
              (if N.Style.Count_Increment /= Styles.No_Count then N.Style.Count_Increment
               elsif Owner.Style.Count_Increment /= Styles.No_Count then Owner.Style.Count_Increment
               elsif (for some F of Result.Tree (List_Node).Fields => F.URI = "" and then F.Name = "reversed") then -1
               else 1);
         begin
            if Raw'Length in 1 .. 9 and then (for all C of Raw (Raw'First + (if Raw (Raw'First) = '-' then 1 else 0)
                                                     .. Raw'Last) => C in '0' .. '9')
              and then Raw /= "-"
            then
               N.Counter := Integer'Value (Raw);
            else
               N.Counter := Owner.Counter + Step;
            end if;
            if N.Style.Count_Set /= Styles.No_Count then
               N.Counter := N.Style.Count_Set;
            end if;
            Owner.Counter := N.Counter;
         end Count_Item;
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
            N.Span := Result.Info (Current).Span;
            N.Table_Node := Result.Info (Current).Table_Node;
         end if;
         N.Generated := (Current /= 0 and then Result.Info (Current).Generated)
           or else (not E.Is_Text and then To_String (E.Name) in "::before" | "::after");
         In_Generated := N.Generated;
         N.Suppressed := (Current /= 0 and then Result.Info (Current).Suppressed)
           or else (E.Parent = 1 and then I /= Body_Index)
           or else (not E.Is_Text and then E.URI /= HTML)
           or else Tag in "head" | "script" | "style" | "object" | "iframe" | "embed" | "template" | "audio" | "video"
           or else (for some F of E.Fields => F.URI = "" and then F.Name = "hidden")
           or else N.Style.Display = Hidden;
         if not N.Suppressed then
            if N.Kind = List then
               Start_List;
            end if;
            if N.Kind = Table then
               N.Table_Node := I;
               N.Column := 0;
               N.Span := 1;
            elsif N.Kind = Row and then N.Table_Node /= 0 then
               Start_Row (N.Table_Node);
            elsif Current /= 0 and then (Tag = "li" or else N.Kind = Cell) then
               Result.Info (Current).Children := Result.Info (Current).Children + 1;
               N.Ordinal := Result.Info (Current).Children;
               if Tag = "li" then
                  Count_Item (Current);
               end if;
               if N.Kind = Cell and then N.Table_Node /= 0 and then Result.Info (Current).Kind = Row then
                  N.Span := Span_Of (E, "colspan", Max_Columns);
                  N.Column := Place_Cell (N.Table_Node, N.Span, Span_Of (E, "rowspan", 1_000));
                  Result.Info (N.Table_Node).Children :=
                    Natural'Max (N.Column + N.Span - 1, Result.Info (N.Table_Node).Children);
               end if;
            end if;
            --  A float or an absolutely positioned box is a block box; Books
            --  floats and positions none inside a table, and a positioned box
            --  is not floated.
            if N.Table_Node /= 0 then
               N.Style.Floating := Styles.No_Float;
               N.Style.Position := Styles.Static_Position;
            elsif N.Style.Position = Styles.Absolute_Position then
               N.Style.Floating := Styles.No_Float;
               N.Style.Display := (if N.Style.Display = Hidden then Hidden else Block_Box);
            elsif N.Style.Floating /= Styles.No_Float and then N.Style.Display = Inline_Box then
               N.Style.Display := Block_Box;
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
                  declare
                     --  An inline SVG drawing (Inline_Images).
                     Drawn : constant String := XML.Get (E, "svg", Inline_URI);
                     Sheet : constant String := XML.Get (E, "sheet", Inline_URI);
                  begin
                     if N.Reference.Valid then
                        Pending := ASCII.LF;
                        Flush;
                        N.First := Position;
                        if Load_Images and then Attempts < 16 and then Image_Bytes < 12 * 1024 * 1024 then
                           Attempts := Attempts + 1;
                           if Drawn /= "" or else (for some M of P.Manifest =>
                                 M.Path = N.Reference.Path and then Publications.Is_Image (To_String (M.Media_Type)))
                           then
                              declare
                                 Picture : Media.Picture;
                                 Code : Errors.Code;
                              begin
                                 if Drawn /= "" then
                                    --  The drawing styled by the chapter's sheets
                                    --  where both fit what is decoded.
                                    if Sheet /= "" and then Drawn'Length + Sheet'Length + 32 <= 8_388_608 then
                                       declare
                                          Root_End : constant Natural := Ada.Strings.Fixed.Index (Drawn, ">");
                                       begin
                                          Media.Decode_Data
                                            (Drawn (Drawn'First .. Root_End) & "<style><![CDATA[" & Sheet
                                             & "]]></style>" & Drawn (Root_End + 1 .. Drawn'Last), Stop, Picture,
                                             Code, Picture_Side);
                                       end;
                                    else
                                       Media.Decode_Data (Drawn, Stop, Picture, Code, Picture_Side);
                                    end if;
                                 else
                                    Media.Decode (Book, To_String (N.Reference.Path), Stop, Picture, Code,
                                                  Picture_Side);
                                 end if;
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
                           Put (Character'Val (239));
                           Put (Character'Val (191));
                           Put (Character'Val (188));
                        end if;
                        Pending := ASCII.LF;
                     end if;
                  end;
               when Line_Break | Rule =>
                  Pending := ASCII.NUL;
                  Append (Result.Visible, ASCII.LF);
               when others => null;
            end case;
         end if;
         Result.Info.Append (N);
         Current := I;
      end Visit;

      --  CSS font matching: the first family of the list with a face of the
      --  wanted style, and of those the nearest weight. A generic family ends
      --  the search with the reader's font. A family without the style is
      --  passed over; Synthesize_Italics gives each family an italic.
      function Select_Face (Style : Styles.Computed; Point : Natural := 0) return Natural is
         List : constant String := To_String (Style.Family);
         Want : constant Positive := Style.Weight;
         --  How far a face is from Want: CSS's order, smaller first.
         function Rank (F : Embedded.Descriptor) return Natural is
         begin
            if Want in F.Weight .. F.Heaviest then
               return 0;
            elsif Want in 400 .. 500 then
               return (if F.Weight > Want and then F.Weight <= 500 then F.Weight - Want
                       elsif F.Heaviest < Want then 1_000 + Want - F.Heaviest else 2_000 + F.Weight - Want);
            elsif Want < 400 then
               return (if F.Heaviest < Want then Want - F.Heaviest else 1_000 + F.Weight - Want);
            else
               return (if F.Weight > Want then F.Weight - Want else 1_000 + Want - F.Heaviest);
            end if;
         end Rank;
         Start : Positive := List'First;
         Stop_At : Natural;
      begin
         while Start <= List'Last loop
            Stop_At := Ada.Strings.Fixed.Index (List, ",", Start);
            if Stop_At = 0 then
               Stop_At := List'Last + 1;
            end if;
            declare
               Family : constant String := Ada.Characters.Handling.To_Lower (List (Start .. Stop_At - 1));
               Best : Natural := 0;
            begin
               if Family in "serif" | "sans-serif" | "monospace" | "cursive" | "fantasy" | "system-ui" | "ui-serif"
                          | "ui-sans-serif" | "ui-monospace" | "ui-rounded" | "math" | "emoji" | "fangsong"
               then
                  return 0;
               end if;
               for I in 1 .. Faces.Last_Index loop
                  if Faces (I).Family = Family and then Faces (I).Italic = Style.Italic
                    and then (Point = 0 or else Embedded.Covers (Faces (I), Point))
                    and then (Best = 0 or else Rank (Faces (I)) <= Rank (Faces (Best)))
                  then
                     Best := I;
                  end if;
               end loop;
               if Best /= 0 then
                  return Best;
               end if;
            end;
            Start := Stop_At + 1;
         end loop;
         return 0;
      end Select_Face;

      --  Text nodes whose style names a family with unicode-range faces,
      --  split where the face Select_Face gives their characters changes,
      --  so each node draws with one face. White space and controls stay
      --  with the run they are in.
      procedure Split_By_Range is
         Old_Tree : constant XML.Elements.Vector := Result.Tree;
         Old_Sheet : constant Styles.Table.Vector := Sheet;
         New_Index : array (0 .. Old_Tree.Last_Index) of Natural := [others => 0];
         --  Whether a family in List has a face with ranges.
         function Ranged (List : String) return Boolean is
            Start : Positive := List'First;
            Stop_At : Natural;
         begin
            while Start <= List'Last loop
               Stop_At := Ada.Strings.Fixed.Index (List, ",", Start);
               if Stop_At = 0 then
                  Stop_At := List'Last + 1;
               end if;
               if (for some F of Faces => F.Range_Count > 0
                     and then To_String (F.Family) = Ada.Characters.Handling.To_Lower (List (Start .. Stop_At - 1)))
               then
                  return True;
               end if;
               Start := Stop_At + 1;
            end loop;
            return False;
         end Ranged;
      begin
         if not (for some F of Faces => F.Range_Count > 0) then
            return;
         end if;
         Result.Tree.Clear;
         Sheet.Clear;
         for K in 1 .. Old_Tree.Last_Index loop
            declare
               E : XML.Element := Old_Tree (K);
            begin
               E.Parent := New_Index (E.Parent);
               if E.Is_Text and then Ranged (To_String (Old_Sheet (K).Family)) then
                  declare
                     Text : constant String := To_String (E.Content);
                     Run_Start : Positive := Text'First;
                     Run_Face : Integer := -1;
                     I : Positive := Text'First;
                     Next : Positive;
                     C : Natural;
                  begin
                     while I <= Text'Last loop
                        Next := I;
                        Guikit.Utf8.Decode_Next_Codepoint (Text, Next, C);
                        if C > 32 then
                           declare
                              F : constant Natural := Select_Face (Old_Sheet (K), C);
                           begin
                              if Run_Face = -1 then
                                 Run_Face := F;
                              elsif F /= Run_Face then
                                 E.Content := To_Unbounded_String (Text (Run_Start .. I - 1));
                                 Result.Tree.Append (E);
                                 Sheet.Append (Old_Sheet (K));
                                 Run_Start := I;
                                 Run_Face := F;
                              end if;
                           end;
                        end if;
                        I := Next;
                     end loop;
                     E.Content := To_Unbounded_String (Text (Run_Start .. Text'Last));
                  end;
               end if;
               Result.Tree.Append (E);
               Sheet.Append (Old_Sheet (K));
               New_Index (K) := Result.Tree.Last_Index;
            end;
         end loop;
         Recompute_Last;
         for Box of Line_Boxes loop
            Box.Element := New_Index (Box.Element);
         end loop;
      end Split_By_Range;

      procedure Load_Faces is
         Samples : array (1 .. Faces.Last_Index) of Unbounded_String;
         --  The first codepoint of S that is not white space, 0 if none.
         function First_Point (S : String) return Natural is
            I : Positive := S'First;
            Next : Positive;
            C : Natural;
         begin
            while I <= S'Last loop
               Next := I;
               Guikit.Utf8.Decode_Next_Codepoint (S, Next, C);
               if C > 32 then
                  return C;
               end if;
               I := Next;
            end loop;
            return 0;
         end First_Point;
      begin
         for N of Result.Info loop
            if N.Kind = Text_Node and then N.Limit > N.First and then not N.Suppressed then
               declare
                  I : constant Natural :=
                    Select_Face (N.Style, First_Point (Slice (Result.Visible, N.First + 1, N.Limit)));
               begin
                  if I /= 0 then
                     N.Face := I;
                     N.Embolden := N.Style.Weight >= 600 and then Faces (I).Heaviest < 600;
                     if Length (Samples (I)) > 0 then
                        Append (Samples (I), Character'Val (10));
                     end if;
                     Append (Samples (I), Slice (Result.Visible, N.First + 1, N.Limit));
                  end if;
               end;
            end if;
         end loop;
         for I in Samples'Range loop
            if Length (Samples (I)) > 0 then
               declare
                  Valid : Boolean := False;
                  Path : constant Unbounded_String := Faces (I).Path;
               begin
                  if (for some M of P.Manifest =>
                        M.Path = Path and then Publications.Is_Font (To_String (M.Media_Type)))
                  then
                     declare
                        Resource : constant Containers.Resource :=
                          Containers.Read (Book, To_String (Path), Stop, 4_194_304);
                     begin
                        if Resource.Status = OK then
                           declare
                              Data : String := To_String (Resource.Data);
                              Readable : Boolean;
                           begin
                              Publications.Deobfuscate (P, Path, Data, Readable);
                              if Readable then
                                 declare
                                    Font : constant String := Embedded.Unpack (Data, Readable);
                                 begin
                                    if Readable then
                                       Embedded.Add (Font, To_String (Samples (I)), I, Stop, Result.Fonts, Valid,
                                                     Slanted => Faces (I).Synthetic);
                                    end if;
                                 end;
                              end if;
                           end;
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

      --  An inline svg element is shown as an image, sized by its width and
      --  height (100% wide without one). One that only draws an image, as
      --  fixed pages and covers wrap their artwork, becomes an img of that
      --  image; any other is written out as an SVG document of its own, the
      --  publication's images it draws embedded as data URIs (nothing from
      --  outside it), and drawn by Imagelib (Inline_URI's svg attribute).
      procedure Inline_Images is
         SVG : constant String := "http://www.w3.org/2000/svg";
         Link : constant String := "http://www.w3.org/1999/xlink";
         XML_NS : constant String := "http://www.w3.org/XML/1998/namespace";
         Max_Drawing : constant := 8_388_608;
         Too_Big : exception;

         function Field (E : XML.Element; Name : String; URI : String := "") return String is
           (XML.Get (E, Name, URI));

         function Href (E : XML.Element) return String is
           (if Field (E, "href", Link) /= "" then Field (E, "href", Link) else Field (E, "href"));

         --  A length attribute as CSS: a bare number in px.
         function Length (Value : String) return String is
           (if Value /= "" and then (for all C of Value => C in '0' .. '9' | '.') then Value & "px" else Value);

         function Base64 (Data : String) return String is
            Alphabet : constant String := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
            Result : String (1 .. (Data'Length + 2) / 3 * 4);
            Last : Natural := 0;
            I : Natural := Data'First;
         begin
            while I <= Data'Last loop
               declare
                  Count : constant Positive := Natural'Min (3, Data'Last - I + 1);
                  B0 : constant Natural := Character'Pos (Data (I));
                  B1 : constant Natural := (if Count > 1 then Character'Pos (Data (I + 1)) else 0);
                  B2 : constant Natural := (if Count > 2 then Character'Pos (Data (I + 2)) else 0);
                  Word : constant Natural := B0 * 65_536 + B1 * 256 + B2;
               begin
                  Result (Last + 1) := Alphabet (Word / 262_144 + 1);
                  Result (Last + 2) := Alphabet (Word / 4_096 mod 64 + 1);
                  Result (Last + 3) := (if Count > 1 then Alphabet (Word / 64 mod 64 + 1) else '=');
                  Result (Last + 4) := (if Count > 2 then Alphabet (Word mod 64 + 1) else '=');
                  Last := Last + 4;
               end;
               I := I + 3;
            end loop;
            return Result (1 .. Last);
         end Base64;

         function Escape (Value : String) return String is
            Out_Text : Unbounded_String;
         begin
            for C of Value loop
               case C is
                  when '&' => Append (Out_Text, "&amp;");
                  when '<' => Append (Out_Text, "&lt;");
                  when '>' => Append (Out_Text, "&gt;");
                  when '"' => Append (Out_Text, "&quot;");
                  when others => Append (Out_Text, C);
               end case;
            end loop;
            return To_String (Out_Text);
         end Escape;

         --  A publication image an SVG image draws, as a data URI; a data URI
         --  as it is; nothing for any other reference.
         function Embedded (Reference : String) return String is
         begin
            if Reference'Length > 5 and then Ada.Characters.Handling.To_Lower
              (Reference (Reference'First .. Reference'First + 4)) = "data:"
            then
               return Reference;
            end if;
            declare
               Target : constant URIs.Target := URIs.Resolve (To_String (Result.Path), Reference);
            begin
               if Target.Valid then
                  for M of P.Manifest loop
                     if M.Path = Target.Path and then Publications.Is_Image (To_String (M.Media_Type)) then
                        declare
                           Data : constant Containers.Resource :=
                             Containers.Read (Book, To_String (Target.Path), Stop, 4_194_304);
                        begin
                           if Data.Status = OK then
                              return "data:" & To_String (M.Media_Type) & ";base64," & Base64 (To_String (Data.Data));
                           end if;
                        end;
                     end if;
                  end loop;
               end if;
            end;
            return "";
         end Embedded;

         --  The chapter's own style sheets, its style elements' text and the
         --  publication's sheets it links, for screens (without @import),
         --  read once for the first drawing; empty without publisher styles.
         Sheets : Unbounded_String;
         Sheets_Read : Boolean := False;
         function For_Screen (Query : String) return Boolean is
           (Query = "" or else Ada.Strings.Fixed.Index (Ada.Characters.Handling.To_Lower (Query), "screen") /= 0
            or else Ada.Strings.Fixed.Index (Ada.Characters.Handling.To_Lower (Query), "all") /= 0);
         procedure Read_Sheets is
         begin
            Sheets_Read := True;
            if not Styled.Publisher then
               return;
            end if;
            for I in 1 .. Result.Tree.Last_Index loop
               declare
                  E : XML.Element renames Result.Tree (I);
               begin
                  exit when Length (Sheets) > Max_Drawing / 2;
                  if not E.Is_Text and then E.URI = HTML and then E.Name = "style"
                    and then For_Screen (Field (E, "media"))
                  then
                     for J in I + 1 .. Natural'Max (I, E.Last) loop
                        if Result.Tree (J).Is_Text then
                           Append (Sheets, Result.Tree (J).Content);
                        end if;
                     end loop;
                     Append (Sheets, ASCII.LF);
                  elsif not E.Is_Text and then E.URI = HTML and then E.Name = "link"
                    and then XML.Token (Field (E, "rel"), "stylesheet") and then For_Screen (Field (E, "media"))
                  then
                     declare
                        Target : constant URIs.Target := URIs.Resolve (To_String (Result.Path), Field (E, "href"));
                     begin
                        if Target.Valid and then (for some M of P.Manifest =>
                                                    M.Path = Target.Path and then M.Media_Type = "text/css")
                        then
                           declare
                              Data : constant Containers.Resource :=
                                Containers.Read (Book, To_String (Target.Path), Stop, 1_048_576);
                           begin
                              if Data.Status = OK then
                                 Append (Sheets, Data.Data);
                                 Append (Sheets, ASCII.LF);
                              end if;
                           end;
                        end if;
                     end;
                  end if;
               end;
            end loop;
            --  Kept out of the markup's CDATA end.
            declare
               Text : constant String := To_String (Sheets);
               Kept : Unbounded_String;
               I : Natural := Text'First;
            begin
               while I <= Text'Last loop
                  if I + 2 <= Text'Last and then Text (I .. I + 2) = "]]>" then
                     Append (Kept, "]] >");
                     I := I + 3;
                  else
                     Append (Kept, Text (I));
                     I := I + 1;
                  end if;
               end loop;
               Sheets := Kept;
            end;
         end Read_Sheets;

         --  Element K and its subtree as SVG markup.
         procedure Write (K : Positive; Into : in out Unbounded_String; Root : Boolean) is
            E : XML.Element renames Result.Tree (K);
            Name : constant String := To_String (E.Name);
         begin
            if Length (Into) > Max_Drawing then
               raise Too_Big;
            elsif E.Is_Text then
               Append (Into, Escape (To_String (E.Content)));
               return;
            end if;
            Append (Into, "<" & Name);
            if Root then
               Append (Into, " xmlns=""" & SVG & """ xmlns:xlink=""" & Link & """");
            elsif E.URI /= SVG then
               Append (Into, " xmlns=""" & Escape (To_String (E.URI)) & """");
            end if;
            for F of E.Fields loop
               declare
                  Key : constant String := To_String (F.Name);
                  Value : constant String :=
                    (if E.URI = SVG and then Name = "image" and then Key = "href"
                       and then F.URI in Null_Unbounded_String | To_Unbounded_String (Link)
                     then Embedded (To_String (F.Value)) else To_String (F.Value));
               begin
                  if F.URI = "" then
                     Append (Into, " " & Key & "=""" & Escape (Value) & """");
                  elsif F.URI = Link then
                     Append (Into, " xlink:" & Key & "=""" & Escape (Value) & """");
                  elsif F.URI = XML_NS then
                     Append (Into, " xml:" & Key & "=""" & Escape (Value) & """");
                  end if;
               end;
            end loop;
            Append (Into, ">");
            for J in K + 1 .. Natural'Max (K, E.Last) loop
               if Result.Tree (J).Parent = K then
                  Write (J, Into, False);
               end if;
            end loop;
            Append (Into, "</" & Name & ">");
         end Write;
      begin
         for I in 1 .. Result.Tree.Last_Index loop
            declare
               E : XML.Element renames Result.Tree (I);
            begin
               if not E.Is_Text and then E.URI = SVG and then E.Name = "svg"
                 and then (E.Parent = 0 or else Result.Tree (E.Parent).URI /= SVG)
               then
                  declare
                     Images, Other_Items : Natural := 0;
                     Only : Natural := 0;
                     Drawing : Unbounded_String;
                     Size : constant String :=
                       (if Field (E, "width") /= "" then "width:" & Length (Field (E, "width")) & ";"
                        else "width:100%;")
                       & (if Field (E, "height") /= "" then "height:" & Length (Field (E, "height")) & ";" else "");
                     Kept : XML.Attributes.Vector;
                  begin
                     for J in I + 1 .. Natural'Max (I, E.Last) loop
                        declare
                           Item : XML.Element renames Result.Tree (J);
                        begin
                           if Item.Is_Text then
                              null;
                           elsif Item.URI = SVG and then Item.Name = "image" and then Href (Item) /= "" then
                              Images := Images + 1;
                              Only := J;
                           elsif not (Item.URI = SVG and then To_String (Item.Name) in "title" | "desc" | "metadata")
                           then
                              Other_Items := Other_Items + 1;
                           end if;
                        end;
                     end loop;
                     for F of E.Fields loop
                        if F.URI = "" and then To_String (F.Name) in "id" | "class" | "lang" then
                           Kept.Append (F);
                        end if;
                     end loop;
                     if Images = 1 and then Other_Items = 0 then
                        Kept.Append (XML.Attribute'(To_Unbounded_String ("src"), Null_Unbounded_String,
                                                    To_Unbounded_String (Href (Result.Tree (Only)))));
                     else
                        begin
                           Write (I, Drawing, True);
                        exception
                           when Too_Big => Drawing := Null_Unbounded_String;
                        end;
                        Kept.Append (XML.Attribute'(To_Unbounded_String ("src"), Null_Unbounded_String,
                                                    To_Unbounded_String ("#")));
                        Kept.Append (XML.Attribute'(To_Unbounded_String ("svg"), To_Unbounded_String (Inline_URI),
                                                    Drawing));
                        if not Sheets_Read then
                           Read_Sheets;
                        end if;
                        if Length (Sheets) > 0 then
                           Kept.Append (XML.Attribute'(To_Unbounded_String ("sheet"), To_Unbounded_String (Inline_URI),
                                                       Sheets));
                        end if;
                     end if;
                     Kept.Append (XML.Attribute'(To_Unbounded_String ("alt"), Null_Unbounded_String,
                                                 Null_Unbounded_String));
                     Kept.Append (XML.Attribute'(To_Unbounded_String ("style"), Null_Unbounded_String,
                                                 To_Unbounded_String (Size & Field (E, "style"))));
                     E.Name := To_Unbounded_String ("img");
                     E.URI := To_Unbounded_String (HTML);
                     E.Fields := Kept;
                  end;
               end if;
            end;
         end loop;
      end Inline_Images;

      --  A fixed page is styled at the scale that fits its viewport, from
      --  its viewport meta, else the package's rendition:viewport, else
      --  the page area, into Options' area (or width) and height; at CSS's medium
      --  size and with the publisher's styles, as it was designed.
      procedure Fit_Page is
         Area : constant Positive := (if Options.Area > 0 then Options.Area else Options.Width);
         Page_W, Page_H : Natural := 0;
      begin
         for E of Result.Tree loop
            if not E.Is_Text and then E.URI = HTML and then E.Name = "meta"
              and then Ada.Characters.Handling.To_Lower (XML.Get (E, "name")) = "viewport"
            then
               Publications.Parse_Viewport (XML.Get (E, "content"), Page_W, Page_H);
               exit;
            end if;
         end loop;
         if Page_W = 0 or else Page_H = 0 then
            Page_W := P.Viewport_Width;
            Page_H := P.Viewport_Height;
         end if;
         if Page_W = 0 or else Page_H = 0 then
            Page_W := Positive (Float'Max (1.0, Float (Area) / Options.Scale));
            Page_H := Positive (Float'Max (1.0, Float (Options.Height) / Options.Scale));
         end if;
         declare
            Fit : constant Float := Float'Max
              (0.01, Float'Min (8.0, Float'Min (Float (Area) / Float (Page_W),
                                              Float (Options.Height) / Float (Page_H))));
         begin
            Result.Fixed := True;
            Result.Area_Width := Area;
            Result.Page_Width := Positive (Float'Max (1.0, Float'Rounding (Float (Page_W) * Fit)));
            Result.Page_Height := Positive (Float'Max (1.0, Float'Rounding (Float (Page_H) * Fit)));
            Styled := (Options with delta Width => Result.Page_Width, Height => Result.Page_Height,
                       Scale => Fit, Base_Size => 16, Publisher => True);
         end;
      end Fit_Page;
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
      if P.Spine (Positive (ID)).Fixed then
         Fit_Page;
      end if;
      Result.Scale := Styled.Scale;
      Inline_Images;
      declare
         Generated : Styles.Pseudo_Boxes.Vector;
      begin
         CSS.Compute (Book, Result.Path, Result.Tree, Styled, Stop, Sheet, Faces, Result.Unsupported, Status,
                      Generated);
         if Status /= OK then
            Result := (others => <>);
            return;
         end if;
         Synthesize_Italics;
         Insert_Generated (Generated);
         Split_By_Range;
      end;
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
      for Box of Line_Boxes loop
         Result.First_Lines.Append (Box.Style);
         Result.Info (Box.Element).First_Line := Result.First_Lines.Last_Index;
      end loop;
      if Body_Index = 0 then
         raise Invalid;
      elsif Load_Images and then not Faces.Is_Empty then
         Load_Faces;
         if Status /= OK then
            Result := (others => <>);
            return;
         end if;
      end if;
      declare
         use type Limits.Size;
         Bytes : Limits.Size := Limits.Size (Result.Tree.Capacity) * (XML.Element'Size / 8)
           + Limits.Size (Result.Info.Capacity) * (Node'Size / 8)
           + Limits.Size (Result.Generated.Capacity) * (Text_Span'Size / 8)
           + Limits.Size (Length (Result.Visible)) + Limits.Size (Result.IDs.Length) * 64;
      begin
         for E of Result.Tree loop
            Bytes := Bytes + Limits.Size (Length (E.Name) + Length (E.URI) + Length (E.Content))
              + Limits.Size (E.Fields.Capacity) * (XML.Attribute'Size / 8);
            for F of E.Fields loop
               Bytes := Bytes + Limits.Size (Length (F.Name) + Length (F.URI) + Length (F.Value));
            end loop;
         end loop;
         if not Budgets.Reserve (Result.Reservation, Budgets.Documents, Bytes) then
            Result := (others => <>);
            Status := Too_Large;
         end if;
      end;
   exception
      when Invalid =>
         Result := (others => <>);
         Status := Invalid_XML;
   end Load;
end Books.Documents;
