with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Budgets;
with Books.Containers;
with Books.Embedded;
with Books.Limits;
with Books.Errors; use Books.Errors;
with Books.Documents; use Books.Documents;
with Books.Jobs;
with Books.Publications;
with Guikit.Utf8;
with Books.Styles; use Books.Styles;
with Guikit.Fonts;
with Fixtures;

procedure Test_Documents is
   File : constant String := "obj/chapter.epub";
   Book : Books.Containers.Source;
   Stop : Books.Jobs.Cancellation;
   P : Books.Publications.Publication;
   Doc : Chapter;
   Status : Code;
   Prefix : constant String :=
     "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:e='http://www.idpf.org/2007/ops'>";
   Sample : constant String := Prefix & "<head><title>Hidden</title>"
     & "<link rel='stylesheet' href='theme.css'/><style>/* layout */ p {font-size:125%;color:red}"
     & "#a {color:green!important} section > p.lead {margin:1em 2px 3px; padding: 5%;font-weight:bold}"
     & "p + p {text-align:center} section p[data-x='y'] {font-style:italic}"
     & "@media print {p {display:none}} @media screen and (min-width:600px){.small {display:none}}"
     & "</style></head><body lang='en'><section><p id='a' class='lead' style='color:blue'>"
     & "  A <b id='b'>B</b> C <a href='#note' e:type='noteref' id='r'>1</a></p>"
     & "<p data-x='y' id='d'>two<br/>line</p><p class='small'>small</p></section>"
     & "<aside id='note' e:type='footnote' dir='rtl'>note</aside>"
     & "<script>bad()</script><object>bad</object><i hidden=''>secret</i>"
     & "<pre id='pre'>  a  b</pre><p><img src='http://bad' alt='map'/><a href='javascript:x'>!</a></p>"
     & "<table><tr><th>head</th><td>data</td></tr></table><ul><li>one<ul><li>nested</li></ul></li></ul>"
     & "<div id='dup'/><span id='dup'/></body></html>";

   procedure Read (Data : String; Expected : Code := OK) is
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Data,
                      CSS => "@import 'theme.css'; @import url(https://bad); #b {font-size:2em}"));
      Books.Containers.Open (Book, File, Stop, Status);
      Assert (Status = OK, "open");
      Books.Publications.Load (Book, Stop, P, Status);
      Assert (Status = OK, "package");
      Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, others => <>));
      Assert (Status = Expected, Status'Image);
   end Read;

   function Item (ID : String) return Node is (Doc.Info.Element (Anchor (Doc, ID)));
   LF : constant Character := ASCII.LF;
begin
   Read (Sample);
   Assert (Doc.Visible = "A B C 1" & LF & "two" & LF & "line" & LF & "note" & LF & "  a  b" & LF & "map!"
           & LF & "head data" & LF & "one" & LF & "nested", "flow " & To_String (Doc.Visible));
   Assert (Item ("a").Style.Foreground = "green" and then Item ("a").Style.Margin.Top = 20.0
           and then Item ("a").Style.Margin.Left = 2.0 and then Item ("a").Style.Padding.Top = 40.0
           and then Item ("b").Style.Size = 40.0, "cascade");
   --  At two device pixels per CSS pixel, the base size and px lengths double,
   --  and so do lengths in em; percentages of the device width do not.
   Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, Scale => 2.0, others => <>));
   Assert (Status = OK and then Doc.Scale = 2.0 and then Item ("a").Style.Margin.Top = 40.0
           and then Item ("a").Style.Margin.Left = 4.0 and then Item ("a").Style.Padding.Top = 40.0
           and then Item ("b").Style.Size = 80.0, "scaled cascade");
   Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, others => <>));
   Assert (Item ("d").Style.Align = Center and then Item ("d").Style.Italic, "selectors");
   --  The reader's line spacing, paragraph spacing, alignment and font over
   --  the book's: paragraphs only get the spacing, centred text stays so.
   declare
      Book_Note : constant Edges := Item ("note").Style.Margin;
      Host_Font : constant String := Guikit.Fonts.Default_Font_Path;
      Reading : constant Preferences :=
        (Base_Size => 16, Spacing => 150, Paragraphs => 5, Align => Justified,
         Font => (Name => To_Unbounded_String ("Reader"), Regular => To_Unbounded_String (Host_Font), others => <>),
         others => <>);
   begin
      Load (Book, P, 1, Stop, Doc, Status, Reading, Load_Images => True);
      Assert (Status = OK and then Item ("a").Style.Leading = 1.5 and then Item ("a").Style.Align = Justify
              and then Item ("a").Style.Margin.Top = 0.0 and then Item ("a").Style.Margin.Bottom = 10.0
              and then Item ("a").Style.Margin.Left = 2.0, "reader's spacing and alignment");
      Assert (Item ("d").Style.Align = Center and then Item ("b").Style.Leading = 1.5,
              "centred text stays centred, and every element takes the line spacing");
      Assert (Item ("note").Style.Margin = Book_Note, "a block other than a paragraph keeps its margins");
      Assert (Item ("a").Style.Family = Reader_Family and then Item ("pre").Style.Family /= Reader_Family,
              "the reader's font, but not for monospaced text");
      if Host_Font /= "" then
         --  Faces are chosen for text: the paragraph's first text node.
         Assert (Doc.Info (Anchor (Doc, "a") + 1).Kind = Text_Node and then Doc.Info (Anchor (Doc, "a") + 1).Face /= 0
                 and then Doc.Fonts.Items.Contains
                            (Books.Embedded.Key (Doc.Info (Anchor (Doc, "a") + 1).Face, Character'Pos ('A'))),
                 "the reader's font is loaded from the host, and draws the text");
      end if;
      Load (Book, P, 1, Stop, Doc, Status, (Reading with delta Align => Start_Alignment));
      Assert (Item ("a").Style.Align = Start, "ragged text");
      --  With none chosen, the book's own.
      Load (Book, P, 1, Stop, Doc, Status, (Reading with delta Spacing => Book_Line_Spacing,
                                            Paragraphs => Book_Paragraph_Spacing, Align => Book_Alignment,
                                            Font => (others => <>)));
      Assert (Item ("a").Style.Leading /= 1.5 and then Item ("a").Style.Align /= Justify
              and then Item ("a").Style.Family /= Reader_Family, "none chosen: the book's");
   end;
   --  Parsed chapters share one budget across every tab: a chapter is
   --  charged while any copy of it is kept, and refused when others hold the
   --  rest of the budget.
   declare
      use type Books.Limits.Size;
      With_Chapter : constant Books.Limits.Size := Books.Budgets.Used (Books.Budgets.Documents);
      Without : Books.Limits.Size;
      Kept : Chapter := Doc;
      Others_Tabs : Books.Budgets.Lease;
   begin
      Doc := (others => <>);
      Assert (Books.Budgets.Used (Books.Budgets.Documents) = With_Chapter and then Length (Kept.Visible) > 0,
              "copies share one charge");
      Kept := (others => <>);
      Without := Books.Budgets.Used (Books.Budgets.Documents);
      Assert (Without < With_Chapter, "a chapter is charged while kept");
      Assert (Books.Budgets.Reserve (Others_Tabs, Books.Budgets.Documents,
                                     Books.Limits.Document_Cache - Without - (With_Chapter - Without) + 1),
              "other tabs hold the rest");
      Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, others => <>));
      Assert (Status = Too_Large and then Length (Doc.Visible) = 0, "refused past the shared budget");
      Books.Budgets.Release (Others_Tabs);
      Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, others => <>));
      Assert (Status = OK and then Books.Budgets.Used (Books.Budgets.Documents) = With_Chapter,
              "loaded once the budget is free");
   end;
   Assert (Item ("note").Kind = Footnote and then Item ("r").Reference.Fragment = "note"
           and then Item ("note").Language = "en" and then Item ("note").Style.Flow = RTL, "footnote");
   Assert (Anchor (Doc, "dup") = 0 and then Anchor (Doc, "absent") = 0, "ambiguous");
   Assert (Doc.Blocked = 2 and then Doc.Unsupported >= 2, "inactive links and imports");
   Load (Book, P, 1, Stop, Doc, Status, (Publisher => False, others => <>));
   Assert (Item ("a").Style.Size = 18.0 and then Index (Doc.Visible, "small") /= 0, "override");
   Read (Prefix & "<body><p style='font-size:bogus;unknown:yes'>a &amp; b</p></body></html>");
   Assert (Doc.Unsupported = 2 and then Doc.Visible = "a & b", "invalid property recovery");
   Read (Prefix & "<body><p id='a' style='font-size:24px;font-size:nonsense;display:block;"
         & "display:unrecognized;border:2px solid;list-style-type:none'>ok</p></body></html>");
   Assert (Item ("a").Style.Size = 24.0 and then Item ("a").Style.Border = (2.0, 2.0, 2.0, 2.0)
           and then Item ("a").Style.Marker = None and then Doc.Unsupported = 2, "previous valid CSS wins");
   Read (Prefix & "<head><style>@import 'missing.css';:root {font-size:1rem} body > p:first-child {"
         & "font-family:serif;font-weight:600;line-height:1.75;direction:rtl;white-space:pre-line;"
         & "text-decoration:underline line-through;background-color:red;display:block;text-indent:12pt;"
         & "width:50%;height:100px;break-before:page;page-break-after:always;break-inside:avoid}"
         & "p:unknown{display:none} p > {bad} span {display:inline;font-weight:normal}"
         & "</style></head><body><p id='text'>a" & LF & "b<span>c</span></p></body></html>");
   declare
      C : constant Computed := Item ("text").Style;
   begin
      Assert (C.Family = "serif" and then C.Weight = 600 and then C.Leading = 1.75 and then C.Flow = RTL
              and then C.Underline and then C.Strike and then C.Background = "red", "typography");
      Assert (C.Indent = 16.0 and then C.Width = 400.0 and then C.Height = 100.0 and then C.Break_Before
              and then C.Break_After and then C.Avoid_Split and then Doc.Visible = "a" & LF & "bc", "boxes");
   end;
   Read (Prefix & "<body><p style='width:5000px;height:7vw;font-weight:1001;display:grid;bad'>a</p></body></html>");
   Assert (Doc.Unsupported >= 5 and then Doc.Visible = "a", "invalid computed values");
   Read (Prefix & "<head><style>.l\65 ad { color: /* ;} */ blue; fo\6et-size: 2em; "
         & "font-family:'A/*b*/';font-weight:bold; margin:4px; padding:6px; direction:rtl; width:12px}"
         & " .lead > span {color:unset;font-size:initial; margin:inherit; padding:unset;direction:inherit;"
         & "font-family:inherit;font-weight:unset;font-style:initial;line-height:unset;text-align:inherit;"
         & "white-space:initial;text-decoration:initial;background:unset;display:initial;text-indent:unset;"
         & "width:inherit;height:initial;break-before:unset;break-after:initial;break-inside:inherit}"
         & "</style></head><body><p class='lead' id='a'>a<span id='b'>b</span></p></body></html>");
   Assert (Item ("a").Style.Size = 32.0 and then Item ("a").Style.Family = "a/*b*/", "CSS escapes and comments");
   declare
      C : constant Computed := Item ("b").Style;
   begin
      Assert (C.Size = 16.0 and then C.Margin.Bottom = 4.0 and then C.Padding.Top = 0.0 and then C.Weight = 700
              and then C.Foreground = "blue" and then C.Width = 12.0 and then C.Flow = RTL, "CSS global values");
   end;
   --  Selectors 4 structure, attribute operators, namespaces, escapes,
   --  media query and @supports grammars.
   Read (Prefix & "<head><style>@charset 'utf-8'; @namespace epub 'http://www.idpf.org/2007/ops';"
         & "li:first-child {margin-top:1px} li:last-child {margin-bottom:2px} li:nth-child(2n+1) {padding-top:3px}"
         & "li:nth-last-child( 2 ) {padding-bottom:4px} li:only-child {width:5px} li:hover {text-indent:40px}"
         & "p:first-of-type {margin-left:6px} p:last-of-type {margin-right:7px} span:only-of-type {width:8px}"
         & "p:nth-of-type(even) {padding-left:9px} p:nth-last-of-type(1) {padding-right:10px}"
         & "div:empty {height:11px} p:not(.x, #q) {text-indent:12px} :is(h1, h2).t {font-size:30px}"
         & "h3 {font-size:25px} :where(#w2) {font-size:20px} p::before {display:none}"
         & "[data-a~='b'] {line-height:2} [data-c='X' i] {font-style:italic} [href^=http] {margin-left:31px}"
         & "[href$='.pdf'] {margin-right:32px} [href*=mid] {padding-left:33px}"
         & "[epub|type~=noteref] {padding-right:34px} [type] {padding-top:35px} .a\:b {color:red}"
         & ":lang(de) {font-style:italic} #\31 23 {width:36px}"
         & "@media screen and (min-width: 30em), print {#m1 {width:13px}} @media not print {#m2 {width:14px}}"
         & "@media (width >= 400px) {#m3 {width:15px}} @media (400px &lt;= width &lt;= 600px) {#m4 {width:16px}}"
         & "@media only screen and (max-width: 100px) {#m5 {width:17px}}"
         & "@media screen and (orientation: portrait) {#m6 {width:18px}}"
         & "@media screen (min-width:1px) {#m7 {width:19px}}"
         & "@supports (display: block) and (not (display: grid)) {#s1 {width:20px}}"
         & "@supports (display: grid) {#s2 {width:21px}}"
         & "@supports selector(li:nth-child(2)) or (bogus: 1) {#s3 {width:22px}}"
         & "@supports not selector(p::placeholder) {#s4 {width:23px}}"
         & "</style></head><body><ul><li id='l1'>1</li><li id='l2'>2</li><li id='l3'>3</li></ul>"
         & "<ol><li id='lo'>only</li></ol><section><p id='p1'>a</p><span id='sp'>s</span>"
         & "<p id='p2' class='x'>b</p><p id='p3'>c</p><div id='e'></div><div id='ne'> </div></section>"
         & "<h1 class='t' id='h1'>h</h1><h2 class='t' id='w'>w</h2><h3 id='w2'>w2</h3>"
         & "<div><p id='q' data-a='a b c' data-c='x'>q</p></div>"
         & "<a id='l' href='http://mid/f.pdf' e:type='noteref'>n</a>"
         & "<p id='c' class='a:b' xml:lang='de-AT'>de</p><p id='123'>n</p><p id='m1'>1</p><p id='m2'>2</p>"
         & "<p id='m3'>3</p><p id='m4'>4</p><p id='m5'>5</p><p id='m6'>6</p><p id='m7'>7</p><p id='s1'>1</p>"
         & "<p id='s2'>2</p><p id='s3'>3</p><p id='s4'>4</p></body></html>");
   Assert (Item ("l1").Style.Margin.Top = 1.0 and then Item ("l1").Style.Padding.Top = 3.0
           and then Item ("l1").Style.Margin.Bottom = 0.0 and then Item ("l2").Style.Padding.Bottom = 4.0
           and then Item ("l2").Style.Padding.Top = 0.0 and then Item ("l3").Style.Margin.Bottom = 2.0
           and then Item ("l3").Style.Padding.Top = 3.0 and then Item ("l1").Style.Width = 0.0
           and then Item ("lo").Style.Width = 5.0 and then Item ("lo").Style.Indent = 0.0, "child positions");
   Assert (Item ("p1").Style.Margin.Left = 6.0 and then Item ("p2").Style.Margin.Left = 0.0
           and then Item ("p2").Style.Padding.Left = 9.0 and then Item ("p3").Style.Margin.Right = 7.0
           and then Item ("p3").Style.Padding.Right = 10.0 and then Item ("p1").Style.Padding.Right = 0.0
           and then Item ("sp").Style.Width = 8.0, "type positions");
   Assert (Item ("e").Style.Height = 11.0 and then Item ("ne").Style.Height = 0.0, ":empty");
   Assert (Item ("p1").Style.Indent = 12.0 and then Item ("p2").Style.Indent = 0.0
           and then Item ("q").Style.Indent = 0.0, ":not");
   Assert (Item ("h1").Style.Size = 30.0 and then Item ("w").Style.Size = 30.0 and then Item ("w2").Style.Size = 25.0,
           ":is weighs its argument, :where nothing " & Item ("w2").Style.Size'Image);
   Assert (Item ("q").Style.Leading = 2.0 and then Item ("q").Style.Italic, "token and case-folded attributes");
   Assert (Item ("l").Style.Margin.Left = 31.0 and then Item ("l").Style.Margin.Right = 32.0
           and then Item ("l").Style.Padding.Left = 33.0 and then Item ("l").Style.Padding.Right = 34.0
           and then Item ("l").Style.Padding.Top = 0.0, "attribute operators and namespaces");
   Assert (Item ("c").Style.Foreground = "red" and then Item ("c").Style.Italic
           and then Item ("123").Style.Width = 36.0, "escaped syntax characters and :lang");
   Assert (Item ("m1").Style.Width = 13.0 and then Item ("m2").Style.Width = 14.0
           and then Item ("m3").Style.Width = 15.0 and then Item ("m4").Style.Width = 0.0
           and then Item ("m5").Style.Width = 0.0 and then Item ("m6").Style.Width = 0.0
           and then Item ("m7").Style.Width = 0.0, "media queries");
   Assert (Item ("s1").Style.Width = 20.0 and then Item ("s2").Style.Width = 0.0
           and then Item ("s3").Style.Width = 22.0 and then Item ("s4").Style.Width = 23.0, "@supports");
   --  Font matching: the first listed family with a face of the style,
   --  the nearest weight in CSS's order, generic families end the search.
   Read (Prefix & "<head><style>@font-face{font-family:A;font-weight:300;src:url(a300.ttf)}"
         & "@font-face{font-family:A;font-weight:600;src:local(x), url(a600.woff2) format('woff2')}"
         & "@font-face{font-family:A;font-style:italic;src:url(ai.ttf)}"
         & "@font-face{font-family:'B C';font-weight:100 900;src:url(b.svg) format('svg'), url(b.ttf)}"
         & "@font-face{font-family:D;src:url(d.eot) format('embedded-opentype')}"
         & "@font-face{font-family:E;src:url(e.ttf)}</style></head><body>"
         & "<p id='f1' style='font-family:A'>x</p><p id='f2' style='font-family:A;font-weight:500'>x</p>"
         & "<p id='f3' style='font-family:A;font-weight:bold'>x</p>"
         & "<p id='f4' style='font-family:A;font-weight:800'>x</p>"
         & "<p id='f5' style='font-family:A;font-style:italic'>x</p>"
         & "<p id='f6' style='font-family:A;font-style:italic;font-weight:bold'>x</p>"
         & "<p id='f7' style='font-family:&quot;Nope&quot;, &apos;B C&apos;, A;font-weight:250'>x</p>"
         & "<p id='f8' style='font-family:serif, A'>x</p><p id='f9' style='font-family:E'>x</p>"
         & "<p id='f10' style='font-family:D, A'>x</p><p id='f11' style='font:italic bold 12px/2 A, serif'>x</p>"
         & "<p id='f12' style='font:20px B   C'>x</p><p id='f13' style='font-size:larger'>x"
         & "<span id='f14' style='font-size:x-large;font-weight:bolder'>y"
         & "<b id='f15' style='font-weight:lighter'>z</b></span></p></body></html>");
   --  Faces are chosen as they load; these sources are absent, so none does.
   Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, others => <>), Load_Images => True);
   declare
      function Face (ID : String) return Node is (Doc.Info.Element (Anchor (Doc, ID) + 1));
   begin
      Assert (Status = OK, "chapter with absent faces");
      Assert (Face ("f1").Face = 1 and then Face ("f2").Face = 1 and then Face ("f3").Face = 2
              and then Face ("f4").Face = 2 and then not Face ("f3").Embolden, "nearest weight"
              & Face ("f1").Face'Image & Face ("f2").Face'Image & Face ("f3").Face'Image & Face ("f4").Face'Image);
      Assert (Face ("f5").Face = 3 and then not Face ("f5").Embolden and then Face ("f6").Face = 3
              and then Face ("f6").Embolden, "style first, bold drawn bolder");
      Assert (Face ("f7").Face = 4 and then Face ("f8").Face = 0 and then Face ("f9").Face = 5
              and then Face ("f10").Face = 1, "family lists, ranges, generics and unusable sources");
      Assert (Face ("f11").Face = 3 and then Face ("f11").Style.Size = 12.0 and then Face ("f11").Style.Leading = 2.0
              and then Face ("f11").Style.Weight = 700 and then Face ("f12").Face = 4
              and then Face ("f12").Style.Size = 20.0 and then not Face ("f12").Style.Italic
              and then Face ("f12").Style.Leading = 1.4, "font shorthand");
      Assert (Item ("f13").Style.Size = 19.2 and then Item ("f14").Style.Size = 24.0
              and then Item ("f14").Style.Weight = 700 and then Item ("f15").Style.Weight = 400,
              "size keywords, bolder and lighter" & Item ("f13").Style.Size'Image);
   end;
   --  unicode-range: a text splits where its characters' faces change, a
   --  character no face of a family covers goes to the next family, and an
   --  invalid range list covers everything.
   Read (Prefix & "<head><style>@font-face{font-family:R;src:url(r1.ttf);unicode-range:U+0041-005A, U+3??}"
         & "@font-face{font-family:R;src:url(r2.ttf);unicode-range:u+61}"
         & "@font-face{font-family:Q;src:url(q.ttf);unicode-range:U+zz}"
         & "@font-face{font-family:S;src:url(s.ttf)}</style></head><body>"
         & "<p id='u1' style='font-family:R, S'>AB ab</p><p id='u2' style='font-family:R'>"
         & Guikit.Utf8.Encode (16#3A9#) & "</p><p id='u3' style='font-family:Q'>x</p></body></html>");
   Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, others => <>), Load_Images => True);
   declare
      function At_Node (ID : String; K : Positive) return Node is (Doc.Info.Element (Anchor (Doc, ID) + K));
      function Text (N : Node) return String is (Slice (Doc.Visible, N.First + 1, N.Limit));
   begin
      Assert (Status = OK and then Ada.Strings.Fixed.Index (To_String (Doc.Visible), "AB ab") /= 0, "text kept");
      --  A collapsed space opens the text after it.
      Assert (At_Node ("u1", 1).Face = 1 and then Text (At_Node ("u1", 1)) = "AB"
              and then At_Node ("u1", 2).Face = 2 and then Text (At_Node ("u1", 2)) = " a"
              and then At_Node ("u1", 3).Face = 4 and then Text (At_Node ("u1", 3)) = "b", "split by range");
      Assert (At_Node ("u2", 1).Face = 1 and then At_Node ("u3", 1).Face = 3, "wildcards and an invalid list");
   end;
   --  Borders side by side: a style that draws, a width, one color.
   Read (Prefix & "<body><p id='b1' style='border:1px dashed red;border-left:none'>1</p>"
         & "<p id='b2' style='border-width:2px 4px;border-style:solid none'>2</p>"
         & "<p id='b3' style='border-bottom:thick double'>3</p><p id='b4' style='border:solid'>4</p>"
         & "<p id='b5' style='border-style:solid;border-top-width:thin'>5</p>"
         & "<p id='b6' style='border:2px solid;border:bogus thing here more'>6</p>"
         & "<p id='b7' style='border-width:7px'>7</p><p id='b8' style='border:2px solid;border-width:3%'>8</p>"
         & "<p id='b9' style='border-style:dotted double;border-color:red green blue'>9</p>"
         & "</body></html>");
   Assert (Item ("b1").Style.Border = (1.0, 1.0, 1.0, 0.0) and then Item ("b1").Style.Inks (Top) = "red"
           and then Item ("b1").Style.Inks (Left) = "",
           "border, then a side");
   Assert (Item ("b2").Style.Border = (2.0, 0.0, 2.0, 0.0) and then Item ("b3").Style.Border = (0.0, 0.0, 5.0, 0.0)
           and then Item ("b4").Style.Border = (3.0, 3.0, 3.0, 3.0)
           and then Item ("b5").Style.Border = (1.0, 3.0, 3.0, 3.0), "widths and styles per side");
   Assert (Item ("b6").Style.Border = (2.0, 2.0, 2.0, 2.0) and then Item ("b7").Style.Border = (0.0, 0.0, 0.0, 0.0)
           and then Item ("b8").Style.Border = (2.0, 2.0, 2.0, 2.0), "invalid shorthands, no style, no percentages");
   Assert (Item ("b9").Style.Kinds = [Dotted, Double, Dotted, Double] and then Item ("b9").Style.Inks (Left) = "green"
           and then Item ("b9").Style.Inks (Bottom) = "blue", "styles and colors per side");
   --  Complex selectors as arguments: combinators inside :is, :not and :where.
   Read (Prefix & "<head><style>p:is(section > p) {width:40px} p:not(div p) {height:41px}"
         & ":where(ul li + li) {margin-top:42px} li:not(li ~ li) {margin-bottom:43px} p:is(> p) {width:1px}"
         & "</style></head><body><section><p id='x1'>1</p></section><div><p id='x2'>2</p></div>"
         & "<ul><li id='x3'>3</li><li id='x4'>4</li></ul></body></html>");
   Assert (Item ("x1").Style.Width = 40.0 and then Item ("x2").Style.Width = 0.0
           and then Item ("x1").Style.Height = 41.0 and then Item ("x2").Style.Height = 0.0,
           "combinators in :is and :not");
   Assert (Item ("x4").Style.Margin.Top = 42.0 and then Item ("x3").Style.Margin.Top = 0.0
           and then Item ("x3").Style.Margin.Bottom = 43.0 and then Item ("x4").Style.Margin.Bottom = 0.0,
           "sibling combinators in :where and :not");
   --  ::marker: color, size and content, counters in it, none, and normal.
   Read (Prefix & "<head><style>li::marker {color:red;font-size:20px} li.c::marker {content:counter(list-item) ') '}"
         & "li.n::marker {content:none} li.d::marker {content:normal} li:marker {color:blue}</style></head>"
         & "<body><ol><li id='k1'>a</li><li id='k2' class='c'>b</li><li id='k3' class='n'>c</li>"
         & "<li id='k4' class='d'>d</li></ol></body></html>");
   Assert (Item ("k1").Style.Marker_Color = "red" and then Item ("k1").Style.Marker_Size = 20.0
           and then not Item ("k1").Style.Marker_Set, "marker color and size");
   Assert (Item ("k2").Style.Marker_Set and then Item ("k2").Style.Marker_Content = "2) "
           and then Item ("k3").Style.Marker_Set and then Item ("k3").Style.Marker_Content = ""
           and then not Item ("k4").Style.Marker_Set, "marker content");
   --  :has with each kind of relative selector, its specificity, and no
   --  :has inside :has.
   Read (Prefix & "<head><style>div:has(img) {width:50px} div:has(> p.c) {height:51px}"
         & "h2:has(+ p) {margin-top:52px} h2:has(~ ul li) {margin-bottom:53px} div:has(:has(p)) {width:1px}"
         & "#h1:has(em), p {font-size:30px} p:has(em) {font-size:31px}"
         & "</style></head><body><div id='h1'><span><img alt='i'/></span><p><em>e</em></p></div>"
         & "<div id='h2'><p class='c'>c</p></div><h2 id='h3'>a</h2><p>b</p><h2 id='h4'>c</h2><ul><li>d</li></ul>"
         & "<p id='h5'><em>f</em></p><div id='h6'><span><p class='c'>g</p></span></div></body></html>");
   Assert (Item ("h1").Style.Width = 50.0 and then Item ("h2").Style.Width = 0.0
           and then Item ("h2").Style.Height = 51.0 and then Item ("h1").Style.Height = 0.0
           and then Item ("h6").Style.Height = 0.0, ":has descendants");
   Assert (Item ("h3").Style.Margin.Top = 52.0 and then Item ("h4").Style.Margin.Top = 0.0
           and then Item ("h3").Style.Margin.Bottom = 53.0 and then Item ("h4").Style.Margin.Bottom = 53.0,
           ":has siblings");
   Assert (Item ("h1").Style.Size = 30.0 and then Item ("h5").Style.Size = 31.0, ":has specificity");
   --  Generated content: counters with styles and scopes, nested quotes,
   --  attributes, the list-item counter nested, and ::first-letter.
   Read (Prefix & "<head><style>body {counter-reset:chap} h2 {counter-increment:chap}"
         & "h2::before {content:'Chapter ' counter(chap, upper-roman) ': '}"
         & "q::before {content:open-quote} q::after {content:close-quote} a::after {content:' (' attr(href) ')'}"
         & "li::before {content:counters(list-item, '.') ' '} p.drop::first-letter {font-size:40px}"
         & "p.none::before {content:none} p.n::before {content:normal}"
         & "</style></head><body><h2>One</h2><h2>Two</h2><p><q>a <q>b</q></q></p><p><a href='x.html'>l</a></p>"
         & "<ol><li>A<ol><li>B</li><li>C</li></ol></li><li>D</li></ol>"
         & "<p class='drop' id='d'>  " & '"' & "Hello</p><p class='none n'>z</p></body></html>");
   declare
      V : constant String := To_String (Doc.Visible);
      function Has (Part : String) return Boolean is (Ada.Strings.Fixed.Index (V, Part) /= 0);
      Q1 : constant String := Guikit.Utf8.Encode (16#201C#);
      Q2 : constant String := Guikit.Utf8.Encode (16#2018#);
      Q3 : constant String := Guikit.Utf8.Encode (16#2019#);
      Q4 : constant String := Guikit.Utf8.Encode (16#201D#);
      At_H : constant Natural := Ada.Strings.Fixed.Index (V, '"' & "Hello");
      Letter : Natural := 0;
   begin
      Assert (Has ("Chapter I: One") and then Has ("Chapter II: Two"), "counter() in content " & V);
      Assert (Has (Q1 & "a " & Q2 & "b" & Q3 & Q4) and then Has ("l (x.html)"), "quotes and attr()");
      Assert (Has ("1 A") and then Has ("1.1 B") and then Has ("1.2 C") and then Has ("2 D"), "counters()");
      Assert (Has (LF & "z") and then not Has ("none"), "content none and normal");
      --  The node holding the H ends with the quote and the H (its first
      --  byte is the line feed before the paragraph); the rest follows.
      for N of Doc.Info loop
         if N.Kind = Text_Node and then N.First <= At_H and then N.Limit > At_H then
            Letter := N.Limit;
            Assert (N.Style.Size = 40.0 and then V (N.Limit - 1 .. N.Limit) = '"' & "H", "the first letter styled");
         elsif N.Kind = Text_Node and then Letter /= 0 and then N.First = Letter then
            Assert (N.Style.Size = 16.0 and then V (N.First + 1 .. N.Limit) = "ello", "the rest unstyled");
         end if;
      end loop;
      Assert (At_H > 0 and then Letter = At_H + 1, "punctuation and the first letter" & Letter'Image);
   end;
   --  List counters: start, value and reversed, counter-reset, -increment
   --  and -set of list-item, and the markers each style shows.
   Read (Prefix & "<body><ol start='3'><li id='c1'>a</li><li id='c2' value='10'>b</li><li id='c3'>c</li></ol>"
         & "<ol reversed=''><li id='r1'>a</li><li id='r2'>b</li><li id='r3'>c</li></ol>"
         & "<ul style='counter-reset:list-item 5 other 2'><li id='u1'>a</li>"
         & "<li id='u2' style='counter-increment:list-item 2'>b</li>"
         & "<li id='u3' style='counter-set:list-item 40'>c</li>"
         & "<li id='u4'>d</li></ul>"
         & "<ol><li id='m1' style='list-style-type:lower-roman' value='14'>a</li>"
         & "<li id='m2' style='list-style:upper-alpha inside' value='28'>b</li>"
         & "<li id='m3' style='list-style-type:lower-greek' value='24'>c</li>"
         & "<li id='m4' style='list-style-type:decimal-leading-zero' value='7'>d</li>"
         & "<li id='m5' style='list-style-type:&quot;* &quot;'>e</li><li id='m6' style='list-style:square'>f</li>"
         & "<li id='m7' style='list-style:none'>g</li>"
         & "<li id='m8' style='list-style-type:upper-roman' value='4000'>h</li>"
         & "<li id='m9' style='list-style-type:circle;list-style-type:bogus'>i</li></ol></body></html>");
   Assert (Item ("c1").Counter = 3 and then Item ("c2").Counter = 10 and then Item ("c3").Counter = 11,
           "start and value");
   Assert (Item ("r1").Counter = 3 and then Item ("r2").Counter = 2 and then Item ("r3").Counter = 1, "reversed");
   Assert (Item ("u1").Counter = 6 and then Item ("u2").Counter = 8 and then Item ("u3").Counter = 40
           and then Item ("u4").Counter = 41, "counter properties");
   declare
      function Marker (ID : String) return String is (Books.Styles.Caption (Item (ID).Style, Item (ID).Counter));
   begin
      Assert (Marker ("m1") = "xiv." and then Marker ("m2") = "AB."
              and then Marker ("m3") = Guikit.Utf8.Encode (16#3C9#) & "."
              and then Marker ("m4") = "07.",
              "numbered markers " & Marker ("m1") & Marker ("m2") & Marker ("m3") & Marker ("m4"));
      Assert (Marker ("m5") = "* " and then Marker ("m6") = Guikit.Utf8.Encode (16#25AA#) and then Marker ("m7") = ""
              and then Marker ("m8") = "4000." and then Marker ("m9") = Guikit.Utf8.Encode (16#25E6#)
              and then Marker ("c1") = "3.",
              "other markers");
   end;
   Read ("<html/>", Invalid_XML);
   Read (Prefix & "<body/><body/></html>", Invalid_XML);
   Read (Prefix & "<body><figure xml:lang='da' id='fig'><img src='local'/></figure><hr id='rule'/>"
         & "<p style='margin-top:1px;margin-bottom:2px;margin-left:3px;margin-right:4px;"
         & "padding-top:2px;padding-bottom:4px;padding-left:6px;padding-right:8px;white-space:nowrap;"
         & "font-family:\73 \65 rif' id='a'>ok</p></body></html>");
   Assert (Anchor (Doc, "") = 1 and then Item ("fig").Kind = Figure and then Item ("fig").Language = "da"
           and then Item ("rule").Kind = Rule and then Item ("a").Style.Spaces = No_Wrap
           and then Item ("a").Style.Margin = (1.0, 4.0, 2.0, 3.0)
           and then Item ("a").Style.Padding = (2.0, 8.0, 4.0, 6.0), "box sides and figure");
   Read (Prefix & "<head><style>@unknown foo; @other {body{display:none}}"
         & ".\e9 {margin:1px 2px 3px 4px 5px} \p {padding: ; font-family:'a\'b'}"
         & "div > > p{display:none} div[unclosed{color:green}</style></head><body><p>safe</p></body></html>");
   Assert (Doc.Visible = "safe" and then Doc.Unsupported >= 3, "bounded syntax recovery");
   Read (Prefix & "<head><style>" & String'(1 .. 262_145 => ' ') & "</style></head><body/></html>", Too_Large);
   Assert (Doc.Info.Is_Empty, "oversize style");
   Read (Prefix & "<head/></html>", Invalid_XML);
   Read ("<bad>", Invalid_XML);
   Assert (Doc.Tree.Is_Empty, "no partial tree");
   Load (Book, P, 2, Stop, Doc, Status);
   Assert (Status = Missing, "absent occurrence");
   --  A zipped Apple Books package reads as the book in its folder.
   Fixtures.Write (File, Fixtures.Build (Fixtures.Wrapped));
   Books.Containers.Open (Book, File, Stop, Status);
   Assert (Status = OK, "wrapped package opens");
   Books.Publications.Load (Book, Stop, P, Status);
   Assert (Status = OK, "wrapped package's OPF");
   Load (Book, P, 1, Stop, Doc, Status);
   Assert (Status = OK and then Index (Doc.Visible, "Hello, reader.") > 0, "wrapped package's chapter");
   --  CSS hyphens, inherited, prefixed, and the reader's choice over it:
   --  on hyphenates what the book leaves manual, never what it forbids;
   --  off keeps only soft hyphens.
   Read (Prefix & "<body><p id='h1' style='hyphens:auto'>x<span id='h2'>y</span></p>"
         & "<p id='h3' style='hyphens:none'>z</p><p id='h4' style='-epub-hyphens:auto'>w</p>"
         & "<p id='h5' style='hyphens:auto;hyphens:sometimes'>v</p><p id='h6'>u</p>"
         & "<div style='hyphens:auto'><p id='h7' style='hyphens:none;hyphens:inherit'>t</p>"
         & "<p id='h8' style='hyphens:initial'>s</p><p id='h9' style='hyphens:none;hyphens:unset'>r</p></div>"
         & "</body></html>");
   Assert (Item ("h1").Style.Hyphens = Auto_Hyphens and then Item ("h2").Style.Hyphens = Auto_Hyphens
           and then Item ("h3").Style.Hyphens = No_Hyphens and then Item ("h4").Style.Hyphens = Auto_Hyphens
           and then Item ("h5").Style.Hyphens = Auto_Hyphens and then Item ("h6").Style.Hyphens = Manual_Hyphens
           and then Item ("h7").Style.Hyphens = Auto_Hyphens and then Item ("h8").Style.Hyphens = Manual_Hyphens
           and then Item ("h9").Style.Hyphens = Auto_Hyphens,
           "hyphens");
   Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, Hyphenate => Hyphenation_On, others => <>));
   Assert (Item ("h6").Style.Hyphens = Auto_Hyphens and then Item ("h3").Style.Hyphens = No_Hyphens
           and then Item ("h1").Style.Hyphens = Auto_Hyphens, "hyphenation on");
   Load (Book, P, 1, Stop, Doc, Status, (Base_Size => 16, Hyphenate => Hyphenation_Off, others => <>));
   Assert (Item ("h1").Style.Hyphens = Manual_Hyphens and then Item ("h2").Style.Hyphens = Manual_Hyphens
           and then Item ("h3").Style.Hyphens = No_Hyphens and then Item ("h6").Style.Hyphens = Manual_Hyphens,
           "hyphenation off");
   --  inherit and unset for every property the cascade knows: inherit
   --  takes the parent's value, unset the parent's where it inherits and
   --  the initial one elsewhere; the longhands read as their shorthands.
   Read (Prefix & "<body><div id='ip' style=""font-size:20px;letter-spacing:2px;word-spacing:3px;color:green;"
   & "z-index:4;column-count:3;column-gap:7px;column-rule-style:dotted;column-rule-width:5px;"
   & "column-rule-color:red;outline-style:dashed;outline-width:6px;outline-color:blue;"
   & "border-top-color:red;border-right-color:red;border-bottom-color:red;border-left-color:red;"
   & "border-top-style:solid;border-right-style:solid;border-bottom-style:solid;"
   & "border-left-style:solid;border-top-width:2px;border-right-width:3px;border-bottom-width:4px;"
   & "border-left-width:5px;opacity:0.5;text-shadow:1px 1px 2px red;box-shadow:2px 2px 4px 1px blue;"
   & "position:relative;top:1px;right:2px;bottom:3px;left:4px;float:left;clear:both;min-width:10px;"
   & "max-width:90%;max-height:50px;box-sizing:border-box;list-style-type:square;quotes:'a' 'b';"
   & "counter-reset:x 2;counter-increment:x 3;counter-set:x 4;flow-into:story;"
   & "-webkit-region-break-before:always;-webkit-region-break-after:always;column-span:all;"
   & "column-fill:auto;column-width:9em;vertical-align:super;text-transform:uppercase;"
   & "font-variant-caps:small-caps"">"
         & "<p id='ic' style=""background:inherit;background-color:inherit;border-bottom-color:inherit;"
         & "border-bottom-style:inherit;border-bottom-width:inherit;border-left-color:inherit;"
         & "border-left-style:inherit;border-left-width:inherit;border-right-color:inherit;"
         & "border-right-style:inherit;border-right-width:inherit;border-top-color:inherit;"
         & "border-top-style:inherit;border-top-width:inherit;bottom:inherit;box-decoration-break:inherit;"
         & "box-shadow:inherit;box-sizing:inherit;break-after:inherit;break-before:inherit;"
         & "break-inside:inherit;clear:inherit;color:inherit;column-count:inherit;column-fill:inherit;"
         & "column-gap:inherit;column-rule-color:inherit;column-rule-style:inherit;"
         & "column-rule-width:inherit;column-span:inherit;column-width:inherit;content:inherit;"
         & "counter-increment:inherit;counter-reset:inherit;counter-set:inherit;direction:inherit;"
         & "display:inherit;float:inherit;flow-from:inherit;flow-into:inherit;font-family:inherit;"
         & "font-size:inherit;font-style:inherit;font-variant-caps:inherit;font-weight:inherit;"
         & "height:inherit;hyphens:inherit;left:inherit;letter-spacing:inherit;line-height:inherit;"
         & "list-style-type:inherit;margin-bottom:inherit;margin-left:inherit;margin-right:inherit;"
         & "margin-top:inherit;max-height:inherit;max-width:inherit;min-width:inherit;opacity:inherit;"
         & "orphans:inherit;outline:inherit;outline-color:inherit;outline-style:inherit;"
         & "outline-width:inherit;padding-bottom:inherit;padding-left:inherit;padding-right:inherit;"
         & "padding-top:inherit;position:inherit;quotes:inherit;right:inherit;text-align:inherit;"
         & "text-decoration:inherit;text-indent:inherit;text-shadow:inherit;text-transform:inherit;"
         & "top:inherit;vertical-align:inherit;-webkit-region-break-after:inherit;"
         & "-webkit-region-break-before:inherit;white-space:inherit;widows:inherit;width:inherit;"
         & "word-spacing:inherit;z-index:inherit;box-shadow:inherit"">x</p>"
         & "<p id='iu' style=""background:unset;background-color:unset;border-bottom-color:unset;"
         & "border-bottom-style:unset;border-bottom-width:unset;border-left-color:unset;"
         & "border-left-style:unset;border-left-width:unset;border-right-color:unset;"
         & "border-right-style:unset;border-right-width:unset;border-top-color:unset;"
         & "border-top-style:unset;border-top-width:unset;bottom:unset;box-decoration-break:unset;"
         & "box-shadow:unset;box-sizing:unset;break-after:unset;break-before:unset;break-inside:unset;"
         & "clear:unset;color:unset;column-count:unset;column-fill:unset;column-gap:unset;"
         & "column-rule-color:unset;column-rule-style:unset;column-rule-width:unset;column-span:unset;"
         & "column-width:unset;content:unset;counter-increment:unset;counter-reset:unset;counter-set:unset;"
         & "direction:unset;display:unset;float:unset;flow-from:unset;flow-into:unset;font-family:unset;"
         & "font-size:unset;font-style:unset;font-variant-caps:unset;font-weight:unset;height:unset;"
         & "hyphens:unset;left:unset;letter-spacing:unset;line-height:unset;list-style-type:unset;"
         & "margin-bottom:unset;margin-left:unset;margin-right:unset;margin-top:unset;max-height:unset;"
         & "max-width:unset;min-width:unset;opacity:unset;orphans:unset;outline:unset;outline-color:unset;"
         & "outline-style:unset;outline-width:unset;padding-bottom:unset;padding-left:unset;"
         & "padding-right:unset;padding-top:unset;position:unset;quotes:unset;right:unset;text-align:unset;"
         & "text-decoration:unset;text-indent:unset;text-shadow:unset;text-transform:unset;top:unset;"
         & "vertical-align:unset;-webkit-region-break-after:unset;-webkit-region-break-before:unset;"
         & "white-space:unset;widows:unset;width:unset;word-spacing:unset;z-index:unset;"
         & "box-shadow:unset"">y</p></div></body></html>");
   declare
      Up : constant Books.Styles.Computed := Item ("ip").Style;
      Child : constant Books.Styles.Computed := Item ("ic").Style;
      Unset : constant Books.Styles.Computed := Item ("iu").Style;
   begin
      Assert (Up.Size = 20.0 and then Up.Z_Index = 4 and then Up.Columns = 3 and then Up.Outline_Width = 6.0,
              "the parent's own");
      Assert (Child.Size = 20.0 and then Child.Letter_Spacing = Up.Letter_Spacing
              and then Child.Word_Spacing = Up.Word_Spacing and then Child.Z_Index = 4 and then Child.Columns = 3
              and then Child.Column_Gap = Up.Column_Gap and then Child.Outline_Width = 6.0
              and then Child.Line_Width = Up.Line_Width and then Child.Opacity = Up.Opacity
              and then Child.Box_Blur = Up.Box_Blur and then Child.Shadow_Blur = Up.Shadow_Blur
              and then Child.Floating = Up.Floating and then Child.Position = Up.Position
              and then Child.Offset = Up.Offset, "inherited, each property");
      Assert (Unset.Size = 20.0 and then Unset.Letter_Spacing = Up.Letter_Spacing and then Unset.Z_Index = 0
              and then Unset.Columns = 0 and then Unset.Outline_Width /= 6.0, "unset: inherited or initial");
   end;
   --  Media features: resolution in dppx, dpi and x (the reader's scale is
   --  1), monochrome, grid and colour, ranges with width on either side,
   --  height and aspect ratio never; and keywords that turn a property off.
   Read (Prefix & "<head><style>"
         & "@media (resolution: 1dppx) {#m1 {z-index:1}} @media (min-resolution: 96dpi) {#m2 {z-index:1}}"
         & "@media (max-resolution: 2x) {#m3 {z-index:1}} @media (min-resolution: 3x) {#m4 {z-index:1}}"
         & "@media (monochrome: 0) and (grid: 0) {#m5 {z-index:1}} @media (color: 8) {#m6 {z-index:1}}"
         & "@media (max-monochrome: 4) {#m7 {z-index:1}} @media (100px &lt; width) {#m8 {z-index:1}}"
         & "@media (10px &lt; width &lt; 9000px) {#m9 {z-index:1}} @media (height &gt; 10px) {#m10 {z-index:1}}"
         & "@media (aspect-ratio: 1/1) {#m11 {z-index:1}} @media (orientation: landscape) {#m12 {z-index:1}}"
         & "@media (width &lt;= 1px) {#m13 {z-index:1}}"
         & "@media (width &lt; 9000px) {#d1 {z-index:1}} @media (10px&lt;width&lt;9000px) {#d2 {z-index:1}}"
         & "@media (10px &lt; width &lt;= 9000px) {#d3 {z-index:1}}"
         & "@media (10px &lt;= width &lt; 900px) {#d4 {z-index:1}}"
         & "#n1 {float:left;float:none;position:relative;position:static;z-index:3;z-index:auto;clear:left;"
         & "clear:right;clear:none;columns:3;column-count:auto;column-rule-style:solid;column-rule-style:none;"
         & "min-width:5px;min-width:auto;max-width:5px;max-width:none;list-style-type:lower-latin;"
         & "font-variant-caps:all-small-caps;font-variant-caps:normal;quotes:auto;"
         & "-webkit-region-break-after:always;outline-style:solid;outline-width:2px;outline-color:red}"
         & "</style></head><body>"
         & "<p id='m1'>a</p><p id='m2'>a</p><p id='m3'>a</p><p id='m4'>a</p><p id='m5'>a</p><p id='m6'>a</p>"
         & "<p id='m7'>a</p><p id='m8'>a</p><p id='m9'>a</p><p id='m10'>a</p><p id='m11'>a</p>"
         & "<p id='m12'>a</p><p id='m13'>a</p><p id='n1'>b</p><p id='d1'>b</p><p id='d2'>b</p><p id='d3'>b</p>"
         & "<p id='d4'>b</p></body></html>");
   Assert (Item ("d1").Style.Z_Index = 1 and then Item ("d2").Style.Z_Index = 1
           and then Item ("d3").Style.Z_Index = 1 and then Item ("d4").Style.Z_Index = 1,
           "a query's length past a box's longest");
   Assert (Item ("m1").Style.Z_Index = 1 and then Item ("m2").Style.Z_Index = 1
           and then Item ("m3").Style.Z_Index = 1 and then Item ("m4").Style.Z_Index = 0
           and then Item ("m5").Style.Z_Index = 1 and then Item ("m6").Style.Z_Index = 1
           and then Item ("m7").Style.Z_Index = 1 and then Item ("m8").Style.Z_Index = 1
           and then Item ("m9").Style.Z_Index = 1 and then Item ("m10").Style.Z_Index = 0
           and then Item ("m11").Style.Z_Index = 0 and then Item ("m13").Style.Z_Index = 0, "media features");
   declare
      N : constant Books.Styles.Computed := Item ("n1").Style;
   begin
      Assert (N.Floating = No_Float and then N.Position = Static_Position and then not N.Stacked
              and then N.Clearing = No_Clear and then N.Columns = 0 and then not N.Rule_On
              and then N.Min_Width = 0.0 and then N.Max_Width = 0.0 and then N.Marker = Lower_Alpha
              and then N.Caps = Normal_Caps and then N.Region_After and then N.Outlined
              and then N.Outline_Width = 2.0, "keywords that turn properties off");
   end;
   Ada.Directories.Delete_File (File);
end Test_Documents;
