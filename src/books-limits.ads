--  Binary sizes. Charge cumulative work separately from resident storage.
package Books.Limits with Pure, SPARK_Mode is
   type Size is range 0 .. 2 ** 63 - 1;
   MiB : constant := 2 ** 20;
   Max_File : constant Size := 2 ** 31 - 1;
   Max_Entries : constant := 50_000;
   Max_Path : constant := 4_096;
   --  The decoded ZIP index a book keeps: each entry is charged Index_Entry
   --  bytes for its record, map node and string headers, plus its name twice
   --  (key and path) and its format metadata.
   Max_Index : constant Size := 16 * MiB;
   Index_Entry : constant Size := 512;
   --  The central directory a book's index is read from, and the entry list
   --  Archive builds from it before Books trims it, by Archive's own measure
   --  (Zip.Resident_Bytes). That list holds about 24 bytes an entry more than
   --  Books charges, plus display names and comments, which the directory
   --  bounds; so a book within Max_Index stays well within Max_Index_Scan.
   Max_Directory : constant Size := 16 * MiB;
   Max_Index_Scan : constant Size := 40 * MiB;
   Max_Resource : constant Size := 64 * MiB;
   --  A video or sound of a book is copied out to a file to play it, a
   --  piece at a time: at most this much. A still of a video without a
   --  poster is taken from the first Max_Video_Still bytes of its file.
   Max_Media : constant Size := 16 * 1024 * MiB;
   Max_Video_Still : constant Size := 32 * MiB;
   --  A book given as the one EPUB inside another ZIP is read into memory
   --  whole: at most this much, and Inner_Cache across all open tabs.
   Max_Inner_Book : constant Size := 128 * MiB;
   --  A comic's pages: at most this many pictures.
   Max_Comic_Pages : constant := 10_000;
   --  A book is read into memory whole when it opens, its snapshot: at most
   --  this much, and Snapshot_Cache across all open tabs. A larger book, or
   --  one past the budget, is read from its file, checked at each read.
   Max_Snapshot : constant Size := 256 * MiB;
   Max_Expanded : constant Size := 4_096 * MiB;
   Max_Work : constant Size := 512 * MiB;
   Max_Document : constant Size := 16 * MiB;
   Max_CSS : constant Size := 4 * MiB;
   Max_Depth : constant := 256;
   Max_Nodes : constant := 1_000_000;
   Max_Pixels : constant := 32_000_000;
   Image_Cache : constant Size := 128 * MiB;
   Font_Cache : constant Size := 64 * MiB;
   --  Host fonts each renderer loads whole for its per-glyph fallback chain.
   Max_Fallback_Fonts : constant Size := 48 * MiB;
   --  The largest host font read whole for shaping: Noto Sans CJK's
   --  collection, the face of last resort for Old Hangul, is 19.5 MB.
   Max_Shaping_Face : constant Size := 24 * MiB;
   Layout_Cache : constant Size := 256 * MiB;
   --  Across all open tabs: the ZIP indexes books keep (four at Max_Index),
   --  and parsed chapters, enough for one at Max_Nodes and Max_Document.
   Index_Cache : constant Size := 64 * MiB;
   Document_Cache : constant Size := 512 * MiB;
   Inner_Cache : constant Size := 256 * MiB;
   Snapshot_Cache : constant Size := 1_024 * MiB;
   --  Working memory, across all tabs: an image's decode in progress (its
   --  encoded bytes and four bytes a declared pixel), a layout's vectors
   --  while it is built, the search results tabs hold, and each view's
   --  display buffers (its combined glyph atlas, image rows cut to fit).
   Decode_Scratch : constant Size := 256 * MiB;
   Reflow_Work : constant Size := 256 * MiB;
   Search_Results : constant Size := 16 * MiB;
   Display_Buffers : constant Size := 128 * MiB;
   --  The whole process's data (the host's data-size limit: its heap, task
   --  stacks and private mappings), past which an allocation fails as
   --  Storage_Error and the work needing it is refused, rather than the host
   --  running out of memory. It also bounds what no pool above charges:
   --  a decoder's own tables, glyph shaping, the toolkit's widgets.
   Max_Process : constant Size := 6 * 1_024 * MiB;
   --  The GPU memory the renderers allocate, across all windows: atlases,
   --  vertex, readback and multisample buffers (Guikit.Device_Memory). The
   --  multisample target of a 4K window at four samples is 132 MB.
   Device_Memory : constant Size := 512 * MiB;
   Max_Workers : constant := 4;
   Max_Queued : constant := 64;

   --  Test an addition without ever evaluating an overflowing sum.
   function Fits (Used, Extra, Ceiling : Size) return Boolean is
     (Used <= Ceiling and then Extra <= Ceiling - Used);

   --  Test a product before allocating a buffer.
   function Product_Fits (Rows, Columns, Ceiling : Size) return Boolean is
     (Rows = 0 or else Columns <= Ceiling / Rows);
end Books.Limits;
