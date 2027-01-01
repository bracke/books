with Books.Styles;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Books.Containers;
with Books.Errors;
with Books.Jobs;
with Books.Metadata;
with Books.Types;

package Books.Publications is
   use Ada.Strings.Unbounded;
   subtype Text is Unbounded_String;
   --  How a font resource is obfuscated, as META-INF/encryption.xml declares:
   --  the IDPF algorithm of EPUB 3 or Adobe's older one.
   type Obfuscation is (None, IDPF, Adobe);
   --  Locked: encrypted by DRM, so Books cannot read it.
   type Item is record
      Path, Media_Type, Properties, Fallback : Text;
      Obfuscated : Obfuscation := None;
      Locked : Boolean := False;
      --  The manifest id of its narration's SMIL document (media-overlay),
      --  "" for none.
      Overlay : Text;
   end record;
   --  The DRM META-INF/encryption.xml shows protects a book: any encryption
   --  but the two font obfuscations, or a key. Its scheme is named by what
   --  it keeps beside it (Readium LCP's license.lcpl, also named in the
   --  file, Apple FairPlay's sinf.xml, Adobe ADEPT's rights.xml), else
   --  Unnamed_DRM.
   type DRM_Scheme is (No_DRM, Unnamed_DRM, Adobe_ADEPT, Readium_LCP, Apple_FairPlay);
   --  The status a book Books cannot open for it is refused with.
   function Refusal (Scheme : DRM_Scheme) return Errors.Code is
     (case Scheme is
         when Adobe_ADEPT => Errors.DRM_Adobe,
         when Readium_LCP => Errors.DRM_LCP,
         when Apple_FairPlay => Errors.DRM_Apple,
         when No_DRM | Unnamed_DRM => Errors.DRM_Protected);
   function Scheme_Name (Scheme : DRM_Scheme) return String is
     (case Scheme is
         when Adobe_ADEPT => "Adobe ADEPT",
         when Readium_LCP => "Readium LCP",
         when Apple_FairPlay => "Apple FairPlay",
         when No_DRM | Unnamed_DRM => "");
   package Manifest_Maps is new Ada.Containers.Ordered_Maps (Text, Item);
   --  Which page of a spread a fixed page takes (page-spread-left, -right
   --  or -center), and when its pages are shown in spreads
   --  (rendition:spread): auto and both always, landscape in a landscape
   --  window, none never.
   type Spread_Side is (Any_Side, Left_Side, Right_Side, Center_Side);
   type Spread_Rule is (Spread_Auto, Spread_None, Spread_Landscape, Spread_Both);

   --  A package rootfile of the container: its path, and its rendition
   --  selection attributes (Has_ for each one given).
   type Rootfile is record
      Path, Media, Language : Text;
      Has_Media, Has_Language : Boolean := False;
   end record;
   package Rootfiles is new Ada.Containers.Vectors (Positive, Rootfile);
   --  One location of a rendition mapping document's point (a ul): in the
   --  rendition whose package is Rendition, the content document Path at
   --  Fragment; Path is "" where the location is a CFI into the package.
   type Map_Location is record
      Rendition, Path, Fragment : Text;
   end record;
   package Map_Locations is new Ada.Containers.Vectors (Positive, Map_Location);
   use type Map_Locations.Vector;
   package Map_Points is new Ada.Containers.Vectors (Positive, Map_Locations.Vector);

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
      --  The package's metadata as a reader shows it; Title is its main
      --  title and Creator its authors.
      Info : Books.Metadata.Book_Metadata;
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
      --  The container's package rootfiles, and the points of its rendition
      --  mapping document (empty without one, or with one Books cannot read).
      Renditions : Rootfiles.Vector;
      Mapping : Map_Points.Vector;
      Missing_Images : Natural := 0;
      Manifest : Manifest_Maps.Map;
      Spine : Chapters.Vector;
      --  The spine's CFI step, twice its place among the package's element
      --  children (6 after metadata and manifest).
      Spine_Step : Positive := 6;
      UUID : Text;  --  The first urn:uuid identifier, the unique one first: Adobe's key.
      --  The class media:active-class names, given to the element a book's
      --  narration is reading (EPUB Media Overlays 3.3 §3.4): empty for none.
      Active_Class : Text;
      --  The class media:playback-active-class names, given to the root of
      --  a chapter while its narration plays (§3.4): empty for none.
      Playing_Class : Text;
      --  The DRM protecting some of its resources (manifest items Locked),
      --  never all of its linear spine: that book is refused.
      DRM : DRM_Scheme := No_DRM;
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
   --  Whether name A comes before B as people number pages: runs of digits
   --  by their value, other characters without regard to case.
   function Before (A, B : String) return Boolean;

   procedure Load
     (Book : in out Containers.Source; Stop : Jobs.Cancellation;
      Result : out Publication; Status : out Errors.Code; Allow_Missing_Images : Boolean := False;
      Viewport : Styles.Preferences := (others => <>); Language : String := "";
      Only : Natural := 0);
   --  Only, when not zero, reads that rendition and no other.

   --  The rendition Load would select among P's renditions for Viewport and
   --  Language.
   function Selected (P : Publication; Viewport : Styles.Preferences; Language : String) return Positive;

   --  Whether Tag (rendition:language) matches the language range Want, as
   --  RFC 4647 basic filtering: the same, or Want followed by a hyphen,
   --  letter case aside.
   function Language_Matches (Tag, Want : String) return Boolean;
end Books.Publications;
