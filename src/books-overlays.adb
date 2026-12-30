with Books.URIs;
with Books.XML;

package body Books.Overlays is

   use Ada.Strings.Unbounded;
   use type Books.Errors.Code;

   SMIL_NS : constant String := "http://www.w3.org/ns/SMIL";
   EPUB_NS : constant String := "http://www.idpf.org/2007/ops";
   Top : constant := Natural'Last - 1;

   function Clock (Value : String; Ms : out Natural) return Boolean is
      --  Value read as decimal seconds with a fraction, times Scale
      --  milliseconds, into Ms.
      function Decimal (Text : String; Scale : Positive; Ms : out Natural) return Boolean is
         Whole : Long_Long_Integer := 0;
         Part : Long_Long_Integer := 0;
         Part_Scale : Long_Long_Integer := 1;
         Dot : Boolean := False;
         Seen : Boolean := False;
      begin
         Ms := 0;
         for C of Text loop
            if C = '.' and then not Dot then
               Dot := True;
            elsif C in '0' .. '9' then
               Seen := True;
               if not Dot then
                  Whole := Whole * 10 + Character'Pos (C) - Character'Pos ('0');
                  if Whole > Long_Long_Integer (Top) then
                     return False;
                  end if;
               elsif Part_Scale < 1_000_000 then
                  Part := Part * 10 + Character'Pos (C) - Character'Pos ('0');
                  Part_Scale := Part_Scale * 10;
               end if;
            else
               return False;
            end if;
         end loop;
         if not Seen then
            return False;
         end if;
         declare
            Total : constant Long_Long_Integer := Whole * Long_Long_Integer (Scale) + Part * Long_Long_Integer (Scale)
              / Part_Scale;
         begin
            if Total > Long_Long_Integer (Top) then
               return False;
            end if;
            Ms := Natural (Total);
            return True;
         end;
      end Decimal;
      --  Digits only, as a number, at most Limit.
      function Number (Text : String; Limit : Natural; Result : out Natural) return Boolean is
         Value : Long_Long_Integer := 0;
      begin
         Result := 0;
         if Text'Length = 0 then
            return False;
         end if;
         for C of Text loop
            if C not in '0' .. '9' then
               return False;
            end if;
            Value := Value * 10 + Character'Pos (C) - Character'Pos ('0');
            if Value > Long_Long_Integer (Limit) then
               return False;
            end if;
         end loop;
         Result := Natural (Value);
         return True;
      end Number;
      function Ends_With (Suffix : String) return Boolean is
        (Value'Length > Suffix'Length and then Value (Value'Last - Suffix'Length + 1 .. Value'Last) = Suffix);
      Colons : Natural := 0;
   begin
      Ms := 0;
      for C of Value loop
         if C = ':' then
            Colons := Colons + 1;
         end if;
      end loop;
      if Colons in 1 .. 2 then
         declare
            First_Colon : Natural := 0;
            Last_Colon : Natural := 0;
            Hours, Minutes, Seconds : Natural := 0;
         begin
            for I in Value'Range loop
               if Value (I) = ':' then
                  if First_Colon = 0 then
                     First_Colon := I;
                  end if;
                  Last_Colon := I;
               end if;
            end loop;
            if Colons = 2 then
               if not Number (Value (Value'First .. First_Colon - 1), Top / 3_600_000, Hours)
                 or else not Number (Value (First_Colon + 1 .. Last_Colon - 1), 59, Minutes)
                 or else Last_Colon - First_Colon /= 3
               then
                  return False;
               end if;
            elsif not Number (Value (Value'First .. First_Colon - 1), 59, Minutes)
              or else First_Colon - Value'First /= 2
            then
               return False;
            end if;
            --  The seconds: two digits, then perhaps a fraction.
            if Value'Last - Last_Colon < 2
              or else Value (Last_Colon + 1) not in '0' .. '9' or else Value (Last_Colon + 2) not in '0' .. '9'
              or else (Value'Last > Last_Colon + 2 and then Value (Last_Colon + 3) /= '.')
              or else not Decimal (Value (Last_Colon + 1 .. Value'Last), 1_000, Seconds)
              or else Seconds >= 60_000
            then
               return False;
            end if;
            declare
               Total : constant Long_Long_Integer :=
                 Long_Long_Integer (Hours) * 3_600_000 + Long_Long_Integer (Minutes) * 60_000
                 + Long_Long_Integer (Seconds);
            begin
               if Total > Long_Long_Integer (Top) then
                  return False;
               end if;
               Ms := Natural (Total);
               return True;
            end;
         end;
      elsif Colons > 0 then
         return False;
      elsif Ends_With ("ms") then
         return Decimal (Value (Value'First .. Value'Last - 2), 1, Ms);
      elsif Ends_With ("min") then
         return Decimal (Value (Value'First .. Value'Last - 3), 60_000, Ms);
      elsif Ends_With ("h") then
         return Decimal (Value (Value'First .. Value'Last - 1), 3_600_000, Ms);
      elsif Ends_With ("s") then
         return Decimal (Value (Value'First .. Value'Last - 1), 1_000, Ms);
      else
         return Decimal (Value, 1_000, Ms);
      end if;
   end Clock;

   procedure Parse
     (Bytes, Smil_Path, Chapter_Path : String; Stop : Jobs.Cancellation; Result : out Clips.Vector;
      Status : out Errors.Code)
   is
      Tree : XML.Elements.Vector;
      --  The par each element is in, and the clip it is making: index of
      --  the par element, and what its text and audio children said.
      type Making is record
         Par : Natural := 0;
         Text_Seen, Audio_Seen, Broken : Boolean := False;
         Item : Clip;
      end record;
      Current : Making;
      procedure Finish is
      begin
         if Current.Par /= 0 and then Current.Text_Seen and then Current.Audio_Seen and then not Current.Broken
         then
            Result.Append (Current.Item);
         end if;
         Current := (others => <>);
      end Finish;
      --  Whether element I lies within element Par.
      function Inside (I, Par : Natural) return Boolean is
        (Par /= 0 and then I > Par and then I <= Tree (Par).Last);
   begin
      Result.Clear;
      XML.Parse (Bytes, Stop, Tree, Status);
      if Status /= Errors.OK then
         return;
      end if;
      for I in 1 .. Tree.Last_Index loop
         exit when Status /= Errors.OK;
         declare
            E : XML.Element renames Tree (I);
            Name : constant String := To_String (E.Name);
         begin
            if E.Is_Text or else To_String (E.URI) /= SMIL_NS then
               null;
            elsif Name = "par" then
               Finish;
               Current.Par := I;
               Current.Item.Par := I;
               --  What the par and every seq or par around it are.
               declare
                  N : Natural := I;
               begin
                  while N /= 0 loop
                     if not Tree (N).Is_Text and then To_String (Tree (N).URI) = SMIL_NS
                       and then To_String (Tree (N).Name) in "par" | "seq"
                     then
                        declare
                           Kind : constant String := XML.Get (Tree (N), "type", EPUB_NS);
                        begin
                           if Kind /= "" then
                              declare
                                 Found : constant Kind_Set := Kinds_Of (Kind);
                              begin
                                 for K in Skippable loop
                                    Current.Item.Kinds (K) := Current.Item.Kinds (K) or else Found (K);
                                 end loop;
                              end;
                              if Escapable (Kind) then
                                 Current.Item.Escape_End := Natural'Max (Current.Item.Escape_End, Tree (N).Last);
                              end if;
                           end if;
                        end;
                     end if;
                     N := Tree (N).Parent;
                  end loop;
               end;
            elsif Inside (I, Current.Par) and then Tree (E.Parent).Name = "par" then
               if Name = "text" then
                  declare
                     Target : constant URIs.Target := URIs.Resolve (Smil_Path, XML.Get (E, "src"));
                  begin
                     if not Target.Valid or else To_String (Target.Path) /= Chapter_Path then
                        Current.Broken := True;
                     else
                        Current.Text_Seen := True;
                        Current.Item.Fragment := Target.Fragment;
                     end if;
                  end;
               elsif Name = "audio" and then not Current.Audio_Seen then
                  declare
                     Target : constant URIs.Target := URIs.Resolve (Smil_Path, XML.Get (E, "src"));
                     Begins : constant String := XML.Get (E, "clipBegin");
                     Ends : constant String := XML.Get (E, "clipEnd");
                  begin
                     Current.Audio_Seen := True;
                     if not Target.Valid or else Target.Path = "" then
                        Current.Broken := True;
                     else
                        Current.Item.Audio := Target.Path;
                        if (Begins /= "" and then not Clock (Begins, Current.Item.First_Ms))
                          or else (Ends /= "" and then not Clock (Ends, Current.Item.Last_Ms))
                          or else Current.Item.Last_Ms < Current.Item.First_Ms
                        then
                           Current.Broken := True;
                        end if;
                     end if;
                  end;
               end if;
            elsif not Inside (I, Current.Par) then
               Finish;
            end if;
         end;
      end loop;
      if Status = Errors.OK then
         Finish;
      end if;
      if Status /= Errors.OK then
         Result.Clear;
      end if;
   end Parse;

   function Follows (A, B : Clip) return Boolean is
     (A.Audio = B.Audio and then abs (Long_Long_Integer (B.First_Ms) - Long_Long_Integer (A.Last_Ms)) <= 50);

   function Kinds_Of (Kind : String) return Kind_Set is
      function Has (Word : String) return Boolean is (XML.Token (Kind, Word));
   begin
      return [Page_Numbers => Has ("pagebreak"),
              Notes => Has ("note") or else Has ("footnote") or else Has ("endnote") or else Has ("rearnote")
                         or else Has ("annotation") or else Has ("noteref"),
              Sidebars => Has ("sidebar") or else Has ("practice") or else Has ("marginalia") or else Has ("help"),
              Tables_Lists => Has ("table") or else Has ("table-row") or else Has ("table-cell") or else Has ("list")
                                or else Has ("list-item")];
   end Kinds_Of;

   function Escapable (Kind : String) return Boolean is
     (XML.Token (Kind, "table") or else XML.Token (Kind, "table-row") or else XML.Token (Kind, "table-cell")
      or else XML.Token (Kind, "list") or else XML.Token (Kind, "list-item") or else XML.Token (Kind, "figure")
      or else XML.Token (Kind, "aside"));

   procedure Element_Kinds
     (Name, Kind, Role : String; Kinds : out Kind_Set; Escapes : out Boolean)
   is
      function Is_Role (Word : String) return Boolean is (XML.Token (Role, Word));
      Structure : constant Boolean :=
        Name in "table" | "tr" | "td" | "th" | "thead" | "tbody" | "tfoot" | "ul" | "ol" | "li" | "dl" | "dt" | "dd";
   begin
      Kinds := Kinds_Of (Kind);
      Kinds (Page_Numbers) := Kinds (Page_Numbers) or else Is_Role ("doc-pagebreak");
      Kinds (Notes) := Kinds (Notes) or else Is_Role ("doc-footnote") or else Is_Role ("doc-endnote")
        or else Is_Role ("doc-endnotes") or else Is_Role ("doc-noteref") or else Is_Role ("doc-note");
      Kinds (Sidebars) := Kinds (Sidebars) or else Is_Role ("complementary")
        or else (Name = "aside" and then Kind = "" and then Role = "");
      Kinds (Tables_Lists) := Kinds (Tables_Lists) or else Structure;
      Escapes := Escapable (Kind) or else Structure or else Name in "figure" | "aside";
   end Element_Kinds;

end Books.Overlays;
