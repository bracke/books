# Architecture and ownership

The synchronous CLI owns one limited Books.Containers.Source per argument. Books.Handles
acquires a read-only descriptor through Hostkit.Regular_Files on Linux, macOS or Windows
and is the Archive byte source for the book: the ZIP reader indexes and streams through
Zip.Index_Source and Zip.Stream_Payload_Source (archive 9fe1a19), seeking and reading that descriptor, and
never reopens the book by name. Zlib checks the declared member count before indexing.
The ordered name map owns copies of validated entries.

Books.Publications.Load requests container.xml and OPF resources. Books.XML builds a
bounded sequence of metadata elements in opening order. Parent indices and expanded
names keep namespace scope explicit. Books.URIs resolves publication paths before
manifest lookup. A successful load returns a value snapshot with its SHA-256 identity,
metadata, manifest and ordered chapter occurrences. A failed parse discards partial
results. The snapshot contains no handle. Its caller owns the source for further reads.

Books.Errors assigns stable keys to failures. Only the application maps them to
localized text. No UI, operating-system action or networking dependency is reachable
through document instructions. The typography probe is a separate tools executable.

The desktop owns one Books.Reader.Session per tab and a shared Textrender atlas.
Books.Navigation parses guides separately from chapter content. Books.Documents
retains ordered XML nodes, computed styles, logical UTF-8 bytes and fragment targets.
Books.Layout measures graphemes and records the range of logical bytes for each visual
glyph. Resize and typography changes stage replacement content before swapping the flow.
Books.Rendering produces Guikit draw commands and builds a Vulkan submission. The
headless path ends there. The native path presents the batch before reusing its atlas.

GLFW callbacks enqueue events. Books.Desktop drains the queue on the window thread.
One Ada task services open, resize, next-match and list requests from the bounded tab array.
For an open it owns a detached candidate. For a search or resize the tab retains the current
frame and lends the source to the candidate through Containers.Move. The worker has a separate
Textrender renderer for metrics. Collect returns ownership before checking cancellation and
request kind. A closed tab loses its request number and its detached result is finalized.
Shutdown collects outstanding work. Initial layout, direct chapter turns, style commands,
state restoration and snapshot creation still run on the window thread. A separate Ada task
commits frozen per-publication state. The UI drains it before restoration and shutdown.

Books.Search uses prefix matching over normalized graphemes. A ring maps each normalized byte
back to the source cluster. Next and previous retain a wrap candidate. List mode streams
matches through a callback and stops on a 101st distinct result. Snippets use at most 96
bytes and end on UTF-8 boundaries. The logical image text stays identical with and without
pixel decoding. Books.Media shares bounded RGBA buffers with Guikit. The accessibility tree
is produced from logical ranges alongside the visual submission.

See [storage](STORAGE.md) for process ownership, anchors, backups and exports.
