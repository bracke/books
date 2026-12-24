with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Books.Limits;

package body Books.URIs is
   use Ada.Strings.Unbounded, Books.Limits;
   package UTF renames Ada.Strings.UTF_Encoding.Wide_Wide_Strings;

   function Web_Link (Value : String) return Boolean is
      use Ada.Characters.Handling;
      I : Positive := Value'First;
      Label_Size : Natural := 0;
   begin
      if Value'Length not in 8 .. 256 then
         return False;
      elsif To_Lower (Value (I .. I + 6)) = "http://" then
         I := I + 7;
      elsif To_Lower (Value (I .. I + 7)) = "https://" then
         I := I + 8;
      else
         return False;
      end if;
      --  Restrict the authority to ASCII DNS labels, without userinfo or a port.
      while I <= Value'Last and then Value (I) not in '/' | '?' | '#' loop
         if Value (I) = '.' then
            if Label_Size = 0 or else Value (I - 1) = '-' then
               return False;
            end if;
            Label_Size := 0;
         elsif Label_Size = 63 or else
           (Value (I) not in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' and then
              (Value (I) /= '-' or else Label_Size = 0))
         then
            return False;
         else
            Label_Size := Label_Size + 1;
         end if;
         I := I + 1;
      end loop;
      if Label_Size = 0 or else Value (I - 1) = '-' then
         return False;
      end if;
      while I <= Value'Last loop
         if Value (I) = '%' then
            if I + 2 > Value'Last or else not Is_Hexadecimal_Digit (Value (I + 1))
              or else not Is_Hexadecimal_Digit (Value (I + 2))
            then
               return False;
            end if;
            I := I + 3;
         elsif Value (I) in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '/' | '?' | '#' | '=' | '&' | '.'
           | '-' | '_' | '~' | '+' | ':' | ',' | '@'
         then
            I := I + 1;
         else
            return False;
         end if;
      end loop;
      return True;
   end Web_Link;

   function Safe (Name : String) return Boolean is
      Start : Positive := Name'First;
   begin
      if Name'Length not in 1 .. Max_Path then
         return False;
      end if;
      for I in Name'Range loop
         if Name (I) in ASCII.NUL .. ASCII.US | ASCII.DEL | '\' | ':' then
            return False;
         elsif Name (I) = '/' then
            if I = Start or else Name (Start .. I - 1) in "." | ".." then
               return False;
            end if;
            Start := I + 1;
         end if;
      end loop;
      return Name (Start .. Name'Last) not in "." | ".."
        and then UTF.Encode (UTF.Decode (Name)) = Name;
   exception
      when Ada.Strings.UTF_Encoding.Encoding_Error => return False;
   end Safe;

   Invalid : exception;

   function Hex (C : Character) return Natural is
     (case C is
         when '0' .. '9' => Character'Pos (C) - 48,
         when 'a' .. 'f' => Character'Pos (C) - 87,
         when 'A' .. 'F' => Character'Pos (C) - 55,
         when others => raise Invalid);

   function Decode (Value : String; Segment : Boolean := False) return String is
      Result : String (1 .. Value'Length);
      Last : Natural := 0;
      I : Positive := Value'First;
   begin
      while I <= Value'Last loop
         Last := Last + 1;
         if Value (I) = '%' then
            if Value'Last - I < 2 then
               raise Invalid;
            end if;
            Result (Last) := Character'Val (16 * Hex (Value (I + 1)) + Hex (Value (I + 2)));
            I := I + 3;
         else
            Result (Last) := Value (I);
            I := I + 1;
         end if;
         if Result (Last) in ASCII.NUL .. ASCII.US | ASCII.DEL | '\'
           or else (Segment and then Result (Last) in '/' | ':')
         then
            raise Invalid;
         end if;
      end loop;
      if UTF.Encode (UTF.Decode (Result (1 .. Last))) /= Result (1 .. Last) then
         raise Invalid;
      end if;
      return Result (1 .. Last);
   end Decode;

   function Resolve_Bounded (Base, Reference : String) return Target is
      Ref : constant String (1 .. Reference'Length) := Reference;
      Result : Target (True);
      First : Positive := 1;
      Last : Natural := Ref'Last;
      Mark : Natural;

      procedure Step (Raw : String) is
         Piece : constant String := Decode (Raw, True);
         N : constant Natural := Length (Result.Path);
      begin
         if Raw = ".." then
            --  Past the container root, as an EPUB reading system parses a
            --  URL against it: a parent segment there stays at the root.
            if N = 0 then
               return;
            end if;
            Mark := Ada.Strings.Fixed.Index (Slice (Result.Path, 1, N - 1), "/", Ada.Strings.Backward);
            Delete (Result.Path, Mark + 1, N);
         elsif Raw = "." then
            null;
         elsif Piece in "" | "." | ".." then
            raise Invalid;
         else
            Append (Result.Path, Piece);
            Append (Result.Path, '/');
         end if;
      end Step;
   begin
      if Base /= "" and then (not Safe (Base) or else Base (Base'Last) = '/') then
         return (Valid => False);
      end if;
      Mark := Ada.Strings.Fixed.Index (Ref, "#");
      if Mark > 0 then
         Result.Fragment := To_Unbounded_String (Decode (Ref (Mark + 1 .. Last)));
         Last := Mark - 1;
      end if;
      Mark := Ada.Strings.Fixed.Index (Ref (1 .. Last), "?");
      if Mark > 0 then
         Result.Query := To_Unbounded_String (Decode (Ref (Mark + 1 .. Last)));
         Last := Mark - 1;
      end if;
      if Last = 0 then
         Result.Path := To_Unbounded_String (Base);
      elsif Ref (1) = '/' then
         --  Path-absolute: from the container root. A network-path ("//")
         --  names another host: its empty first segment is refused (Step).
         First := 2;
         for I in 2 .. Last loop
            if Ref (I) = '/' then
               Step (Ref (First .. I - 1));
               First := I + 1;
            end if;
         end loop;
         if Ref (First .. Last) in "." | ".." then
            return (Valid => False);
         end if;
         Step (Ref (First .. Last));
         Delete (Result.Path, Length (Result.Path), Length (Result.Path));
      else
         Mark := Ada.Strings.Fixed.Index (Base, "/", Ada.Strings.Backward);
         if Mark > 0 then
            Result.Path := To_Unbounded_String (Base (Base'First .. Mark));
         end if;
         for I in 1 .. Last loop
            if Ref (I) = '/' then
               Step (Ref (First .. I - 1));
               First := I + 1;
            end if;
         end loop;
         if Ref (First .. Last) in "." | ".." then
            return (Valid => False);
         end if;
         Step (Ref (First .. Last));
         Delete (Result.Path, Length (Result.Path), Length (Result.Path));
      end if;
      if not Safe (To_String (Result.Path)) then
         return (Valid => False);
      end if;
      return Result;
   exception
      when Invalid | Ada.Strings.UTF_Encoding.Encoding_Error => return (Valid => False);
   end Resolve_Bounded;

   function Resolve (Base, Reference : String) return Target is
     (if Reference'Length > Max_Path then (Valid => False) else Resolve_Bounded (Base, Reference));
end Books.URIs;
