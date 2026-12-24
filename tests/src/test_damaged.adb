with Ada.Calendar;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Text_IO;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Errors; use Books.Errors;
with Books.Localization;
with Books.Reader; use Books.Reader;
with Books.Rendering;
with Textrender;
with Fixtures;

--  A corpus of damaged and hostile books, made here rather than shipped:
--  every truncation of two sample books, single bytes of them overwritten
--  three ways at every position, and hand-made hostile books. Each is opened
--  and read through to its last chapter. None may raise, hang or take more
--  than a few seconds, and whatever it fails with must have a translated
--  diagnostic. A truncated book never opens.
procedure Test_Damaged is
   use type Ada.Calendar.Time;
   File : constant String := "obj/damaged.epub";
   Font : Textrender.Renderer;
   S : Session;
   Outcomes : array (Code) of Natural := [others => 0];
   Slowest : Duration := 0.0;

   Styled_OPF : constant String :=
     "<package xmlns=""http://www.idpf.org/2007/opf"" version=""3.0"" unique-identifier=""id"">"
     & "<metadata xmlns:dc=""http://purl.org/dc/elements/1.1/""><dc:title>Fixture</dc:title>"
     & "<dc:identifier id=""id"">urn:example:books</dc:identifier><dc:language>en</dc:language>"
     & "<meta property=""dcterms:modified"">2026-01-01T00:00:00Z</meta></metadata><manifest>"
     & "<item id=""n"" href=""nav.xhtml"" media-type=""application/xhtml+xml"" properties=""nav""/>"
     & "<item id=""c"" href=""one.xhtml"" media-type=""application/xhtml+xml""/>"
     & "<item id=""s"" href=""theme.css"" media-type=""text/css""/>"
     & "</manifest><spine><itemref idref=""c""/><itemref idref=""n""/></spine></package>";

   function Chapter (Inner : String; Head : String := "") return String is
     ("<html xmlns=""http://www.w3.org/1999/xhtml""><head><title>One</title>"
      & "<link rel=""stylesheet"" href=""theme.css""/>" & Head & "</head><body>" & Inner & "</body></html>");

   --  Open the book in File and read it to its last chapter: its outcome.
   function Read_Through (What : String) return Code is
      Start : constant Ada.Calendar.Time := Ada.Calendar.Clock;
      Took : Duration;
   begin
      Open (S, File, Font, 300, 180);
      if S.Status = OK then
         for Step in 1 .. 4 loop
            Execute (S, Font, Next_Chapter);
            exit when S.Status /= OK;
         end loop;
         Execute (S, Font, Last);
      end if;
      Took := Ada.Calendar.Clock - Start;
      Slowest := Duration'Max (Slowest, Took);
      Outcomes (S.Status) := Outcomes (S.Status) + 1;
      Assert (Took < 10.0, What & " took" & Took'Image & " s");
      Assert (Books.Localization.Text (Key (S.Status)) /= Key (S.Status),
              What & ": no translated diagnostic for " & Key (S.Status));
      return S.Status;
   exception
      when E : others =>
         Assert (False, What & " raised " & Ada.Exceptions.Exception_Name (E));
         return Read_Error;
   end Read_Through;

   procedure Damage (Name : String; Seed : String) is
      Result : Code;
   begin
      Fixtures.Write (File, Seed);
      Assert (Read_Through (Name) = OK, Name & " itself opens");
      for Length in 0 .. Seed'Length - 1 loop
         Fixtures.Write (File, Seed (Seed'First .. Seed'First + Length - 1));
         Result := Read_Through (Name & " cut to" & Length'Image & " bytes");
         Assert (Result /= OK, Name & " cut to" & Length'Image & " bytes opened");
      end loop;
      for Position in Seed'Range loop
         for Value of String'(Character'Val (0), Character'Val (16#FF#),
                              Character'Val (Character'Pos (Seed (Position)) - Character'Pos (Seed (Position)) mod 2
                                             + (1 - Character'Pos (Seed (Position)) mod 2)))
         loop
            declare
               Copy : String := Seed;
            begin
               if Copy (Position) /= Value then
                  Copy (Position) := Value;
                  Fixtures.Write (File, Copy);
                  Result := Read_Through (Name & " byte" & Natural'Image (Position - Seed'First)
                                         & " set to" & Character'Pos (Value)'Image);
               end if;
            end;
         end loop;
      end loop;
   end Damage;

   procedure Hostile (What : String; Book : String) is
      Result : Code;
   begin
      Fixtures.Write (File, Book);
      Result := Read_Through (What);
      pragma Unreferenced (Result);
   end Hostile;

   function Repeat (Text : String; Times : Natural) return String is
      (Ada.Strings.Fixed."*" (Times, Text));
begin
   Assert (Books.Rendering.Initialize (Font), "renderer");
   Damage ("styled book", Fixtures.Build (Package_XML => Styled_OPF,
                                          Chapter_XML => Chapter ("<h1 id=""one"">One</h1><p>Hello, reader.</p>"),
                                          CSS => "p { color: red; margin: 1em } h1 { columns: 2 }"));
   Damage ("deflated book with descriptors", Fixtures.Build (Fixtures.Descriptor));

   Hostile ("5,000 nested divs", Fixtures.Build
              (Chapter_XML => Chapter (Repeat ("<div>", 5_000) & "deep" & Repeat ("</div>", 5_000))));
   Hostile ("a 1 MiB attribute", Fixtures.Build
              (Chapter_XML => Chapter ("<p title=""" & Repeat ("x", 1_048_576) & """>x</p>")));
   Hostile ("a 1 MiB word", Fixtures.Build (Chapter_XML => Chapter ("<p>" & Repeat ("x", 1_048_576) & "</p>")));
   Hostile ("100,000 empty spans", Fixtures.Build (Chapter_XML => Chapter ("<p>" & Repeat ("<span/>", 100_000)
                                                                         & "</p>")));
   Hostile ("entity expansion", Fixtures.Build
              (Chapter_XML => "<?xml version=""1.0""?><!DOCTYPE html [<!ENTITY a ""aaaaaaaaaa"">"
                 & "<!ENTITY b ""&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;""><!ENTITY c ""&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;"">]>"
                 & Chapter ("<p>&c;&c;&c;</p>")));
   Hostile ("an undefined entity", Fixtures.Build (Chapter_XML => Chapter ("<p>&nosuch;</p>")));
   Hostile ("absurd CSS numbers", Fixtures.Build
              (Package_XML => Styled_OPF, Chapter_XML => Chapter ("<p class=""a"">x</p><p class=""b"">y</p>"),
               CSS => ".a { font-size: 1e30px; margin: -1e30px; column-count: 100000; width: 1e9px }"
                 & " .b { letter-spacing: 1e20em; line-height: 0; padding: 99999999999999999999px }"));
   Hostile ("a style sheet importing itself", Fixtures.Build
              (Package_XML => Styled_OPF, Chapter_XML => Chapter ("<p>x</p>"),
               CSS => "@import url(theme.css); @import ""theme.css""; p { color: blue }"));
   Hostile ("10,000 nested CSS blocks", Fixtures.Build
              (Package_XML => Styled_OPF, Chapter_XML => Chapter ("<p>x</p>"),
               CSS => Repeat ("@media screen { ", 10_000) & "p { color: red }" & Repeat (" }", 10_000)));
   Hostile ("a 200,000-part selector", Fixtures.Build
              (Package_XML => Styled_OPF, Chapter_XML => Chapter ("<p>x</p>"),
               CSS => Repeat ("div ", 200_000) & "p { color: red }"));
   Hostile ("a 2,000-item spine of one chapter", Fixtures.Build
              (Package_XML => Fixtures.OPF (Fixtures.OPF'First .. Ada.Strings.Fixed.Index (Fixtures.OPF, "<spine>") + 6)
                 & Repeat ("<itemref idref=""c""/>", 2_000) & "</spine></package>"));
   Hostile ("5,000 nested contents lists", Fixtures.Build
              (Navigation_XML => "<html xmlns=""http://www.w3.org/1999/xhtml"" "
                 & "xmlns:epub=""http://www.idpf.org/2007/ops""><head><title>n</title></head><body>"
                 & "<nav epub:type=""toc"">" & Repeat ("<ol><li><a href=""one.xhtml"">x</a>", 5_000)
                 & Repeat ("</li></ol>", 5_000) & "</nav></body></html>"));
   Hostile ("links and images outside the book", Fixtures.Build
              (Chapter_XML => Chapter ("<p><a href=""../../etc/passwd"">a</a><a href=""file:///etc/passwd"">b</a>"
                 & "<img src=""../../../etc/passwd"" alt=""c""/><img src=""file:///etc/passwd"" alt=""d""/>"
                 & "<img src=""http://example.invalid/x.png"" alt=""e""/></p>")));
   Hostile ("a huge inline drawing", Fixtures.Build
              (Chapter_XML => Chapter ("<svg xmlns=""http://www.w3.org/2000/svg"" width=""1000000000"" "
                 & "height=""1000000000""><rect width=""1e9"" height=""1e9""/></svg>")));
   Hostile ("a chapter of only markup", Fixtures.Build (Chapter_XML => Repeat ("<", 4_096)));
   Hostile ("binary in place of the package", Fixtures.Build (Package_XML => Repeat (Character'Val (0) & "", 512)));

   Ada.Text_IO.Put_Line ("Damaged and hostile books, by outcome (slowest" & Slowest'Image & " s):");
   for C in Code loop
      if Outcomes (C) > 0 then
         Ada.Text_IO.Put_Line ("  " & Key (C) & Outcomes (C)'Image);
      end if;
   end loop;
end Test_Damaged;
