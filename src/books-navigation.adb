with Ada.Containers.Ordered_Maps;
with Books.CFI;
with Books.URIs;
with Books.XML;

package body Books.Navigation is
   use Ada.Strings.Unbounded, Books.Errors;
   use type Types.Occurrence_ID, Types.Publication_ID;
   package Indexes is new Ada.Containers.Ordered_Maps (Unbounded_String, Types.Occurrence_ID);
   HTML : constant String := "http://www.w3.org/1999/xhtml";
   EPUB : constant String := "http://www.idpf.org/2007/ops";
   NCX : constant String := "http://www.daisy.org/z3986/2005/ncx/";

   procedure Load
     (Book : in out Containers.Source; P : Publications.Publication; Stop : Jobs.Cancellation;
      Result : out Guide; Status : out Code)
   is
      Positions : Indexes.Map;
      Tree : XML.Elements.Vector;
      Usable : Natural := 0;
      Remaining : Natural := 1_000_000;
      Exhausted : exception;

      procedure Charge is
      begin
         if Remaining = 0 or else Stop.Requested then
            raise Exhausted;
         end if;
         Remaining := Remaining - 1;
      end Charge;

      function Caption (I : Positive) return Unbounded_String is
         Label : Unbounded_String;
         Blank : Boolean := False;
      begin
         for J in I + 1 .. Tree (I).Last loop
            Charge;
            if Tree (J).Is_Text then
               for C of To_String (Tree (J).Content) loop
                  Charge;
                  if C in ' ' | ASCII.LF | ASCII.CR | ASCII.HT then
                     Blank := Length (Label) > 0;
                  else
                     if Blank then
                        Append (Label, ' ');
                     end if;
                     Blank := False;
                     Append (Label, C);
                  end if;
               end loop;
            elsif Tree (J).Name = "img" then
               Append (Label, XML.Get (Tree (J), "alt"));
            end if;
         end loop;
         return Label;
      end Caption;

      procedure Parse (File : String; Legacy : Boolean) is
         subtype Slot is Natural;
         type Owners is array (Positive range <>) of Slot;
         Owner : Owners (1 .. 20_000) := [others => 0];
         Area : Section := Contents;
         Finish : Natural := 0;
         Namespace : constant String := (if Legacy then NCX else HTML);
         procedure Insert (I : Positive; Href : String; Label : Unbounded_String) is
            Value : Link;
            Target : constant URIs.Target := URIs.Resolve (File, Href);
         begin
            Value.Parent := Owner (Tree (I).Parent);
            Value.Label := Label;
            if Href /= "" and then Target.Valid and then Positions.Contains (Target.Path) then
               Value.Path := Target.Path;
               Value.Fragment := Target.Fragment;
               Value.Occurrence := Positions.Element (Target.Path);
               Value.Accessible := True;
               if Area = Contents then
                  Usable := Usable + 1;
               end if;
            elsif Href /= "" and then Target.Valid and then Target.Path = P.Package_Path
              and then CFI.Occurrence (P, To_String (Target.Fragment)) /= 0
            then
               Value.Path := Target.Path;
               Value.Fragment := Target.Fragment;
               Value.Occurrence := Types.Occurrence_ID (CFI.Occurrence (P, To_String (Target.Fragment)));
               Value.Accessible := True;
               if Area = Contents then
                  Usable := Usable + 1;
               end if;
            elsif Href /= "" or else Legacy then
               Result.Broken := Result.Broken + 1;
            end if;
            Result.Lists (Area).Append (Value);
            Owner (I) := Result.Lists (Area).Last_Index;
         end Insert;
      begin
         XML.Load (Book, File, Stop, Tree, Status);
         if Status /= OK then
            return;
         elsif Tree (1).URI /= Namespace or else Tree (1).Name /= (if Legacy then "ncx" else "html") then
            Status := Invalid_XML;
            return;
         end if;
         for I in 2 .. Tree.Last_Index loop
            Charge;
            declare
               E : XML.Element renames Tree (I);
               Tag : constant String := To_String (E.Name);
            begin
               Owner (I) := Owner (E.Parent);
               if E.URI /= Namespace then
                  null;
               elsif I > Finish then
                  if not Legacy and then Tag = "nav" then
                     declare
                        Role : constant String := XML.Get (E, "type", EPUB);
                     begin
                        if XML.Token (Role, "toc") then
                           Area := Contents;
                           Finish := E.Last;
                        elsif XML.Token (Role, "landmarks") then
                           Area := Landmarks;
                           Finish := E.Last;
                        elsif XML.Token (Role, "page-list") then
                           Area := Pages;
                           Finish := E.Last;
                        end if;
                     end;
                  elsif Legacy and then Tag in "navMap" | "pageList" | "navList" then
                     Area := (if Tag = "navMap" then Contents elsif Tag = "pageList" then Pages else Landmarks);
                     Finish := E.Last;
                  end if;
               elsif Legacy and then Tag in "navPoint" | "pageTarget" | "navTarget" then
                  declare
                     Label, Href : Unbounded_String;
                     J : Positive := I + 1;
                  begin
                     while J <= E.Last loop
                        Charge;
                        if Tree (J).Name = "navLabel" and then Label = "" then
                           Label := Caption (J);
                        elsif Tree (J).Name = "content" then
                           Href := To_Unbounded_String (XML.Get (Tree (J), "src"));
                        end if;
                        J := Tree (J).Last + 1;
                     end loop;
                     Insert (I, To_String (Href), Label);
                  end;
               elsif not Legacy and then Tag in "a" | "span" and then Tree (E.Parent).Name = "li" then
                  Insert (E.Parent, XML.Get (E, "href"), Caption (I));
                  Owner (I) := Owner (E.Parent);
               end if;
            end;
         end loop;
      end Parse;

      procedure Attempt (File : Unbounded_String; Legacy : Boolean) is
      begin
         if File /= "" then
            Parse (To_String (File), Legacy);
            if Status /= OK and then Status not in Stopped | Source_Changed then
               Result.Warning := Status;
               Status := OK;
            end if;
         end if;
      end Attempt;
   begin
      Result := (others => <>);
      Status := OK;
      if Stop.Requested then
         Status := Stopped;
         return;
      elsif not Containers.Ready (Book) or else Containers.Fingerprint (Book) /= P.ID then
         Status := Source_Changed;
         return;
      end if;
      for C of P.Spine loop
         declare
            Path : constant Unbounded_String := P.Manifest (C.Reference).Path;
         begin
            if not Positions.Contains (Path) then
               Positions.Insert (Path, C.ID);
            end if;
         end;
      end loop;
      Attempt (P.Navigation, False);
      if Usable = 0 and then Status = OK then
         --  The NCX in place of a navigation document whose contents lead
         --  nowhere: the navigation document's page list and landmarks are
         --  kept where the NCX has none, never both; broken links counted
         --  are the NCX's.
         declare
            Kept : constant Sections := Result.Lists;
         begin
            Result.Lists := [others => Links.Empty_Vector];
            Result.Broken := 0;
            Attempt (P.NCX, True);
            for Area in Landmarks .. Pages loop
               if Result.Lists (Area).Is_Empty then
                  Result.Lists (Area) := Kept (Area);
               end if;
            end loop;
         end;
      end if;
      if Status /= OK then
         Result := (others => <>);
      elsif Usable = 0 then
         Result.Used_Spine := True;
         if Result.Warning = OK then
            Result.Warning := Missing;
         end if;
         Result.Lists (Contents).Clear;
         for C of P.Spine loop
            declare
               Path : constant Unbounded_String := P.Manifest (C.Reference).Path;
            begin
               Result.Lists (Contents).Append
                 (Link'(Label => Path, Path => Path, Occurrence => C.ID, Accessible => True, others => <>));
            end;
         end loop;
      end if;
   exception
      when Exhausted =>
         Result := (others => <>);
         Status := (if Stop.Requested then Stopped else Too_Large);
   end Load;
end Books.Navigation;
