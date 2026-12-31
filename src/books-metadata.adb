with Ada.Characters.Handling;
with Ada.Strings.Fixed;

package body Books.Metadata is
   use Ada.Strings.Unbounded;

   OPF : constant String := "http://www.idpf.org/2007/opf";
   DC : constant String := "http://purl.org/dc/elements/1.1/";
   XML_NS : constant String := "http://www.w3.org/XML/1998/namespace";

   function Lower (S : String) return String renames Ada.Characters.Handling.To_Lower;

   --  The first Limit bytes of S, cut back to a character's start.
   function Cut (S : String; Limit : Positive) return String is
      Last : Natural := S'Last;
   begin
      if S'Length <= Limit then
         return S;
      end if;
      Last := S'First + Limit - 1;
      while Last >= S'First and then Character'Pos (S (Last + 1)) in 16#80# .. 16#BF# loop
         Last := Last - 1;
      end loop;
      return S (S'First .. Last);
   end Cut;

   function Collapsed (Raw : String; Limit : Positive; Markup : Boolean) return String is
      Result : Unbounded_String;
      I : Natural := Raw'First;
      Space : Boolean := False;
      procedure Put (S : String) is
      begin
         if Space and then Length (Result) > 0 then
            Append (Result, ' ');
         end if;
         Space := False;
         Append (Result, S);
      end Put;
      --  The entity at I, with the length it takes; "" where none is known.
      procedure Entity (Value : out Unbounded_String; Taken : out Natural) is
         Semi : constant Natural := Ada.Strings.Fixed.Index (Raw (I .. Natural'Min (Raw'Last, I + 10)), ";");
         Name : constant String := (if Semi = 0 then "" else Raw (I + 1 .. Semi - 1));
      begin
         Taken := (if Semi = 0 then 0 else Semi - I + 1);
         Value := Null_Unbounded_String;
         if Name = "amp" then
            Value := To_Unbounded_String ("&");
         elsif Name = "lt" then
            Value := To_Unbounded_String ("<");
         elsif Name = "gt" then
            Value := To_Unbounded_String (">");
         elsif Name = "quot" then
            Value := To_Unbounded_String ("""");
         elsif Name = "apos" or else Name = "#39" then
            Value := To_Unbounded_String ("'");
         elsif Name = "nbsp" or else Name = "#160" then
            Value := To_Unbounded_String (" ");
         else
            Taken := 0;
         end if;
      end Entity;
   begin
      while I <= Raw'Last and then Length (Result) <= Limit loop
         case Raw (I) is
            when '<' =>
               declare
                  Close : constant Natural := Ada.Strings.Fixed.Index (Raw (I .. Raw'Last), ">");
                  Start : Positive := I + 1;
                  Stop : Natural;
               begin
                  if not Markup or else Close = 0 then
                     Put ("<");
                     I := I + 1;
                  else
                     --  A block's tag stands between words; an inline one,
                     --  such as em, does not.
                     if Start <= Close and then Raw (Start) = '/' then
                        Start := Start + 1;
                     end if;
                     Stop := Start - 1;
                     while Stop + 1 < Close and then Raw (Stop + 1) in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' loop
                        Stop := Stop + 1;
                     end loop;
                     if Lower (Raw (Start .. Stop)) in "p" | "br" | "div" | "li" | "ul" | "ol" | "dd" | "dt" | "dl"
                       | "h1" | "h2" | "h3" | "h4" | "h5" | "h6" | "tr" | "td" | "th" | "table" | "blockquote"
                       | "section" | "hr"
                     then
                        Space := True;
                     end if;
                     I := Close + 1;
                  end if;
               end;
            when ' ' | ASCII.HT | ASCII.LF | ASCII.CR =>
               Space := True;
               I := I + 1;
            when '&' =>
               declare
                  Value : Unbounded_String;
                  Taken : Natural;
               begin
                  if Markup then
                     Entity (Value, Taken);
                  else
                     Taken := 0;
                  end if;
                  if Taken = 0 then
                     Put ("&");
                     I := I + 1;
                  else
                     if To_String (Value) = " " then
                        Space := True;
                     else
                        Put (To_String (Value));
                     end if;
                     I := I + Taken;
                  end if;
               end;
            when others =>
               Put (Raw (I .. I));
               I := I + 1;
         end case;
      end loop;
      --  Cut where a word ends, its space is not kept.
      return Ada.Strings.Fixed.Trim (Cut (To_String (Result), Limit), Ada.Strings.Right);
   end Collapsed;

   function Plain (Raw : String; Limit : Positive) return String is (Collapsed (Raw, Limit, Markup => True));

   --  A value's text, its white space collapsed.
   function Trimmed (S : String) return Text is
     (To_Unbounded_String (Collapsed (S, Max_Value, Markup => False)));

   function Authors (Item : Book_Metadata) return String is
      Result : Unbounded_String;
      procedure Add (P : Person) is
      begin
         if Length (P.Name) > 0 then
            if Length (Result) > 0 then
               Append (Result, ", ");
            end if;
            Append (Result, P.Name);
         end if;
      end Add;
   begin
      for P of Item.Creators loop
         if Length (P.Role) = 0 or else P.Role = "aut" then
            Add (P);
         end if;
      end loop;
      if Length (Result) = 0 then
         for P of Item.Creators loop
            Add (P);
         end loop;
      end if;
      return To_String (Result);
   end Authors;

   function In_Language (Value : Text; Scripts : Alternates.Vector; Language : String) return String is
      function Primary (Tag : String) return String is
        (Lower (Tag (Tag'First .. (if Ada.Strings.Fixed.Index (Tag, "-") = 0 then Tag'Last
                                    else Ada.Strings.Fixed.Index (Tag, "-") - 1))));
   begin
      if Language /= "" then
         for A of Scripts loop
            if Lower (To_String (A.Language)) = Lower (Language) then
               return To_String (A.Value);
            end if;
         end loop;
         for A of Scripts loop
            if Length (A.Language) > 0 and then Primary (To_String (A.Language)) = Primary (Language) then
               return To_String (A.Value);
            end if;
         end loop;
      end if;
      return To_String (Value);
   end In_Language;

   function Read (Tree : XML.Elements.Vector; Metadata : Natural) return Book_Metadata is
      Result : Book_Metadata;
      --  A refinement: the meta's property, scheme and value, by the id of
      --  the element it refines.
      type Refinement is record
         Target, Property, Value, Language : Text;
      end record;
      package Refinements is new Ada.Containers.Vectors (Positive, Refinement);
      Refines : Refinements.Vector;

      --  The first value of Property refining Id; "" without one.
      function Refined (Id, Property : String) return String is
      begin
         if Id /= "" then
            for R of Refines loop
               if R.Target = Id and then R.Property = Property then
                  return To_String (R.Value);
               end if;
            end loop;
         end if;
         return "";
      end Refined;

      function Scripts_Of (Id : String) return Alternates.Vector is
         List : Alternates.Vector;
      begin
         if Id /= "" then
            for R of Refines loop
               if R.Target = Id and then R.Property = "alternate-script" and then List.Last_Index < Max_Entries then
                  List.Append (Alternate'(Language => R.Language, Value => R.Value));
               end if;
            end loop;
         end if;
         return List;
      end Scripts_Of;

      function Content (E : XML.Element) return String is (To_String (E.Content));

      function Below (I : Positive) return Boolean is (Tree (I).Parent = Metadata and then not Tree (I).Is_Text);

      --  People in display-seq order: those with a sequence by it, then the
      --  rest as listed.
      type Ranked is record
         Who : Person;
         Seq : Natural := 0;
      end record;
      package Ranked_Lists is new Ada.Containers.Vectors (Positive, Ranked);
      Creators, Contributors : Ranked_Lists.Vector;

      function Ordered (List : Ranked_Lists.Vector) return People.Vector is
         Out_List : People.Vector;
         Best : Natural;
         Taken : array (1 .. List.Last_Index) of Boolean := [others => False];
      begin
         loop
            Best := 0;
            for K in 1 .. List.Last_Index loop
               if not Taken (K) and then List (K).Seq > 0
                 and then (Best = 0 or else List (K).Seq < List (Best).Seq)
               then
                  Best := K;
               end if;
            end loop;
            exit when Best = 0;
            Taken (Best) := True;
            Out_List.Append (List (Best).Who);
         end loop;
         for K in 1 .. List.Last_Index loop
            if not Taken (K) then
               Out_List.Append (List (K).Who);
            end if;
         end loop;
         return Out_List;
      end Ordered;

      function Sequence (S : String) return Natural is
         T : constant String := Ada.Strings.Fixed.Trim (S, Ada.Strings.Both);
      begin
         if T'Length in 1 .. 6 and then (for all C of T => C in '0' .. '9') then
            return Natural'Value (T);
         end if;
         return 0;
      end Sequence;

      Main_Title : Natural := 0;
      First_Title : Natural := 0;
      Date_Chosen : Boolean := False;
   begin
      if Metadata = 0 then
         return Result;
      end if;
      --  First the refinements, which may follow what they refine.
      for I in Metadata + 1 .. Tree (Metadata).Last loop
         if Below (I) and then Tree (I).URI = OPF and then Tree (I).Name = "meta" then
            declare
               E : XML.Element renames Tree (I);
               Target : constant String := XML.Get (E, "refines");
            begin
               if Target'Length > 1 and then Target (Target'First) = '#'
                 and then Natural (Refines.Length) < 16 * Max_Entries
               then
                  Refines.Append (Refinement'(Target => To_Unbounded_String (Target (Target'First + 1 .. Target'Last)),
                                   Property => To_Unbounded_String (XML.Get (E, "property")),
                                   Value => Trimmed (Content (E)),
                                   Language => To_Unbounded_String (XML.Get (E, "lang", XML_NS))));
               end if;
            end;
         end if;
      end loop;
      for I in Metadata + 1 .. Tree (Metadata).Last loop
         if Below (I) then
            declare
               E : XML.Element renames Tree (I);
               Id : constant String := XML.Get (E, "id");
               Value : constant Text := Trimmed (Content (E));
            begin
               if E.URI = DC and then (E.Name = "creator" or else E.Name = "contributor") then
                  declare
                     Role : constant String :=
                       Lower ((if Refined (Id, "role") /= "" then Refined (Id, "role") else XML.Get (E, "role", OPF)));
                     File_As : constant String :=
                       (if Refined (Id, "file-as") /= "" then Refined (Id, "file-as") else XML.Get (E, "file-as", OPF));
                     Entry_Item : constant Ranked :=
                       (Who => (Name => Value, File_As => Trimmed (File_As),
                                Role => To_Unbounded_String (Cut (Role, 16)), Scripts => Scripts_Of (Id)),
                        Seq => Sequence (Refined (Id, "display-seq")));
                  begin
                     if Length (Value) = 0 then
                        null;
                     elsif E.Name = "creator" then
                        if Creators.Last_Index < Max_Entries then
                           Creators.Append (Entry_Item);
                        end if;
                     elsif Contributors.Last_Index < Max_Entries then
                        Contributors.Append (Entry_Item);
                     end if;
                  end;
               elsif E.URI = DC and then E.Name = "title" and then Length (Value) > 0 then
                  declare
                     Kind : constant String := Lower (Refined (Id, "title-type"));
                  begin
                     if First_Title = 0 then
                        First_Title := I;
                     end if;
                     if Kind = "main" and then Main_Title = 0 then
                        Main_Title := I;
                     elsif Kind = "subtitle" and then Length (Result.Subtitle) = 0 then
                        Result.Subtitle := Value;
                     elsif Kind = "collection" and then Length (Result.Series) = 0 then
                        Result.Series := Value;
                        Result.Series_Position := Trimmed (Refined (Id, "group-position"));
                     end if;
                  end;
               elsif E.URI = DC and then E.Name = "language" and then Length (Value) > 0 then
                  if Result.Languages.Last_Index < Max_Entries then
                     Result.Languages.Append (Value);
                  end if;
               elsif E.URI = DC and then E.Name = "subject" and then Length (Value) > 0 then
                  if Result.Subjects.Last_Index < Max_Entries then
                     Result.Subjects.Append (Value);
                  end if;
               elsif E.URI = DC and then E.Name = "publisher" and then Length (Result.Publisher) = 0 then
                  Result.Publisher := Value;
               elsif E.URI = DC and then E.Name = "rights" and then Length (Result.Rights) = 0 then
                  Result.Rights := Value;
               elsif E.URI = DC and then E.Name = "source" and then Length (Result.Source) = 0 then
                  Result.Source := Value;
               elsif E.URI = DC and then E.Name = "date" and then Length (Value) > 0 then
                  --  EPUB 2's opf:event: publication wins, a creation or
                  --  modification date only stands in.
                  declare
                     Event : constant String := Lower (XML.Get (E, "event", OPF));
                  begin
                     if not Date_Chosen and then (Event = "" or else Event = "publication") then
                        Result.Date := Value;
                        Date_Chosen := True;
                     elsif Length (Result.Date) = 0 then
                        Result.Date := Value;
                     end if;
                  end;
               elsif E.URI = DC and then E.Name = "description" and then Length (Result.Description) = 0 then
                  Result.Description := To_Unbounded_String (Plain (Content (E), Max_Description));
               elsif E.URI = DC and then E.Name = "identifier" and then Length (Result.ISBN) = 0 then
                  declare
                     Raw : constant String := To_String (Value);
                     Low : constant String := Lower (Raw);
                     Type_Code : constant String := Refined (Id, "identifier-type");
                  begin
                     if Low'Length > 9 and then Low (Low'First .. Low'First + 8) = "urn:isbn:" then
                        Result.ISBN := To_Unbounded_String (Raw (Raw'First + 9 .. Raw'Last));
                     elsif Low'Length > 5 and then Low (Low'First .. Low'First + 4) = "isbn:" then
                        Result.ISBN := To_Unbounded_String (Raw (Raw'First + 5 .. Raw'Last));
                     elsif Lower (XML.Get (E, "scheme", OPF)) = "isbn" or else Type_Code in "02" | "15" then
                        Result.ISBN := Value;
                     end if;
                  end;
               elsif E.URI = OPF and then E.Name = "meta" and then XML.Get (E, "refines") = "" then
                  declare
                     Property : constant String := XML.Get (E, "property");
                     Name : constant String := XML.Get (E, "name");
                  begin
                     if Property = "dcterms:modified" and then Length (Result.Modified) = 0 then
                        Result.Modified := Value;
                     elsif Property = "schema:accessibilitySummary" and then Length (Result.Accessibility_Summary) = 0
                     then
                        Result.Accessibility_Summary := To_Unbounded_String (Plain (Content (E), Max_Description));
                     elsif Property = "belongs-to-collection" and then Length (Result.Series) = 0
                       and then Lower (Refined (Id, "collection-type")) in "" | "series"
                       and then Length (Value) > 0
                     then
                        Result.Series := Value;
                        Result.Series_Position := Trimmed (Refined (Id, "group-position"));
                     elsif Name = "calibre:series" and then Length (Result.Series) = 0 then
                        Result.Series := Trimmed (XML.Get (E, "content"));
                     elsif Name = "calibre:series_index" and then Length (Result.Series_Position) = 0 then
                        --  Calibre writes 3.0 for the third book.
                        declare
                           Index : constant String := Ada.Strings.Fixed.Trim (XML.Get (E, "content"), Ada.Strings.Both);
                        begin
                           Result.Series_Position := To_Unbounded_String
                             (Cut ((if Index'Length > 2 and then Index (Index'Last - 1 .. Index'Last) = ".0"
                                    then Index (Index'First .. Index'Last - 2) else Index), Max_Value));
                        end;
                     end if;
                  end;
               end if;
            end;
         end if;
      end loop;
      if First_Title > 0 then
         declare
            Chosen : constant Positive := (if Main_Title > 0 then Main_Title else First_Title);
         begin
            Result.Title := Trimmed (Content (Tree (Chosen)));
            Result.Title_Scripts := Scripts_Of (XML.Get (Tree (Chosen), "id"));
         end;
      end if;
      --  A calibre series without a name says nothing.
      if Length (Result.Series) = 0 then
         Result.Series_Position := Null_Unbounded_String;
      end if;
      Result.Creators := Ordered (Creators);
      Result.Contributors := Ordered (Contributors);
      return Result;
   end Read;
end Books.Metadata;
