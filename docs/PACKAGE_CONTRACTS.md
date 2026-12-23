# Public contracts

- Books.Containers.Open resets its source even on failure. Ready permits Fingerprint.
  Serialize Open and Read on the owner. Only the cancellation token is thread-safe.
  A stale read invalidates the source. Scope exit releases the descriptor. Books.Handles
  is the Archive byte source over that descriptor: Size and Read seek and read it.
- A successful Resource owns its unbounded byte string. Access Data only on OK.
  The caller supplies a maximum that may lower the per-member ceiling.
- Books.URIs.Resolve accepts an already canonical base path and one encoded reference.
  Decode once. Never send a returned path to a filesystem API. Only a valid result
  has path, query and fragment fields. Resource keys are case-sensitive.
- Books.XML.Parse replaces the output vector. Element zero denotes no parent.
  Metadata mode concatenates direct character data. Mixed mode retains text
  nodes in document order. Last is the inclusive subtree end.
- Books.Publications.Load returns independent strings and containers. Occurrence IDs
  start at one, including repeated and non-linear references. Reference identifies
  the chosen XHTML fallback in the manifest.
- Jobs.Cancellation is monotonic. A job result must match all three Job_Key fields.
  The desktop serializes open requests on one Ada task.
- Books.Reader owns its source and current chapter. Check Status before reading the tab.
  Notice reports recoverable navigation or resize failures. Locations use occurrence and
  zero-based UTF-8 byte offsets within the current logical text. They are session-local.
- Books.Layout ranges are half-open. Hit returns zero for empty space. A failed Reflow
  clears the candidate flow. Books.Rendering.Draw borrows the font atlas for the batch.
- Books.Reader.Prepare runs under exclusive worker ownership. Finish uses the window
  thread's font after handoff. Open performs the same two operations synchronously.
- Books.Search.Scan reports half-open source byte spans. A zero limit denotes absence.
  Ignore both output spans on a non-OK status. The maximum query is 4096 UTF-8 bytes.
- Reader.Start_Work transfers sole source ownership into a detached session. Collect
  restores ownership even on cancellation. Closing the tab disposes of the candidate
  after rendezvous. Reader.Finish, navigation and editing operate on the UI thread.
- Locations.Anchor is the durable form of a location. Its digest belongs to the enclosing
  state. It quotes Documents.Own_Text, the chapter's text without generated content.
  Resolve returns -1 on an incompatible chapter, ambiguous match or absent context.
- Files.Owner holds one nonblocking exclusive lock. Storage.Capture freezes a snapshot
  before dispatch. Commit needs that owner throughout its call. A stale completion cannot
  clear newer dirty state. Saving a future schema returns Newer_Schema or Unavailable.
- Media.Picture shares RGBA storage by reference. Documents.Load may omit image decoding
  for search while retaining identical logical alt text and offsets.
- Reader.Extend_Across retains up to 64 completed chapter segments and up to 1 MiB
  of completed text with separators. The current chapter is separate. Selected_Text
  joins the spans in primary reading order with LF separators. Annotation endpoints
  identify their own occurrence and path. Non-linear occurrences are skipped.
- Count_Pages uses the same image-aware reflow pipeline as the active chapter. It
  retains cumulative counts only. Book_Page returns zero until a complete count is
  collected or while viewing non-linear content. Layout changes discard the count.
- Reader.Activate can return a web address for confirmation. It clears the output
  on a miss or internal navigation and never opens a host application itself.
  URIs.Web_Link checks the restricted syntax described in SECURITY.md.
- CSS.Compute collects at most four local face descriptors. Documents.Load matches
  them against the publication manifest and visible text when loading media.
  Books.Embedded.Add releases Textrender font data before returning. A chapter owns
  its glyph metrics and immutable alpha pixels. The submission borrows the combined
  atlas from the view until presentation. Avoid modifying the view during that time.
- Reader.Turn, Reader.Restyle and Reader.Leap go through Start_Work, Process and Collect. A
  cancelled job returns the source without replacing the displayed document. Collect also
  checks the session generation and pending operation.
- With Defer, Execute, Follow, Start_Over, Activate, Jump_To, Go_To_Result, Go_To_Page, Extend_Across and
  Drag_Page run a move inside the current chapter at once. A move to another chapter sets
  Pending to Leap, stores its Route in Way and sets Queued, and leaves the page unchanged;
  the caller clears Queued and starts the job. Collect applies the route's history step,
  match, page, selection or mark state from Way once the chapter is adopted. Asking for the
  leap already pending keeps it; a move run at once drops it. Start_Over clears marks and
  history at once and goes to the first linear chapter without recording history. Drag_Page and Drag_To extend a pointer
  selection relative to the original occurrence and logical cluster.
- Reader.Look_Around stages a Look_Around job for the next or previous linear chapter, laid out
  at the current options and height into Ahead or Behind; Collect fills only that Part, records
  a failure as an empty Part so it is not tried again at those options, and changes nothing
  else. Ready holds while that Part matches the neighbour, the options and the height. Adopt
  makes it the current chapter without loading and moves the chapter left into the other Part.
  The desktop lets continuous scrolling run while a Look_Around job is pending.
- Books.Chooser.Browse lists one directory. Resolve interprets typed paths relative to
  the displayed folder. A failed listing clears prior entries.
- Budgets.Reserve releases the old lease before attempting a new charge. Copies
  share an atomic reference count. Images, chapter font sheets, layout vector
  capacities, ZIP indexes and parsed chapters are accounted independently. Release gives
  up a lease's share; Containers.Move hands the index's lease to the new owner. Reflow may fail with Too_Large while
  the previous layout is still displayed. Moving a flow must transfer its lease.
