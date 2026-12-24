# Headless validation

Run from the root with writable sibling build directories and an Alire index containing
GNAT Native 15.2.1 and AUnit 26. See the README for build commands.

- `alr -n test` delegates to the child crate and runs books_tests. Inspect the Alire test
  log for AUnit totals. The explicit equivalent is `(cd tests && alr -n run books_tests)`.
- `tools/bin/check_all` builds root and tests, runs AUnit, runs it again with every crate in
  the release profile (as a release is built, so a fault only the optimizer shows is caught),
  checks the diagnostic catalogue, compares fixture bytes and exercises the package, frame and
  command paths.
- `tools/bin/check_coverage` instruments all Books production units with gcov at -O0,
  resets prior Books counters, runs AUnit and CLI cases and enforces 9,000 basis points.
  It requires a gcno for each src body or standalone spec. It sums file records under src/
  using Project_Tools.Gcov, omitting gcov's combined footer. Test, tool, runtime and sibling
  lines are outside the production denominator. Rebuild normally after coverage.
- `tools/bin/probe_text share/fonts/DejaVuSans.ttf share/i18n` runs the T03
  integration probe. It checks fi substitution and feature ranges against DejaVu Sans.
- `alr exec -- gnatprove -P books_proof.gpr -u books-limits.ads --mode=flow` checks flow.
  Use `--mode=prove --level=1` for arithmetic proof in an environment permitting Why3 sockets.

## Fixtures and structural expectations

Fixtures.Build is a deterministic Ada ZIP writer for tests. The default EPUB contains a
stored mimetype, container, OPF, navigation document and a DEFLATE chapter.
`tools/bin/make_fixture OUTPUT` writes that fixture, replacing OUTPUT. Never use a book
path as its output. The expected model has title Fixture, identifier urn:example:books,
language en, nav.xhtml and a single linear occurrence referring to c at one.xhtml.
Tests assert structural fields directly. Variants change one record or OPF construct.

The basic.epub SHA-256 is `44b835d6e57f8c98810cffdaaef93def63a83fe16c37387d431869001c2f13f4`.
The unmodified DejaVu Sans test font SHA-256 is
`ae7b7855e115a5966d8b1b3f80f254ccc117ec86f9965e202ee2940453837280`.

## Reader checks

- `bin/books --headless-gui tests/fixtures/basic.epub` reads a chapter, measures text,
  rasterizes glyphs and builds the Guikit submission without creating a surface.
- `bin/books --headless-smoke tests/fixtures/basic.epub` also exercises keyboard, pointer,
  navigation, typography, search and tab commands. It also checks close during open, stale-result disposal, and duplicate-path activation.
  The no-file form checks both catalogues including toolbar and diagnostic keys.
- `bin/books --live-smoke tests/fixtures/basic.epub` requires a desktop and Vulkan.
  It attempts presentation and exits. A successful present still needs visual checks
  for readable content, resizing, event handling and screen-reader access.

## Damaged and hostile books

Test_Damaged makes its corpus rather than shipping one. It takes two sample books, a
stored one with a style sheet and two chapters, and a deflated one with data descriptors.
Every truncation of each is read, and every byte of each is overwritten three ways: zero,
0xFF, and its lowest bit flipped. Seventeen hostile books are added:
- deep nesting, a 1 MiB attribute and a 1 MiB word, 100,000 empty elements;
- entity expansion through an internal subset, and an undefined entity;
- absurd CSS numbers, a style sheet importing itself, 10,000 nested blocks and a
  200,000-part selector;
- a 2,000-item spine of one chapter, 5,000 nested contents lists;
- links and images that point outside the book, a drawing a billion pixels wide;
- a chapter of only markup, and binary in place of the package.

Each is opened and read through to its last chapter. None may raise or take 10 s, and
its outcome must have a translated diagnostic. No truncated book may open. The run
reads 13,300 books: 2,171 open, 5,509 fail as ZIP errors, 5,529 as integrity errors, 87
at a limit and 4 as XML errors. The slowest took 0.077 s.

## Local corpus

The following TeX Live 2024 files were read in place under texmf-dist/doc. Each
passed both --headless-gui and --headless-smoke. Hashes before and after matched.
The versions are TeX Live package revisions. No sample is redistributed.

| Path | Revision and license evidence | Strict --check |
|---|---|---|
| generic/tex-refs/tex-refs.epub | 57349, GFDL per README | Passed |
| context/third/handlecsv/handlecsv.epub | 70065, manual dated 2024-02-21, CC BY-SA 4.0 per its copyright section | Passed |
| context/documents/general/manuals/epub-mkiv-demo.epub | 70360, TeX Live lists context as other-free | Failed, both declared SVG files are absent |

SHA-256 in table order

    03976492eef5fde88659cc9000b01b3dd31a0db01c523ee46ec80908cdcc5a1d
    a6ae9770299a5e54f0215d33b2fb615ff71d56177f5d8464d8051b674c07be46
    4d339c9535c634d87706869da496cf31d44979a97df9463eb6558f98ac16f252

The first two use the XHTML 1.1 doctype. Test_XML checks the inert declaration,
duplicate declarations and refusal of internal subsets. Test_Publications distinguishes
strict package validation from the reader's optional image warning.

## Risk mapping

| Risk | Local checks |
|---|---|
| ZIP integrity and traversal | Test_Containers, Test_URIs |
| Namespace confusion and malformed packages | Test_XML, Test_Publications |
| Repeated occurrences and non-linear reading order | Test_Search, Test_Navigation, Test_Publications |
| XHTML semantics, CSS work and image budgets | Test_Documents, Test_Media |
| Bidi, pages, hit testing, accessible structure | Test_Reader, probe_text |
| Stale work, persistence, invalid state and export | Test_Search, Test_Storage, command smoke |

## External EPUB checks

Both sample packages declare public domain in the USA in dc:rights. The checked
versions are [Alice’s Adventures in Wonderland](https://github.com/futurepress/epub.js/blob/eee359d0790002115a1156a9833c54f4bcd44c1d/test/fixtures/alice.epub)
and [Pride and Prejudice](https://github.com/Gluejar/pride_and_prejudice/blob/f6f23ecba9d1f404e858f89f97a697746475db86/pg1342.epub)
(Gutenberg 1342, conversion 2013-03-13). The latter uses single quotes in the
XHTML 1.1 and NCX declarations. The first run rejected that XHTML. The parser now
accepts either matching delimiter and validates the root name.

The [W3C EPUB 3.3 test index](https://w3c.github.io/epub-tests/epub33/index.html)
identifies the following four checks. The [test sources](https://github.com/w3c/epub-tests/tree/eb2a2eb0ba49c3dc9885c825739bd6315b49587f/tests)
carry the [W3C document and software license](https://www.w3.org/Consortium/Legal/2015/copyright-software-and-document).
These results cover four scenarios and do not establish EPUB conformance.

| Publication | Headless reader assertion |
|---|---|
| pkg-spine-order | Four rendered chapters follow spine order despite conflicting filenames and manifest order. |
| pkg-spine-duplicate-item-rendering | Three references to the second item load as distinct occurrences. |
| pub-xml-non-validating_comment | The commented-out navigation document stays outside the two-item spine. |
| pkg-spine-nonlinear-activation | Activating the link at its laid-out coordinates displays the non-linear chapter. |

For each W3C directory, store mimetype first without compression. Add META-INF/container.xml,
EPUB/package.opf and the unmodified EPUB manifest resources in manifest order.
For the recorded hashes, use Info-ZIP zip -X with file times set to 2023-01-01 00:00 UTC
in a scratch copy. Name each archive after its directory with an .epub extension.
Run from the Books root with the six archives in one directory.

```
(cd tests && alr exec -- gprbuild -P corpus.gpr -p)
tests/bin/check_corpus /absolute/path/to/corpus
bin/books --check /absolute/path/to/corpus/*.epub
```

[Corpus hashes](corpus.sha256) cover only the external files. Run sha256sum -c
with that file from the corpus directory before and after the checks.
No external publication is included in the reader or test suite.

### The whole W3C test suite

All 209 publications in the same test sources (eb2a2eb) were packed as above, one
EPUB per directory that holds a mimetype file, and each was run through
`bin/books --check` and `bin/books --headless-smoke`. The smoke opens the book,
pages, resizes, zooms, searches, selects across a page edge and saves state.

205 pass both. The other four are refused, which each test allows or asks for:

| Publication | Result | What the test asks |
|---|---|---|
| pub-foreign_bad-fallback | unsupported format | A disk image with a Photoshop fallback; an error is allowed. |
| pub-xml-external-id | XML error | The external entity must not be resolved; an error is allowed. |
| pub-xml-names | XML error | An element name with two colons; an error is required. |
| pub-xml-non-validating_unclosed | XML error | An unclosed element; an error is required. |

The first run refused 20. Fixing them changed Books in four ways:

- An SVG content document in the spine is read as a chapter (11 tests). It is
  shown as a page holding that drawing; a fixed one is sized by its viewBox.
- A package version below 3.0 (here "0") is attempted, as reading systems must.
  A version is digits with an optional dot and digits; 4 and later are refused.
- A reference is parsed against the container root as EPUB says: parent segments
  past the root stay at the root, and a path-absolute one starts there (2 tests).
  Neither can leave the container.
- The headless smoke no longer requires text on every page: a fixed page of
  artwork skips the drag test, and a selection carried from the chapter before
  counts on a chapter without text (2 tests).

These results show that the suite's publications open and render without error.
Most of its tests are checked by looking at the page, which this does not do, so
they do not establish EPUB conformance.

## Earlier measurements

One development-build command smoke run with GNU time recorded the following
elapsed time and peak resident memory. These numbers include process startup and the
simulated commands. They are individual observations on a busy build host.

| Sample | Seconds | Peak RSS in KiB |
|---|---:|---:|
| tex-refs | 1.05 | 39360 |
| handlecsv | 3.32 | 52064 |
| epub-mkiv-demo | 0.40 | 36384 |

The full development AUnit run measured 2.39 seconds and 54376 KiB peak RSS.
A separate concurrent measurement attempted to start a binary during relinking and
returned 126. The measurements above were taken after check_all completed.

## Additional regression checks

- Test_Storage starts a second copy of the test executable with --probe-writer against
  the test directory. It expects exit 73 while the exclusive lock is held and 0 after
  release. It also checks settings quarantine and recovery, language and binding
  round trips, and annotations spanning two linear occurrences with a non-linear
  occurrence between them.
- Test_Search counts the repeated linear occurrences, jumps to both pages and
  invalidates the count on resize. The command smoke checks numeric entry and retry.
- Test_Media generates tiny grayscale JPEG and indexed GIF images in Ada in addition
  to PNG and SVG, and PNM, BMP and XPM images and a PNG declared as WebP, whose bytes
  decide the format. Test_Reader checks paragraph placement and Test_Media checks
  partial and complete image scrolling.
- The command smoke opens the menu, assigns and removes a shortcut, checks the
  language toggle and invokes a command by pointer. It uses a temporary configuration.
- Test_Reader checks inherited widow and orphan counts, impossible counts, a link
  hit without navigation and a clipped confirmation. The command smoke checks that
  a pending address cannot be edited or confirmed before rendering and that Escape
  cancels. No browser is invoked by these tests.
- Test_Endurance runs under Test_Reader on Linux. It opens 64 fresh sessions and
  compares the source bytes and /proc/self/fd and /proc/self/task counts. A generated
  512-paragraph chapter must occupy at least 512 narrow pages. At both the narrow
  and wide widths it checks every line's range against the previous endpoint and the
  final endpoint against the full visible byte count.
- Test_Media puts the bundled DejaVu Sans into a generated publication and checks
  local font selection, the combined submission atlas, fallback and reflow. Invalid
  bytes and a remote font reference must both use the reader font.
- Test_Reader checks equal-width cells, narrow table wrapping, list indentation,
  theme roles, file browsing and missing folders. Test_Documents checks that later
  malformed sizes and display values do not erase earlier valid declarations.
- Test_Storage selects across a non-linear spine gap with Drag_Page and Drag_To and
  then reverses direction. Test_Search checks worker-driven chapter and style changes.

## Layout and loader stress

Test_Stress ("layout and loader stress") runs in every test run.

- It lays out one chapter of 250 copies of a mixed paragraph set (600 copies pass
  the XML node limit) at 240, 640 and 1600 pixels. Each must finish within 20
  seconds and end on its last page. Here they gave 500, 249 and 151 pages in 2.3
  to 2.9 seconds. A 125-copy chapter took 8.9 seconds before shaping looked up
  font tables in place (shaping 400097f), and 1.1 seconds after.
- It then makes 600 deferred chapter moves over a 24-chapter spine, with a loader
  task of its own laying them out as the desktop does. A move staged while
  another is loading cancels it. The session must end on the last move asked
  for, with no notice and no lease left in any budget pool. In the last run 406
  moves landed and 173 were overtaken; scheduling changes the split.

## Short write and cleanup

On Linux, use the uninstrumented test binary with a 32-byte file size limit.

```
(cd tests && prlimit --fsize=32 -- bin/books_tests --probe-short-write)
```

The child writes a three-byte baseline in a fresh temporary directory and attempts a
4096-byte atomic replacement. It checks that the original bytes survived, then
deletes the baseline and removes the directory non-recursively so leaked temporary
files fail the probe. It returned 0 under the limit and 1 without the limit. The
unlimited run is the negative control. This tests short writes, not a physical
disk-full condition or power loss.

A really full filesystem is tested by `tools/bin/check_disk_full`, which needs root to
mount a 256 KiB tmpfs on a fresh directory (CI runs it with sudo; elsewhere it prints
SKIP and exits 77). There `tests/bin/books_tests --probe-disk-full <dir>` saves state,
fills the filesystem until writes fail, and requires a replacement and a new file to be
refused with the old bytes kept and no temporary file left behind, then a replacement
to save once the filler is removed. Power loss is not tested.

The limit suite reserves the full capacity of each pool, copies the lease, checks
that a one-byte additional request fails, releases the last owner and checks the
total. The container suite rewrites and removes an open book and requires it to read as
it was, from its snapshot in memory and, with that pool taken, from its private copy,
whose mode it reads on Linux. It then cuts the process's file size limit to 100 bytes,
so the copy's first write comes up short, and requires the book to open from its file
with no copy left. With no copy possible either, it replaces a publication with a named
pipe and requires Source_Changed on read and Read_Error on open. Tests keep their copies
in tests/obj/snapshots-new, not the user's cache folder. It also checks a device, directory
and a path containing a NUL byte.

## Source replacement and interrupted writers

Build the optional corpus project as above. These Linux checks create private
scratch directories. The crash probe terminates only its own writer children.

```
/usr/bin/time -v prlimit --nofile=32 -- tests/bin/stress_reader 10000
tests/bin/check_crash
```

The development stress run made 40,000 atomic replacements between two different
EPUBs and 10,000 open/read attempts. Of these, 5,856 returned bytes matching the
opened fingerprint and 4,144 invalidated the source. Scheduling changes the split.
It then completed 10,000 open and resize cycles. All three resource pools returned
to zero after each cycle. File descriptor and task counts stayed at six and three.
Elapsed time was 81.14 seconds and peak RSS was 23,316 KiB.

Longer runs of the same tool, on 2026-12-24, under `prlimit --nofile=32`:

| Cycles | Verified | Invalidated | Wall time | Peak RSS | Descriptors, tasks after |
|---|---|---|---|---|---|
| 300,000 | 33,889 | 266,111 | 12:41 | 44,404 KiB | 6, 3 |
| 1,500,000 | 68,673 | 1,431,327 | 58:05 | 43,568 KiB | 6, 3 |
| 4,000,000 | 210,590 | 3,789,410 | 2:28:30 | 43,320 KiB | 6, 3 |

Peak memory did not grow with the number of cycles, and every pool, descriptor
and task count was back where it started after each cycle.

Ten child writers were terminated when a temporary file appeared. In each trial
the parent reacquired the lock, verified a complete old or new generation and
saved again. This exercises process interruption. Power loss remains untested; a
full filesystem is tested by check_disk_full (see above).
