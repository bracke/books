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
      Assert (Open_Paren.Scale > 1.5, "stretched fence" & Open_Paren.Scale'Image);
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
              and then I_Letter.X < Display_Sum.X + Display_Sum.Advance and then Display_Sum.Scale > 1.0,
              "display limits");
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
end Test_Math;
