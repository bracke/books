# Books — Native Ada EPUB Reader
## V1 implementation specification and execution plan

Status: implementation baseline. Project: **Books**; Alire crate and executable: `books`. Target: a new standalone desktop reader.
This document is intended to be supplied directly to a coding agent.

## 1. Product and non-negotiable scope

Implement a native desktop application for reading local, unencrypted, reflowable EPUB 2 and EPUB 3 publications. The application opens EPUB files in their existing locations, renders their contents using native Ada document processing and guikit, and preserves local per-book reading state.

**There is no book library.** Do not implement import, managed copies, folder scanning, collections, tags, cataloguing, favourites, book discovery, reading-status management, a library database, a catalog index or a library screen. The user's existing file manager remains responsible for organizing books. Recently opened file paths are permitted solely as a convenience for opening documents. A publication's metadata is read for display and rendering, not catalogued.

V1 includes:

- Open dialog, drag-and-drop, command-line input and desktop file associations; multiple books in independent tabs.
- Reflowable single-page, two-page and continuous-scroll reading; fullscreen and distraction-free viewing.
- EPUB 2 NCX and EPUB 3 navigation documents, chapter navigation, landmarks, page-list navigation when provided, internal links, footnotes and back/forward history.
- Native XHTML/CSS formatting, embedded illustrations and supported fonts, proportional text, Unicode, bidirectional text and supported complex-script shaping.
- Adjustable family, size, line spacing, paragraph spacing, alignment, margins, reading width and publisher-style override; system, light, dark and sepia themes.
- Full-book search, selection/copy, bookmarks, coloured highlights, notes, Markdown and JSON export, reading-position and preference restoration.
- Accessible UI and reading content, localization, Linux/Windows/macOS packaging.

Not in V1: DRM, two-page fixed-layout spreads, JavaScript, media overlays, audio/video, TTS, online services, OPDS, synchronization, format conversion, editing, plug-ins, AI, complete HTML/CSS browser compatibility. Detect incompatible content explicitly. Fixed-layout pages are shown one at a time, each scaled to fit the page area; V1 must not claim full reading-system conformance. The supported subset and deviations must be documented.

Do not modify original book files, including ZIP metadata. Do not copy entire books to app storage. No network access for document resources; no telemetry. External hyperlinks may open only as an explicit user-confirmed host action using permitted schemes.

## 2. Engineering contract

- Ada 2022 and standard Alire/GPR layout; align with current sibling GUI applications `files`, `archive` and guikit.
- Pin `gnat_native = "=15.2.1"` initially, matching their inspected manifests; confirm the actual workspace's common version during T00 and keep all root/test/tool manifests consistent. Use `alr exec --` for direct compiler, GNATprove, GNATdoc and builder commands; never invoke system GNAT accidentally.
- Correctness, determinism and bounded inputs before optimization. Use typed IDs, discriminated result types, contracts, documented lifetimes and explicit ownership. No Ada keywords as identifiers. 120-character source line limit. GNATdoc-compatible public API documentation.
- GNAT development assertions enabled; align shared dependency build profiles with sibling crates. Ada-only project-specific tools, generators, checks and fixture builders; no foreign document-renderer, compression or XML engines. Existing guikit platform bindings are allowed. Standard build/installer platform tools may be used under the release conventions of existing projects.
- Use messages/i18n for every application-visible message, including CLI help, accessible names, errors and settings. Do not localize book content. Preserve source text; sanitize display without silently altering logical text.
- Separate UI-independent core from window/input/drawing glue. Native Ada tasks and protected synchronization; no Vulkan work outside its owning GUI context unless guikit's documented contract explicitly permits it.
- AUnit tests in `tests/` as crate/executable `books_tests`. Ada tools in `tools/` via project_tools. Minimum 90% line coverage under the established measurement policy (do not exclude difficult code to meet it); GNATprove for applicable code with scope and results recorded. Full release gate required.
- Prefer MIT OR Apache-2.0 WITH LLVM-exception, consistent with sibling GUI apps; confirm this choice and dependency notices at foundation. Linux is the initial live validation platform; Windows and macOS are release targets, not automatically claimed verified.
- Keep changes in the correct owning repository. No unrelated refactors, invented upstream APIs, vendored copies of entire libraries, or additional repositories by default.

## 3. Dependency audit and ownership

The initial baseline was derived from the bracke GitHub manifests/readmes for guikit, textrender, imagelib, archive, files, zlib and project_tools. The implementing agent must inspect its local checkouts, record exact commits and public API capabilities in docs/DEPENDENCIES.md, and build small actual capability probes before committing to APIs. A failed probe is a task dependency, not permission to stub functionality.

| Existing project | Use | Required audit / action |
|---|---|---|
| guikit | Draw, UI controls, input, window lifecycle, locale, accessibility | Confirm texture quads, positioned glyph runs, clipping, hit testing, per-window lifecycle, high DPI and semantic accessibility. Extend generic APIs if necessary, preserving existing consumers. |
| textrender | Font discovery/metrics/rasterization | Current inspected documentation describes monospace atlas rendering. Add backward-compatible proportional metrics, faces, kerning, scaling and positioned glyph handling in the owning layer. |
| shaping (if available) | Unicode script shaping / font substitution and positioning | Verify repository and public API; if unavailable, implement missing generic capabilities in the appropriate existing text infrastructure. Do not claim complex-script support without real tests; no new shaping repo solely for this app. |
| imagelib | Bounded raster and supported SVG decode | Confirm decode from bytes, pixel limits, alpha, scaling; SVG implementation is currently icon-grade, so document unsupported SVG and provide fallback, not a blank page. |
| archive | Existing ZIP parsing/extraction primitives | Audit existing Archive.Archives.Readers.Zip source and its dependencies; reuse/refactor bounded reader primitives without linking GUI. Put reusable ZIP code in an existing appropriate low-level owner or a narrowly scoped shared component approved by project conventions; no second independent ZIP parser. |
| zlib | Raw DEFLATE | Use native bounded decompression and exact size/stream completion validation. |
| cryptolib | SHA-256 fingerprints, mandated SHA-1 font obfuscation key and checksums | Check algorithms and streaming byte APIs; do not confuse font obfuscation with encryption. |
| hostkit | Paths, app dirs, file dialog/association integration, host URL action | Use actual platform APIs; do not assume file dialog exists. Use established guikit sibling-app dialog if absent. |
| a11y (repo a11ykit) | Accessibility | Semantic tree, focus, selection and text reading; audit bridges, requests and stable IDs. |
| i18n, messages, humanize | Unicode normalization/folding, CLDR text and catalogues | Audit Unicode and grapheme/line algorithms and locale-data packaging; avoid app-specific copies of general Unicode tables. |
| tomllib, jsonlib | Settings and reading state/export | Verify typed bounded parsing, serialization, Unicode, error handling; reuse existing sibling configuration conventions. |
| regexp | Optional regex search | Not needed for mandatory literal search. Use only if explicitly providing an optional validated regex mode. |
| project_tools | Checks, CI and release | Match existing release drivers and reports. |

Also pin necessary transitive sibling crates at Alire roots exactly as actual manifests require (e.g. imagelib's jpeglib/giflib, guikit's hostkit/a11y/textrender). Do not add database, httpclient, versionlib or tarlib just because they exist.

XML parser selection: audit existing native Ada XML support across local projects. If none meets namespaces, encoding, bounds and disabled external entities, implement a small bounded reusable XML tokenizer/parser in the appropriate existing source tree or the Books core. CSS/XHTML engines belong in Books; generic text primitives belong in existing text infrastructure. No guessed dependency name.

## 4. Architecture and data contracts

Proposed Ada package groups (split further when needed):

| Group | Responsibility |
|---|---|
| Books.Types, Books.Errors, Books.Limits | Typed identifiers, structured diagnostic codes, budgets |
| Books.Containers, Books.Resources, Books.URIs | Read-only virtual ZIP filesystem, safe resolution and resource leases |
| Books.XML, Books.Publications, Books.Metadata, Books.Navigation | Namespace-aware parsing, OPF model, reading order, nav trees and fragments |
| Books.Documents, Books.XHTML, Books.CSS, Books.Styles | Immutable DOM, semantic content, typed declarations, cascade and computed styles |
| Books.Text, Books.Layout, Books.Pagination, Books.Rendering | Adapter to upstream font/layout primitives, line/box/page layout, display list |
| Books.Locations, Books.Selection, Books.Search | Logical coordinates, hit testing, normalization and match-to-source maps |
| Books.Bookmarks, Books.Annotations, Books.Storage, Books.Settings | State files, recovery, annotation domain and serialization |
| Books.Commands, Books.State, Books.Sessions, Books.Jobs, Books.Application | UI-independent command validation, tab state, lifecycle, tasks |
| Books.UI, Books.UI.Reader, Books.UI.Panels, Books.UI.Dialogs | guikit adapter, view models, draw commands and interaction |
| Books.Localization, Books.Accessibility | Catalogue resolution, accessible structure/actions |

The core and semantic/layout tests must build/run without GPU or display. Do not introduce cyclic package dependencies; publication parsing never imports application states. Use a GUI-independent display list with logical spans, positioned glyphs, transforms, clip rectangles, image handles and link/hit regions; conversion to guikit is a separate adapter.

### Core entities

- Publication_ID: SHA-256 of exact source EPUB bytes (not a filename or OPF identifier). Hash incrementally on open under limits; retain declared identifier as metadata. Same bytes copied/renamed share state, edited bytes have a new identity. No expensive file search to locate old versions. A distinct occurrence of a spine item has a stable occurrence ID even if the manifest target repeats.
- Resource_ID: canonical container URI/path, with media type and source bounds. Query/fragment and path components parsed separately. Manifest IDs are unique in manifest scope.
- Publication: immutable snapshot of source handle/index, metadata, manifest, ordered spine, rendition flags, nav trees and diagnostics. Hold an open read-only handle or equivalent stable snapshot; if in-place mutation is detected invalidate jobs, report and require reopen; never mix generations.
- Logical_Location: schema version, Publication_ID, spine occurrence, resource URI, element ID if unique, deterministic DOM path fallback, zero-based Unicode scalar boundary within text node, boundary affinity, bounded context quote and nearby text. Ranges are half-open in logical order. Persist logical, never visual/page/pixel coordinates. Define maps between scalar, byte, grapheme and shaped glyph cluster coordinates. Selection snaps to grapheme boundaries.
- Layout_Key: publication generation, spine occurrence, viewport content dimensions, device scale, display mode, style preferences, font/fallback version and style/resource epoch. Layout_Result contains immutable fragments, anchor map, links/hit regions, page/scroll extents and diagnostics. No page split may lose or duplicate logical content. Use measured geometry, not estimated width.
- Session: stable session ID, publication generation, active logical location, navigation history, selection, mode, settings, job generations and pending state. No shared mutable model across tabs; identical-publication tabs share a synchronized per-book persistence owner, with last explicitly active tab's committed position winning.
- Structured error: category (IO, malformed, unsupported, limit, cancelled, stale, persistence, renderer), stable code, safe context and recoverability. UI maps code to catalogue message; diagnostic output must not leak user content unnecessarily.

### Data flow

Open -> inspect bounded ZIP -> container.xml -> selected rootfile/OPF -> immutable publication -> resolve navigation -> selected spine XHTML/stylesheet -> DOM -> cascade -> computed styles -> shape + line break -> box layout -> pages or continuous flow -> display list -> guikit.

Loading additional resources is lazy. Reflow saves the current logical anchor, computes a new layout, resolves that anchor and restores a consistent viewport. Exact page totals may be shown only once computed under the current layout key; otherwise show a chapter and approximate reading progress. Reading progress uses primary linear spine logical text weights (fallback per non-text section); navigation to non-linear items does not advance it. Document layout must account for empty/image-only chapters and RTL page direction.

### Resource policy (initial defaults)

Budgets are configurable developer constants, not silently unbounded. Initial proposal: 2 GiB EPUB file; 50,000 ZIP entries; 64 MiB uncompressed individual resource; 512 MiB total decompressed bytes per open/session generation (count reads and evict/reuse where possible); 16 MiB XML/XHTML document; 4 MiB stylesheet; 256 XML depth; 1 million DOM nodes per chapter; 32 megapixels decoded image; 128 MiB decoded image cache; 64 MiB font cache; 256 MiB layout cache; maximum 4 concurrent worker jobs and 64 queued jobs application-wide. Enforce archive-wide declared expanded-size cap (initially 4 GiB), checked arithmetic, bounded CSS rules/selectors and text clusters, fallback recursion depth and operation/cancellation checks, and aggregate live memory caps across tabs. Clearly distinguish maximum cumulative work from cache/resident memory. T01/T04 may adjust justified documented defaults based on tests; never permit unlimited values. Resource limit errors are recoverable per chapter when safe. Exact ratios are not the sole ZIP-bomb defence.

Security:
- Reject ambiguous duplicate canonical names, traversal outside root, absolute/drive/UNC paths, embedded NUL, encoded traversal and separator ambiguity; permit normal relative ../ only when normalized within container. Resolve once; no double decoding. Resolve case-sensitive paths; distinguish URI percent encoding from filename bytes. No extraction to disk.
- Validate ZIP bounds, local/central consistency, method, sizes, CRC, entry count and overflow; block unsupported encryption or multi-volume features. Never follow archive symlinks. No remote, file:, javascript:, or arbitrary data: resources; explicitly cap any implemented data URI subset (default unsupported).
- Namespace-aware XML, UTF-8/UTF-16 with BOM/encoding validation, no DTD expansion, external entities, XInclude or retrieval. Allow built-in XML entities and numeric references; any supported legacy named XHTML entities must be a static bounded table, not network DTD resolution. Reject mismatched tags/invalid encoding with diagnostics.
- Active script, event handler, object/iframe and remote CSS/font/image imports never execute or retrieve data. Treat CSS imports as internal-only with depth/cycle/size bounds. Fonts and images validate before allocation.
- External navigation only http/https with explicit confirmation; no automatic app invocation, shell command construction or network retrieval.
- Resource caches keyed by publication generation; enforce caps and invalidation on close, reflow and modification.

## 5. Storage and lifecycle

No database and no book catalog. Follow hostkit per-user config/state/cache paths and existing sibling atomic-write conventions.

- Config: TOML, versioned schema; locale and appearance, global reading preferences, keyboard bindings, bounded recent file list, window geometry.
- Per-publication state: JSON keyed by SHA-256, with schema version, publication fingerprint, last location, per-book preference overrides, bookmarks, highlights, notes and optionally bounded reading history. No book contents, image copies or full text indexes stored persistently. Only the recent list associates paths with recent opens; keep it bounded (default 20), remove or clear entries through menu. Opening an untracked book may load its state by hash. Provide explicit clear/reset-reading-data action, separate from deleting source file.
- Store preferences as global defaults plus optional per-book overrides; reset per-book restores global. Persist bookmarks/ranges with UUID-like stable IDs (cryptolib/hostkit randomness where available), created/modified timestamps and note text; export human-readable UTF-8 Markdown and structured versioned JSON, never rewrite EPUB.
- State writer: serialize on single persistence owner; validate schema/types/max size, write same-directory temporary file, flush/close, atomically replace using hostkit where supported; retain last-known-good backup. Handle interrupted writes, disk-full, invalid state and permission errors without losing previous committed state; never overwrite unknown future schema. Concurrency lock or controlled single-writer process policy; second process must not clobber state. Recover malformed state with diagnostic, quarantine only with safe path and no data loss; settings fallback defaults. Record dirty state and flush on close/shutdown, with failure surfaced and retry/cancel option where appropriate.
- Use state snapshot + revision numbers for asynchronous saves; discard outdated acknowledgements. Debounce reading position update (e.g. 1 sec) while explicit edits are queued promptly. Do not persist transient loading/placeholder positions.
- State resumes automatically only for exact fingerprint. Context-based repair within same fingerprint is allowed if DOM algorithm revised; ambiguous/no match remains unresolved and visible. No automatic transfer to modified editions.
- Multiple open files are independently cancellable. Reopening an already open exact path activates its tab by default; separate duplicate paths of identical bytes share state, not document UI model. Closing a tab releases all associated jobs/resources and saves its reading state as appropriate.

## 6. GUI and command behavior

No library mode. Startup without a document presents minimal Open File, Recent Files and standard menus; UI is consistent with files and archive, not a copy of an existing proprietary reader.

- File: Open, recent, close tab, export annotations, quit. Open supports multiple local paths; invalid ones get individual errors without closing successfully opened tabs. Drag/drop processes supported local files. Launch arguments support multiple paths.
- Edit: Copy selection, Find, next/previous match, add highlight/note. Selection and clipboard preserve logical text order, including bidi.
- View: sidebar, single page, two page, continuous, fullscreen, distraction-free, typography, theme, preferences.
- Navigate: previous/next page, previous/next chapter, back/forward, go to position via chapter/page label/progress where available.
- Sidebar: TOC, page list/landmarks when present, bookmarks, highlights/notes, find results and publication information; collapsible/resizable.
- Toolbar and tabs: open, history navigation, search, bookmark, typography and fullscreen. Status shows current chapter, page count when current, progress and optional loading/error status. No invented fixed page number.
- Keyboard: Ctrl+O, Ctrl+W, Ctrl+Tab, Ctrl+F, Ctrl+C, F3/Shift+F3, F11, Esc, arrow/PageUp/PageDown/Space (reader focus), Ctrl+Plus/Minus and reset. Platform modifier mapping via hostkit; input fields retain their conventional navigation and typing. RTL reading progression respects book metadata. Commands share one registry and availability rules for keyboard/menu/accessibility.
- Internal fragment link: navigate within publication and push history, preserve location for return. Footnote links navigate or open accessible local preview; return to prior anchor. Broken link yields nonfatal diagnostic.
- On resize/theme/font change: preserve anchor, cancel superseded jobs, show current stable frame until replacement ready; no misleading progress. Loading/error/unsupported and no-content states are distinct.
- UI strings from catalogues. Accessibility exposes visible semantic document text, headings/links, image alt, logical selection, controls with names/states and action routing; reading order independent of glyph visual order. Do not present drawn reading content solely as one image, and do not claim support before host screen-reader probes.

## 7. Execution protocol

For every task: inspect entry files and dependencies; implement minimum complete behavior; add focused tests before or alongside changes; run targeted tests and all affected upstream suites; record evidence in docs/TASK_STATUS.md (task ID, commits, commands, results, unresolved limits). Update public contracts, capability matrix and documentation. No placeholder successes, silent fallback or TODO blocking acceptance. A phase exits only when tasks pass; a true external platform blocker is marked not verified and remains open. Execute in order unless prerequisites explicitly permit otherwise.

Tasks below define deliverables, prerequisites and acceptance. Package names are intended interfaces, not invented signatures; derive exact Ada API declarations and contracts from implementation needs and actual upstream APIs.

## 8. Phased tasks

### Phase 0 — Establish baseline

**T00 — Scaffold and dependency inventory** (none)
- Create root, tests and tools Alire/GPR projects, source layout, license, AGENTS.md, README and docs. Root executable books; test executable books_tests; tools check_all, release_check, release_report, fixture/icon generation as required.
- Inspect actual local sibling manifests, APIs, settings/localization code, guikit window startup, archive reader, textrender, XML/shaping candidates and packaging. Record commits, capability gaps and owning projects. Define native public API boundary for ZIP and text.
- Acceptance: pinned compiler verified; clean root/test/tool builds; AUnit smoke runs and fails on a deliberately failing test (then remove failure); no book-library packages, dependencies, screen or database. Upstream gap subtasks linked and documented.

**T01 — Core contracts and test infrastructure** (T00)
- Implement errors, limits, typed IDs and job/state contracts; deterministic Ada fixture builder and test helper for streams, synthetic ZIP/XML/EPUB, known fonts with license notices. Define golden structural snapshots and coverage/report schema.
- Acceptance: checked arithmetic/limit boundary tests, stable diagnostic codes, deterministic fixture bytes from repeated generation, all tools built using pinned Alire, no Python/shell fixture logic.

### Phase 1 — Shared dependency readiness

**T02 — Reusable ZIP resource access** (T00–T01)
- Reuse the native ZIP reader implementation from archive with GUI-independent bounded entry API; inspect ownership and refactor only necessary code in existing owner. Support stored/DEFLATE, ZIP64 when applicable, central index, byte read, size/CRC validation, cancellation. Avoid changing archive extraction semantics.
- Acceptance: known stored and deflated entries including descriptor-based valid layouts; ZIP64 fixture; bad CRC, truncated records, duplicate canonical names, invalid offsets, encrypted entries and bounds correctly rejected; archive regressions pass; Books reads resource bytes without filesystem extraction or full GUI link.

**T03 — Proportional typography primitives** (T00–T01)
- Extend textrender/guikit interfaces as needed for variable glyph advances, baseline/ascent/descent, kerning, font weight/style/fallback, positioned shaped runs and clipping. Validate actual shaping library availability; implement required missing generic shaping in existing appropriate owner. Enable logical cluster maps, bidi and Unicode line/grapheme breaks; use font loading from bounded bytes where supported.
- Acceptance: 'iiii' and 'WWWW' have different measured widths; mixed fonts align on baselines; combining sequences, Arabic joining/bidi, ligatures and selected complex scripts match documented supported results; mapped cluster hit tests roundtrip; missing glyphs fallback; guikit/textrender and representative existing consumer regression tests pass. Unsupported scripts/font formats explicitly documented; mandatory supported script set agreed in dependency report before implementing layout, with no silent false conformance.

### Phase 2 — Container and publication

**T04 — Virtual filesystem and secure URI resolution** (T02)
- Index container, validate mimetype/ZIP profile, safe resource paths and internal URIs, lazy bounded resource leases, reject traversal/duplicates and unsupported ZIP features. Track publication hash, source snapshot and cache limits. Detect missing/replaced file.
- Acceptance: valid relative paths and fragment resolution; traversal including encoded/special cases rejected; no host file writes/reads outside explicitly opened publication; zip-bomb limits, cancellation and stale snapshot test; malformed EPUB classified as error or documented compatibility warning.

**T05 — XML and OPF model** (T04)
- Implement/reuse bounded XML namespace parser; parse container.xml, choose rootfile deterministically (first supported rendition in listed order; report alternatives), parse EPUB2/3 OPF metadata, manifest, spine occurrence IDs, linear flags, media/fallback and rendition properties. Lay out pre-paginated items (the package's rendition:layout, or an itemref's override) as fixed pages: the page's viewport, scaled to fit the page area and centred, never reflowed. Detect encryption; only support declared standard font obfuscation where key/algorithm verified.
- Acceptance: namespace prefix variations, UTF-8/UTF-16, Unicode metadata, valid rootfile and manifest resolution, duplicate/dangling IDs, fallback cycle, bad encoding, malicious entities, missing spine, mixed layout, unsupported DRM and font obfuscation fixtures. Core runs headlessly.

**T06 — Navigation and publication diagnostics** (T05)
- Parse EPUB 2 NCX and EPUB 3 nav XHTML, nested TOC, landmarks, page list, navigation targets and fragment mapping, spine fallback TOC when absent/unusable with diagnostic. Track non-linear items; navigation to these is possible without mixing into default reading progress.
- Acceptance: nested nav order, NCX and nav document outside spine, missing/broken target gracefully handled, repeated spine resource occurrence policy deterministic, RTL progression direction parsed.

### Phase 3 — Document and style engine

**T07 — XHTML and semantic DOM** (T05)
- Parse XHTML into immutable semantic tree with source coordinates, IDs, text nodes, links and resource references. Implement paragraphs, headings, inline styles, lists, blocks, pre/code, figures/captions, images, tables, br/hr, sub/sup, footnotes and endnotes. Unknown safe elements retain content; active elements and attributes inert/removed. Maintain DOM-to-visible-text map with language and direction.
- Acceptance: nested formatting, whitespace/entities, IDs, mixed bidi, preformatted text, nested lists, tables, image alt and links preserved; scripts/events cannot run; malformed chapter produces explicit message and navigation remains available.

**T08 — CSS tokenizer/parser and cascade** (T07)
- Implement bounded CSS syntax incl comments, escaped identifiers/strings, numbers/units, URLs; linked/inline/internal styles, internal @import with cycle/depth checks, @font-face, screen/print and supported width/appearance media query subset. Match type/class/id/universal/attribute, descendant/child/adjacent/general sibling combinators and explicitly supported pseudo-classes; unsupported selector/rule safely ignored and reported.
- Cascade per property: author/user-agent styles, specificity, source order, inheritance, important and reader override semantics; typed computed values. Handle initial/inherit/unset; do not claim unsupported full browser cascade. Implement font family/size/weight/style, colors, line-height, text alignment/indent/decoration/white-space, direction, box margins/padding/border/width/height, display block/inline/none, lists, basic tables, break properties, widows/orphans. Support px, em, rem, %, pt and unitless as appropriate; document reference dimensions, rounding and precedence. Reader override explicit per property; respect semantic hidden content.
- Acceptance: selector/cascade golden fixtures incl important/specificity, nested percentage/em, invalid declaration recovery, CSS import loop and remote block; content never disappears due to unknown styling alone. Full supported property/selector matrix in FORMAT_SUPPORT.md.

**T09 — Media and fonts** (T03,T04,T08)
- Decode cover and document pictures only as document resources (no library thumbnail cache). Use imagelib; respect intrinsic geometry/aspect and constrained scaling; use alt text and placeholder when unsupported. Parse supported TTF/OTF and font-face via upstream; handle standard font obfuscation with verified fixtures; WOFF/WOFF2 only when native available and documented. Respect font licensing; no durable cache of decoded protected fonts.
- Acceptance: PNG/JPEG/GIF first-frame and supported SVG fixtures, corrupt and oversized images, alpha/aspect, embedded font and fallback metrics, obfuscation known answer, remote resources denied, bounded caches.

### Phase 4 — Layout and locations

**T10 — Logical locations and text shaping mapping** (T03,T07)
- Build stable anchors, logical visible-text extraction, normalization maps, grapheme cluster navigation and visual mapping interface. Handle hidden elements, inline boundaries, repeated spine entries, collapsed whitespace and bidi. Recognize fragment IDs. Reserve versioned location serialization; document native format, do not claim complete EPUB CFI unless a separate tested implementation is provided.
- Acceptance: encode/decode anchors; scalar/byte/grapheme/run mapping for accents, supplementary characters, RTL and ligatures; deterministic context recovery and ambiguous failure; location remains valid independent of viewport.

**T11 — Block and inline layout** (T08,T09,T10)
- Implement two-stage measure/place layout; font shaping and line wrapping with Unicode break opportunities, style-based leading, paragraph spacing/alignment, indents, boxes, lists, image size constraints, basic table column sizing and fallback. Support long unbreakable text with documented safe wrap/overflow rules, negative margins only where safely supported. Position glyphs using upstream metrics; preserve reading order and hit regions.
- Acceptance: deterministic layout golden tests at multiple widths/font sizes/DPI; nested boxes no unintended overlap; mixed style baseline, ligature/RTL hits, list markers, long words, table cells and image fit; too-wide tables have readable horizontal pan or documented reflow policy; no clipped inaccessible text.

**T12 — Pagination and reflow** (T11)
- Produce single-page and two-page layouts and chapter-continuous scrolling with seamless primary spine navigation. Honor break properties and widow/orphan rules when feasible; guarantee forward progress for oversized element (split valid blocks, scale images, or bounded overflow view for indivisible content). Use consistent source anchors across modes. Two-page mode uses same page model with reading direction and odd last page handling; derive page extents after margins. Compute exact totals lazily with generation checks.
- Acceptance: per-page coverage union equals logical text coverage with no missing/duplicated content except intentional repeated decorations; page transitions, image-only/empty chapters, forced breaks, oversized content, RTL spread order; same anchor after resize/font/style/mode changes; exact totals not stale; stress with chapter of many pages.

### Phase 5 — Runtime and GUI

**T13 — Tasks, sessions and command model** (T05,T10,T12)
- Implement bounded request/result queues, task cancellation, immutable snapshots, generation and ownership rules, commands and availability, tab state, navigation/history. Jobs: open, layout, image/decode, search, persistence. Use request IDs and cancellation tokens; do not wait indefinitely in GUI callback. Discard results if session closed or generations mismatch. Join workers on orderly shutdown.
- Acceptance: open/cancel/reopen, rapid resize and tab switch, close during work, stale job result dropped, queue overflow reported/coalesced, task fault surfaced, deterministic shutdown; command unit tests and no GPU required.

**T14 — Native window and reader integration** (T13)
- Reuse guikit application/window lifecycle from existing apps. Build startup empty view, menu/toolbar, file picker/drop/open args, tabs, active reading viewport, draw list adapter, clipping and image textures, loading and recoverable error views, status. Wire navigation and click targets through command registry.
- Acceptance: headless simulated open/next/prev/reflow renders expected semantic/draw content; click internal link and back; tabs independent; book close never removes source; no library screen. Live Vulkan smoke displays nonblank styled page, real keyboard/pointer operations, resize, HiDPI and correct teardown.

**T15 — Reading preferences and sidebar** (T14)
- Build global/per-book settings, theme and typography controls, TOC sidebar, page-list/landmarks, metadata, sidebar toggle/resize, fullscreen/distraction-free reading, keyboard shortcuts and progress display. Route settings changes through commands and reflow only when layout-affecting values change.
- Acceptance: visual and keyboard workflows including focus return, mode switches, theme changes and font size; active anchor preserved; no stale page totals; external link confirmation required; broken fragments recover gracefully.

### Phase 6 — Reading tools and persistence

**T16 — State and settings storage** (T10,T13)
- Implement section 5 schemas, atomic writer/recovery, state migrations, recent paths, preferences and last location; integrate reading-position debounce and close/shutdown flush. Implement state clear/reset with explicit confirmation. No catalog database or persistent text index.
- Acceptance: restart resumes same logical point and preferences; rename/copy same bytes restores state after explicit open; modified bytes do not inherit state; corrupt/truncated/future schema, concurrent writes, interrupted replace, disk full and permission errors tested; recent list bounded and missing path handled; original file hash unchanged.

**T17 — Selection and full-book search** (T10,T14)
- Implement mouse/keyboard logical selection including across wrapped lines, pages and chapters; copy logical Unicode text. Search all primary spine content asynchronously with optional case/diacritic sensitivity via mapped normalization; allow explicit search of non-linear sections if defined. Bounded snippets/matches, next/previous with wrap notification, result lists, cancellation and selection highlights. No disk index.
- Acceptance: matches spanning inline DOM nodes, composed/decomposed accents, RTL and multiline layout; normalized match maps exactly to source and reflow; rapid query change drops old results; copy correct logical text, empty query no scan, very large results bounded without false completeness claims.

**T18 — Bookmarks, highlights and notes** (T16,T17)
- CRUD with stable location/range and IDs, localized list UI, named bookmarks, colour selection, note editing, jump-to-location, highlight overlay derived from range. Support overlap deterministically; preserve unresolved annotations visibly. Export JSON and Markdown with title/author, selected quote, logical locator and annotation; user-selected output path and overwrite confirmation, correct escaping/encoding.
- Acceptance: create/edit/delete/restart, range spanning wrapped text and page break, reflow preserves highlight, unresolved range visible rather than silently moved, overlapping highlight geometry, export round-trip JSON parse and Markdown inspection, Unicode text and malicious note content rendered plain, EPUB hash unchanged.

### Phase 7 — Accessibility, security and quality

**T19 — Accessibility and localization** (T15,T17,T18)
- Complete catalogue keys and fallback using guikit/messages/i18n; match sibling-app locale data bundle tool, installer data paths. Expose semantic content and interactive control tree through a11y; accessibility requests dispatched through same commands; focus/selection and screen reader reading order preserved. Support reduced/distraction-free behavior without hiding required accessible controls.
- Acceptance: catalogue completeness/placeholder checks, Unicode/Danish/German and RTL UI probes with fallback; keyboard-only open/read/search/annotate/settings; headless semantic reading order and role/action tests; live screen reader checks on claimed platform(s), record unsupported AT behavior transparently.

**T20 — Adversarial and regression hardening** (T04–T19)
- Add Ada-generated adversarial fixtures across parsers, arithmetic, typography/images/fonts, caches and concurrency. Measure resource limits and cancellation. Build matrix of feature/risk/test mappings. Run actual reproducible public-domain EPUB samples and licensed fonts; record source, version and license. Consult current W3C test suites for chosen supported features; do not import test dependencies into runtime. Fix failures, not just document them.
- Acceptance: no crashes/hangs, unauthorized resource access or unbounded allocation in adversarial suite under test budgets; no leaked tasks/handles on repeated opens/closes; no source mutation; exact error categories; deterministic structural snapshots; full coverage >=90%, proof results and actionable exclusions. Record unsupported CSS/EPUB capabilities honestly.

### Phase 8 — Packaging and release

**T21 — Build and distribution integration** (T19,T20)
- Match files/archive packaging: app icon source and generated platform variants under Ada tools, MIME/desktop integration on Linux, open-file association on Windows/macOS, package runtime locale/icon/catalogue/font data and licenses. Linux first; Windows and macOS builds/live tests on actual supported environments. Existing system dependencies documented. Support --help, --version, --headless-smoke, --headless-gui [file], --live-smoke with bounded timeout and distinct PASS/FAIL/SKIP.
- Acceptance: clean install/uninstall and open via association, app starts from launcher and CLI, no development sibling paths at runtime, all required locale resources resolve, packaging output version matches manifest, SKIP does not count as real graphical test success.

**T22 — Quality integration and final release gate** (T21)
- Build Ada check_all/release_check/release_report via project_tools. Follow actual ada_quality/quality_manager/improve schemas and project conventions (inspect current tooling; do not invent schema). Provide deterministic machine-readable check report with check IDs, status, evidence/command, platform and reasons for skips; expose root/test/tools builds and coverage/proof results. Generate GNATdoc in established way.
- Acceptance: release gate fails on known seeded missing catalogue, broken test, low coverage, stale fixture/icon, bad packaging metadata, missing mandatory artifacts (remove seeds afterwards); complete clean rebuild, all AUnit/managed checks, proof coverage applicable, installer checks and live smoke for supported platforms; docs match observed support. No unverified platform called release-ready.

## 9. Validation matrix and release commands

Use actual commands from the local project setup, initially:

    alr exec -- gnatls --version
    alr build
    (cd tests && alr test)
    (cd tools && alr build)
    tools/bin/check_all
    tools/bin/release_check
    tools/bin/release_report --check
    bin/books --headless-smoke
    bin/books --headless-gui tests/fixtures/basic.epub
    bin/books --live-smoke

The shell above illustrates developer invocation only, not project logic. Wire root alr test to run actual test suite or clearly document child-crate test command; never allow misleading green no-test behavior. Use project_tools for commands, process results and filesystem checks, not a separate scripting framework.

| Release gate | Evidence |
|---|---|
| Build | Pinned compiler and development/release build reports for root/test/tools |
| Tests | AUnit all passing, generated fixtures reproducible, positive/negative/headless/GUI tests |
| Coverage | >=90% measured line coverage; scope and per-package metrics recorded |
| Proof | GNATprove applicable scopes, justified exclusions and no unresolved mandatory obligations |
| Documentation | GNATdoc, capability matrix, dependency revisions, architecture, state/schema, security and release guides |
| Safety | ZIP/XML/CSS/image/font resource-limit and hostile-content tests, no network/host path escape, source unchanged |
| UX | Keyboard, reading modes, navigation, reflow anchors, search, persistence, annotation and localization integration |
| Accessibility | Semantic tree checks plus platform-specific live accessibility verification |
| Packaging | Clean installation, file association, all runtime assets, actual live smoke per claimed platform |

## 10. Repository layout

    books/
      alire.toml
      books.gpr
      AGENTS.md
      README.md
      LICENSE
      .gitignore
      src/                  # Ada .ads/.adb and books_main.adb
      tests/
        alire.toml
        books_tests.gpr
        src/
        fixtures/
      tools/
        alire.toml
        books_tools.gpr
        src/
      share/
        catalogs/
        icons/
        applications/
      packaging/
        linux/
        windows/
        macos/
      docs/
        IMPLEMENTATION_PLAN.md
        DEPENDENCIES.md
        ARCHITECTURE.md
        FORMAT_SUPPORT.md
        PACKAGE_CONTRACTS.md
        STATE_FORMAT.md
        SECURITY.md
        TESTING.md
        RELEASE.md
        TASK_STATUS.md

Use project naming/style standards and adapt exact directories to verified sibling conventions. No library management core, database or library-related panels.

## 11. Definition of done

V1 is complete when a user can install the reader, open an EPUB from its existing location, navigate and comfortably read supported reflowable books, change typography without losing their place, search/select/copy, create and find annotations, close/reopen and recover state, operate through keyboard and supported assistive technology, and export notes without changing the original file. All mandatory phase acceptance tests and release gates must pass; resource budgets and unsupported combinations must be explicit, not disguised by silently losing content or reporting success.

The implementing agent must not introduce a book catalog, persistent index, library database, managed book copies or folder scanning at any point.

## 12. References and assumptions

- EPUB 3.3: https://www.w3.org/TR/epub-33/
- EPUB Reading Systems 3.3: https://www.w3.org/TR/epub-rs-33/
- EPUB 2 specification resources: https://idpf.org/epub/20/spec/
- Unicode UAX #9 (bidi): https://www.unicode.org/reports/tr9/
- Unicode UAX #14 (line breaking): https://www.unicode.org/reports/tr14/
- Unicode UAX #29 (text segmentation): https://www.unicode.org/reports/tr29/
- Existing projects: https://github.com/bracke/guikit, https://github.com/bracke/textrender, https://github.com/bracke/archive, https://github.com/bracke/files, https://github.com/bracke/imagelib, https://github.com/bracke/zlib, https://github.com/bracke/project_tools.

Default decisions made in this plan: project name Books (crate and executable books), dual license matching companion GUI apps, Linux-first validation with three-platform target, proposed resource budgets, JSON per-book state and TOML settings, bounded recent list, and native versioned locators rather than mandatory full CFI interoperability. These can be revised before implementation. ZIP refactoring, XML availability, shaping capability and host dialogs are explicit dependency-audit tasks. Actual upstream APIs and local commit IDs must be verified before coding; the plan is not a claim that those enhancements are implemented.
