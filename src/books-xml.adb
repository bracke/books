with Ada.Strings.Fixed;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Books.Limits;

with Books.XML.Entities;

package body Books.XML is
   use Ada.Strings.Unbounded, Ada.Strings.UTF_Encoding;
   package UTF renames Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
   package Fixed renames Ada.Strings.Fixed;
   Invalid, Over_Budget, Cancel : exception;
   subtype Space is Character with Static_Predicate => Space in ' ' | ASCII.LF | ASCII.CR | ASCII.HT;
   subtype Initial is Character with Static_Predicate => Initial in 'A' .. 'Z' | 'a' .. 'z' | '_';
   XML_URI : constant String := "http://www.w3.org/XML/1998/namespace";

   function Token (List, Word : String) return Boolean is
      Start : Positive := List'First;
   begin
      for I in List'Range loop
         if List (I) in Space then
            if List (Start .. I - 1) = Word then
               return True;
            end if;
            Start := I + 1;
         end if;
      end loop;
      return List (Start .. List'Last) = Word;
   end Token;

   function Get (Item : Element; Name : String; URI : String := "") return String is
   begin
      for Field of Item.Fields loop
         if Field.Name = Name and then Field.URI = URI then
            return To_String (Field.Value);
         end if;
      end loop;
      return "";
   end Get;

   function Legal (C : Natural) return Boolean is
     (C in 9 | 10 | 13 | 32 .. 16#D7FF# | 16#E000# .. 16#FFFD# | 16#10000# .. 16#10FFFF#);

   function Convert (Bytes : String) return String is
      Scheme : constant Encoding_Scheme := Encoding (Bytes);
      Value : constant Wide_Wide_String := UTF.Decode (Bytes, Scheme);
      BOM : constant Boolean := Scheme /= UTF_8 or else Fixed.Index (Bytes, BOM_8) = Bytes'First;
   begin
      if UTF.Encode (Value, Scheme, BOM) /= Bytes then
         raise Invalid;
      end if;
      for C of Value loop
         if not Legal (Wide_Wide_Character'Pos (C)) then
            raise Invalid;
         end if;
      end loop;
      return UTF.Encode (Value);
   end Convert;

   --  XHTML: the document declares an XHTML 1.0 or 1.1 DTD, whose named
   --  character entities it may use.
   function Entity (Name : String; XHTML : Boolean := False) return String is
      Value : Natural := 0;
      I : Positive := Name'First + 1;
      Base : Positive := 10;
      Digit : Natural;
   begin
      if Name = "lt" then
         return "<";
      elsif Name = "gt" then
         return ">";
      elsif Name = "amp" then
         return "&";
      elsif Name = "quot" then
         return """";
      elsif Name = "apos" then
         return "'";
      elsif XHTML and then Name'Length > 0 and then Name (Name'First) /= '#' and then Entities.Lookup (Name) /= 0 then
         return UTF.Encode ([1 => Wide_Wide_Character'Val (Entities.Lookup (Name))]);
      elsif Name'Length < 2 or else Name (Name'First) /= '#' then
         raise Invalid;
      end if;
      if Name (I) = 'x' then
         Base := 16;
         I := I + 1;
      end if;
      for J in I .. Name'Last loop
         Digit := (case Name (J) is
                      when '0' .. '9' => Character'Pos (Name (J)) - 48,
                      when 'a' .. 'f' => Character'Pos (Name (J)) - 87,
                      when 'A' .. 'F' => Character'Pos (Name (J)) - 55,
                      when others => raise Invalid);
         Value := Value * Base + Digit;
         if Digit >= Base or else Value > 16#10FFFF# then
            raise Invalid;
         end if;
      end loop;
      if not Legal (Value) then
         raise Invalid;
      end if;
      return UTF.Encode ([1 => Wide_Wide_Character'Val (Value)]);
   end Entity;

   procedure Scan (S : String; Stop : Jobs.Cancellation; Tree : in out Elements.Vector; Mixed : Boolean) is
      P : Positive := S'First;
      Current, Depth, Work : Natural := 0;
      Names : array (1 .. Limits.Max_Depth) of Text;
      Bindings : Attributes.Vector;
      Marks : array (Names'Range) of Natural;
      Declared_Root : Text;
      --  The document declares an XHTML DTD, so its named entities are defined.
      XHTML_DTD : Boolean := False;

      function At_Token (Token : String) return Boolean is
        (P + Token'Length - 1 <= S'Last and then S (P .. P + Token'Length - 1) = Token);

      procedure Take (Token : String) is
      begin
         if not At_Token (Token) then
            raise Invalid;
         end if;
         P := P + Token'Length;
      end Take;

      procedure Skip is
      begin
         while P <= S'Last and then S (P) in Space loop
            P := P + 1;
         end loop;
      end Skip;

      --  Match only known, inert EPUB 2 identifiers. Never resolve a URI.
      procedure Declaration is
         procedure Separator is
         begin
            if P > S'Last or else S (P) not in Space then
               raise Invalid;
            end if;
            Skip;
         end Separator;

         procedure Literal (Expected : String) is
            Mark : Character;
         begin
            Separator;
            if P > S'Last or else S (P) not in ''' | '"' then
               raise Invalid;
            end if;
            Mark := S (P);
            P := P + 1;
            Take (Expected);
            Take (String'(1 => Mark));
         end Literal;

         --  The public and system identifiers of XHTML 1.1, or of XHTML 1.0
         --  Strict or Transitional, which EPUB 2 books often declare instead.
         procedure Public_XHTML is
            Start : constant Positive := P;
            type Pair is record
               Public_ID, System_ID : access constant String;
            end record;
            XHTML_11 : aliased constant String := "-//W3C//DTD XHTML 1.1//EN";
            XHTML_11_DTD : aliased constant String := "http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd";
            Strict : aliased constant String := "-//W3C//DTD XHTML 1.0 Strict//EN";
            Strict_DTD : aliased constant String := "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd";
            Transitional : aliased constant String := "-//W3C//DTD XHTML 1.0 Transitional//EN";
            Transitional_DTD : aliased constant String := "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd";
            Known : constant array (1 .. 3) of Pair :=
              [(XHTML_11'Access, XHTML_11_DTD'Access), (Strict'Access, Strict_DTD'Access),
               (Transitional'Access, Transitional_DTD'Access)];
         begin
            for Identifiers of Known loop
               P := Start;
               begin
                  Literal (Identifiers.Public_ID.all);
                  Literal (Identifiers.System_ID.all);
                  return;
               exception
                  when Invalid => null;
               end;
            end loop;
            raise Invalid;
         end Public_XHTML;
      begin
         Take ("<!DOCTYPE");
         Separator;
         if Mixed and then At_Token ("html") then
            Take ("html");
            Declared_Root := To_Unbounded_String ("html");
            if P <= S'Last and then S (P) in Space then
               Skip;
               if At_Token ("PUBLIC") then
                  Take ("PUBLIC");
                  Public_XHTML;
                  XHTML_DTD := True;
               end if;
            end if;
         else
            Take ("ncx");
            Declared_Root := To_Unbounded_String ("ncx");
            Separator;
            Take ("PUBLIC");
            Literal ("-//NISO//DTD ncx 2005-1//EN");
            Literal ("http://www.daisy.org/z3986/2005/ncx-2005-1.dtd");
         end if;
         Skip;
         Take (">");
      end Declaration;

      function Name return String is
         Start : constant Positive := P;
         Colon : Boolean := False;
      begin
         if P > S'Last or else S (P) not in Initial then
            raise Invalid;
         end if;
         while P <= S'Last loop
            if S (P) = ':' then
               if Colon or else P = S'Last or else S (P + 1) not in Initial then
                  raise Invalid;
               end if;
               Colon := True;
            elsif S (P) not in Initial | '-' | '.' | '0' .. '9' then
               exit;
            end if;
            P := P + 1;
         end loop;
         if P - Start > 256 then
            raise Over_Budget;
         end if;
         return S (Start .. P - 1);
      end Name;

      function Value (Delimiter : Character) return Text is
         Result : Text;
         Start : Positive;
      begin
         while P <= S'Last and then S (P) /= Delimiter loop
            if S (P) = '&' then
               P := P + 1;
               Start := P;
               while P <= S'Last and then S (P) /= ';' loop
                  P := P + 1;
               end loop;
               Take (";");
               Append (Result, Entity (S (Start .. P - 2), XHTML_DTD));
            elsif S (P) = '<' or else (Delimiter = '<' and then At_Token ("]]>")) then
               raise Invalid;
            else
               Append (Result, S (P));
               P := P + 1;
            end if;
         end loop;
         return Result;
      end Value;

      procedure Expand (Local, URI : in out Text; Field : Boolean) is
         Raw : constant String := To_String (Local);
         K : constant Natural := Fixed.Index (Raw, ":");
         Prefix : constant String := (if K = 0 then "" else Raw (1 .. K - 1));
      begin
         if Field and then K = 0 then
            return;
         end if;
         Local := To_Unbounded_String (Raw (K + 1 .. Raw'Last));
         if Prefix = "xml" then
            URI := To_Unbounded_String (XML_URI);
            return;
         end if;
         for B of reverse Bindings loop
            Work := Work + 1;
            if Work > 1_000_000 then
               raise Over_Budget;
            end if;
            if B.Name = Prefix then
               URI := B.Value;
               return;
            end if;
         end loop;
         if K /= 0 then
            raise Invalid;
         end if;
      end Expand;

      procedure Pop is
      begin
         Tree (Current).Last := Tree.Last_Index;
         Current := Tree (Current).Parent;
         while Bindings.Last_Index > Marks (Depth) loop
            Bindings.Delete_Last;
         end loop;
         Depth := Depth - 1;
      end Pop;

      procedure Start_Element is
         Item : Element;
         Quote : Character;
         Before : Positive;
      begin
         if Depth = Limits.Max_Depth or else Tree.Last_Index >= 20_000 then
            raise Over_Budget;
         elsif Current = 0 and then not Tree.Is_Empty then
            raise Invalid;
         end if;
         Depth := Depth + 1;
         Marks (Depth) := Bindings.Last_Index;
         Names (Depth) := To_Unbounded_String (Name);
         if Depth = 1 and then Length (Declared_Root) > 0 and then Names (Depth) /= Declared_Root then
            raise Invalid;
         end if;
         Item.Parent := Current;
         Item.Offset := P - S'First - 1;
         Item.Name := Names (Depth);
         loop
            Before := P;
            Skip;
            exit when At_Token (">") or else At_Token ("/>");
            if Before = P then
               raise Invalid;
            elsif Item.Fields.Last_Index + Bindings.Last_Index - Marks (Depth) >= 64 then
               raise Over_Budget;
            end if;
            declare
               Key : constant String := Name;
               Data : Text;
            begin
               Skip;
               Take ("=");
               Skip;
               if P > S'Last or else S (P) not in '"' | ''' then
                  raise Invalid;
               end if;
               Quote := S (P);
               P := P + 1;
               Data := Value (Quote);
               Take ([1 => Quote]);
               if Key = "xmlns" or else Fixed.Index (Key, "xmlns:") = Key'First then
                  declare
                     Prefix : constant String := (if Key = "xmlns" then "" else Key (Key'First + 6 .. Key'Last));
                  begin
                     if Prefix = "xmlns" or else (Prefix /= "" and then Length (Data) = 0)
                       or else ((Prefix = "xml") /= (Data = XML_URI))
                       or else Data = "http://www.w3.org/2000/xmlns/"
                     then
                        raise Invalid;
                     elsif Length (Data) > 512 then
                        raise Over_Budget;
                     end if;
                     for I in Marks (Depth) + 1 .. Bindings.Last_Index loop
                        if Bindings (I).Name = Prefix then
                           raise Invalid;
                        end if;
                     end loop;
                     Bindings.Append (Attribute'(To_Unbounded_String (Prefix), Null_Unbounded_String, Data));
                  end;
               else
                  Item.Fields.Append (Attribute'(To_Unbounded_String (Key), Null_Unbounded_String, Data));
               end if;
            end;
         end loop;
         Expand (Item.Name, Item.URI, False);
         for F of Item.Fields loop
            Expand (F.Name, F.URI, True);
         end loop;
         for I in 1 .. Item.Fields.Last_Index loop
            for J in 1 .. I - 1 loop
               if Item.Fields (I).Name = Item.Fields (J).Name and then Item.Fields (I).URI = Item.Fields (J).URI then
                  raise Invalid;
               end if;
            end loop;
         end loop;
         Tree.Append (Item);
         Current := Tree.Last_Index;
         if At_Token ("/>") then
            P := P + 2;
            Pop;
         else
            Take (">");
         end if;
      end Start_Element;

      function Until_Token (Token : String) return String is
         Start : constant Positive := P;
      begin
         while P <= S'Last and then not At_Token (Token) loop
            P := P + 1;
         end loop;
         Take (Token);
         return S (Start .. P - Token'Length - 1);
      end Until_Token;
      procedure Characters (CDATA : Boolean) is
         Start : constant Natural := P - S'First;
         Data : constant Text := (if CDATA then To_Unbounded_String (Until_Token ("]]>")) else Value ('<'));
      begin
         if not Mixed then
            Append (Tree (Current).Content, Data);
         elsif Tree.Last_Index >= 20_000 then
            raise Over_Budget;
         else
            Tree.Append (Element'(Parent => Current, Offset => Start, Last => Tree.Last_Index + 1,
                                  Is_Text => True, Content => Data, others => <>));
         end if;
      end Characters;
   begin
      while P <= S'Last loop
         if Stop.Requested then
            raise Cancel;
         elsif Tree.Is_Empty and then Length (Declared_Root) = 0 and then At_Token ("<!DOCTYPE") then
            Declaration;
         elsif At_Token ("<!--") then
            P := P + 4;
            if Fixed.Index (Until_Token ("-->"), "--") /= 0 then
               raise Invalid;
            end if;
         elsif At_Token ("<?") then
            P := P + 2;
            declare
               PI : constant String := Until_Token ("?>");
            begin
               if PI'Length = 0 or else PI'Length > 1_024 then
                  raise Invalid;
               end if;
            end;
         elsif At_Token ("<![CDATA[") and then Current /= 0 then
            P := P + 9;
            Characters (True);
         elsif At_Token ("</") then
            P := P + 2;
            if Current = 0 or else Names (Depth) /= Name then
               raise Invalid;
            end if;
            Skip;
            Take (">");
            Pop;
         elsif S (P) = '<' then
            P := P + 1;
            Start_Element;
         elsif Current /= 0 then
            Characters (False);
         elsif S (P) in Space then
            Skip;
         else
            raise Invalid;
         end if;
      end loop;
      if Current /= 0 or else Tree.Is_Empty then
         raise Invalid;
      end if;
   end Scan;

   procedure Parse
     (Bytes : String; Stop : Jobs.Cancellation; Tree : out Elements.Vector; Status : out Errors.Code;
      Mixed : Boolean := False)
   is
   begin
      Tree.Clear;
      if Bytes'Length > Max_Bytes then
         Status := Errors.Too_Large;
      elsif Stop.Requested then
         Status := Errors.Stopped;
      else
         Scan (Convert (Bytes), Stop, Tree, Mixed);
         Status := Errors.OK;
      end if;
   exception
      when Invalid | Encoding_Error =>
         Tree.Clear;
         Status := Errors.Invalid_XML;
      when Over_Budget | Storage_Error =>
         Tree.Clear;
         Status := Errors.Too_Large;
      when Cancel =>
         Tree.Clear;
         Status := Errors.Stopped;
   end Parse;

   procedure Load
     (Book : in out Containers.Source; Path : String; Stop : Jobs.Cancellation;
      Tree : out Elements.Vector; Status : out Errors.Code; Mixed : Boolean := True)
   is
      use type Errors.Code;
      File : constant Containers.Resource := Containers.Read (Book, Path, Stop, Max_Bytes);
   begin
      Status := File.Status;
      if Status = Errors.OK then
         Parse (To_String (File.Data), Stop, Tree, Status, Mixed);
      else
         Tree.Clear;
      end if;
   end Load;
end Books.XML;
