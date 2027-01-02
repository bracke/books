# Resource policy and remaining risks

All ZIP reads use the sibling Archive implementation. Books never extracts an entry.
Member names are validated as UTF-8. Invalid segments, backslashes, controls, absolute
paths and colons are refused. URI components are separated before percent decoding.
Escaped separators and encoded dot segments are rejected. A reference is resolved as an
EPUB reading system parses it against the container root: a literal parent segment pops
a container path component, and past the root stays there; a path-absolute reference
starts at the root; a network-path (//), scheme or drive letter is refused. No result can
name anything outside the container or open a host resource.

Initial open and source checks use Hostkit.Regular_Files.Open_Read to validate the
opened descriptor and reject devices, FIFOs and directories. The original source
descriptor stays open across all Archive requests, which read it as a byte source
(Archive.Archives.Byte_Sources) by seeking and reading, with no descriptor filesystem
such as /proc/self/fd on any host. Before and after each resource read Books checks
that the path still holds the book: where its size and modification time (to the
nanosecond where the host keeps them) are those it had when the file's SHA-256 last
matched, without hashing again; otherwise a regular file there must have the book's
SHA-256, which is then the size and time a read relies on. A path change to different
bytes, a non-regular file or disappearance invalidates the source. An in-place write
that keeps both the size and the modification time is not hashed for; each entry read
is still checked against the CRC-32 and size of the index read at open, so a changed
entry fails as corrupt and is not used. That check applies only to a book read from its
file. Normally Books keeps the bytes it hashed at open as a snapshot: in memory, up to
256 MiB (Limits.Max_Snapshot) within a 1 GiB pool across tabs, else in a private copy
(mode 600) under the cache folder's books/snapshots, written in the same pass as the
hash, removed at once where an open file can be removed (POSIX) and when the book closes
elsewhere; a copy a crash leaves there is removed when Books next starts, once it is 10
minutes old, unless a running Books still has it open. The book's own descriptor is then closed, and it is read from the snapshot, so
a later change to the file cannot reach it. Where no copy can be made, the disk full
for instance, the partial copy is removed and the book read from its file as above.

| Budget | Enforcement |
|---|---|
| File | 2 GiB minus one byte, the upstream Natural offset limit |
| Index | 50,000 entries, 16 MiB central directory, 4,096 bytes per raw or Unicode path; 16 MiB of decoded index kept per book, each entry charged 512 bytes plus its name twice and its format metadata, with comments and display fields dropped; 40 MiB for the entry list Archive builds before Books trims it, by Archive's Zip.Resident_Bytes |
| Output | 64 MiB per member, 4 GiB declared aggregate, 512 MiB cumulative reads per open, each member counted once when read whole and every failed read counted again; a member stored without compression is not counted, as it cannot expand; narration audio at most 512 MiB a file |
| XML and XHTML | 512 KiB per document to bound GNAT UTF conversion scratch space, 20,000 elements, depth 256 |
| XML names | 256 bytes per name, 64 attributes including bindings per element, 512 bytes per binding URI, one million namespace comparisons |
| Fallback | Maximum 32 manifest items in a chain |

Cancellation is checked between hash chunks, central directory entries, payload callbacks,
and XML events. Archive checks the entry count and directory byte limit before building
the index, and the memory of the entry list it builds, record, strings and allocation
headers, against 40 MiB (Limits.Max_Index_Scan) before each entry is added. Repeated hashing costs are outside the expanded-byte budget. Books.Budgets charges
retained pixel data, embedded font atlases and glyph and line vector capacity against
the process-wide Books.Limits pools of 128, 64 and 256 MiB respectively. It also charges
every open book's ZIP index (see Index above) against a 64 MiB pool, and every parsed
chapter against a 512 MiB pool: its tree and node vectors at capacity, its visible text,
its anchors at 64 bytes each and the strings of its tree. A book that is the one EPUB inside
another ZIP is read into memory whole, at most 128 MiB (Limits.Max_Inner_Book), and charged
against a 256 MiB pool while it is open; it is then the book's snapshot, and the outer file
is closed. These pools hold across all
tabs, so a book or chapter past what other tabs leave is refused as too large. Shared
leases return capacity when the last owner releases a resource. Working memory has pools
of its own, across all tabs too. An image's decode in progress is charged its encoded
bytes and four bytes for each pixel its header declares (the most the decode bounds allow
when it declares none), against 256 MiB; a decode waits while others hold the pool,
for at most ten seconds, then the image is refused. A layout being built is charged its
vectors as they grow, before each paragraph, against 256 MiB, and the charge moves to
the layout pool once it is built. Search results are charged with their snippets against
16 MiB, and the list ends where the pool does. Each view's display buffers, its glyph
atlas combined with a chapter's book fonts and the rows of an image cut to fit a frame,
are charged against 128 MiB: without room the host's fonts draw the chapter, and a cut
image is left out with the limit shown. GPU textures and buffers are uploaded from these
charged bytes. Everything else Ada allocates is
counted too, by whichever library allocated it: a decoder's own tables, glyph shaping, the
toolkit's widgets, copies, metadata and the run-time's own blocks. Books.Heap replaces
GNAT's three allocator entry points (__gnat_malloc, __gnat_free, __gnat_realloc), counts
each block at the size malloc gave it and refuses an allocation past 6 GiB
(Limits.Max_Process) with Storage_Error, so the work needing it is refused rather than the
host running out of memory. This holds on every host. Raising that Storage_Error itself
allocates, so a refusal lets its task take up to eight blocks of at most 4 KiB past the
ceiling for the raise. Tasks allocating at the same instant can together pass the ceiling by
what they asked for. Memory C libraries allocate (GLFW, the Vulkan loader and driver) is
outside that count. For it, Books also has the host enforce the same 6 GiB
(Hostkit.Memory_Ceiling), keeping a lower ceiling a user set. Linux enforces it as the
data-size limit (RLIMIT_DATA: heap, task stacks and private mappings), which programs Books
starts inherit, and Windows as a job object's process-memory limit on committed memory,
which programs Books starts (a browser for a link) break away from. macOS has no such
ceiling: it will not lower the data-size limit. There Books.Heap counts the rest of the
process against the same 6 GiB instead: the host's physical footprint
(Hostkit.Memory_Footprint, which on Apple silicon takes in GPU memory too) less its own
count, read again every 1,024 allocations and before each one of 1 MiB or more, and
before a refusal after the allocator gives back the freed blocks it keeps cached. On Apple
silicon that footprint keeps counting what C freed (CI), so freed C memory stays counted
there. C's large allocations are asked about too: every malloc zone registered at start,
and the default zone where needed, has its allocating functions wrapped
(Hostkit.Foreign_Allocations), so malloc, calloc, valloc, realloc growth, memalign and
their typed variants are refused as out of memory past the ceiling, with what the last
read showed; frees are left alone, so no count drifts. Small blocks on Intel take a fast
path past the zone tables and are seen at the next read. What a C library takes outside
malloc (its own mappings, IOSurfaces) is seen at the next read, and a zone created later
is not wrapped.
GPU memory the renderers allocate (atlases, vertex, readback and
multisample buffers) is counted across all windows (Guikit.Device_Memory) and kept within
512 MiB (Limits.Device_Memory); past it an allocation fails as out of device memory and
the frame is not drawn. Swapchain images are counted at four bytes a pixel, and where the
driver reports what the process uses (VK_EXT_memory_budget) what it took for itself
(pipelines, command buffers, its own bookkeeping) counts too, as of its report before each
allocation.

A chapter has a 256 KiB stylesheet budget, 32 imports, import depth eight, a four
million unit CSS work budget and a 32 KiB paragraph limit for segmentation scratch
space. Bidi layout rejects a line exceeding 8192 bytes. The desktop holds up to 32
tabs and queues 128 events. An overflowing input batch is discarded, the prompt is cancelled and a warning is shown. Global memory use and input
responsiveness on large or hostile books still require qualification.

Books.Media accepts any image bytes Imagelib detects (PNG, JPEG, GIF, WebP, SVG, TIFF,
BMP, ICO, PNM and XPM) from local manifest entries with an image/* media type. It caps
input at 8 MiB, source dimensions at 16,384 per side and area at 8,388,608 pixels.
The output's longest side is at most the page's in pixels, at least 768 and at most 2048. Chapter loading stops requesting images after
16 attempts or after reaching 12 MiB of decoded buffers. The last buffer may cross
that threshold. No external font or stylesheet location is fetched. The XHTML 1.1, XHTML 1.0
Strict and Transitional, and NCX 2005-1 public and system identifiers must match literal text.
None can authorize DTD loading: the XHTML DTDs' named character entities come from a fixed
built-in table, and a document cannot declare entities of its own.

User state is sensitive. See [storage](STORAGE.md) for private files, recovery and
export behavior. Export refuses .epub paths, links and the active publication. The
desktop also checks open paths and the user configuration directory. Atomic rename
does not protect against a hostile process racing an ancestor directory change.

## Web links

Books.URIs.Web_Link permits a limited subset of HTTP and HTTPS anchors, up to 256
ASCII bytes with a DNS-style host, no credentials or explicit port, and a restricted
path, query and fragment. This check is separate from publication resource lookup.
The reader returns the target to a read-only confirmation view. Ctrl+Enter can
request the handoff only after the complete address fits the view. Escape cancels.
Repeated key events cannot trigger the action. The desktop checks the address again
and passes it as one argument to Hostkit.Process.Open_Native. Smoke tests and headless
runs never launch an external application. A browser may follow redirects after handoff.

## Online catalogues

Catalogues are fetched only when the reader opens one, through Httpclient with its
certificate checks, a bounded number of redirects and a 512 KiB page limit. No
cookie is sent, and a book being read never causes a request.

A catalogue's login is sent only to its own origin (scheme, host and port);
Httpclient strips it from a redirect to another. HTTP Basic is sent over https
only: where plain http offers nothing else, Books says so and sends nothing.
Digest never sends the password. A login is kept in memory for the session
and, once the server accepts it, in the system's keyring (Hostkit.Secrets), not
in settings.toml; one refused is dropped, and removing the catalogue removes it
from the keyring. The password prompt shows asterisks, gives screen readers the
same, and cannot be copied from.

OPDS OAuth tokens are sent as Bearer over https only, asked for and refreshed
at https addresses only; for the password flow the user name and password go
to the token address once and are not kept (the spec says so), the token is.
The browser sign-in opens the catalogue's page only when Enter is pressed. Its
answer is an opds: link: on macOS an open-URL event to the running Books,
elsewhere a new Books started with it, which writes it to a private folder
(sign-in, mode 0700, each link 0600) and exits. A link is taken only while a
sign-in waits and only when its id is that catalogue's authentication document
id; any other is left for another Books or removed after ten minutes. A
website that opens an opds: link when no sign-in waits changes nothing.
Feeds are parsed as data by Books.XML (no entities, at most 20,000 nodes) and
Jsonlib (depth 32). A book downloads into the Downloads folder, under a name cut
from its title (no path separators, control characters or leading dots, at most
100 bytes), never over an existing file; it is written to a temporary file and
renamed when complete, at most 1 GiB, and a failed or stopped download leaves
nothing. It is then opened like any other local book.

## Publication fonts and file chooser

Only the document loader can request publication fonts. The CSS source must resolve
to a local resource with a supported manifest font type. At most four face descriptors
per chapter can request up to 4 MiB each. Each face considers at most 2,048 distinct
code points and accepts raster rectangles up to 192 pixels per side. All faces share
one 2048 by 512 chapter atlas. The view combines this with its regular atlas while
displaying embedded glyphs. No font file is extracted or registered with the system.
Unsupported fonts, blocked URLs and missing glyphs fall back to the reader font.
A hostile font can still consume time inside a single upstream parse or raster call.

Only an explicit open command displays a folder listing. The chooser processes at
most 2,048 entries from a directory search, skips hidden names and symlinks, and
displays directories and EPUB files. Enumeration itself uses Ada.Directories and
may block on a slow filesystem. The limit covers entries processed by Books.
