# Format support

The executable checks packages and displays a subset of reflowable EPUB. It makes no reading-system conformance claim.

| Input | Current behavior |
|---|---|
| OCF | Requires an uncompressed mimetype with data at offset 38 and the exact 20 bytes application/epub+zip. Requires META-INF/container.xml. A zipped Apple Books package, every entry inside one <title>.epub/ folder that holds an uncompressed mimetype and no mimetype at the root, opens with that folder as the root, its mimetype anywhere in the archive; entries a tool such as Calibre adds under a root META-INF/ are left out, and any other entry outside the folder rejects it. |
| ZIP | Stored and raw DEFLATE, signed data descriptors and ZIP64 end records tested. Checks CRC and expanded length when reading a resource. |
| Container | Tries up to 16 OPF candidates in listed order. Reports other candidates in the model. |
| XML | UTF-8 and BOM-marked UTF-16LE/BE, namespace bindings, ASCII qualified names, comments, CDATA, predefined and numeric entities. Allows plain HTML and the exact XHTML 1.1, XHTML 1.0 Strict, XHTML 1.0 Transitional and NCX 2005-1 declarations as inert syntax. A document declaring one of the XHTML DTDs may use the 252 named character entities they define (the HTML 4 set, such as &nbsp; and &ndash;), from a built-in table; without such a declaration only the predefined and numeric entities are defined. Rejects entity declarations. No schema validation, full XML declaration validation, or general XML name support. |
| OPF | Package versions 2.0 and 3.0, first title/creator/language, declared identifier, local manifest, XHTML fallback, ordered occurrences, linear flags and RTL. The checker requires local resources. Reading mode reports missing optional images and permits alt fallback. |
| Navigation | EPUB 3 navigation and NCX, ordered nested contents and spine fallback. Internal links resolve local fragments. |
| Fixed layout | Rejects declared pre-paginated packages and spine overrides, including mixed layouts. |
| Encryption | Rejects encrypted ZIP entries. META-INF/encryption.xml may only obfuscate font faces of the manifest with the IDPF algorithm (http://www.idpf.org/2008/embedding: the first 1040 bytes XOR the SHA-1 of the unique identifier less white space) or Adobe's (http://ns.adobe.com/pdf/enc#RC: the first 1024 bytes XOR the bytes of the first urn:uuid identifier); Books undoes it when it loads the face. Any other algorithm or an EncryptedKey, as DRM such as Apple FairPlay, Adobe ADEPT or Readium LCP uses, rejects the book as DRM-protected (error.drm), checked before container.xml or the package is read, since a protected book's other files need not parse. An obfuscated manifest resource that is no font rejects it as encrypted. |

The checker accepts a restricted subset of valid books. Script execution and remote resource
retrieval are disabled. HTTP(S) hyperlinks require confirmation. English and German diagnostic catalogues are included.

## Reading support

- XHTML mixed content, headings, paragraphs, links, notes, preformatted text, lists and
  simple tables contribute logical text. Left-to-right rows use a grid of equal columns when their cells fit: colspan widens a cell over several columns and rowspan keeps its column taken in the rows below, whose cells move past it. Rows that do not fit wrap as text. Local images of any image/* media type are decoded by Imagelib, whose detection of the bytes decides the format: PNG, JPEG, GIF, WebP and SVG (EPUB's core image types) and TIFF, BMP, ICO, PNM and XPM. Bytes Imagelib does not recognize, or cannot decode, fall back to the alt text.
- A bounded subset of embedded, linked and inline CSS controls sizes, line spacing,
  alignment, margins, indentation, whitespace, page breaks and decorations. The first named family can use a local
  TTF, OTF, WOFF or WOFF2 face, unpacked through Shaping.Web_Fonts to at most 16 MiB; one that cannot be unpacked
  counts as unsupported and its text uses the reader font. Missing glyphs revert to the reader font.
- The reader font is the bundled DejaVu Sans. A codepoint it lacks is drawn from the host's
  fallback chain as Guikit lists it (monospace and proportional symbol faces, CJK, broad
  international faces, Hebrew, Arabic, the Noto faces of the Indic scripts, Sinhala, Thai,
  Lao, Tibetan, Myanmar, Khmer, Mongolian, Syriac, N'Ko and the scripts of Indonesia and the
  Philippines, and Windows' Nirmala UI, Leelawadee UI, Myanmar Text, Microsoft Himalaya,
  Mongolian Baiti, Javanese Text and Estrangelo Edessa), at most 48 MiB of font files. Layout and drawing resolve each
  codepoint through the same font. A codepoint no font maps draws U+FFFD.
- Glyphs are packed into one 2048 by 1536 atlas. When it is full it is emptied and packed
  again, so a page with many distinct glyphs, such as CJK text, never draws U+FFFD for
  want of room; a frame that empties it is drawn again from the refilled atlas. Only a
  single frame whose own glyphs fill the atlas draws its earliest glyphs wrongly.
- Pair kerning comes from the drawing font's GPOS 'kern' feature or its legacy kern table, as
  Textrender reads it. It applies between neighbouring grapheme clusters drawn from one face
  at one size, weight, slant and baseline, across text nodes, in measurement as in placement,
  and in either direction: a pair is looked up in stored order and widens its visually left
  glyph. A cluster kerns by its last spacing character; a ligature by its glyph, after
  substitution. In reordered lines, visual neighbours of one direction run kern by their base
  glyphs, Arabic by the presentation forms drawn; measurement kerns the stored letters. Pairs
  that straddle a direction change are separate runs and do not kern, as in HarfBuzz.
  Publisher faces kern from pairs read while the face is loaded, for neighbours that occur in
  its text, at most 8192 pairs a face.
- Combining marks the font attaches through GPOS 'mark', 'abvm' and 'blwm' (mark-to-base,
  mark-to-ligature) and 'mkmk' (mark-to-mark) anchors take no width and sit on their base, or
  on the previous mark, at the font's offset. Marks the font does not attach keep their own
  advance. Pair adjustments also come from the 'dist' feature.
- Complex scripts drawn from the reader font, a host fallback face or a publisher face are
  shaped in that face, in every paragraph, as HarfBuzz shapes them (Books.Complex_Scripts picks
  the shaper):
  - Indic (Devanagari, Bengali, Gurmukhi, Gujarati, Oriya, Tamil, Telugu, Kannada, Malayalam)
    and Sinhala by Shaping.Indic: syllables, reph and pre-base matra reordering, the basic and
    presentation GSUB features of the face's dev2-style or older script record, and a dotted
    circle for a stray mark.
  - Arabic, Syriac, N'Ko and Mandaic by Shaping.Arabic: joining forms from the Unicode joining
    types, then the face's isol, fina, medi, init, rlig and ligature features.
  - Khmer and Myanmar by Shaping.USE_Engine's Khmer and Myanmar shapers: coeng ro and pre-base
    vowels moved to the syllable's start, Khmer's split vowels, Myanmar's kinzi after the base
    and medial ra before it.
  - Tibetan, Balinese, Javanese, Sundanese, Tai Tham, Batak, Mongolian, Chakma and some seventy
    more scripts by Shaping.USE_Engine's Universal Shaping Engine.
  Each syllable, or each Arabic grapheme or ligature, is one cluster for wrapping and
  selection. Its glyphs are placed by the face's own GPOS (Shaping.Positioning: single, pair,
  cursive, mark-to-base, mark-to-ligature on the component the mark followed, mark-to-mark,
  contextual and chained contextual lookups), drawn by index from that face, and right to left
  in a right-to-left run. A publisher face's bytes are kept for this when its text has such
  runs, and its glyphs are drawn only when all of them were rasterized. Korean is shaped
  with Shaping.Hangul: decomposed jamo, as macOS writes them, compose into the face's
  syllable, and Old Hangul jamo form theirs through the face's ljmo, vjmo and tjmo. Korean
  comes from the host's Korean face (Droid Sans Fallback, Nanum Gothic or Un Dotum on Linux,
  Apple SD Gothic Neo, Malgun Gothic); Old Hangul draws only in one that has its jamo, such
  as Malgun Gothic, not in Droid Sans Fallback. Not shaped: Thai and Lao beyond the face's
  default features. A Hangul tone mark moves before its syllable, where it is written.
- Chapter layout uses measured advances, Unicode grapheme and line boundaries
  and Guikit bidi ordering. In paragraphs without bidi layout, runs of letters of one script (Latin
  with its supplements and extensions, Greek, Cyrillic) in one node of the bundled face are
  shaped with the face's liga, clig and rlig ligatures under that script's OpenType record (or
  DFLT), in chunks of up to 256 letters. Other right-to-left text (Hebrew, and Arabic a face
  cannot shape) takes its order and any joining and lam-alef forms from Guikit's bidi layout
  and presentation forms.
  Selection and wrapping preserve each substituted glyph's full source range. Spreads pair adjacent pages within one chapter,
  reverse placement for RTL and collapse on narrow windows. Continuous mode uses the wheel delta and runs on from one linear chapter into the next: when a chapter's first or last page is in view, the neighbouring chapter is laid out in the background, drawn below the last page, and adopted without waiting once the scroll reaches it. Until it is ready, or when it cannot be read, scrolling past the boundary moves to the adjacent chapter as before. Publisher fonts of the chapter shown ahead are drawn in the bundled face until it is adopted.
- Search covers the primary reading order and checks the current chapter first.
  Unicode uppercase mapping and NFC normalization preserve original match ranges. Selection follows logical order across linear chapters.
  History is session-local. Position, bookmarks, highlights and notes use versioned JSON.
  The results list includes up to 100 matches in primary reading order.

## CSS subset

| Input | Behavior |
|---|---|
| Sheets | XHTML style, linked and inline styles, local imports with cycle detection, @charset, @namespace prefixes. External URLs are blocked. Escapes decode everywhere: an escaped character that would be syntax (`.a\:b`) is taken literally. |
| Media and supports | Query lists of `all`, `screen`, `only`, `not` and `and` with width, min-width and max-width (an em is 16 CSS pixels), range syntax for width (`400px <= width < 60em`), resolution, color, monochrome and grid. print, speech and other device types are false; height, orientation, aspect ratio and user preferences are features the reader does not know, false. A malformed query is false, negated or not. `@supports` takes declarations Books applies and `selector()`, with not, and, or and parentheses. |
| Selectors | Type, universal, class, ID and namespaced type (`svg\|rect`, `*\|p`); attributes by presence, `=`, `~=`, `\|=`, `^=`, `$=` and `*=`, with the `i` and `s` flags and namespaces (`[epub\|type~=noteref]`); descendant, child, adjacent and general sibling combinators. Pseudo-classes: first-, last-, only- and nth-child, nth-last-child, the -of-type forms, empty, root, link, any-link, lang(), and not(), is() and where() of complex selector lists (`p:not(div p)`, `:is(section > p)`); a relative selector such as `> p` inside them is invalid. has() takes relative selector lists (`div:has(> img)`, `h2:has(+ p)`, `:has(~ ul li)`); a :has inside :has is invalid, and past 2,000,000 element visits in a chapter :has matches nothing. State pseudo-classes such as hover and visited never match. Specificity follows Selectors 4 (:is, :not and :has weigh their heaviest argument, :where nothing). A rule with an unknown pseudo-class, or a pseudo-element other than those under generated content, is dropped. |
| Cascade | HTML defaults, publisher specificity and source order, inline styles, important, initial, inherit and unset. P disables publisher CSS. |
| Lengths | px, pt at 96 dpi, em relative to the computed size or parent for font-size, rem relative to the reader base size, percentages of the reader column for boxes and of parent size for font-size. Unitless line-height is a multiplier. |
| Typography | Size, line-height, italic, alignment, indent, direction, whitespace, underline and strike. vertical-align baseline, sub, super, lengths and percentages of the line height; sub and sup shifts accumulate when nested, and a row makes room for its tallest and deepest glyph on one shared baseline. Other vertical-align keywords keep the parent's baseline. Justification and nowrap are approximate. |
| Geometry | Block, inline and hidden, shorthand and individual margins and padding, page breaks: break-before and break-after (and the page-break- forms) force one for always, page, left, right, recto and verso, and avoid one for avoid and avoid-page; headings avoid one after them. A block whose page break is avoided against the block before it moves that block to its page when both fit there, margin kept. Paragraphs and block boxes with break-inside: avoid (and avoid-page) that would split start the next page instead when they fit there whole; a margin a page break dropped inside a moved box stays dropped. Positive integer widows and orphans inherit and default to two. The paginator honors those counts at the first and last split where space permits. Floating point positions round to integer pixels for rectangles. |
| Generated content | ::before, ::after, ::first-letter, ::first-line (and their one-colon forms) and ::marker at the end of a selector. content takes strings, counter() and counters() in any list-style-type, attr(), open-quote, close-quote, no-open-quote and no-close-quote; url() an image of the publication, resolved against its style sheet and drawn on its own line like the book's images (a reference out of the publication generates nothing; image() and gradients nothing), normal and none no box. quotes takes auto (curly double, then single quotes) or pairs of strings. Counters follow CSS Lists: counter-reset, counter-increment and counter-set of any name on elements and pseudo-elements, scoped to the element's children and later siblings, with lists resetting list-item (ol from its start) and list items incrementing it. ::first-letter styles the first letter of the element's first text with the punctuation before it. A list item's ::marker takes color, font-size and content (none hides it, normal keeps the list style's marker). Generated text is part of the chapter's text: search finds it, selection and copying include it, and positions in the chapter count it. A block's ::first-line restyles the text of its first line (color, font-size, font-weight, font-style, text-transform, small caps, letter- and word-spacing, underline and line-through) where that text inherits them from the block, and the line breaks for those sizes; a line of complex-script text Books shapes keeps its style. Other pseudo-elements drop their rule; ::marker's other properties are ignored. |
| Text | text-transform uppercase, lowercase and capitalize with Unicode 15's full case mapping (ß to SS, ligatures such as ﬁ titlecased to Fi, capital sigma to its final form at a word's end; full-width and full-size-kana read and ignored); font-variant and font-variant-caps small-caps and all-small-caps, petite caps as small caps, drawn as capitals at 0.78 of the size; letter-spacing and word-spacing in lengths. All of them change only what is drawn: search, selection and copying keep the publication's text, and text they apply to is not shaped into ligatures. |
| Fonts | Up to 32 @font-face rules; their src lists take the first url() inside the publication whose format() is absent or one Books reads (TrueType, OpenType, WOFF, WOFF2, their variations forms); local() is never used. A face covers one weight or a range (`100 900`), upright or italic (oblique counts as italic), and the codepoints of its unicode-range (`U+0041-005A`, `U+4??`, up to 256 ranges; an invalid list covers every codepoint). Selection follows CSS font matching, per character: the first family of font-family with a face of the wanted style that covers the character, of those the nearest weight in CSS's order; a generic family, or none matching, gives the reader's font. A family without an italic face draws its italics with each upright face slanted, as font-synthesis' default asks; the reader's font is slanted the same way. A text whose characters fall to different faces is split where the face changes, so kerning stops there. Bold text in a face lighter than semibold, or in the reader's font, is drawn bolder with a second slightly offset glyph. font shorthand (style, weight, size, line-height, families; variant and stretch read and ignored), size keywords xx-small to xxx-large, smaller and larger, relative bolder and lighter, weights 1 to 1000 clamped to 100 .. 900. |
| Appearance | Colors: the 148 CSS named colors, hex of 3, 4, 6 or 8 digits, rgb(), rgba(), hsl() and hsla() in comma and space syntax; each maps to the nearest Guikit palette role, a color less than a quarter opaque counts as none, and text too close to the page's own contrast keeps the theme's. The high-contrast theme overrides publisher colors. Borders side by side: border, border-top .. border-left, border-width and border-style with one to four values, and border-color with one to four values, and the per-side width, style and color properties; thin, medium and thick. A side draws only when its style is not none or hidden: solid, dotted, dashed (pieces of three widths with gaps of two) and double (two lines of a third each, from three pixels wide) as named; groove, ridge, inset and outset shaded in two tones, the side's color and its palette tint (a muted tone and the border color for an uncolored border): inset darkens the top and left, outset the bottom and right, groove and ridge each side's outer or inner half. Each side's color goes through the palette (currentcolor and an unset color take the theme's). A block box's border is drawn whole, sliced at page edges; an inline box draws its left border on its first line and its right on its last. Background tints apply per line. |
| Display scale | Book content is laid out in device pixels at the window system's display scale (a framebuffer larger than the window, or the content scale of a scaled X11, Wayland or Windows display): px and pt lengths, the base size and images' natural sizes are multiplied by it, and media queries compare CSS pixels. Moving to a display with another scale restyles the open book. The toolbar, tabs, panels, lists, prompts and status lines scale with it too: their sizes, label text and the pointer areas that hit-test them. |
| Boxes | Margins, padding and borders of nested block boxes apply where each box starts and ends; vertical margins collapse with adjacent and nested margins unless padding or a border separates them, and are dropped at the top of a page. A block box's background and border are drawn once over its padding. A box over several pages is sliced by default: its part on each page reaches that page's edges, with the top border on its first page and the bottom on its last. box-decoration-break: clone (and -webkit-box-decoration-break) gives each page's part the box's own padding and all four borders, reserving them at the page's bottom and repeating them at the next page's top. Glyphs, backgrounds, borders, marks, selections and text decorations are clipped to their page's column and text area. |
| Lists and tables | Markers disc, circle, square, decimal, decimal-leading-zero, lower- and upper-roman (1 to 3999), lower- and upper-alpha or -latin, lower-greek, a string, and none; list-style sets the type (position and image are read and ignored, markers sit outside). The list-item counter follows HTML and CSS Lists: ol start and reversed, li value, and counter-reset, counter-increment and counter-set of list-item; other counters are read and ignored. Rows of up to 32 columns, with colspan and rowspan, each row one line. Columns are sized by their content as CSS's automatic table layout does: each column's widest line and widest word, a cell's CSS width, spanning cells widening the columns they span; the columns share the row's width in proportion to their widest lines, or between word and line widths when those do not all fit. A row whose cells do not fit their columns on one line, or a bidi row, wraps as text. |
| Floats | float: left, right, inline-start and inline-end (as in left-to-right text) on block boxes, images and inline elements, which become block boxes; none inside tables. A float is laid out at its side of the page, below floats that leave it no room, with its own width or, without one, shrunk to its content; the lines after it are shortened beside it, and a line with no room for its first word moves below it. clear: left, right and both move a box below the floats of that side on its page. A float that runs past its page continues on the next, where the text after it starts at the page's top beside its last part. A float inside a float is laid out as a block, a float that starts inside a line starts a new line, and inline-start and inline-end ignore the text's direction. |
| Columns | column-count, column-width and the columns shorthand lay a block box's content out in columns of its content box: column-count of them, or as many of column-width as fit (at most column-count), column-gap (normal is 1em) apart. A full column goes on in the next and the last on the next page, where the columns start again at the top; on the box's last page its columns are balanced (column-fill: balance), or filled in order with column-fill: auto. break-before and break-after: column start the next column, and balancing keeps them there. column-span: all ends the columns above a box, which takes the whole width, and they start again below it. column-rule, column-rule-width, -style and -color draw a solid rule between columns with content. Columns inside a float or inside columns, and floats inside columns, are laid out as blocks; widows, orphans and break-inside: avoid are not applied inside columns, and a box with a background inside columns is drawn over the columns it runs into. |
| Missing or restricted | CSS Regions, which browsers dropped. |

Unsupported syntax can increment chapter diagnostics or leave rules unmatched. Invalid dimensions and unsupported display values
leave earlier valid declarations in place. Full CSS conformance is unverified.
