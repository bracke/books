with Books.Styles;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Containers;
with Books.Errors;
with Books.Jobs;
with Books.Types;

package Books.Publications is
   use Ada.Strings.Unbounded;
   subtype Text is Unbounded_String;
   --  How a font resource is obfuscated, as META-INF/encryption.xml declares:
   --  the IDPF algorithm of EPUB 3 or Adobe's older one.
   type Obfuscation is (None, IDPF, Adobe);
   type Item is record
      Path, Media_Type, Properties, Fallback : Text;
      Obfuscated : Obfuscation := None;
   end record;
   package Manifest_Maps is new Ada.Containers.Ordered_Maps (Text, Item);
   --  Which page of a spread a fixed page takes (page-spread-left, -right
   --  or -center), and when its pages are shown in spreads
   --  (rendition:spread): auto and both always, landscape in a landscape
   --  window, none never.
   type Spread_Side is (Any_Side, Left_Side, Right_Side, Center_Side);
   type Spread_Rule is (Spread_Auto, Spread_None, Spread_Landscape, Spread_Both);

   type Chapter is record
      ID : Types.Occurrence_ID;
      Reference : Text;
      Linear : Boolean;
      --  Laid out as one fixed page (rendition:layout pre-paginated), not
      --  reflowed.
      Fixed : Boolean := False;
      Side : Spread_Side := Any_Side;
      Spread : Spread_Rule := Spread_Auto;
      --  Its itemref's CFI step, twice its place among the spine's element
      --  children, and its idref.
      Step : Positive := 2;
      Idref : Text;
   end record;
   package Chapters is new Ada.Containers.Vectors (Positive, Chapter);

   type Publication is record
      ID : Types.Publication_ID := [others => 0];
      Package_Path, Version, Title, Creator, Language, Identifier : Text;
      Navigation, NCX : Text;
      RTL : Boolean := False;
      --  The package's rendition:layout is pre-paginated, and the size its
      --  rendition:viewport gives fixed pages without one of their own
      --  (zero when it gives none).
      Fixed_Default : Boolean := False;
      Spread_Default : Spread_Rule := Spread_Auto;
      Viewport_Width, Viewport_Height : Natural := 0;
      --  The rendition read: the place of its rootfile among the container's
      --  package rootfiles, and how many others it lists. It is the one
      --  Multiple-Rendition selection chooses (Load), or where that one does
      --  not load, the first that does.
      Rendition : Positive := 1;
      Alternatives : Natural := 0;
      Missing_Images : Natural := 0;
      Manifest : Manifest_Maps.Map;
      Spine : Chapters.Vector;
      --  The spine's CFI step, twice its place among the package's element
      --  children (6 after metadata and manifest).
      Spine_Step : Positive := 6;
      UUID : Text;  --  The first urn:uuid identifier, the unique one first: Adobe's key.
   end record;

   --  The width and height in CSS pixels a viewport declaration gives
   --  ("width=1200, height=1600", as the content of a viewport meta or a
   --  rendition:viewport); zero for one it does not give as a number.
   procedure Parse_Viewport (Content : String; Width, Height : out Natural);

   --  Whether a manifest media type names an image: Books decodes whatever
   --  image its bytes hold that Imagelib reads (PNG, JPEG, GIF, WebP, SVG,
   --  TIFF, BMP, ICO, PNM and XPM).
   function Is_Image (Media_Type : String) return Boolean is
     (Media_Type'Length > 6 and then Media_Type (Media_Type'First .. Media_Type'First + 5) = "image/");

   --  Whether a manifest media type names a font face Books may load.
   function Is_Font (Media_Type : String) return Boolean is
     (Media_Type in "font/ttf" | "font/otf" | "font/sfnt" | "application/vnd.ms-opentype" | "application/font-sfnt"
        | "application/x-font-ttf" | "application/x-font-truetype" | "application/x-font-otf"
        | "application/x-font-opentype" | "font/woff" | "font/woff2" | "application/font-woff"
        | "application/font-woff2" | "application/x-font-woff");

   --  Undo the obfuscation the manifest records for the resource at Path:
   --  XOR the first 1040 bytes with the SHA-1 of the unique identifier less
   --  its white space (IDPF), or the first 1024 with the bytes of the UUID
   --  (Adobe). Valid is False for an Adobe font without a UUID identifier.
   procedure Deobfuscate (P : Publication; Path : Text; Data : in out String; Valid : out Boolean);

   --  Build an independent snapshot of metadata and reading order.
   --  The caller keeps Book for lazy resource reads. A failure clears Result.
   --  Status is Encrypted when META-INF/encryption.xml encrypts anything but
   --  font faces of the manifest with a font obfuscation algorithm.
   --  With several renditions, the one EPUB Multiple-Rendition Publications
   --  1.1 selects (its section 4.5): the rootfiles from the last back to the
   --  first, the first one all of whose selection attributes hold, else the
   --  first. rendition:media holds where the query does at Viewport's width
   --  and scale, and rendition:language where Language (a BCP 47 range, ""
   --  for no preference) matches it by basic filtering; Books keeps no
   --  layout or access-mode preference, so those are left out, as label is.
   --  A rootfile with none of these to hold is not selected.
   procedure Load
     (Book : in out Containers.Source; Stop : Jobs.Cancellation;
      Result : out Publication; Status : out Errors.Code; Allow_Missing_Images : Boolean := False;
      Viewport : Styles.Preferences := (others => <>); Language : String := "");

   --  Whether Tag (rendition:language) matches the language range Want, as
   --  RFC 4647 basic filtering: the same, or Want followed by a hyphen,
   --  letter case aside.
   function Language_Matches (Tag, Want : String) return Boolean;
end Books.Publications;
