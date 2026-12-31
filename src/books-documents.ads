with Books.Budgets;
with Books.Embedded;
with Ada.Containers.Vectors;
with Ada.Containers.Ordered_Maps;
with Ada.Strings.Unbounded;
with Books.Containers;
with Books.Errors;
with Books.Jobs;
with Books.Media;
with Books.Publications;
with Books.Styles;
with Books.Types;
with Books.URIs;
with Books.XML;

package Books.Documents is
   use Ada.Strings.Unbounded;
   type Role is (Generic_Element, Text_Node, Heading, Paragraph, Emphasis, List, List_Item, Table,
                 Row, Cell, Figure, Image, Link, Footnote, Note_Reference, Code_Block, Line_Break, Rule);
   type Node is record
      Kind : Role := Generic_Element;
      First, Limit : Natural := 0;
      Style : Styles.Computed;
      Language, ID : Unbounded_String;
      Reference : URIs.Target;
      Web_Address : Unbounded_String;
      Face : Natural := 0;
      --  The face selected for bold text is lighter than semibold: draw it bolder.
      Embolden : Boolean := False;
      Ordinal, Children, Column, Table_Node : Natural := 0;
      --  A list's list-item counter as its items count, and an item's value.
      Counter : Integer := 0;
      Span : Positive := 1;  --  How many table columns a cell spans.
      Link_Node : Natural := 0;
      --  The MathML math element the node is in, or is: 0 outside formulas.
      --  Layout sets a formula as one piece (Books.Math); of its text only
      --  its tokens' (mi, mn, mo, mtext, ms) is in Visible.
      Formula : Natural := 0;
      Suppressed : Boolean := False;
      --  A block's ::first-line style, in its chapter's First_Lines.
      First_Line : Natural := 0;
      --  In a ::before or ::after box: content the style sheet generated.
      Generated : Boolean := False;
      --  CSS Regions: a region's named flow (0 when it is not a region), its
      --  place among the flow's regions and their count, and whether it
      --  holds the flow's content, which layout lays out in it and on in
      --  the regions after it. The others hold a generated placeholder.
      Region, Region_Order, Region_Count : Natural := 0;
      Holds_Flow : Boolean := False;
      --  An element of a named flow moved into its region: the element it
      --  stands in in the book, as a CFI names it; 0 for the others.
      Source_Parent : Natural := 0;
   end record;
   package Nodes is new Ada.Containers.Vectors (Positive, Node);
   package Anchors is new Ada.Containers.Ordered_Maps (Unbounded_String, Natural);
   --  Zero-based, half-open UTF-8 byte offsets in a chapter's Visible.
   type Text_Span is record
      First, Limit : Natural := 0;
   end record;
   package Spans is new Ada.Containers.Vectors (Positive, Text_Span);
   --  A video of the chapter (an HTML video or audio element): the
   --  publication's file that plays, and its loop, muted and autoplay
   --  attributes.
   --  Sound_Only for an audio element (with controls), played through
   --  Audiolib and shown as its controls. Track is the text track shown
   --  over a video (its default one, else the one in the book's language;
   --  "" for none), Track_Kind its format: vtt, srt, ttml or ass.
   type Video is record
      Path : Unbounded_String;
      Looping, Muted, Autoplay, Sound_Only : Boolean := False;
      Track, Track_Kind : Unbounded_String;
      --  Its chapters track and its descriptions track (spoken over it),
      --  each with its format, vtt or srt; "" for none.
      Chapters, Chapters_Kind, Descriptions, Descriptions_Kind : Unbounded_String;
   end record;
   package Video_Maps is new Ada.Containers.Ordered_Maps (Positive, Video);
   type Chapter is record
      Occurrence : Types.Occurrence_ID := 1;
      --  DRM locks it: built from Load's Locked_Text, not the book's.
      Locked : Boolean := False;
      Path, Visible : Unbounded_String;
      --  The parts of Visible the style sheets generated (::before and
      --  ::after content, and the line break that ends a drop cap), in
      --  order: drawn, but not the book's own text.
      Generated : Spans.Vector;
      Tree : XML.Elements.Vector;
      Info : Nodes.Vector;
      IDs : Anchors.Map;
      Pictures : Media.Pictures.Map;
      --  The videos, by their element (an Image node); each one's picture
      --  in Pictures, its poster or a still of it.
      Videos : Video_Maps.Map;
      --  The chapter's first sound with no controls that plays itself
      --  (autoplay, not muted), heard while the chapter is shown, and its
      --  element's node: Path "" and 0 for none.
      Background : Video;
      Background_Node : Natural := 0;
      First_Lines : Styles.Table.Vector;
      Fonts : Embedded.Sheet;
      Blocked, Unsupported : Natural := 0;
      --  How the book's media:active-class paints the element its narration
      --  reads, and the elements that class reaches, by the element read;
      --  how its media:playback-active-class paints the chapter while it
      --  plays (Books.CSS.Compute).
      Active_Paints : Styles.Paint_Sets.Map;
      Playing_Paints : Styles.Paints.Map;
      Active_Shapes : Styles.Shape_Sets.Map;
      Playing_Shapes : Styles.Shapes.Map;
      --  Whether elements of a named flow were moved into a region
      --  (Node.Source_Parent).
      Moved : Boolean := False;
      Scale : Float := 1.0;  --  Styles.Preferences.Scale it was styled at.
      --  A fixed page (rendition:layout pre-paginated): laid out as one
      --  page of Page_Width by Page_Height device pixels, its viewport
      --  scaled to fit the page area.
      Fixed : Boolean := False;
      Page_Width, Page_Height : Positive := 1;
      Area_Width : Positive := 1;  --  The slot width it is centred in.
      --  The chapter's share of Budgets.Documents, across every open tab:
      --  its vectors at capacity, its text and the strings of its tree.
      Reservation : Budgets.Lease;
   end record;
   --  Node.First and Limit are zero-based, half-open UTF-8 byte offsets in Visible.
   --  XML text nodes retain their uncollapsed source. Ambiguous IDs resolve to zero.
   function Anchor (Doc : Chapter; Fragment : String) return Natural;

   --  Visible as searched: its generated parts each a NUL a byte, which
   --  Search.Scan passes over, so offsets stay Visible's.
   function Searchable (Doc : Chapter) return String;
   --  Visible's text from First to Limit (zero-based, half-open), without
   --  its generated parts: the book's own text, as it is copied.
   function Own_Text (Doc : Chapter; First, Limit : Natural) return Unbounded_String;
   --  The same text as an HTML fragment, as it is copied formatted: a
   --  paragraph per block (a heading as h2), bold, italic, underlined and
   --  struck text marked so, links to the web kept, the rest escaped.
   function Own_HTML (Doc : Chapter; First, Limit : Natural) return Unbounded_String;
   --  Offset in Visible as an offset in the book's own text, and back: at
   --  generated content, After is the offset past it, Before the one before.
   function To_Own (Doc : Chapter; Offset : Natural) return Natural;
   --  Whether the byte at Offset in Visible is generated content.
   function Is_Generated (Doc : Chapter; Offset : Natural) return Boolean;
   function From_Own (Doc : Chapter; Own : Natural; Side : Types.Affinity := Types.After) return Natural;

   --  What a chapter DRM locks shows in its place, in the reader's language.
   Default_Locked_Text : constant String := "This part of the book is protected by DRM, which Books cannot open.";

   --  Build one chapter. Result is empty after an error and does not borrow Book.
   --  A chapter DRM locks (its manifest item Locked) is built as a paragraph
   --  of Locked_Text, with the scheme's name where it is known, all of it
   --  Generated: drawn, but no text of the book.
   --  Markup, where it is given, is an XHTML document built in its place, as
   --  chapter ID of the book, with its own styles and no book's: a passage
   --  laid out on its own (Books.Quote_Cards).
   procedure Load
     (Book : in out Containers.Source; P : Publications.Publication; ID : Types.Occurrence_ID;
      Stop : Jobs.Cancellation; Result : out Chapter; Status : out Errors.Code;
      Options : Styles.Preferences := (others => <>); Load_Images : Boolean := False;
      Locked_Text : String := Default_Locked_Text; Markup : String := "");
end Books.Documents;
