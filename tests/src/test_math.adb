with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with AUnit.Assertions; use AUnit.Assertions;
with Books.Documents;
with Books.Errors; use Books.Errors;
with Books.Layout;
with Books.Math;
with Books.Reader; use Books.Reader;
with Books.Rendering; use Books.Rendering;
with Books.Styles;
with Guikit.Draw;
with Guikit.Vulkan;
with Textrender;
with Fixtures;
with Imagelib;
with Imagelib.Encoding;
with Ada.Strings.Fixed;

procedure Test_Math is
   use type Books.Styles.Display_Mode;
   use type Books.Styles.Alignment;
   use type Guikit.Draw.Accessibility_Role;
   File : constant String := "obj/math.epub";
   Font : Textrender.Renderer;
   S : aliased Session;
   V : View;
   Frame : Guikit.Vulkan.Submission_Batch;
   LF : constant Character := ASCII.LF;
   Root : constant String := Character'Val (16#E2#) & Character'Val (16#88#) & Character'Val (16#9A#);
   M : constant String := " xmlns='http://www.w3.org/1998/Math/MathML'";
   Prefix : constant String := "<html xmlns='http://www.w3.org/1999/xhtml'><body>";

   procedure Read (Body_XML : String; Width : Positive := 400) is
   begin
      Fixtures.Write (File, Fixtures.Build (Chapter_XML => Prefix & Body_XML & "</body></html>"));
      Open (S, File, Font, Width, 600);
      Assert (S.Status = OK, "open " & S.Status'Image);
   end Read;

   function Element (ID : String) return Positive is (Books.Documents.Anchor (S.Doc, ID));
   function Index_Of_Text (Pattern : String) return Natural is (Index (S.Doc.Visible, Pattern));

   --  The first glyph of the codepoint of node Node's text, or of any node for Node 0.
   function Find (C : Natural; Node : Natural := 0) return Books.Layout.Glyph is
   begin
      for G of S.Flow.Items loop
         if G.Codepoint = C and then (Node = 0 or else S.Doc.Info (G.Node).Formula = Node) then
            return G;
         end if;
      end loop;
      raise Program_Error with "no glyph" & C'Image;
   end Find;

   function Row_Of (G : Books.Layout.Glyph) return Books.Layout.Line is
   begin
      for R of S.Flow.Rows loop
         if G.First >= R.First and then G.First < R.Limit then
            return R;
         end if;
      end loop;
      raise Program_Error with "no row";
   end Row_Of;
begin
   Assert (Initialize (Font), "font");
   Read ("<p>Let <math" & M & " id='i' alttext='x squared'><msup><mi>x</mi><mn>2</mn></msup></math> be.</p>"
         & "<math" & M & " display='block' id='b'>" & LF & "  <mfrac> <mrow> <mi>a</mi> <mo>+</mo> <mi>b</mi>"
         & " </mrow>" & LF & "<mn>2</mn></mfrac><mo>=</mo><msqrt><mi>y</mi></msqrt>"
         & "<annotation encoding='TeX'>\frac{a+b}{2}</annotation>"
         & "<annotation-xml encoding='application/mathml-presentation+xml'><mi>Q</mi></annotation-xml></math>"
         & "<p>after <math" & M & " id='fn'><mi>sin</mi><mi>&#x3B8;</mi></math></p>");
   --  Only the tokens' text is the chapter's: what search and copy see.
   Assert (S.Doc.Visible = "Let x2 be." & LF & "a+b2=y" & LF & "after sin" & Character'Val (16#CE#)
           & Character'Val (16#B8#), "text " & To_String (S.Doc.Visible));
   --  An identifier of more than one letter is upright, one of one letter italic.
   Assert (not S.Doc.Info (Find (Character'Pos ('s'), Element ("fn")).Node).Style.Italic
           and then S.Doc.Info (Find (16#3B8#, Element ("fn")).Node).Style.Italic, "sin upright");
   declare
      Inline : constant Positive := Element ("i");
      Block : constant Positive := Element ("b");
   begin
      Assert (S.Doc.Info (Inline).Formula = Inline and then S.Doc.Info (Block).Formula = Block, "roots");
      Assert (S.Doc.Info (Inline).Style.Display = Books.Styles.Inline_Box
              and then S.Doc.Info (Block).Style.Display = Books.Styles.Block_Box
              and then S.Doc.Info (Block).Style.Align = Books.Styles.Center, "display");
      Assert (Books.Math.Spoken (S.Doc, Inline) = "x squared", "alttext");
      Assert (Books.Math.Spoken (S.Doc, Block) = "(a+b)/2=" & Root & "(y)",
              "linear " & Books.Math.Spoken (S.Doc, Block));
      declare
         X : constant Books.Layout.Glyph := Find (Character'Pos ('x'), Inline);
         Two : constant Books.Layout.Glyph := Find (Character'Pos ('2'), Inline);
         Let : constant Books.Layout.Glyph := Find (Character'Pos ('L'));
         A : constant Books.Layout.Glyph := Find (Character'Pos ('a'), Block);
         Under : constant Books.Layout.Glyph := Find (Character'Pos ('2'), Block);
         Bar : constant Books.Layout.Glyph := Find (Books.Math.Bar, Block);
         Sign : constant Books.Layout.Glyph := Find (16#221A#, Block);
         Y : constant Books.Layout.Glyph := Find (Character'Pos ('y'), Block);
         Plus : constant Books.Layout.Glyph := Find (16#2B#, Block);
      begin
         --  A superscript is smaller and raised, after its base, which is italic.
         Assert (S.Doc.Info (X.Node).Style.Italic and then not S.Doc.Info (Two.Node).Style.Italic, "italic mi");
         Assert (Two.Scale < 1.0 and then Two.Rise > 0.0 and then Two.X > X.X, "superscript");
         Assert (Row_Of (X).First = Row_Of (Let).First, "inline in its line");
         --  The spaces around it are the text's, drawn; what follows comes after it.
         declare
            T : constant Books.Layout.Glyph := Find (Character'Pos ('t'));
            Be : constant Books.Layout.Glyph := Find (Character'Pos ('b'));
         begin
            Assert (X.X > T.X + T.Advance + 2.0, "space before" & X.X'Image & T.X'Image);
            Assert (Be.X > Two.X + Two.Advance + 2.0, "space after" & Be.X'Image & Two.X'Image);
         end;
         --  A fraction: numerator above its bar, denominator below, centred.
         Assert (A.Rise > Bar.Rise and then Under.Rise < 0.0 and then Bar.Advance > 0.0, "fraction");
         Assert (Bar.First = Bar.Limit, "a rule covers no text");
         Assert (A.First < A.Limit and then Plus.Rise = A.Rise, "tokens cover their text");
         Assert (A.X > Bar.X and then Under.X > Bar.X and then Under.X + Under.Advance < Bar.X + Bar.Advance,
                 "centred numerator and denominator");
         --  A root: the sign before its radicand, a rule over it.
         Assert (Sign.X < Y.X and then Sign.First = Sign.Limit, "radical sign");
         declare
            Over : Boolean := False;
         begin
            for G of S.Flow.Items loop
               if G.Codepoint = Books.Math.Bar and then G.X < Y.X and then G.X + G.Advance > Y.X
                 and then G.Rise > Y.Rise
               then
                  Over := True;
               end if;
            end loop;
            Assert (Over, "a line over the radicand");
         end;
         --  A display formula is centred in a row of its own, taller than text.
         declare
            Formula_Row : constant Books.Layout.Line := Row_Of (A);
            Text_Row : constant Books.Layout.Line := Row_Of (Let);
         begin
            Assert (Formula_Row.First /= Text_Row.First and then Formula_Row.Height > Text_Row.Height,
                    "display row" & Formula_Row.Height'Image & Text_Row.Height'Image);
            Assert (Formula_Row.X > 50.0 and then Formula_Row.X + Formula_Row.Width < 350.0, "centred");
         end;
      end;
   end;
   --  Drawn, with each formula named for a screen reader.
   Draw (S'Access, V, Font, Frame);
   Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Image and then N.Name = "x squared"),
           "formula named by alttext");
   Assert ((for some N of V.Access_Tree => N.Role = Guikit.Draw.Role_Image
              and then N.Name = "(a+b)/2=" & Root & "(y)"), "formula named by its linear form");
   --  A line does not break in a formula: the whole stays on one line.
   Read ("<p>word word word <math" & M & " id='w'><mi>a</mi><mo>+</mo><mi>b</mi><mo>+</mo><mi>c</mi>"
         & "<mo>+</mo><mi>d</mi></math> end</p>", Width => 120);
   declare
      First_Row : constant Books.Layout.Line := Row_Of (Find (Character'Pos ('a'), Element ("w")));
   begin
      Assert (Row_Of (Find (Character'Pos ('d'), Element ("w"))).First = First_Row.First, "one piece");
   end;
   --  Copying a formula copies the text of its tokens.
   Read ("<p>Say <math" & M & "><mi>a</mi><mo>+</mo><mi>b</mi></math>.</p>");
   S.Selection_Start := 4;
   S.Selection_End := 7;
   Assert (Selected_Text (S) = "a+b", "copied " & Selected_Text (S));
   --  The other elements, each set as MathML sets it.
   Read ("<math" & M & " display='block' id='t'><mrow><mo>(</mo><mtable><mtr><mtd><mn>1</mn></mtd><mtd><mn>5</mn>"
         & "</mtd></mtr><mtr><mtd><mn>7</mn></mtd><mtd><mn>9</mn></mtd></mtr></mtable><mo>)</mo></mrow></math>"
         & "<p><math" & M & " id='r'><mroot><mi>x</mi><mn>3</mn></mroot></math>"
         & "<math" & M & " id='v'><mover><mi>v</mi><mo>&#x2192;</mo></mover></math>"
         & "<math" & M & " id='o'><mover><mi>w</mi><mo>&#xAF;</mo></mover></math>"
         & "<math" & M & " id='f'><mfenced><mi>p</mi><mi>q</mi></mfenced></math>"
         & "<math" & M & " id='s'><munderover><mo>&#x2211;</mo><mi>j</mi><mi>m</mi></munderover></math>"
         & "<math" & M & " id='z'><mfrac linethickness='0'><mi>g</mi><mi>h</mi></mfrac></math>"
         & "<math" & M & " id='sp'><mi>c</mi><mspace width='2em'/><mi>d</mi></math>"
         & "<math" & M & " id='ph'><mi>e</mi><mphantom><mi>u</mi></mphantom><mi>e</mi></math>"
         & "<math" & M & " id='q'><ms>str</ms></math>"
         & "<math" & M & " id='sem'><semantics><mi>k</mi><annotation>K</annotation></semantics></math>"
         & "<math" & M & " id='e'></math></p>"
         & "<math" & M & " display='block' id='d'><munderover><mo>&#x2211;</mo><mi>i</mi><mi>N</mi></munderover>"
         & "</math>");
   declare
      One : constant Books.Layout.Glyph := Find (Character'Pos ('1'), Element ("t"));
      Five : constant Books.Layout.Glyph := Find (Character'Pos ('5'), Element ("t"));
      Seven : constant Books.Layout.Glyph := Find (Character'Pos ('7'), Element ("t"));
      Open_Paren : constant Books.Layout.Glyph := Find (Character'Pos ('('), Element ("t"));
      Index : constant Books.Layout.Glyph := Find (Character'Pos ('3'), Element ("r"));
      Radicand : constant Books.Layout.Glyph := Find (Character'Pos ('x'), Element ("r"));
      V_Letter : constant Books.Layout.Glyph := Find (Character'Pos ('v'), Element ("v"));
      Arrow : constant Books.Layout.Glyph := Find (16#2192#, Element ("v"));
      W : constant Books.Layout.Glyph := Find (Character'Pos ('w'), Element ("o"));
      P_Letter : constant Books.Layout.Glyph := Find (Character'Pos ('p'), Element ("f"));
      Sum : constant Books.Layout.Glyph := Find (16#2211#, Element ("s"));
      J : constant Books.Layout.Glyph := Find (Character'Pos ('j'), Element ("s"));
      G : constant Books.Layout.Glyph := Find (Character'Pos ('g'), Element ("z"));
      C : constant Books.Layout.Glyph := Find (Character'Pos ('c'), Element ("sp"));
      D : constant Books.Layout.Glyph := Find (Character'Pos ('d'), Element ("sp"));
      Display_Sum : constant Books.Layout.Glyph := Find (16#2211#, Element ("d"));
      I_Letter : constant Books.Layout.Glyph := Find (Character'Pos ('i'), Element ("d"));
      N_Letter : constant Books.Layout.Glyph := Find (Character'Pos ('N'), Element ("d"));
      function Count (Root : Positive; Code : Natural) return Natural is
         Result : Natural := 0;
      begin
         for Item of S.Flow.Items loop
            if Item.Codepoint = Code and then S.Doc.Info (Item.Node).Formula = Root then
               Result := Result + 1;
            end if;
         end loop;
         return Result;
      end Count;
   begin
      --  A table: rows one above the other, columns side by side, the
      --  parenthesis grown to hold it.
      Assert (One.Rise > Seven.Rise and then Five.X > One.X and then One.Rise = Five.Rise, "table");
      --  Grown with the font's larger forms, not scaled.
      Assert (Open_Paren.Scale = 1.0 and then Open_Paren.Glyph_Index /= 0
              and then Open_Paren.Glyph_Index /= Find (Character'Pos ('('), Element ("f")).Glyph_Index,
              "stretched fence" & Open_Paren.Glyph_Index'Image);
      Assert (Index.Scale < 0.71 and then Index.X < Radicand.X and then Index.Rise > 0.0, "root index");
      Assert (Arrow.Rise > 0.0 and then Arrow.Scale = 1.0 and then V_Letter.Rise = 0.0, "accent over");
      Assert (Count (Element ("o"), Books.Math.Bar) = 1 and then Count (Element ("o"), 16#AF#) = 0
              and then W.Rise = 0.0, "an overline is a rule");
      Assert (Count (Element ("f"), Character'Pos ('(')) = 1 and then Count (Element ("f"), Character'Pos (','))
              = 1 and then Count (Element ("f"), Character'Pos (')')) = 1 and then P_Letter.First < P_Letter.Limit,
              "fenced");
      Assert (Find (Character'Pos ('('), Element ("f")).First = Find (Character'Pos ('('), Element ("f")).Limit,
              "drawn fences cover no text");
      --  In a line a large operator's limits are scripts; displayed, below and above it.
      Assert (J.X > Sum.X and then J.Scale < 1.0, "inline limits");
      Assert (I_Letter.Rise < 0.0 and then N_Letter.Rise > Display_Sum.Rise
              and then I_Letter.X < Display_Sum.X + Display_Sum.Advance
              and then Display_Sum.Glyph_Index /= Sum.Glyph_Index, "display limits");
      Assert (Count (Element ("z"), Books.Math.Bar) = 0 and then G.Rise > 0.0, "no rule at thickness 0");
      Assert (D.X - (C.X + C.Advance) > 30.0, "mspace" & Float'Image (D.X - C.X));
      declare
         First_E, Second_E : Float := -1.0;
         E_Width : Float := 0.0;
      begin
         for Item of S.Flow.Items loop
            if Item.Codepoint = Character'Pos ('e') and then S.Doc.Info (Item.Node).Formula = Element ("ph") then
               if First_E < 0.0 then
                  First_E := Item.X;
                  E_Width := Item.Advance;
               else
                  Second_E := Item.X;
               end if;
            end if;
         end loop;
         --  A phantom draws nothing, and keeps its room.
         Assert (Count (Element ("ph"), Character'Pos ('u')) = 0 and then Second_E - First_E > E_Width + 5.0,
                 "phantom" & First_E'Image & Second_E'Image);
      end;
      Assert (Count (Element ("q"), Character'Pos ('"')) = 2, "ms quotes");
      Assert (Count (Element ("sem"), Character'Pos ('K')) = 0 and then Count (Element ("sem"), Character'Pos ('k'))
              = 1, "annotation hidden");
      Assert (Index_Of_Text ("K") = 0, "annotation not in the text");
      --  What a screen reader hears of each.
      Assert (Books.Math.Spoken (S.Doc, Element ("t")) = "([1, 5; 7, 9])", Books.Math.Spoken (S.Doc, Element ("t")));
      Assert (Books.Math.Spoken (S.Doc, Element ("r")) = "root 3 of (x)", Books.Math.Spoken (S.Doc, Element ("r")));
      Assert (Books.Math.Spoken (S.Doc, Element ("f")) = "(p,q)", Books.Math.Spoken (S.Doc, Element ("f")));
      Assert (Books.Math.Spoken (S.Doc, Element ("ph")) = "ee" and then Books.Math.Spoken (S.Doc, Element ("sem")) = "k"
              and then Books.Math.Spoken (S.Doc, Element ("q")) = "str", "phantom, semantics, ms");
      Assert (Books.Math.Spoken (S.Doc, Element ("d")) = Character'Val (16#E2#) & Character'Val (16#88#)
              & Character'Val (16#91#) & "_i^N", Books.Math.Spoken (S.Doc, Element ("d")));
   end;
   --  Scripts, limits and labelled rows, spoken.
   Read ("<p><math" & M & " id='sb'><msub><mi>a</mi><mi>n</mi></msub><mo>,</mo><msubsup><mi>x</mi><mi>i</mi>"
         & "<mrow><mo>-</mo><mn>2</mn></mrow></msubsup><mo>,</mo><munder><mi>u</mi><mi>w</mi></munder>"
         & "<mover><mi>o</mi><mi>t</mi></mover><mo>&#x222B;</mo><msup><mi>y</mi><mn>3</mn></msup></math>"
         & "<math" & M & " id='lt'><mtable><mlabeledtr><mtd><mtext>(1)</mtext></mtd><mtd><mi>z</mi></mtd>"
         & "</mlabeledtr></mtable><mfenced open='[' close=']' separators=';'><mi>a</mi><mi>b</mi></mfenced>"
         & "<mstyle displaystyle='true' scriptlevel='+1'><mi>m</mi></mstyle></math></p>");
   Assert (Books.Math.Spoken (S.Doc, Element ("sb")) = "a_n,x_i^(-2),u_wo^t" & Character'Val (16#E2#)
           & Character'Val (16#88#) & Character'Val (16#AB#) & "y^3",
           Books.Math.Spoken (S.Doc, Element ("sb")));
   Assert (Books.Math.Spoken (S.Doc, Element ("lt")) = "[(1), z][a,b]m", Books.Math.Spoken (S.Doc, Element ("lt")));
   Assert (Find (Character'Pos ('m'), Element ("lt")).Scale < 1.0, "scriptlevel");
   Assert (Find (Character'Pos (';'), Element ("lt")).First = Find (Character'Pos (';'), Element ("lt")).Limit,
           "separator drawn");
   --  Hostile depth: nesting past the limit sets the rest as nothing.
   declare
      Deep : Unbounded_String;
   begin
      for K in 1 .. 200 loop
         Append (Deep, "<mrow>");
      end loop;
      Append (Deep, "<mi>z</mi>");
      for K in 1 .. 200 loop
         Append (Deep, "</mrow>");
      end loop;
      Read ("<p><math" & M & ">" & To_String (Deep) & "</math> tail</p>");
      Assert ((for some G of S.Flow.Items => G.Codepoint = Character'Pos ('t')), "deep formula");
   end;
   --  A formula in a right-to-left paragraph and on a first line.
   Read ("<p dir='rtl'>" & Character'Val (16#D7#) & Character'Val (16#90#) & " <math" & M & " id='h'><mi>a</mi>"
         & "<mo>=</mo><mn>1</mn></math> " & Character'Val (16#D7#) & Character'Val (16#91#) & "</p>"
         & "<style xmlns='http://www.w3.org/1999/xhtml'>p.l::first-line{font-size:30px}</style>"
         & "<p class='l'><math" & M & " id='l'><mi>a</mi><mo>+</mo><mi>b</mi></math> line</p>");
   Assert (Find (Character'Pos ('1'), Element ("h")).X > Find (Character'Pos ('a'), Element ("h")).X,
           "a formula reads left to right in a right-to-left line");
   Assert (Find (Character'Pos ('b'), Element ("l")).X > Find (Character'Pos ('a'), Element ("l")).X, "first line");
   --  menclose: lines about its content as its notations say, a bracket and
   --  a line over it (a long division) unless they say otherwise.
   Read ("<p><math" & M & " id='en'><menclose notation='box horizontalstrike'><mi>q</mi></menclose></math> "
         & "<math" & M & " id='ci'><menclose notation='circle updiagonalstrike'><mi>w</mi></menclose></math> "
         & "<math" & M & " id='dv'><menclose><mn>5</mn></menclose></math> "
         & "<math" & M & " id='rd'><menclose notation='radical'><mi>z</mi></menclose></math> "
         & "<math" & M & " id='ud'><menclose notation='updiagonalstrike'><mi>v</mi></menclose></math></p>");
   declare
      Q : constant Books.Layout.Glyph := Find (Character'Pos ('q'), Element ("en"));
      W : constant Books.Layout.Glyph := Find (Character'Pos ('w'), Element ("ci"));
      Five : constant Books.Layout.Glyph := Find (Character'Pos ('5'), Element ("dv"));
      Left, Right, Above, Below, Across : Boolean := False;
      Dots : Natural := 0;
   begin
      for G of S.Flow.Items loop
         if G.Codepoint = Books.Math.Bar and then S.Doc.Info (G.Node).Formula = Element ("en") then
            Left := Left or else (G.X + G.Advance <= Q.X and then G.Scale > 5.0);
            Right := Right or else (G.X >= Q.X + Q.Advance and then G.Scale > 5.0);
            Above := Above or else (G.Rise > 8.0 and then G.Advance > Q.Advance);
            Below := Below or else (G.Rise < -2.0 and then G.Advance > Q.Advance);
            Across := Across or else (G.Rise > 0.0 and then G.Rise < 8.0 and then G.Advance > Q.Advance);
         elsif G.Codepoint = Books.Math.Bar and then S.Doc.Info (G.Node).Formula = Element ("ci") then
            Dots := Dots + 1;
         end if;
      end loop;
      Assert (Left and then Right and then Above and then Below and then Across, "a box, struck through");
      Assert (Dots > 96 and then W.First < W.Limit, "a circle and a diagonal of dots");
      Assert (Find (Character'Pos (')'), Element ("dv")).X < Five.X
              and then Find (Character'Pos (')'), Element ("dv")).First
                       = Find (Character'Pos (')'), Element ("dv")).Limit, "a long division's bracket");
      Assert (Find (16#221A#, Element ("rd")).X < Find (Character'Pos ('z'), Element ("rd")).X, "radical");
      declare
         First, Last : Books.Layout.Glyph := Find (Books.Math.Bar, Element ("ud"));
         Count : Natural := 0;
      begin
         for G of S.Flow.Items loop
            if G.Codepoint = Books.Math.Bar and then S.Doc.Info (G.Node).Formula = Element ("ud") then
               Count := Count + 1;
               Last := G;
            end if;
         end loop;
         First := Find (Books.Math.Bar, Element ("ud"));
         Assert (Count > 5 and then Last.X > First.X and then Last.Rise > First.Rise, "a strike up and across");
      end;
   end;
   --  mstack: rows right aligned, under each other; msline a line between.
   Read ("<p><math" & M & " id='st'><mstack><msgroup><mn>123</mn><msrow><mo>+</mo><mn>45</mn></msrow></msgroup>"
         & "<msline/>"
         & "<mn>168</mn></mstack></math></p>"
         & "<p><math" & M & " id='ld'><mlongdiv><mn>7</mn><mn>9</mn><mn>63</mn></mlongdiv></math></p>"
         & "<p><math" & M & " id='mu'><mmultiscripts><mi>F</mi><mi>a</mi><mi>b</mi><mprescripts/><mi>c</mi>"
         & "<mi>d</mi></mmultiscripts></math></p>");
   declare
      F : constant Positive := Element ("st");
      Three : constant Books.Layout.Glyph := Find (Character'Pos ('3'), F);
      Five : constant Books.Layout.Glyph := Find (Character'Pos ('5'), F);
      Eight : constant Books.Layout.Glyph := Find (Character'Pos ('8'), F);
      Plus : constant Books.Layout.Glyph := Find (Character'Pos ('+'), F);
      Line : Boolean := False;
   begin
      Assert (abs ((Three.X + Three.Advance) - (Five.X + Five.Advance)) < 0.5
              and then abs ((Five.X + Five.Advance) - (Eight.X + Eight.Advance)) < 0.5, "right aligned");
      Assert (Three.Rise > Five.Rise and then Five.Rise > Eight.Rise and then Plus.X < Five.X, "rows under rows");
      for G of S.Flow.Items loop
         Line := Line or else (G.Codepoint = Books.Math.Bar and then S.Doc.Info (G.Node).Formula = F
                               and then G.Rise < Five.Rise and then G.Rise > Eight.Rise);
      end loop;
      Assert (Line, "a line between");
      Assert (Books.Math.Spoken (S.Doc, F) = "123; +45; ; 168", Books.Math.Spoken (S.Doc, F));
   end;
   declare
      F : constant Positive := Element ("ld");
      Seven : constant Books.Layout.Glyph := Find (Character'Pos ('7'), F);
      Nine : constant Books.Layout.Glyph := Find (Character'Pos ('9'), F);
      Six : constant Books.Layout.Glyph := Find (Character'Pos ('6'), F);
      Bracket : constant Books.Layout.Glyph := Find (Character'Pos (')'), F);
      Over : Boolean := False;
   begin
      Assert (Seven.X < Bracket.X and then Bracket.X < Six.X and then Nine.Rise > Six.Rise, "long division");
      for G of S.Flow.Items loop
         Over := Over or else (G.Codepoint = Books.Math.Bar and then S.Doc.Info (G.Node).Formula = F
                               and then G.Rise > Six.Rise and then G.Rise < Nine.Rise and then G.X < Six.X);
      end loop;
      Assert (Over, "a line over the dividend, under the result");
      Assert (Books.Math.Spoken (S.Doc, F) = "(63)" & Character'Val (16#C3#) & Character'Val (16#B7#) & "7=9",
              Books.Math.Spoken (S.Doc, F));
   end;
   declare
      F : constant Positive := Element ("mu");
      Base : constant Books.Layout.Glyph := Find (Character'Pos ('F'), F);
      A : constant Books.Layout.Glyph := Find (Character'Pos ('a'), F);
      B : constant Books.Layout.Glyph := Find (Character'Pos ('b'), F);
      C : constant Books.Layout.Glyph := Find (Character'Pos ('c'), F);
      D : constant Books.Layout.Glyph := Find (Character'Pos ('d'), F);
   begin
      Assert (C.X < Base.X and then D.X < Base.X and then A.X > Base.X and then B.X > Base.X, "prescripts before");
      Assert (C.Rise < 0.0 and then D.Rise > 0.0 and then A.Rise < 0.0 and then B.Rise > 0.0
              and then A.Scale < 1.0 and then C.Scale < 1.0, "each a subscript and a superscript");
   end;
   --  mathcolor and mathsize, as style sheets may override them.
   Read ("<p><math" & M & "><mi id='plain'>r</mi><mi id='red' mathcolor='red' mathsize='2em'>r</mi>"
         & "<mi id='big' mathsize='big'>r</mi><mi id='bad' mathcolor='red;font-size:90px'>r</mi></math></p>"
         & "<p><math" & M & "><mi id='alone'>l</mi></math></p><p><math" & M & "><mi id='huge' mathsize='3em'>l</mi>"
         & "</math></p>");
   Assert (Row_Of (Find (Character'Pos ('l'), S.Doc.Info (Element ("huge")).Formula)).Height
           > Row_Of (Find (Character'Pos ('l'), S.Doc.Info (Element ("alone")).Formula)).Height + 5.0,
           "a line as tall as a larger token");
   declare
      function Width_Of (C : Natural; Node : Positive) return Float is (if C + Node > 0 then 10.0 else 0.0);
      function Set is new Books.Math.Typeset (Width_Of);
   begin
      Assert (Set (S.Doc, S.Doc.Info (Element ("huge")).Formula).Height
              > 2.5 * Set (S.Doc, S.Doc.Info (Element ("alone")).Formula).Height, "and reaching as high");
   end;
   Assert (To_String (S.Doc.Info (Element ("red")).Style.Foreground) /= To_String
             (S.Doc.Info (Element ("plain")).Style.Foreground), "mathcolor");
   Assert (abs (S.Doc.Info (Element ("red")).Style.Size - 2.0 * S.Doc.Info (Element ("plain")).Style.Size) < 0.01
           and then S.Doc.Info (Element ("big")).Style.Size > S.Doc.Info (Element ("plain")).Style.Size
           and then S.Doc.Info (Element ("bad")).Style.Size = S.Doc.Info (Element ("plain")).Style.Size,
           "mathsize" & S.Doc.Info (Element ("red")).Style.Size'Image);
   declare
      Larger : Float := 0.0;
      Smaller : Float := Float'Last;
   begin
      for G of S.Flow.Items loop
         if G.Codepoint = Character'Pos ('r') then
            Larger := Float'Max (Larger, G.Advance);
            Smaller := Float'Min (Smaller, G.Advance);
         end if;
      end loop;
      Assert (Larger > 1.8 * Smaller, "drawn larger" & Larger'Image & Smaller'Image);
   end;
   --  A formula wider than its line breaks before an operator, the lines
   --  after the first indented; one with nowhere to break does not.
   declare
      Long, Commas : Unbounded_String;
   begin
      for K in 1 .. 30 loop
         Append (Commas, "<mi>q</mi><mo>,</mo>");
      end loop;
      Append (Long, "<mi>y</mi><mo>=</mo>");
      for K in 1 .. 30 loop
         Append (Long, "<mi>x</mi><mo>+</mo>");
      end loop;
      Append (Long, "<mi>z</mi>");
      Read ("<math" & M & " display='block' id='lb'>" & To_String (Long) & "</math>"
            & "<p><math" & M & " id='nb'><mn>12345678901234567890123456789012345678901234567890</mn></math></p>"
            & "<math" & M & " display='block' id='cm'>" & To_String (Commas) & "</math>",
            Width => 300);
      declare
         F : constant Positive := Element ("lb");
         Y : constant Books.Layout.Glyph := Find (Character'Pos ('y'), F);
         Z : constant Books.Layout.Glyph := Find (Character'Pos ('z'), F);
         Right : Float := 0.0;
         Rises : Natural := 0;
         Last_Rise : Float := 1.0E9;
      begin
         for G of S.Flow.Items loop
            if S.Doc.Info (G.Node).Formula = F then
               Right := Float'Max (Right, G.X + G.Advance);
               if G.Rise < Last_Rise - 1.0 then
                  Rises := Rises + 1;
                  Last_Rise := G.Rise;
               end if;
            end if;
         end loop;
         Assert (Z.Rise < Y.Rise - 10.0 and then Rises >= 3, "broken into lines" & Rises'Image);
         Assert (Right <= 300.0, "each within the line" & Right'Image);
         --  The second line: its first glyph an operator, indented, spaced from what follows it.
         declare
            Lead : Books.Layout.Glyph := Z;
            After : Books.Layout.Glyph := Z;
            Second : Float := 0.0;
         begin
            for G of S.Flow.Items loop
               if S.Doc.Info (G.Node).Formula = F and then G.Rise < Y.Rise - 10.0 and then Second = 0.0 then
                  Second := G.Rise;
               end if;
            end loop;
            for G of S.Flow.Items loop
               if S.Doc.Info (G.Node).Formula = F and then abs (G.Rise - Second) < 1.0 and then G.X < Lead.X then
                  Lead := G;
               end if;
            end loop;
            for G of S.Flow.Items loop
               if S.Doc.Info (G.Node).Formula = F and then abs (G.Rise - Second) < 1.0 and then G.X > Lead.X
                 and then (After.X <= Lead.X or else G.X < After.X)
               then
                  After := G;
               end if;
            end loop;
            Assert (Lead.Codepoint = 16#2B# and then Lead.X > Y.X + 20.0, "a line after the first starts indented"
                    & " with its operator" & Lead.Codepoint'Image & Lead.X'Image & Y.X'Image);
            Assert (After.X > Lead.X + Lead.Advance + 2.0, "spaced as between operands");
         end;
         Assert (Find (Character'Pos ('0'), Element ("nb")).Rise = Find (Character'Pos ('1'), Element ("nb")).Rise,
                 "nowhere to break");
         Assert ((for all G of S.Flow.Items => S.Doc.Info (G.Node).Formula /= Element ("cm")
                    or else G.Rise = Find (Character'Pos ('q'), Element ("cm")).Rise), "not before a comma");
      end;
   end;
   --  The maths font: its glyphs by number, a display operator's larger
   --  form, a tall fence built of parts, the radical sign from it.
   Assert (Books.Math."/=" (Books.Math.Bundled, null), "the maths font");
   declare
      Rows : Unbounded_String;
   begin
      for I in 1 .. 8 loop
         Append (Rows, "<mtr><mtd><mn>" & Character'Val (48 + I) & "</mn></mtd></mtr>");
      end loop;
      Read ("<p>i <math" & M & " id='is'><mo>&#x2211;</mo><mi>a</mi></math></p>"
            & "<math" & M & " display='block' id='ds'><mo>&#x2211;</mo><mi>a</mi></math>"
            & "<math" & M & " display='block' id='tall'><mrow><mo>(</mo><mtable>" & To_String (Rows)
            & "</mtable><mo>)</mo></mrow></math>"
            & "<p><math" & M & " id='rt'><msqrt><mi>q</mi></msqrt></math></p>"
            & "<p><math" & M & " id='int'><msubsup><mo>&#x222B;</mo><mn>0</mn><mn>1</mn></msubsup></math></p>"
            & "<p><math" & M & " id='ra'><mover accent='true'><mi>A</mi><mo>~</mo></mover></math> <math" & M
            & " id='rr'><mover accent='true'><mi>&#xC5;</mi><mo>~</mo></mover></math></p>");
   end;
   declare
      Inline_Sum : constant Books.Layout.Glyph := Find (16#2211#, Element ("is"));
      Display_Sum : constant Books.Layout.Glyph := Find (16#2211#, Element ("ds"));
      Parts, Covering : Natural := 0;
   begin
      Assert (Inline_Sum.Glyph_Index /= 0 and then Inline_Sum.Font_Index /= 0
              and then Display_Sum.Font_Index = Inline_Sum.Font_Index
              and then Display_Sum.Glyph_Index /= Inline_Sum.Glyph_Index
              and then Display_Sum.Scale = Inline_Sum.Scale, "a display operator's larger form");
      for G of S.Flow.Items loop
         if G.Codepoint = Character'Pos ('(') and then S.Doc.Info (G.Node).Formula = Element ("tall") then
            Parts := Parts + 1;
            if G.Limit > G.First then
               Covering := Covering + 1;
            end if;
            Assert (G.Glyph_Index /= 0, "a part from the font");
         end if;
      end loop;
      Assert (Parts > 2 and then Covering <= 1, "a fence of parts" & Parts'Image);
      Assert (Find (16#221A#, Element ("rt")).Glyph_Index /= 0, "the radical sign from the font");
      --  The fence around the table centred on the axis: reaching below its last row.
      declare
         Lowest : Float := Float'Last;
      begin
         for G of S.Flow.Items loop
            if G.Codepoint = Character'Pos ('(') and then S.Doc.Info (G.Node).Formula = Element ("tall") then
               Lowest := Float'Min (Lowest, G.Rise);
            end if;
         end loop;
         Assert (Lowest < Find (Character'Pos ('8'), Element ("tall")).Rise, "a fence centred on the axis");
      end;
      --  The integral's italic correction: its superscript further out than its subscript.
      Assert (Find (Character'Pos ('1'), Element ("int")).X > Find (Character'Pos ('0'), Element ("int")).X + 1.0,
              "italic correction");
      --  Letters as high as the reader's font draws them: an accent over a taller letter higher.
      Assert (Find (Character'Pos ('~'), Element ("rr")).Rise > Find (Character'Pos ('~'), Element ("ra")).Rise + 1.0,
              "letters' heights from the font");
   end;
   declare
      function Width_Of (C : Natural; Node : Positive) return Float is (if C + Node > 0 then 10.0 else 0.0);
      function Set is new Books.Math.Typeset (Width_Of);
      With_Face : constant Books.Math.Box := Set (S.Doc, Element ("ds"));
      Without : constant Books.Math.Box := Set (S.Doc, Element ("ds"), Face => null);
   begin
      Assert ((for some P of With_Face.Pieces => P.Glyph /= 0)
              and then (for all P of Without.Pieces => P.Glyph = 0)
              and then (for some P of Without.Pieces => P.Codepoint = 16#2211# and then P.Scale > 1.3),
              "set without the font, its operator scaled");
   end;

   --  Table attributes.
   Read ("<math" & M & " display='block' id='t1'><mtable columnalign='left' frame='solid' rowlines='dashed'"
         & " columnlines='solid'><mtr><mtd><mi>a</mi></mtd><mtd><mi>b</mi></mtd></mtr><mtr><mtd><mi>wwww</mi>"
         & "</mtd><mtd><mi>c</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='t2'><mtable><mtr><mtd><mi>a</mi></mtd><mtd><mi>b</mi></mtd></mtr>"
         & "<mtr><mtd><mi>wwww</mi></mtd><mtd><mi>c</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='t3'><mtable rowalign='top' columnalign='right'><mtr><mtd><mi>aaaa</mi>"
         & "</mtd><mtd><mfrac><mi>b</mi><mi>d</mi></mfrac></mtd></mtr><mtr><mtd columnalign='left'><mi>e</mi></mtd>"
         & "<mtd><mi>wwww</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='t4'><mtable columnalign='right'><mtr><mtd><mi>aaaa</mi>"
         & "</mtd><mtd><mfrac><mi>b</mi><mi>d</mi></mfrac></mtd></mtr><mtr><mtd columnalign='left'><mi>e</mi></mtd>"
         & "<mtd><mi>wwww</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='t5'><mtable columnalign='left right'><mtr><mtd><mi>i</mi></mtd>"
         & "<mtd><mi>j</mi></mtd><mtd><mi>k</mi></mtd></mtr><mtr><mtd><mi>wwww</mi></mtd><mtd><mi>mmmm</mi></mtd>"
         & "<mtd><mi>oooo</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='t6'><mtable columnalign='right left center'><mtr><mtd><mi>i</mi>"
         & "</mtd><mtd><mi>j</mi></mtd></mtr><mtr><mtd><mi>wwww</mi></mtd><mtd><mi>mmmm</mi></mtd></mtr></mtable>"
         & "</math>"
         & "<math" & M & " display='block' id='nr'><mtable rowspacing='2em'><mtr><mtd><mi>i</mi>"
         & "</mtd></mtr><mtr><mtd><mfrac><mi>j</mi><mi>k</mi></mfrac></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='eq'><mtable equalcolumns='true'><mtr><mtd><mi>i</mi></mtd><mtd>"
         & "<mi>wwwww</mi></mtd><mtd><mi>j</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='ne'><mtable><mtr><mtd><mi>i</mi></mtd><mtd>"
         & "<mi>wwwww</mi></mtd><mtd><mi>j</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='er'><mtable equalrows='true' rowspacing='2em'><mtr><mtd><mi>i</mi>"
         & "</mtd></mtr><mtr><mtd><mfrac><mi>j</mi><mi>k</mi></mfrac></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='at'><mtable align='top' framespacing='1em 1em' frame='dashed'>"
         & "<mtr><mtd><mi>i</mi></mtd></mtr><mtr><mtd><mi>j</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='ab'><mtable align='bottom' columnspacing='3em'><mtr><mtd><mi>i</mi>"
         & "</mtd><mtd><mi>j</mi></mtd></mtr><mtr><mtd><mi>k</mi></mtd><mtd><mi>l</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='a2'><mtable align='center 2'><mtr><mtd><mi>i</mi></mtd></mtr>"
         & "<mtr><mtd><mi>j</mi></mtd></mtr></mtable></math>"
         & "<math" & M & " display='block' id='am'><mtable align='baseline -1'><mtr><mtd><mi>i</mi></mtd></mtr>"
         & "<mtr><mtd><mi>j</mi></mtd></mtr></mtable></math>");
   declare
      function Count (Root : Positive; Code : Natural) return Natural is
         Result : Natural := 0;
      begin
         for Item of S.Flow.Items loop
            if Item.Codepoint = Code and then S.Doc.Info (Item.Node).Formula = Root then
               Result := Result + 1;
            end if;
         end loop;
         return Result;
      end Count;
      function Width_Of (C : Natural; Node : Positive) return Float is (if C + Node > 0 then 10.0 else 0.0);
      function Set is new Books.Math.Typeset (Width_Of);
      Bar : constant Natural := Books.Math.Bar;
   begin
      Assert (Find (Character'Pos ('a'), Element ("t1")).X = Find (Character'Pos ('w'), Element ("t1")).X
              and then Find (Character'Pos ('a'), Element ("t2")).X > Find (Character'Pos ('w'), Element ("t2")).X,
              "columnalign");
      Assert (Count (Element ("t1"), Bar) > 6 and then Count (Element ("t2"), Bar) = 0, "frame and lines");
      Assert (Find (Character'Pos ('e'), Element ("t3")).X = Find (Character'Pos ('a'), Element ("t3")).X,
              "a cell's own columnalign");
      --  rowalign top: a short cell's top at its row's top, above where the baseline puts it.
      Assert (Find (Character'Pos ('a'), Element ("t3")).Rise > Find (Character'Pos ('a'), Element ("t4")).Rise + 3.0,
              "rowalign top");
      --  A word for each column, the last for the columns after.
      Assert (Find (Character'Pos ('i'), Element ("t5")).X = Find (Character'Pos ('w'), Element ("t5")).X
              and then Find (Character'Pos ('j'), Element ("t5")).X > Find (Character'Pos ('m'), Element ("t5")).X
              and then abs (Find (Character'Pos ('k'), Element ("t5")).X
                              + Find (Character'Pos ('k'), Element ("t5")).Advance
                              - Find (Character'Pos ('o'), Element ("t5")).X
                              - 4.0 * Find (Character'Pos ('o'), Element ("t5")).Advance) < 0.5,
              "the last word for the columns after");
      Assert (Find (Character'Pos ('i'), Element ("t6")).X > Find (Character'Pos ('w'), Element ("t6")).X
              and then Find (Character'Pos ('j'), Element ("t6")).X = Find (Character'Pos ('m'), Element ("t6")).X,
              "a word for each column");
      Assert (Set (S.Doc, Element ("eq")).Width > Set (S.Doc, Element ("ne")).Width + 70.0, "equalcolumns");
      declare
         Rows_Box : constant Books.Math.Box := Set (S.Doc, Element ("er"));
         Plain_Box : constant Books.Math.Box := Set (S.Doc, Element ("nr"));
      begin
         Assert (Rows_Box.Height + Rows_Box.Depth > 60.0, "rowspacing");
         Assert (Rows_Box.Height + Rows_Box.Depth > Plain_Box.Height + Plain_Box.Depth + 3.0, "equalrows");
      end;
      Assert (Set (S.Doc, Element ("at")).Height < 0.5 and then Count (Element ("at"), Bar) > 8, "align top, dashed");
      Assert (Set (S.Doc, Element ("ab")).Depth < 0.5
              and then Find (Character'Pos ('j'), Element ("ab")).X - Find (Character'Pos ('i'), Element ("ab")).X
                > 2.5 * S.Doc.Info (Find (Character'Pos ('i'), Element ("ab")).Node).Style.Size,
              "align bottom, spacing");
      Assert (Set (S.Doc, Element ("a2")).Height > Set (S.Doc, Element ("a2")).Depth
              and then Set (S.Doc, Element ("am")).Height > Set (S.Doc, Element ("am")).Depth, "align by a row");
   end;

   --  Long division layouts: divisor 7, quotient 18, dividend 126.
   declare
      function Division (ID, Style : String) return String is
        ("<p><math" & M & " id='" & ID & "'><mlongdiv" & (if Style = "" then "" else " longdivstyle='" & Style & "'")
         & "><mn>7</mn><mn>18</mn><mn>126</mn></mlongdiv></math></p>");
   begin
      Read (Division ("lt", "") & Division ("rt", "righttop") & Division ("sr", "stackedrightright")
            & Division ("ms", "mediumstackedrightright") & Division ("ss", "shortstackedrightright")
            & Division ("sl", "stackedleftleft") & Division ("st", "stackedleftlinetop")
            & Division ("lr", "left)(right") & Division ("cr", ":right=right") & Division ("sl2", "left/\right"));
   end;
   declare
      function At_X (C : Character; ID : String) return Float is (Find (Character'Pos (C), Element (ID)).X);
      function At_Rise (C : Character; ID : String) return Float is (Find (Character'Pos (C), Element (ID)).Rise);
      function Width_Of (C : Natural; Node : Positive) return Float is (if C + Node > 0 then 10.0 else 0.0);
      function Set is new Books.Math.Typeset (Width_Of);
      function Tallest (ID : String) return Float is
         Result : Float := 0.0;
      begin
         for P of Set (S.Doc, Element (ID)).Pieces loop
            if P.Codepoint = Books.Math.Bar then
               Result := Float'Max (Result, P.Scale);
            end if;
         end loop;
         return Result;
      end Tallest;
   begin
      Assert (At_X ('7', "lt") < At_X ('6', "lt") and then At_Rise ('8', "lt") > At_Rise ('6', "lt"), "lefttop");
      Assert (At_X ('7', "rt") > At_X ('6', "rt") and then At_Rise ('8', "rt") > At_Rise ('6', "rt")
              and then Find (Character'Pos ('('), Element ("rt")).X > At_X ('6', "rt"), "righttop");
      Assert (At_X ('7', "sr") > At_X ('6', "sr") and then At_Rise ('8', "sr") < At_Rise ('7', "sr"),
              "stackedrightright");
      Assert (Tallest ("ss") < Tallest ("ms") and then Tallest ("ms") <= Tallest ("sr"), "the line's length");
      Assert (At_X ('7', "sl") < At_X ('6', "sl") and then At_Rise ('8', "sl") < At_Rise ('7', "sl")
              and then At_X ('7', "st") < At_X ('6', "st"), "stacked left");
      Assert (At_X ('7', "lr") < At_X ('6', "lr") and then At_X ('6', "lr") < At_X ('8', "lr")
              and then At_Rise ('8', "lr") = 0.0 and then Find (Character'Pos ('('), Element ("lr")).X
              < At_X ('8', "lr"), "left)(right");
      Assert (At_X ('6', "cr") < At_X ('7', "cr") and then At_X ('7', "cr") < At_X ('8', "cr")
              and then Find (Character'Pos ('='), Element ("cr")).X < At_X ('8', "cr")
              and then Find (Character'Pos (':'), Element ("cr")).X < At_X ('7', "cr"), ":right=right");
      Assert (Find (Character'Pos ('/'), Element ("sl2")).X < At_X ('6', "sl2")
              and then Find (Character'Pos ('\'), Element ("sl2")).X > At_X ('6', "sl2"), "left/\right");
   end;

   --  Stacks: digits in columns.
   Read ("<math" & M & " display='block' id='dp'><mstack><mn>4.25</mn><mn>12.5</mn><msline/><mn>16.75</mn>"
         & "</mstack></math>"
         & "<math" & M & " display='block' id='lf'><mstack stackalign='left'><mn>12</mn><mn>345</mn></mstack></math>"
         & "<math" & M & " display='block' id='rg'><mstack><mn>12</mn><mn>345</mn></mstack></math>"
         & "<math" & M & " display='block' id='cn'><mstack stackalign='center' charalign='left' charspacing='loose'>"
         & "<mn>1</mn><mn>345</mn></mstack></math>"
         & "<math" & M & " display='block' id='ch'><mstack charalign='left'><msrow><mi>w</mi></msrow><msrow>"
         & "<mi>i</mi></msrow></mstack></math>"
         & "<math" & M & " display='block' id='ca'><mstack><mscarries crossout='updiagonalstrike'><mn>2</mn>"
         & "</mscarries><mn>35</mn><msline id='ml' length='1' leftoverhang='0.5em'/><mn>9</mn></mstack></math>"
         & "<math" & M & " display='block' id='cs'><mstack charspacing='0.5em'><mscarries location='s'><mscarry"
         & " crossout='verticalstrike horizontalstrike downdiagonalstrike' location='sw'><mn>4</mn></mscarry>"
         & "</mscarries><mn>58</mn><mn>6</mn></mstack></math>"
         & "<math" & M & " display='block' id='ps'><mstack><mn>123</mn><mn position='1'>45</mn></mstack></math>"
         & "<math" & M & " display='block' id='gp'><mstack><msgroup position='2' shift='-1'><mn>7</mn><mn>8</mn>"
         & "</msgroup><mn>900</mn><msline mslinethickness='thick'/><msline mslinethickness='thin'/></mstack></math>"
         & "<math" & M & " display='block' id='ho'><mstack><mn position='999999999999'>1</mn><msgroup"
         & " shift='-2000000000'><mn>2</mn><mn>3</mn></msgroup><msline length='2147483647' position='2'/>"
         & "<msrow><mo>+</mo>"
         & "<none/><mn>5</mn></msrow></mstack></math>");
   declare
      Lowest, Highest : Float := 0.0;
      First : Boolean := True;
      function At_X (C : Character; ID : String) return Float is (Find (Character'Pos (C), Element (ID)).X);
   begin
      for G of S.Flow.Items loop
         if G.Codepoint = Character'Pos ('.') and then S.Doc.Info (G.Node).Formula = Element ("dp") then
            Lowest := (if First then G.X else Float'Min (Lowest, G.X));
            Highest := (if First then G.X else Float'Max (Highest, G.X));
            First := False;
         end if;
      end loop;
      Assert (not First and then Highest - Lowest < 0.5, "decimal points in a column");
      Assert (At_X ('1', "lf") = At_X ('3', "lf") and then At_X ('2', "rg") = At_X ('5', "rg")
              and then At_X ('1', "cn") > At_X ('3', "cn") and then At_X ('1', "cn") < At_X ('5', "cn"),
              "stackalign");
      declare
         Carry : constant Books.Layout.Glyph := Find (Character'Pos ('2'), Element ("ca"));
         Five : constant Books.Layout.Glyph := Find (Character'Pos ('5'), Element ("ca"));
         Three : constant Books.Layout.Glyph := Find (Character'Pos ('3'), Element ("ca"));
         Strikes, Line : Natural := 0;
         Line_Width : Float := 0.0;
      begin
         Assert (Carry.Scale < 1.0 and then Carry.Rise > Five.Rise and then abs (Carry.X - Five.X) < Five.Advance,
                 "a carry over its digit");
         for G of S.Flow.Items loop
            if G.Codepoint = Books.Math.Bar and then S.Doc.Info (G.Node).Formula = Element ("ca") then
               if G.Node = Element ("ml") then
                  Line := Line + 1;
                  Line_Width := G.Advance;
               else
                  Strikes := Strikes + 1;
               end if;
            end if;
         end loop;
         Assert (Strikes > 3, "crossed out");
         Assert (Line = 1 and then Line_Width < Five.X + Five.Advance - Three.X + 0.5 * Five.Advance
                 and then Line_Width > Five.Advance, "a line of one column, overhanging");
      end;
      declare
         Carry : constant Books.Layout.Glyph := Find (Character'Pos ('4'), Element ("cs"));
         Eight : constant Books.Layout.Glyph := Find (Character'Pos ('8'), Element ("cs"));
      begin
         Assert (Carry.Rise < Eight.Rise and then Carry.X < Eight.X, "a carry below, to the left");
      end;
      Assert (At_X ('5', "ps") = At_X ('2', "ps"), "a row's position");
      Assert (At_X ('i', "ch") = At_X ('w', "ch"), "charalign");
      Assert (At_X ('7', "gp") < At_X ('8', "gp") and then At_X ('8', "gp") = At_X ('0', "gp"), "a group's shift");
      Assert ((for some G of S.Flow.Items => G.Codepoint = Character'Pos ('5')
                 and then S.Doc.Info (G.Node).Formula = Element ("ho")), "hostile positions");
   end;

   --  A rounded box, and pictures in formulas.
   declare
      Start : constant Positive := Ada.Strings.Fixed.Index (Fixtures.OPF, "</manifest>");
      OPF : constant String := Ada.Strings.Fixed.Insert (Fixtures.OPF, Start,
        "<item id='pic' href='image' media-type='image/png'/>");
      Image : Imagelib.Image := Imagelib.Blank (160, 80);
      function Bytes return String is
         Data : constant Imagelib.Byte_Array := Imagelib.Encoding.To_PNG (Image);
         Result : String (1 .. Data'Length);
         I : Positive := 1;
      begin
         for C of Data loop
            Result (I) := Character'Val (C);
            I := I + 1;
         end loop;
         return Result;
      end Bytes;
   begin
      Image.Pixels.Replace_Element (3, 255);
      Fixtures.Write (File, Fixtures.Build
        (Package_XML => OPF, Picture => Bytes, Chapter_XML => Prefix
         & "<p><math" & M & " id='rb'><menclose notation='roundedbox'><mi>x</mi></menclose></math>"
         & " <math" & M & " id='sb'><menclose notation='box'><mi>x</mi></menclose></math>"
         & " <math" & M & " id='mg'><mi>a</mi><mglyph alt='pic'/></math>"
         & " <math" & M & " id='gs'><mglyph src='image' alt='drawn' width='2em' valign='-0.5em'/></math>"
         & " <math" & M & " id='gn'><mglyph src='image' alt='own'/></math>"
         & " <math" & M & " id='gh'><mglyph src='image' alt='tall' height='1em'/></math></p></body></html>"));
      Open (S, File, Font, 600, 600);
      Assert (S.Status = OK, "open pictures");
      declare
         Rounded, Square : Natural := 0;
      begin
         for G of S.Flow.Items loop
            if G.Codepoint = Books.Math.Bar then
               if S.Doc.Info (G.Node).Formula = Element ("rb") then
                  Rounded := Rounded + 1;
               elsif S.Doc.Info (G.Node).Formula = Element ("sb") then
                  Square := Square + 1;
               end if;
            end if;
         end loop;
         Assert (Square = 4 and then Rounded > 20, "rounded corners" & Rounded'Image);
      end;
      --  A press on a box's rule selects what it is drawn around.
      for G of S.Flow.Items loop
         if G.Codepoint = Books.Math.Bar and then S.Doc.Info (G.Node).Formula = Element ("sb") and then G.Advance < 3.0
         then
            declare
               R : constant Books.Layout.Line := Row_Of (G);
               X : constant Float := R.X + G.X + G.Advance / 2.0;
               Y : constant Float := R.Y + R.Height / 2.0;
            begin
               Drag (S, X, Y, X, Y);
               Assert (Selected_Text (S) = "x", "a rule selects its element: " & Selected_Text (S));
            end;
            exit;
         end if;
      end loop;
      declare
         P : constant Books.Layout.Glyph := Find (Character'Pos ('p'), Element ("mg"));
      begin
         Assert (P.First < P.Limit and then Books.Math.Spoken (S.Doc, Element ("mg")) = "apic"
                 and then Index (S.Doc.Visible, "pic") = 0, "a missing picture's alternative text");
      end;
      declare
         Given : constant Books.Layout.Glyph := Find (Books.Math.Picture, Element ("gs"));
         Own : constant Books.Layout.Glyph := Find (Books.Math.Picture, Element ("gn"));
         Tall : constant Books.Layout.Glyph := Find (Books.Math.Picture, Element ("gh"));
      begin
         Assert (abs (Given.Advance - 2.0 * Given.Scale) < 0.5 and then Given.Rise < 0.0
                 and then Given.Limit - Given.First = 3, "a picture's given width, over its mark");
         Assert (Own.Advance = 160.0 and then Own.Scale = 80.0, "a picture's own size");
         Assert (abs (Tall.Advance - 2.0 * Tall.Scale) < 0.5 and then Tall.Advance < Given.Advance + 0.5,
                 "a picture's given height");
         Assert (Books.Math.Spoken (S.Doc, Element ("gs")) = "drawn", "spoken");
      end;
      Draw (S'Access, V, Font, Frame);
      Assert (Frame.Icon_Quad_Count >= 3, "pictures drawn" & Frame.Icon_Quad_Count'Image);
      --  Drawn as part of its formula, which names it, not as an image of the row.
      begin
         Assert ((for all N of V.Access_Tree => N.Role /= Guikit.Draw.Role_Image or else Length (N.Name) > 0),
                 "a formula's picture is no image of its own");
      end;
   end;
   --  mspace's named widths, from 1/18 em to 7/18 em, each wider than the
   --  last, and its widths in ex, px and pt.
   Read ("<p>" & "<math" & M & " id='w0'><mi>c</mi><mspace width='veryverythinmathspace'/><mi>d</mi></math>"
         & "<math" & M & " id='w1'><mi>c</mi><mspace width='verythinmathspace'/><mi>d</mi></math>"
         & "<math" & M & " id='w2'><mi>c</mi><mspace width='thinmathspace'/><mi>d</mi></math>"
         & "<math" & M & " id='w3'><mi>c</mi><mspace width='mediummathspace'/><mi>d</mi></math>"
         & "<math" & M & " id='w4'><mi>c</mi><mspace width='thickmathspace'/><mi>d</mi></math>"
         & "<math" & M & " id='w5'><mi>c</mi><mspace width='verythickmathspace'/><mi>d</mi></math>"
         & "<math" & M & " id='w6'><mi>c</mi><mspace width='veryverythickmathspace'/><mi>d</mi></math>"
         & "<math" & M & " id='w7'><mi>c</mi><mspace width='2ex'/><mi>d</mi></math>"
         & "<math" & M & " id='w8'><mi>c</mi><mspace width='30px'/><mi>d</mi></math>"
         & "<math" & M & " id='w9'><mi>c</mi><mspace width='24pt'/><mi>d</mi></math>" & "</p>");
   declare
      function Gap (ID : String) return Float is
         C : constant Books.Layout.Glyph := Find (Character'Pos ('c'), Element (ID));
         D : constant Books.Layout.Glyph := Find (Character'Pos ('d'), Element (ID));
      begin
         return D.X - (C.X + C.Advance);
      end Gap;
   begin
      for I in 1 .. 6 loop
         Assert (Gap ("w" & Ada.Strings.Fixed.Trim (I'Image, Ada.Strings.Left))
                 > Gap ("w" & Ada.Strings.Fixed.Trim (Integer'Image (I - 1), Ada.Strings.Left)),
                 "named space" & I'Image);
      end loop;
      Assert (Gap ("w7") > 0.0 and then abs (Gap ("w8") - 30.0) < 1.5 and then abs (Gap ("w9") - 32.0) < 1.5,
              "ex, px and pt" & Gap ("w7")'Image & Gap ("w8")'Image & Gap ("w9")'Image);
   end;
   --  Set without the maths font: a root drawn as its sign and a rule
   --  over the radicand, its index smaller before it; fences stretched to
   --  what they hold; each common shape as tall as the table says.
   Read ("<math" & M & " display='block' id='pr'><msqrt><mfrac><mi>a</mi><mi>b</mi></mfrac></msqrt><mo>+</mo>"
         & "<mroot><mi>x</mi><mn>3</mn></mroot><mo>=</mo><mrow><mo>(</mo><mfrac><mfrac><mi>p</mi><mi>q</mi></mfrac>"
         & "<mi>j</mi></mfrac><mo>)</mo></mrow><mo>&#x2212;</mo><mi>&#x3B1;</mi><mo>,</mo><mi>g</mi><mo>*</mo>"
         & "<mi>bdfhiklt</mi><mo>[</mo><mo>&#x2264;</mo><mo>]</mo><mo>&#x2211;</mo><mi>A</mi><mn>7</mn></math>");
   declare
      function Width_Of (C : Natural; Node : Positive) return Float is (if C + Node > 0 then 10.0 else 0.0);
      function Set is new Books.Math.Typeset (Width_Of);
      Plain : constant Books.Math.Box := Set (S.Doc, Element ("pr"), Face => null);
      Signs, Rules : Natural := 0;
      Paren_Scale : Float := 0.0;
   begin
      for P of Plain.Pieces loop
         if P.Codepoint = 16#221A# then
            Signs := Signs + 1;
         elsif P.Codepoint = Books.Math.Bar then
            Rules := Rules + 1;
         elsif P.Codepoint = Character'Pos ('(') then
            Paren_Scale := Float'Max (Paren_Scale, P.Scale);
         end if;
      end loop;
      Assert (Signs = 2 and then Rules >= 4 and then (for all P of Plain.Pieces => P.Glyph = 0),
              "roots without the font" & Signs'Image & Rules'Image);
      Assert (Paren_Scale > 1.2 and then Plain.Height > 20.0 and then Plain.Depth > 10.0,
              "fences stretched" & Paren_Scale'Image & Plain.Height'Image & Plain.Depth'Image);
   end;
end Test_Math;
