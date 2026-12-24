# Execution record

Linux x86_64, 2026-12-22. The evidence below was recorded before Books was under Git.
Its first commit, 5aace93 on github.com/bracke/books, contains the validated sources.
See DEPENDENCIES.md for sibling revisions. Mandatory owner and live-platform gates remain open. Later tasks
were exercised with headless tests and retain those dependencies for final acceptance.

| Task | Evidence | Remaining work |
|---|---|---|
| T00 | Three Alire roots, pinned compiler, executable builds and AUnit. An intentional false assertion produced one failure and exit 1, then was removed. | Broader live host probes and release tooling. |
| T01 | Checked arithmetic, diagnostic keys, typed identities, generation matching, protected cancellation, deterministic Ada fixtures, known font and notice. | Worker and state lifecycle covered below. |
| T02 | Direct Archive ZIP projection, no extraction. Tests cover stored, raw DEFLATE, signed descriptor, ZIP64 end records, checksums, truncation, duplicate names, bad offsets, encryption, method and size limits. Patched Archive checks encoded size, count, names and cancellation during indexing. The entry list Archive builds before Books trims it is bounded too: Books passes Max_Resident => Limits.Max_Index_Scan (40 MiB) to Zip.Index_File (archive fb8be97), whose tests cover it at and one byte over the bound. A zipped Apple Books package, all entries inside one <title>.epub/ folder, opens with that folder as the root; Test_Containers and Test_Documents read one, leave out a Calibre bookmarks file beside the folder, refuse a stray entry outside it, and cover a folder name longer than an outside path. The index a book keeps is capped at 16 MiB (Limits.Max_Index), each entry charged 512 bytes plus its name twice and its format metadata, and drops each entry's comment and display fields; Test_Containers rejects 3000 entries with 4000-byte names, within the entry, directory and name limits, as too large, and opens them with the budget lifted. A ZIP holding exactly one EPUB opens that EPUB, read into memory (Handles.Hold) within Limits.Max_Inner_Book and the Inner_Books budget; Test_Containers covers it beside a note and beside a __MACOSX entry, two EPUBs, no EPUB, an inner file that is no ZIP, one level only, and the budget charged and released; 7 deliberate breaks each fail a test, and one more, the bound on reads from memory, cannot be reached because Archive checks offsets against the size first. | Full ZIP64 matrix. |
| T03 | Proportional iiii 2276 vs WWWW 8100 font units. Glyph IDs, cluster offsets, combining mark, line segmentation, Hebrew order and Arabic beh joining passed. Shaping 9f39744 substitutes liga, clig and rlig under the run's script record or DFLT and preserves feature ranges; Books shapes Latin, Greek and Cyrillic runs. AUnit covers ffi hit testing and copying. | Pair kerning (Textrender 6c8ad5e) and the host fallback chain are applied in layout; Test_Reader covers kerned widths, kerning across same-face spans and not into bold, ligature pairs by glyph index, mark-to-base and mark-to-mark placement, right-to-left pairs in stored order with a generated Hebrew font, and a fallback Han glyph where the host has one; Test_Media covers publisher-face kerning and marks. Textrender e7b8c09 reads the mark anchors. Shaping 7ccabce shapes Indic syllables; Books shapes Indic runs from a fallback face (Guikit 247380d lists the Noto Indic faces) and draws them by glyph index and font (Textrender a106576 Font_Path), with abvm and blwm anchors (0e904e5); Test_Reader covers the reordered vowel sign i and the anusvara on its anchor where a Devanagari face is installed, and Shaping's tests cover the shaper with a synthetic dev2 font. Shaping 19c0713 shapes Arabic with the face's GSUB; Books shapes Arabic and Indic runs in bidi paragraphs too, and Test_Reader covers the joining forms, lam alef and their right-to-left order, and Devanagari in a Hebrew paragraph. Textrender 3f6ccd7 reads curs anchors; Books joins Arabic letters at them, and Test_Reader covers advances and rises along a chain with a generated font. Shaping 04e95fd applies contextual and chained contextual GPOS and Books places every complex run with Positioning (52196d5); Books shapes complex scripts in publisher faces whose bytes are kept (ff7e7d4), and Test_Media covers ki and Arabic joining in a book's own face. Shaping 07dd81c adds the Universal Shaping Engine (Tibetan, Balinese and some seventy more scripts, about 65 Noto fonts compared with HarfBuzz) and 10198e4 its Khmer and Myanmar shapers and marks on their ligature component; Guikit 21b8f0c lists their Noto fallback faces; Books.Complex_Scripts picks the shaper, and Test_Reader and Test_Media cover Khmer and Myanmar pre-base vowels from a fallback face and Khmer in a book's own face. Hangul is shaped (shaping 9b61e42): jamo compose into the face's syllable and Old Hangul forms through ljmo, vjmo and tjmo, matching HarfBuzz on 1,910 cases; tone marks move before their syllable (shaping f8e51d1); Korean comes from the host's Korean face (guikit 4d658b2). Unchecked by hand: Korean in the window, and Old Hangul in a face that has its jamo. |
| T04 | Descriptor-backed reads through Archive's byte-source interface (Archive.Archives.Byte_Sources), with no /proc/self/fd path, so they need only seeking and reading a descriptor Hostkit opened on Linux, macOS or Windows; Archive's tests index and stream stored, deflated, encrypted and bzip2 entries through a memory source as through the path, and fail with a wrong chunk position. Incremental SHA-256, nonblocking descriptor validation, named pipe replacement and removal checks, lazy payload validation, URI and encoded traversal tests. | Portable snapshots and aggregate metadata accounting. |
| T05 | Namespace and UTF-8/16 tests, entity rejection, OPF 2/3, metadata, fallback, dangling and duplicate IDs, repeated occurrences, RTL, and fixed layout: the package's rendition:layout and rendition:viewport, itemref overrides both ways, refining metas ignored and viewport declarations parsed (Test_Publications). Fixed pages are laid out at their viewport, scaled to fit the page area, centred and clipped to one page, fitted again on resize, fitted to the whole slot rather than the reading column, and paired in spreads by page-spread side and rendition:spread with turns by spread; absolute and relative positioning (Test_Reader); inline SVG drawn, an image directly and any other drawing by Imagelib with the publication's images embedded (Test_Media). A book whose META-INF/encryption.xml names a key or any algorithm but the two font obfuscations is refused as DRM-protected (Errors.DRM_Protected, error.drm) before container.xml or the package is read; Test_Publications covers it with an unreadable package, and fails with the check moved behind it. On 2026-12-23 all 34 protected books of a local library were refused with the DRM message, where before they got the encrypted-ZIP or invalid-XML messages. | Restricted metadata parser. Mixed layouts and encryption other than font obfuscation are rejected. Multi-rendition corpus validation outstanding. |
| T06 | AUnit exercises nested nav and NCX, broken targets and spine fallback. | Larger corpus and complete diagnostics. |
| T07 | Mixed XHTML, text order, IDs, hidden content, links, notes, tables, lists and alt text. Malformed opening XHTML advances to the next readable occurrence with a notice. Documents declaring an XHTML 1.1 or 1.0 DTD may use its 252 named character entities (Books.XML.Entities); Test_XML covers them in text and attributes, the table's first and last names, case, an undefined name and their absence without the DTD. On 2026-12-23 this let a local EPUB 2 book that uses &nbsp; and &ndash; load all 58 chapters, of which 50 were refused before. | Semantic and hostile-input coverage is partial. |
| T08 | Bounded local imports, cascade and global keywords. Selectors 4 structure: attribute operators and flags, namespaces, the child and type position pseudo-classes, and complex selectors inside :is, :not and :where. Media query lists with ranges, @supports and @namespace. CSS font matching with family lists, weight ranges and 32 faces; the font shorthand and size keywords. Every CSS color syntax. Borders per side with widths, styles (dotted, dashed and double drawn) and colors. All list markers and the list-item counter. Table columns sized by content. Avoided page breaks keeping headings with their text. text-transform and small caps with full case mapping, letter- and word-spacing. Shaded groove, ridge, inset and outset borders. ::before, ::after and ::first-letter with content (strings, counter(), counters(), attr(), quotes), quotes and counters of any name, inserted into the tree as elements. :has() with relative selectors under a visit budget. unicode-range, splitting a text where its characters' faces change. Synthesized italics (slanted copies of upright book faces), ::marker color, size and content, images in content, and ::first-line restyling and re-breaking a block's first line. Floats: left and right floats of boxes, images and inline elements (drop caps) with text wrapping beside them, shrink-to-content widths, clear, and floats split across pages. Multi-column layout: column-count and -width, gaps, balancing, column-fill: auto, column breaks, column-span: all and column rules. Floats inside columns, placed in their column and going on in the next; absolutely positioned boxes inside others; each stacking layer drawn whole over the one below (guikit's overlay levels); links in inline SVG drawings followed where Imagelib places them. Fragmentation: break-inside: avoid on block boxes, sliced boxes reaching each page edge they cross, and box-decoration-break: clone repeating padding and borders on every page. Test_Documents, Test_Media and Test_Reader cover each, each with a mutation that fails them (2026-12-23); check_all, coverage (90.71%), the Books.Limits flow and proof, and --check and the live smoke on two CSS test books pass. | CSS Regions: flow-into and flow-from move a named flow's content into its first region, laid out on in the flow's next regions where a first layout pass found them, with region breaks; Test_Reader covers a flow over two regions, a region break in both forms, the last region growing onto the next page, one region taller than its content, flows without a region, prefixed properties and relatively positioned boxes around both regions; Test_CFI keeps the flow's CFI steps those of the book. 20 deliberate breaks each fail a test. Columns with floats on their last page are balanced over extra layout passes (Layout.Reflow_Regions bisects their height); Test_Reader covers a float with cleared text, six lines beside a float, a float on the columns' second page and column-fill: auto keeping them filled; 7 deliberate breaks each fail a test. In-flow blocks take width, min-width, max-width (lengths and percentages of their containing block), box-sizing and auto margins; Test_Reader covers centering, a right-aligned percentage, max-width, min-width over width, both box-sizing values, a percentage of an enclosing block and of a column, width: auto, a paragraph's own width, a block wider than its containing block and a float; 12 deliberate breaks each fail a test, and two more change nothing (a float's width is already its column there, and the cascade keeps only a block's last margin-left). Boxes going on in another column or region are drawn as a slice in each (Layout.Fragments): Test_Reader checks the slices' number, place and width in balanced and filled columns and in a narrower region, a box around a holding region and text after a flow that went on to the next page; 15 deliberate breaks fail a test, one more is equivalent. Nobody has looked at the new styling in the real window. |
| T09 | DejaVu Sans, local @font-face selection and rasterization, local images in every format Imagelib decodes (PNG, JPEG, GIF, WebP, SVG, TIFF, BMP, ICO, PNM, XPM; the bytes decide), alt fallback and missing-image warning. Tested PNG, JPEG, GIF, SVG, PNM, BMP, XPM, a PNG declared as WebP, bad image bytes and image fit. IDPF and Adobe font obfuscation: Test_Publications covers accepted and rejected encryption.xml documents and the Adobe key and span; Test_Media draws an IDPF-obfuscated DejaVu Sans as the plain face, and not without encryption.xml. WOFF and WOFF2 faces (font/woff, font/woff2 and the application/ aliases) are unpacked through Shaping.Web_Fonts after any de-obfuscation: Test_Media draws DejaVu Sans packed as WOFF and as WOFF2 as the plain face and falls back for a truncated WOFF2, and fails with unpacking turned off. On 2026-12-23 a book with Roboto Slab WOFF2 and Lato WOFF faces opened with both faces used and passed the live smoke. The same smoke found that a frame with any book face failed in a real window (VULKAN_ATLAS_TEXTURE_CREATE_FAILED): the 2048 by 2048 application atlas and the 512-row book-font sheet exceeded guikit's 4 MiB upload limit. The application atlas is now 1536 rows, and Test_Media checks that the sum stays within the limit. A full application atlas is now emptied and packed again (Textrender Set_Atlas_Eviction) instead of drawing U+FFFD, and a frame that empties it is drawn again: Test_Media fills a renderer ten glyphs short of the point where the atlas empties, and checks that the next frame, which empties it, matches the frame after; without the redraw it does not. | Additional codecs and broader decoder qualification. |
| T10 | Byte, scalar, node and occurrence anchors with context. Tests cover UTF-8 boundaries, unique repair, ambiguity and unresolved ranges. Books.CFI writes and reads EPUB CFI 1.1: anchors keep theirs, exports give each mark's, and links and contents entries by a CFI are followed; Test_CFI covers paths with ID assertions, UTF-16 offsets, collapsed white space, generated content, drop caps, ranges, package steps, a clicked link and a contents entry, and Test_Storage the exports and older state. Text assertions repair a place, side bias holds at the end of a text, anchors use their CFI where their context fits more than once, and `books book.epub#epubcfi(...)` opens at a CFI (Test_CFI; check_all opens the fixture at one). | Full shaped cluster and fallback mapping depends on T03. CFI temporal and spatial offsets name the element; Books plays no media. |
| T11 | Proportional advances, aligned tables with colspan and rowspan, shared row baselines with vertical-align, list markers, palette colors, line breaking, bidi, alignment, nested box margins, padding and backgrounds with collapsing margins, decorations clipped to the page, fitted image blocks, layout at the display scale and hit testing. | Fallback qualification; scaled chrome checked by tests only (Test_Reader at scale 2), not on a HiDPI display. |
| T12 | On-demand whole-book pagination, RTL-aware spreads, continuous viewing that runs on across chapters laid out ahead, clipped illustrations, short block avoidance, 512-paragraph range checks, CSS widow and orphan counts and resize anchor recovery. | Broader layout stress tests. |
| T13 | One loader for open, resize, chapter turns, typography changes and search, separate save task, cancellation, stale completion disposal, input overflow warning, bounded tabs and joined shutdown. Links, contents and landmarks, history, bookmarks and the marks list, search results, page numbers, edge drags, keyboard selection and resetting a book (Reader.Start_Over) that reach another chapter run on the loader as a Leap; moves inside the chapter stay immediate. Test_Search covers each staged move, a repeated request, a dropped stale leap, and a reset that clears marks and history at once and lands on the first chapter without history. | More stress and latency tests needed. |
| T14 | Guikit draw and Vulkan batches, GLFW callbacks, Hostkit resources, directory chooser, path entry and drops, clickable toolbar, command menu, tabs and panels. | Live smoke presented a Vulkan frame under XWayland. Interactive input, device scaling and platform chooser integration remain unverified. |
| T15 | Themes, typography, publisher CSS, layouts, margins, column width, focus mode, fullscreen, resizable navigation, annotations, metadata, language selection, remappable Alt shortcuts, page navigation and confirmed HTTP(S) links. | Live browser handoff. |
| T16 | Locked TOML and JSON storage, 20 recents, atomic replacement, backup, quarantine, reset, revision-aware saves, close retry, restore by hash. Test_Storage covers invalid and future schemas, rename by copy, changed bytes, immutable snapshots, competing writer processes and settings backup recovery. The limited writer probe covers short writes. | Real disk-full and power loss. Ten interrupted writer processes recovered. |
| T17 | Logical drag with wheel-based chapter turns and automatic edge scrolling (a drag begun in the text and held above or below it turns a page after 0.3 s, then every 0.45 s, as a wheel step does), keyboard extension across pages and primary chapters, chapter selection, copy, background normalized search, case and accent controls, wrap and capped results with snippets. The headless smoke drags from a glyph to below the text: nothing turns before the pause, then the page or chapter turns with the selection kept, and nothing more after release; without the turn the smoke fails. | Live pointer, edge scrolling and clipboard verification. |
| T18 | Bookmarks, cross-chapter colored ranges, quotes, note editing, jump and delete, unresolved indicators, persistence, confirmed overwrite, JSON and Markdown exports. | Live editing and selection workflows. |
| T19 | Both catalogues checked, control and document semantics, headings and links, Guikit accessibility publication and activation. | Live screen-reader testing, richer text-range actions, focus and RTL UI verification. |
| T20 | Hostile ZIP, URI, XML, CSS, image, font and state cases. Process-wide layout, image and font budgets, and since 2026-12-23 ZIP index (64 MiB) and parsed chapter (512 MiB) budgets across all tabs: Test_Containers and Test_Documents charge a book's index and a chapter while kept, share one charge between copies, release it on close, and refuse the book or chapter when a lease standing for other tabs holds the rest; without the chapter charge Test_Documents fails. Repeated opens and 512-paragraph layout checks. Three TeX Live books, two public-domain works and four W3C tests exercised in place. See TESTING.md for provenance, hashes and risk mapping. | Wider W3C coverage, a whole-process memory limit (decoder scratch, search, UI and GPU buffers stay outside the pools) and multi-hour measurements. |
| T21 | Linux package with executable, runtime assets, desktop entry, installer, component notices and generated icons. tools/bin/package_installers stages the macOS and Windows trees, bundling the libraries the program loads, and writes a .dmg (Project_Tools.Packaging) or an Inno Setup installer (packaging/windows/books.iss, which offers Books for .epub files); CI runs it on main, tags and manual runs and uploads the packages. Clean prefix install, installed render and removal tested. | Live file association, full notice review, and installing and reading with the macOS and Windows packages; the .dmg's EPUB association and Finder's open-document event (Glfw.Open_Requests) are unchecked by hand. |
| T22 | Ada check_all, coverage, GNATdoc, schema 1 evidence report, release builds and staged artifact verification. | See failing and unverified gates below. |

## Validation environment

Alire attempted writes to read-only dependency build metadata and the AUnit cache.
Validation used XDG_RUNTIME_DIR=/tmp and isolated development and release trees under /tmp.
Both linked the actual Books sources, GPRs, assets and sibling sources with copies of
dependency manifests and writable build outputs. Temporary pins selected cached AUnit
26.0.0 and graphics dependencies. The workspace test manifest uses the Alire version
constraint. The shared Archive and Shaping changes were first built in isolated
copies of the owner source trees. On 2026-12-22 they were merged into main of the
sibling archive (c860cd2, eaa80f9) and shaping (8b89dc4) repositories. Books does not build against those checkouts without them.
Archive_tests then passed 63/63 and shaping_tests exited 0.

During validation Textrender gained a new Type1_Outlines variant without a matching
case arm in its working tree. Both validation trees therefore used an unmodified
archive of the Textrender commit recorded in DEPENDENCIES.md.
After the missing implementation appeared, a separate snapshot of the updated
Textrender working tree also passed tools/bin/check_all in the development tree.
Release validation retained the documented commit.

## Commands and evidence

- `alr -n test` at the root and in tests ran books_tests. The Alire logs report 11
  successful AUnit groups. The development check also runs the CLI, fixture byte
  comparison, empty view, headless submission and command smoke.
- `tools/bin/check_coverage` measures every Books production body or standalone spec
  including the desktop. The final result was 5157 of 5713 executable lines, 90.26%
  truncated to basis points. See obj/coverage-units.txt for raw gcov records. The empty
  namespace has no executable lines and emits no gcda.
- `alr -n build --profiles='*=release'` built the root, tests and tools. These builds
  use Alire's release switches across dependencies. Archive emitted possible storage
  warnings and Giflib emitted interface warnings. Check the dependency audit before
  distributing a binary.
- `tools/bin/release_report --validate --check` emits obj/release-report.json when
  redirected as in RELEASE.md. The required failures cause an overall exit of 1.
  `tools/bin/release_check` invokes the same validation.
- GNATdoc generated obj/books-api/index.html. GNATprove flow succeeded for Books.Limits
  via books_proof.gpr. Proof mode at level 1 proved all 4 checks of Books.Limits
  (2 run-time, 2 termination), with none unproved. The earlier failure was the
  sandbox refusing the Why3 socket. The non-SPARK parser, host, GUI and worker code is
  covered by tests, outside the arithmetic proof scope.
- The text probe passed fi substitution, ranged liga and source cluster checks.
  The rebuilt Shaping test binary exited 0 from its project root. Archive passed
  63/63 after applying the ZIP change and the separate command palette compatibility
  patch in its test checkout. Earlier Textrender and Guikit binaries passed 49/49
  and 182/182 respectively.
- Twelve consecutive command smoke runs passed. German, Danish and Arabic locale
  environments passed the catalogue and command probes. Only German and English
  catalogues ship. Fallback success does not establish translated RTL UI behavior.
- The fixture hash remained unchanged. The TeX Live files passed reader simulation,
  with two strict validation successes and a missing-resource failure on the third.
  Alice and Pride and Prejudice passed package, rendering and command checks.
  The same three commands passed on four W3C packages. The separate corpus driver
  checked their actual reading order and link behavior. All six hashes matched.
- `desktop-file-validate share/applications/books.desktop` passed. A fresh installation,
  installed reader launch and complete uninstall passed. Installation into an existing
  directory and uninstall with a modified README were rejected. A staged missing
  German key, stale fixture, stale PNG, invalid desktop entry and missing Unicode data each produced
  exit 1. The clean package passed again after restoration.
- Earlier negative controls included an intentionally failing AUnit test and a
  below-threshold coverage run. No seeded defect is part of the deliverable.
- On a KDE Wayland session with XWayland, live smoke passed: it opened the fixture
  and presented a Vulkan frame (VULKAN_PRESENTED, exit 0). The system GLFW 3.3 is the
  X11 build, so DISPLAY must name the XWayland server. With only WAYLAND_DISPLAY set,
  Glfw.Init raises Initialization_Exception and the smoke prints FAIL with exit 1.
- In the earlier sandbox, live smoke returned 1 with an inaccessible window server and
  77 with DISPLAY and
  WAYLAND_DISPLAY unset. The sandbox prevented a local virtual display from binding
  its socket. Live presentation, screen-reader actions and launcher association
  remain unverified. No platform is marked release-ready.
- In a disposable XDG home, update-desktop-database succeeded, xdg-mime identified
  application/epub+zip and queried books.desktop as the handler. The installed books
  command resolved from PATH and rendered the fixture. The environment emitted a
  missing qtpaths warning. This checks registration separately from launching a GUI.

## Final Linux development package

The full release report on 2026-12-22 (DISPLAY=:0) recorded 19 passes and two
unverified gates: platform_accessibility, which needs a live screen-reader check, and
file_association, which needs a file opened through the desktop launcher. Both are
owner gates and keep the overall status at failed. An earlier sandboxed run recorded
17 passes, two failures and two unverified gates.
The checked Linux staging tree was archived as obj/package/books-0.1.0-dev-linux.tar.gz
with an adjacent SHA-256 file. Archive comparison, extraction into a fresh directory,
installation, the installed command smoke and removal passed. The copied release
test executable also passed all 11 groups. The release executable opened all three
TeX Live samples for headless rendering and command simulation without changing their
hashes. The known strict validation failure on the demo remained reproducible.

## Supplemental Linux checks

- The development test suite and reader command smoke passed under
  `prlimit --nofile=32`. Test_Endurance compared descriptor and thread totals.
- The 32-byte short-write injection preserved the original state and left no
  temporary file. The unlimited control returned 1 as expected.
- A modified Imagelib notice in a disposable package made --check fail. Restoring
  the notice allowed verification, installation and removal to pass.
- Repeating the XDG registration test in a disposable prefix left only the generated
  share/applications/mimeinfo.cache after uninstall. The installer preserves files
  it did not install. The desktop database tool created that cache.
- The optional stress_reader test completed 10,000 source replacement attempts
  and 10,000 reopen and resize cycles with unchanged descriptor and task totals.
  check_crash recovered the writer lock and verified complete state in ten trials.
  See TESTING.md for measurements and reproduction.
