with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.CFI;
with Books.Documents;
with Books.Errors; use Books.Errors;
with Books.Layout;
with Books.Locations;
with Books.Navigation;
with Books.Reader;
with Books.Types;
with Fixtures;
with Guikit.Utf8;
with Textrender;

--  EPUB CFI: paths written for positions, read back, by ID assertion,
--  over generated content and drop caps, ranges, and links and contents
--  entries into the package by a CFI.
procedure Test_CFI (Font : in out Textrender.Renderer) is
   use type Books.Types.Occurrence_ID;
   File : constant String := "obj/cfi.epub";
   S : Books.Reader.Session;
   function UTF (C : Natural) return String renames Guikit.Utf8.Encode;
   --  The Visible offset of the Nth byte of Part's first occurrence.
   function At_Text (Part : String; Byte : Natural := 0) return Natural is
     (Index (S.Doc.Visible, Part) - 1 + Byte);
   function Local (Offset : Natural; Side : Books.Types.Affinity := Books.Types.After) return String is
     (Books.CFI.Local (S.Doc, Offset, Side));
   --  The node of the first element named Name.
   function Node_Of (Name : String) return Books.Documents.Node is
   begin
      for K in 1 .. S.Doc.Tree.Last_Index loop
         if not S.Doc.Tree (K).Is_Text and then To_String (S.Doc.Tree (K).Name) = Name then
            return S.Doc.Info (K);
         end if;
      end loop;
      raise Program_Error;
   end Node_Of;
   procedure Round_Trip (Offset : Natural; Expected : String) is
      Path : constant String := Local (Offset);
      Full : constant String := Books.CFI.Point (S.Pub, 1, Path);
   begin
      Assert (Path = Expected, "path for" & Offset'Image & ": " & Path & " not " & Expected);
      Assert (Full = "epubcfi(/6/2[c]!" & Expected & ")", "full CFI " & Full);
      Assert (Books.CFI.Resolve (S.Doc, Full) = Offset,
              "read back " & Full & Books.CFI.Resolve (S.Doc, Full)'Image & Offset'Image);
      Assert (Books.CFI.Occurrence (S.Pub, Full) = 1, "its occurrence");
   end Round_Trip;
begin
   Fixtures.Write (File, Fixtures.Build
     (Navigation_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml' xmlns:epub='http://www.idpf.org/2007/ops'>"
        & "<head><title>Contents</title></head><body><nav epub:type='toc'><ol>"
        & "<li><a href='book.opf#epubcfi(/6/2[c]!/4/4/2/1:1)'>Two</a></li></ol></nav></body></html>",
      Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>t</title><style>h1::before {content:'Chapter '}"
        & " p.d::first-letter {float:left;font-size:40px}</style></head>"
        & "<body><h1 id='top'>Title</h1><p>one <b>two</b> thr" & UTF (16#E9#) & "e</p>"
        & "<p>" & UTF (16#1F600#) & "x  y</p><p class='d'>Lorem</p>"
        & "<p id='a[b]'>odd <a href='book.opf#epubcfi(/6/2[c]!/4/6/1:2)'>link</a></p></body></html>"));
   Books.Reader.Open (S, File, Font, 600, 60);
   Assert (S.Status = OK and then S.Notice = OK, "open");
   --  html's children: head 2, body 4; body's: h1 2, the paragraphs 4 to 10.
   Round_Trip (At_Text ("Title"), "/4/2[top]/1:0");
   Round_Trip (At_Text ("Title", 2), "/4/2[top]/1:2");
   Round_Trip (At_Text ("one"), "/4/4/1:0");
   Round_Trip (At_Text ("two", 1), "/4/4/2/1:1");
   --  The text after <b>, the third step; é one UTF-16 unit.
   Round_Trip (At_Text ("thr", 5), "/4/4/3:5");
   --  The face two UTF-16 units; the second space, collapsed, still counted.
   Round_Trip (At_Text ("x"), "/4/6/1:2");
   Round_Trip (At_Text ("y"), "/4/6/1:5");
   --  The drop cap's letter is its text's first.
   Round_Trip (At_Text ("orem"), "/4/8/1:1");
   Round_Trip (At_Text ("odd"), "/4/10[a^[b^]]/1:0");
   --  Generated text is not in the DOM: inside it, a CFI is of what follows.
   Assert (Local (At_Text ("Chapter", 2)) = "/4/2[top]/1:0",
           "inside generated text: " & Local (At_Text ("Chapter", 2)));
   Assert (Local (At_Text ("two", 3), Books.Types.Before) = "/4/4/2/1:3[;s=b]", "side bias");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4/2/1:3[;s=b])") = At_Text ("two", 3), "read with its side");
   --  The ID wins where the steps no longer fit.
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/6/2[c]!/4/98[top]/1:2)") = At_Text ("Title", 2), "by ID assertion");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/10[a^[b^]]/1:1)") = At_Text ("odd", 1), "an escaped ID");
   --  A text chunk that is not there, an element, and steps that do not fit.
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4/2)") = Node_Of ("b").First, "an element");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/3)") = Node_Of ("h1").Limit, "an empty chunk");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4/2/3)") = -1, "text after an element that is not there");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4/1:999)") = -1, "past its text");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/40/1:0)") = -1, "no such element");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/x)") = -1 and then Books.CFI.Resolve (S.Doc, "epubcfi()") = -1
           and then Books.CFI.Resolve (S.Doc, "#top") = -1, "malformed");
   --  Text location assertions: kept where they hold, else the one place in
   --  the text, or in the chapter where the steps name nothing.
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4/2/1:2[tw,o])") = At_Text ("two", 2), "a text assertion that holds");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4/3:4[,thr])") = At_Text ("thr"), "repaired in its text");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4/3:99[,thr])") = At_Text ("thr"), "past its text, repaired");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/40/1:0[,odd])") = At_Text ("odd"), "steps that fit nothing");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/40/1:0[,nowhere])") = -1, "an assertion found nowhere");
   --  Side bias where a text ends: the drop cap's letter and the rest of its word.
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/8/1:1)") = At_Text ("orem"), "after, by default");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/8/1:1[;s=b])") = At_Text ("orem") - 1, "s=b: with what is before");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/8/1:1[L,orem;s=b])") = At_Text ("orem") - 1,
           "with a text assertion");
   --  Temporal and spatial offsets name a time or a point in media: the element.
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/2[top]~23.5)") = Node_Of ("h1").First, "a temporal offset");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4@50:50)") = Node_Of ("p").First, "a spatial offset");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4~1@50:50)") = Node_Of ("p").First, "both");
   Assert (Books.CFI.Resolve (S.Doc, "epubcfi(/4/4@x)") = -1
           and then Books.CFI.Resolve (S.Doc, "epubcfi(/4/4:2/1)") = -1,
           "malformed offsets");
   --  Ranges: their start, and written with what they share as the parent.
   declare
      Span : constant String := Books.CFI.Span (S.Pub, 1, Local (At_Text ("two")),
                                              Local (At_Text ("two", 3), Books.Types.Before));
      Wide : constant String := Books.CFI.Span (S.Pub, 1, Local (At_Text ("one")), Local (At_Text ("x")));
   begin
      Assert (Span = "epubcfi(/6/2[c]!/4/4/2/1,:0,:3[;s=b])", "range " & Span);
      Assert (Wide = "epubcfi(/6/2[c]!/4,/4/1:0,/6/1:2)", "wider range " & Wide);
      Assert (Books.CFI.Resolve (S.Doc, Span) = At_Text ("two")
              and then Books.CFI.Resolve (S.Doc, Wide) = At_Text ("one"),
              "a range names its start");
      Assert (Books.CFI.Occurrence (S.Pub, Span) = 1, "a range's occurrence");
   end;
   --  Package steps: the itemref by its place or its idref.
   Assert (Books.CFI.Occurrence (S.Pub, "epubcfi(/6/2!/4)") = 1, "by place");
   Assert (Books.CFI.Occurrence (S.Pub, "epubcfi(/6/8[c]!/4)") = 1, "by idref");
   Assert (Books.CFI.Occurrence (S.Pub, "epubcfi(/6/8!/4)") = 0
           and then Books.CFI.Occurrence (S.Pub, "epubcfi(/4/2!/4)") = 0
           and then Books.CFI.Occurrence (S.Pub, "epubcfi(/4/2)") = 0, "no such itemref");
   --  A link into the package by a CFI, and a contents entry.
   declare
      Link : constant Books.Documents.Node := Node_Of ("a");
      Entry_Link : Books.Navigation.Link;
   begin
      Assert (Link.Reference.Valid and then Link.Reference.Path = "book.opf", "the link's target");
      Assert (Books.Layout.Page_At (S.Flow, At_Text ("x")) > 1
              and then Books.Layout.Page_At (S.Flow, At_Text ("link")) > Books.Layout.Page_At (S.Flow, At_Text ("x")),
              "pages apart");
      --  Clicked, on its page.
      Books.Reader.Go_To_Page (S, Font, Books.Layout.Page_At (S.Flow, At_Text ("link")));
      for R of S.Flow.Rows loop
         if R.First <= At_Text ("link") and then At_Text ("link") < R.Limit then
            for G in R.Start_Glyph .. R.End_Glyph loop
               if S.Flow.Items (G).First = At_Text ("link") then
                  Books.Reader.Activate (S, Font, R.X + S.Flow.Items (G).X + 1.0, R.Y + 1.0, R.Page);
               end if;
            end loop;
         end if;
      end loop;
      Assert (S.Notice = OK and then S.Page = Books.Layout.Page_At (S.Flow, At_Text ("x")),
              "a link by a CFI is followed to its page" & S.Page'Image);
      --  The contents entry.
      Entry_Link := S.Guide.Lists (Books.Navigation.Contents) (1);
      Assert (S.Guide.Lists (Books.Navigation.Contents).Last_Index = 1 and then Entry_Link.Accessible
              and then Entry_Link.Occurrence = 1, "a contents entry by a CFI");
      Books.Reader.Go_To_Page (S, Font, 1);
      Books.Reader.Follow (S, Font, Entry_Link);
      Assert (S.Notice = OK and then S.Page = Books.Layout.Page_At (S.Flow, At_Text ("two", 1)),
              "and followed" & S.Page'Image);
   end;
   --  Going to a CFI.
   Books.Reader.Go_To_Page (S, Font, 1);
   Books.Reader.Go_To_CFI (S, Font, Books.CFI.Point (S.Pub, 1, "/4/6/1:2"));
   Assert (S.Notice = OK and then S.Page = Books.Layout.Page_At (S.Flow, At_Text ("x")), "go to a CFI" & S.Page'Image);
   Books.Reader.Go_To_CFI (S, Font, "epubcfi(/6/2[c]!/4/40)");
   Assert (S.Notice = Invalid_URI and then S.Page = Books.Layout.Page_At (S.Flow, At_Text ("x")), "nowhere");
   Books.Reader.Go_To_CFI (S, Font, Books.CFI.Point (S.Pub, 1, "/4/6/1:2"));
   Assert (S.Notice = OK, "again");
   Books.Reader.Go_To_CFI (S, Font, "epubcfi(/6/9!/4)");
   Assert (S.Notice = Invalid_URI, "no such chapter");
   --  A location whose context fits twice: its CFI tells which.
   declare
      Same : constant String := "the same long sentence, written twice in this chapter, word for word, here.";
      A : Books.Locations.Anchor;
      Second : Natural;
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
        "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>t</title></head><body><p>" & Same & "</p><p>"
        & Same & "</p></body></html>"));
      Books.Reader.Open (S, File, Font, 600, 60);
      Second := Index (S.Doc.Visible, Same, Index (S.Doc.Visible, Same) + 1) - 1 + 40;
      A := Books.Locations.Capture (S.Doc, Second);
      Assert (Books.Locations.Resolve (S.Doc, A) = Second, "where it was");
      A.Text_Offset := A.Text_Offset + 1;
      Assert (Books.Locations.Resolve (S.Doc, A) = Second, "moved, by its CFI");
      A.Local_CFI := To_Unbounded_String ("/4/2/1:0");
      Assert (Books.Locations.Resolve (S.Doc, A) = -1, "not where its CFI's context does not fit");
      A.Local_CFI := Null_Unbounded_String;
      Assert (Books.Locations.Resolve (S.Doc, A) = -1, "without a CFI, ambiguous");
   end;
   --  CSS Regions: a flow's elements, moved into their region, and those
   --  after them keep the steps they have in the book.
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>t</title></head><body><p>before</p>"
     & "<div style='flow-from:a'><p>own</p></div><div style='flow-into:a'><p>one</p></div>"
     & "<div style='flow-into:a'>two</div><p>after</p></body></html>"));
   Books.Reader.Open (S, File, Font, 600, 60);
   Assert (S.Status = OK and then At_Text ("one") < At_Text ("after"), "a flow in its region");
   Round_Trip (At_Text ("one", 1), "/4/6/2/1:1");
   Round_Trip (At_Text ("two"), "/4/8/1:0");
   Round_Trip (At_Text ("after"), "/4/10/1:0");
   Assert (Books.CFI.Resolve (S.Doc, Books.CFI.Point (S.Pub, 1, "/4/4/2/1:0")) = -1,
           "the region's own content, not shown, is nowhere"
           & Books.CFI.Resolve (S.Doc, Books.CFI.Point (S.Pub, 1, "/4/4/2/1:0"))'Image);
   --  Later itemrefs' steps and idrefs, the first's repeated.
   declare
      Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, "<spine>");
   begin
      Fixtures.Write (File, Fixtures.Build (Package_XML => Ada.Strings.Fixed.Replace_Slice
        (Fixtures.OPF, Start, Start + 6, "<spine><itemref idref='c'/><itemref id='again' idref='c'/>")));
      Books.Reader.Open (S, File, Font, 600, 60);
      Assert (S.Pub.Spine_Step = 6 and then S.Pub.Spine.Last_Index = 3 and then S.Pub.Spine (2).Step = 4
              and then S.Pub.Spine (3).Step = 6 and then S.Pub.Spine (2).Idref = "c", "itemref steps");
      Assert (Books.CFI.Occurrence (S.Pub, "epubcfi(/6/4[c]!/4)") = 2
              and then Books.CFI.Occurrence (S.Pub, "epubcfi(/6/6[c]!/4)") = 3
              and then Books.CFI.Occurrence (S.Pub, "epubcfi(/6/2[c]!/4)") = 1, "by place, the idref repeated");
      Assert (Books.CFI.Point (S.Pub, 2, "/4/2") = "epubcfi(/6/4[c]!/4/2)", "the second one's CFI");
   end;
   --  A chapter with no text: its body, the only place there is.
   Fixtures.Write (File, Fixtures.Build (Chapter_XML =>
     "<html xmlns='http://www.w3.org/1999/xhtml'><head><title>t</title></head><body><div/></body></html>"));
   Books.Reader.Open (S, File, Font, 600, 60);
   Assert (S.Status = OK and then Local (0) = "/4", "no text: the body " & Local (0));
   Ada.Directories.Delete_File (File);
end Test_CFI;
