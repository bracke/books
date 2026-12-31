# Dependency audit

Linux x86_64, 2026-12-22. HEADs from local sibling checkouts. Archive, Files and Guikit
pin gnat_native 15.2.1. Books uses that release in all three manifests. Its gnatls reports
15.2.0 from the gnat_native_15.2.1 toolchain directory. All build profiles default to development.

| Owner | HEAD | Inspected capability and boundary |
|---|---|---|
| archive | 100d26e | T02 Archive.Archives.Byte_Sources and Archive.Archives.Readers.Zip.Index_Source with Max_Resident, Resident_Bytes and Stream_Payload_Source, CRC and DEFLATE completion. Reads through the book's own descriptor. Inflate results sized by their length (100d26e). |
| files | 783b05a936094021eaf86871658b23d370cc14ee | Companion app settings and packaging conventions. |
| guikit | 35a0e06 | Accessibility_Detail, Session.Publish with details, Next_Text_Request and Announce (35a0e06). Fonts.Text_Families for the reading font, Draw.Replace_Palette for the sepia theme (e6d921f). Device_Memory, counting the renderers' GPU memory within Limits.Device_Memory (66d17b4), swapchain images and what the driver reports of its own (c3dcc6a), not read on CPU devices, whose memory is the process's own (8037aa3). The overlay's stacking levels, each drawn whole over the ones below (775fd03). Images up to 2048 pixels a side in the icon atlas, which has its own 32 MiB budget (c3fbd9c). Fonts lists the host's Korean faces (4d658b2). Glfw.Open_Requests takes Finder's open-document event on macOS (54b3165). T03 Bidi.Resolve_Levels, Visual_Order, Lay_Out. Fonts.Fallback_Font_Paths lists the host fallback chain, with the Noto Sans Indic faces (247380d) and those of Sinhala, Khmer, Myanmar, Tibetan and the other complex scripts (21b8f0c). Draw.Glyph_Command has positioned atlas quads. Icon_Command accepts shared pixels and aspect-specific dimensions. Clip_Bottom alone is insufficient for arbitrary page clips. Text.Build_Glyphs uses cells. |
| textrender | 3f6ccd7 | T03 Fonts.Load_From_Memory, Ascent, Descent, Advance_Width, Glyph_Index_Of, Kerning, Mark_Offset and Rasterizer.Rasterize_Glyph. Renderer Add_Fallback_Font, Can_Draw, Font_Index_For, Glyph_Index_For, Kerning, Kerning_By_Index (GPOS pair adjustment or legacy kern, 6c8ad5e), Mark_Offset (GPOS mark attachment, e7b8c09; abvm, blwm and dist, 0e904e5), Font_Path (a106576), Get_Glyph_By_Index from any font of the chain, and Cursive (GPOS curs anchors, 3f6ccd7). |
| shaping | 400097f | Hangul shapes Korean, Old Hangul jamo included (9b61e42), tone marks before their syllable (f8e51d1). Font tables are looked up in place, not copied per call (debdcc7, 400097f): Test_Stress's 20-second layout limit relies on it. T03 Faces.From_Owned_Bytes copies validated bytes. Shape_Bounded maps nominal glyphs and variation selectors, assigns advances and reverses RTL output. It applies liga, clig and rlig ligatures on left-to-right runs under the run's script record, DFLT or latn (9f39744). Indic.Shape shapes Devanagari to Malayalam syllables (7ccabce); Arabic.Shape gives Arabic its joining forms and GSUB features (19c0713). Positioning.Position applies the face's GPOS, contextual lookups included (04e95fd). USE_Engine.Shape shapes the Universal Shaping Engine's scripts (07dd81c) and Khmer and Myanmar, and shapers give each glyph its Ligature_Part (10198e4). Web_Fonts.To_SFNT unpacks WOFF and WOFF2 faces, WOFF2 glyf, loca and hmtx transforms included (d0dc203). |
| imagelib | 2593e25 | T09 Detect and Decode from bytes with limits and straight RGBA; an SVG drawing's links where they are drawn (a83a633), links inside text and each link's name (2593e25). |
| zlib | c6cee13 | Deflate_Raw for fixtures. Archive owns ZIP inflation. Brotli (c6cee13) decodes WOFF2 font data, through Shaping.Web_Fonts. |
| cryptolib | 2e5c415f65fd49c2a496c97813740fa9b83e02fa | Hashes.Initialize_SHA256, Update and Finalize on stream elements. SHA1 available. Checksums.CRC32 for fixtures. |
| hostkit | 7cd5164 | Appearance for the system theme (7cd5164). T14 Fs and Resources.Beside_Executable, desktop entries. No portable chooser confirmed. Archive uses its own path dialog. Host URL launch unverified. Memory_Ceiling and Allocations.Usable_Size for Books.Memory and Books.Heap (d7c2578), with the Windows and macOS fixes CI found (6fd660a). Memory_Footprint for Books.Heap where the host will not hold the ceiling (42a66be, 6ff2e37), Foreign_Allocations asking before each C allocation on macOS (693a03a), Give_Back (671d7a2), with the macOS fork, zone and probe fixes CI found and Refusal (2c43e68). |
| a11ykit | 50857c1 | Node text, heading levels, values, text requests (Next_Text_Request) and Announce (b20fe04); the text served over AT-SPI on Linux, as TextPattern on Windows and as the NSAccessibility text attributes on macOS (50857c1); announcements on all three hosts. T19 Guikit.Accessibility converts frame nodes and handles requests. |
| i18n | 7e942449656da48f208d2982eea7b31a7e1fbe73 | Segmentation returns one-based UTF-8 byte boundaries. Data_Store needs segmentation.i18ndata. Normalization and casing require data packaging. |
| messages | 08984eeed9ff7252c36844522d6ec8ca3a31f59a | Program_Catalog and Program_Locale provide CLI language fallback. |
| humanize | 60c99ebd3d4080e92b8455fba47adc9c50f19fc3 | Locale-specific file sizes in sibling apps. No runtime use here. |
| tomllib | e79115f9a823e14435e8bee077cec7fa68f5c1be | T16 Parsers.Parse and Serializers for typed TOML documents. Cap bytes before parsing. |
| jsonlib | 24a1b18a7be19bb65725d8114c4f069658ced614 | T16 strict Parsers.Parse with depth and duplicate policies, Serializers.To_String. Backup recovery tested. |
| regexp | 1925917d84e16a7a8890df8a1668b45c69a2ac55 | Optional and unused. |
| project_tools | f52d6857c2fb7da97329105a1d34769b1e479d25 | Processes.Run, Capture, Files and Gcov. |
| giflib | 7dd79761a619c719c89c622e2d913cd95ddd8231 | Imagelib codec dependency. |
| jpeglib | 55dd4db3a7fd2a987b34c0ed3d7b122c1c438d7a | Imagelib codec dependency. |

The trees were live. The project_tools checkout advanced to
7cecd4c5e996ae3e53ae3947f5511d8aef7400cc during validation. Local modifications were observed in zlib compression sources,
project_tools gcov handling and unused regexp. HEADs alone cannot reproduce those changes.
The Archive projection compiles ZIP units from the sibling checkout. Books links the full
Guikit and Hostkit projects. Guikit supplies bidi processing, draw commands and Vulkan
submissions. Hostkit supplies input streams, resource paths, host detection and locale.

## Remaining shared work

* T02 uses the bounded, cancellable Index_File overload added in Archive c860cd2.
  Books reads the book through Zip.Index_Source and Zip.Stream_Payload_Source, over its own
  open descriptor as an Archive.Archives.Byte_Sources.Byte_Source, on every host.
* T03 uses the default Latin language system and explicit liga. The probe checks the
  DejaVu Sans fi glyph ID and a restricted cluster range. Full GSUB and GPOS remain open. Guikit Arabic presentation forms work on a pair of beh letters.
  This does not establish general Arabic shaping. Candidate verification set before layout
  is Latin with marks and ligatures, Hebrew mixed with Latin, Arabic and Devanagari.
  No script set is certified. Guikit needs proportional run integration, rectangular
  clipping and hit mapping. GLFW drop, content scale, window teardown, and accessibility
  have only been inspected in source or sibling tests.
* T05 found Imagelib.Codecs.SVG.XML private and SVG-specific. It interprets prefixes
  directly and admits internal entities. Books.XML supports bounded mixed content and metadata.
* T14 follows Archive.Main and Archive.Application.Windows for startup, size,
  event polling and teardown. Archive.Settings stores recent paths and locale settings.
  Books uses Hostkit locks and atomic replacement for TOML preferences and JSON state.

## Notices

Books and the referenced Archive, Guikit and Textrender units use MIT OR Apache-2.0
WITH LLVM-exception. The runtime Alire dependencies zlib, cryptolib, i18n and messages
declare MIT, as do the Shaping library and the tools' project_tools dependency. AUnit 26 declares
GPL-3.0-or-later WITH GCC-exception-3.1 and is used only for testing. Preserve upstream
notices when distributing binaries. The installer uses a dedicated Linux prefix. DejaVuSans.ttf is a runtime
asset from the locally installed fonts-dejavu-core. Its Bitstream Vera notice is in
share/fonts/DejaVu-NOTICE. NotoSansArabicUI-Regular.ttf, the interface's first fallback for Arabic
script (Urdu's heh goal and yeh barree, which DejaVu Sans lacks), is from fonts-noto-core under the
SIL Open Font License 1.1, in share/fonts/Noto-NOTICE.

The segmentation, normalization and Unicode property files in share/i18n were copied from the i18n
checkout. That directory also contains its MIT license and the Unicode license from
the local CLDR distribution. Verify upstream versions before packaging.

The hyphenation patterns in share/hyphenation are the hyph-utf8 collection's plain-text files from
TeX Live 2024, unmodified: 77 pattern sets. Where a file offers several licences Books takes the MIT
licence, a BSD-style licence or a notice permitting free copying, else the LPPL, else the LGPL or
GPL; those under the GPL or LGPL alone are Czech, Slovak, Latvian, Armenian, Indonesian,
Macedonian and Serbian in Cyrillic, and Hungarian's under MPL, GPL or LGPL, of which Books takes
the LGPL. They are data files read at run time, kept as separate files with their notices. Each
file's copyright and licence notice is in share/hyphenation/LICENSES. Files that carry no licence
(Romanian, and Mongolian's second set) are not shipped, nor Thai's, whose patterns mark word breaks
drawn without a hyphen.

## Additional dependency checks

The release tree used the Textrender revision in the table. The development tree
also passed against sources identical to 3a4fba5d553f2b12c1772e40d5ad514f7910425d.
The upstream Textrender executable at this revision passed 52 tests.
Books.Embedded uses Fonts.Load_From_Memory, Lookup_Glyph, Atlases and Rasterizer.
Guikit computes texture coordinates from the pixel rectangles in the combined atlas.
Guikit palettes limit publisher color matching to predefined roles. Linux
Hostkit.Process.Open_Native spawns the opener with a single argument.

The payload includes share/licenses/COMPONENTS and the available separate license
files for the packaged components, including Imagelib's NOTICE and the Apache-2.0
license from df_vulkan. The component list identifies the shared license terms for
the sibling projects without separate license files. The final distribution audit
and verification of platform-specific dependencies remain open.
