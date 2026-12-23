with Ada.Strings.Fixed;
with Books.CFI;
package body Books.Locations is
   use type Types.Occurrence_ID, Types.Affinity;
   function Boundary (S : Unbounded_String; I : Natural) return Boolean is
     (I = Length (S) or else (I < Length (S) and then Character'Pos (Element (S, I + 1)) not in 128 .. 191));

   function Capture (Doc : Documents.Chapter; Offset : Natural; Side : Types.Affinity := Types.After) return Anchor is
      Value : Anchor;
      Own : constant Natural := Documents.To_Own (Doc, Offset);
      Own_Length : constant Natural := Documents.To_Own (Doc, Length (Doc.Visible));
      A : Natural := Integer'Max (0, Own - 32);
      B : Natural := Integer'Min (Own_Length, Own + 32);
   begin
      if not Boundary (Doc.Visible, Offset) then
         raise Constraint_Error;
      end if;
      Value.Path := Doc.Path;
      Value.Spine := Doc.Occurrence;
      Value.Offset := Offset;
      Value.Text_Offset := Own;
      Value.Local_CFI := To_Unbounded_String (CFI.Local (Doc, Offset, Side));
      Value.Side := Side;
      while not Boundary (Doc.Visible, Documents.From_Own (Doc, A)) loop
         A := A + 1;
      end loop;
      while not Boundary (Doc.Visible, Documents.From_Own (Doc, B, Types.Before)) loop
         B := B - 1;
      end loop;
      Value.Prefix := Documents.Own_Text (Doc, Documents.From_Own (Doc, A), Offset);
      Value.Suffix := Documents.Own_Text (Doc, Offset, Documents.From_Own (Doc, B, Types.Before));
      for I in 1 .. Doc.Info.Last_Index loop
         declare
            N : Documents.Node renames Doc.Info (I);
         begin
            if N.Kind in Documents.Text_Node | Documents.Image and then N.Limit > N.First
              and then Offset in N.First .. N.Limit
              and then (Offset < N.Limit or else Side = Types.Before or else Offset = Length (Doc.Visible))
            then
               Value.Node := I;
               for J in N.First .. Offset - 1 loop
                  if Boundary (Doc.Visible, J) then
                     Value.Scalar := Value.Scalar + 1;
                  end if;
               end loop;
               A := I;
               while A > 0 loop
                  if Length (Doc.Info (A).ID) in 1 .. 256
                    and then Documents.Anchor (Doc, To_String (Doc.Info (A).ID)) = A
                  then
                     Value.ID := Doc.Info (A).ID;
                     exit;
                  end if;
                  A := Doc.Tree (A).Parent;
               end loop;
               exit;
            end if;
         end;
      end loop;
      return Value;
   end Capture;

   function Resolve (Doc : Documents.Chapter; Value : Anchor) return Integer is
      Own : constant Boolean := Value.Text_Offset >= 0;
      Text : constant String :=
        (if Own then To_String (Documents.Own_Text (Doc, 0, Length (Doc.Visible))) else To_String (Doc.Visible));
      Offset : constant Natural := (if Own then Value.Text_Offset else Value.Offset);
      Context : constant String := To_String (Value.Prefix & Value.Suffix);
      Left : constant Natural := Length (Value.Prefix);
      I : Natural;

      --  Found, an offset in Text, in Visible.
      function In_Visible (Found : Natural) return Integer is
        (if Own then Documents.From_Own (Doc, Found, Value.Side) else Found);

      --  Whether the context is quoted at At_Offset in Text.
      function Fits (At_Offset : Natural) return Boolean is
        (At_Offset in Left .. Text'Length - Length (Value.Suffix)
         and then Text (At_Offset - Left + 1 .. At_Offset + Length (Value.Suffix)) = Context
         and then (At_Offset = Text'Length or else Character'Pos (Text (Text'First + At_Offset)) not in 128 .. 191));
   begin
      if Value.Spine /= Doc.Occurrence or else Value.Path /= Doc.Path then
         return -1;
      elsif Context = "" then
         return (if Text = "" and then Offset = 0 then In_Visible (0) else -1);
      elsif Fits (Offset) then
         return In_Visible (Offset);
      end if;
      --  Moved: where its CFI, which goes by the document's structure, still
      --  finds its context (the one of several places the context fits).
      if Length (Value.Local_CFI) > 0 then
         declare
            Found : constant Integer := CFI.Resolve (Doc, "epubcfi(" & To_String (Value.Local_CFI) & ")");
         begin
            if Found >= 0 and then Fits ((if Own then Documents.To_Own (Doc, Found) else Found)) then
               return Found;
            end if;
         end;
      end if;
      I := Ada.Strings.Fixed.Index (Text, Context);
      if I = 0 or else Ada.Strings.Fixed.Index (Text (I + 1 .. Text'Last), Context) /= 0 then
         return -1;
      end if;
      return In_Visible (I - 1 + Left);
   end Resolve;
end Books.Locations;
