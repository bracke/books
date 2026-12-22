with Ada.Strings.Fixed;
package body Books.Locations is
   use type Types.Occurrence_ID, Types.Affinity;
   function Boundary (S : Unbounded_String; I : Natural) return Boolean is
     (I = Length (S) or else (I < Length (S) and then Character'Pos (Element (S, I + 1)) not in 128 .. 191));

   function Capture (Doc : Documents.Chapter; Offset : Natural; Side : Types.Affinity := Types.After) return Anchor is
      Value : Anchor;
      A : Natural := Integer'Max (0, Offset - 32);
      B : Natural := Integer'Min (Length (Doc.Visible), Offset + 32);
   begin
      if not Boundary (Doc.Visible, Offset) then
         raise Constraint_Error;
      end if;
      Value.Path := Doc.Path;
      Value.Spine := Doc.Occurrence;
      Value.Offset := Offset;
      Value.Side := Side;
      while not Boundary (Doc.Visible, A) loop
         A := A + 1;
      end loop;
      while not Boundary (Doc.Visible, B) loop
         B := B - 1;
      end loop;
      Value.Prefix := Unbounded_Slice (Doc.Visible, A + 1, Offset);
      Value.Suffix := Unbounded_Slice (Doc.Visible, Offset + 1, B);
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
      Text : constant String := To_String (Doc.Visible);
      Context : constant String := To_String (Value.Prefix & Value.Suffix);
      Left : constant Natural := Length (Value.Prefix);
      I : Natural;
   begin
      if Value.Spine /= Doc.Occurrence or else Value.Path /= Doc.Path then
         return -1;
      elsif Context = "" then
         return (if Text = "" and then Value.Offset = 0 then 0 else -1);
      elsif Value.Offset in Left .. Text'Length - Length (Value.Suffix)
        and then Text (Value.Offset - Left + 1 .. Value.Offset + Length (Value.Suffix)) = Context
        and then Boundary (Doc.Visible, Value.Offset)
      then
         return Value.Offset;
      end if;
      I := Ada.Strings.Fixed.Index (Text, Context);
      if I = 0 or else Ada.Strings.Fixed.Index (Text (I + 1 .. Text'Last), Context) /= 0 then
         return -1;
      end if;
      return I - 1 + Left;
   end Resolve;
end Books.Locations;
