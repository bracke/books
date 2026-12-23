with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Jobs;
with Books.XML; use Books.XML;
with Books.Errors; use Books.Errors;

procedure Test_XML is
   use Ada.Strings.UTF_Encoding;
   Stop : Books.Jobs.Cancellation;
   Tree : Elements.Vector;
   Status : Code;
   procedure Check (S : String; Expected : Code := Invalid_XML) is
   begin
      Parse (S, Stop, Tree, Status);
      Assert (Status = Expected, "expected " & Expected'Image & " got " & Status'Image);
      Assert (Tree.Is_Empty = (Status /= OK), "transactional parse");
   end Check;
   Sample : constant String :=
     "<?xml version='1.0'?><r xmlns='a' xmlns:d='b'><d:t d:id='x'>A&amp;&#65;&#x42;<![CDATA[<]]></d:t>"
     & "<!-- test --><t xmlns='c'/><t/></r>";
   Nested : Unbounded_String;
   Legacy : constant String := "<!DOCTYPE html PUBLIC ""-//W3C//DTD XHTML 1.1//EN"" "
     & """http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd""";
begin
   Parse ("<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.1//EN' 'http://www.w3.org/TR/xhtml11/DTD/xhtml11.dtd'>"
          & "<html/>", Stop, Tree, Status, Mixed => True);
   Assert (Status = OK, "single quoted XHTML 1.1");
   Check ("<!DOCTYPE ncx PUBLIC '-//NISO//DTD ncx 2005-1//EN' 'http://www.daisy.org/z3986/2005/ncx-2005-1.dtd'>"
          & "<ncx/>", OK);
   Check ("<!DOCTYPE ncx PUBLIC '-//NISO//DTD ncx 2005-1//EN' 'file:///bad'><ncx/>");
   Parse (Legacy & "><ncx/>", Stop, Tree, Status, Mixed => True);
   Assert (Status = Invalid_XML, "doctype root mismatch");
   Parse (Legacy & "><html/>", Stop, Tree, Status, Mixed => True);
   Assert (Status = OK, "inert XHTML identifier");
   Parse (Legacy & " [<!ENTITY x SYSTEM 'file:///bad'>]><html/>", Stop, Tree, Status, Mixed => True);
   Assert (Status = Invalid_XML, "legacy identifier cannot enable entities");
   Parse ("<!DOCTYPE html><!DOCTYPE html><html/>", Stop, Tree, Status, Mixed => True);
   Assert (Status = Invalid_XML, "duplicate doctype");
   for Scheme in Encoding_Scheme loop
      Check (Wide_Wide_Strings.Encode (Wide_Wide_Strings.Decode (Sample), Scheme, True), OK);
      Assert (Tree.Last_Index = 4 and then Tree (2).URI = "b" and then Get (Tree (2), "id", "b") = "x"
              and then Tree (2).Content = "A&AB<" and then Tree (3).URI = "c" and then Tree (4).URI = "a",
              "scoped namespaces");
   end loop;
   Check ("<x>&#x1F4DA;</x>", OK);
   Assert (Length (Tree (1).Content) = 4, "supplementary character");
   Check ("<x a='1' a='2'/>");
   Check ("<x:a/>");
   Check ("<x></y>");
   Check ("<x/>tail");
   Check ("<x/><y/>");
   Check ("<x>&xxe;</x>");
   Check ("<!DOCTYPE x [<!ENTITY x SYSTEM 'file:///bad'>]><x/>");
   Check ("<x>&#xD800;</x>");
   Check ("<x>" & Character'Val (255) & "</x>");
   Check ("<x>" & ASCII.NUL & "</x>");
   Check ("<x>&#999999999999999999999999999;</x>");
   Check ("<x a='");
   Check ("");
   Check ("<x>&lt;&gt;&quot;&apos;&#x6a;</x>", OK);
   Assert (Tree (1).Content = "<>""'j", "escaped text");
   --  A document declaring an XHTML 1.0 or 1.1 DTD may use its named
   --  entities, in text and attributes; without that DTD they stay undefined.
   declare
      function U (Points : Wide_Wide_String) return String is (Wide_Wide_Strings.Encode (Points));
      Body_Text : constant String :=
        "<html><p title='a&eacute;'>A&nbsp;&ndash;&Omega;&thetasym;&AElig;&zwnj;</p></html>";
      function C (Point : Natural) return Wide_Wide_Character is (Wide_Wide_Character'Val (Point));
      function Text_Of return String is
      begin
         for E of Tree loop
            if E.Is_Text then
               return To_String (E.Content);
            end if;
         end loop;
         return "";
      end Text_Of;
   begin
      Parse (Legacy & ">" & Body_Text, Stop, Tree, Status, Mixed => True);
      Assert (Status = OK
              and then Text_Of
                = "A" & U ([C (16#A0#), C (16#2013#), C (16#3A9#), C (16#3D1#), C (16#C6#), C (16#200C#)])
              and then Get (Tree (2), "title") = "a" & U ([1 => C (16#E9#)]),
              "XHTML 1.1 named entities");
      Parse ("<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Transitional//EN' "
             & "'http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd'><html>&hellip;</html>",
             Stop, Tree, Status, Mixed => True);
      Assert (Status = OK and then Text_Of = U ([1 => C (16#2026#)]),
              "XHTML 1.0 Transitional");
      Parse ("<!DOCTYPE html PUBLIC '-//W3C//DTD XHTML 1.0 Strict//EN' "
             & "'http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd'><html>&copy;</html>",
             Stop, Tree, Status, Mixed => True);
      Assert (Status = OK, "XHTML 1.0 Strict");
      Parse (Legacy & "><html>&NBSP;</html>", Stop, Tree, Status, Mixed => True);
      Assert (Status = Invalid_XML, "entity names are case-sensitive");
      Parse (Legacy & "><html>&bogus;</html>", Stop, Tree, Status, Mixed => True);
      Assert (Status = Invalid_XML, "a name the DTD does not define");
      Parse ("<!DOCTYPE html><html>&nbsp;</html>", Stop, Tree, Status, Mixed => True);
      Assert (Status = Invalid_XML, "no DTD, no named entities");
      Check ("<x>&nbsp;</x>");
   end;
   Check ("  <x xmlns:a='urn:a' xmlns:b='urn:b' xml:lang='fr'/>  ", OK);
   Assert (Get (Tree (1), "lang", "http://www.w3.org/XML/1998/namespace") = "fr", "xml namespace");
   Check ("<a:b:c/>");
   Check ("<x>&#xg;</x>");
   Check ("<x a='<bad'/>");
   Check ("<x a='1'b='2'/>");
   Check ("<x a=1/>");
   Check ("<x xmlns:xml='wrong'/>");
   Check ("<x xmlns:a='a' xmlns:a='b'/>");
   Check ("<x xmlns:a='a' xmlns:b='a' a:v='1' b:v='2'/>");
   Check ("<x xmlns='" & String'(1 .. 513 => 'a') & "'/>", Too_Large);
   Check ("<" & String'(1 .. 257 => 'a') & "/>", Too_Large);
   Check ("<!-- -- --><a/>");
   Check ("<??><a/>");
   Check (String'(1 .. Max_Bytes + 1 => 'x'), Too_Large);
   Check ("<x>" & Character'Val (192) & Character'Val (175) & "</x>");
   for I in 1 .. 257 loop
      Append (Nested, "<x>");
   end loop;
   Check (To_String (Nested), Too_Large);
   Stop.Cancel;
   Check ("<x/>", Stopped);
end Test_XML;
