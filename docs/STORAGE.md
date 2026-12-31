# Local reading data

State lives in the private books directory under Hostkit.Fs.Config_Directory. As in Files,
several Books may use it at once: none owns it for its session. Each rewrite of a file takes
an exclusive Hostkit lock on writer.lock only while it reads, merges and writes, waiting up to
two seconds for another Books writing meanwhile (a save that cannot get it fails and is
retried); a host without locks over the folder writes unguarded. Each file is written to a
temporary file and renamed over the old one. Each Books keeps the text of each file as it last
read or wrote it, and a save takes in what another Books saved since:

- settings: each setting this Books changed since keeps its value, the others take the other's;
  the recent books are those this one opened since, then the other's, without those this one
  forgot. What was taken in is put in force at once (language, theme, page layout, margin,
  column; the reading font and spacing restyle the open book).
- a book's state: a note or bookmark one side added stays, one side deleted goes unless the
  other changed it, one both kept takes the side that changed it (this one's where both did);
  the place, text size, publisher styles and reading speed are this one's where it changed
  them. A tab shows the notes taken in. A reset writes its state as it is.
- statistics: the time this Books counted since is added to the other's, each day and book; a
  book's last day is the later, its first finish the earlier.

Settings are written as they change, as Files writes its own: a change at once, one held (a
key repeating, the wheel, the window resized, the reading speed learned) once it has rested
500 ms, and again as Books ends.

session.conf, as Files keeps its own, holds the windows and tabs open when Books last ended:
written when the last window goes, with every window going then, and taken (read and
removed) by the next start that names no book, so a second Books started meanwhile opens as a
plain start does. For each window a line "window", a line "tab=" and its book for each tab in
order, "active=" and the number of the one shown, then "closed=", a tab's place, a colon and
its book for each tab closed in it, the last closed last. After a tab's line, open or closed,
come what it opens again with: "back=" and "forward=" for each place its history goes to, the
chapter in the reading order and an offset in its text with a colon between, oldest first, and
"selected=" the chapter, start and end of what was selected. A book whose path holds a line end
is left out; a book gone by the next start is left out, and a window left with none. At most
16 windows, 32 tabs, 25 closed tabs and 256 places of history each are read, and 1 MiB: where
a session would be larger, the books are all kept and the extras of the open tabs first, then
of the last closed. A place outside the book reopened is dropped, and a selection kept only
where its chapter is the one shown. Where a book was left is in its own state, not here.

The command smoke uses its own temporary directory. Package inspection and headless frame
rendering leave user settings alone.

- settings.toml schema 1 holds window dimensions, theme and appearance, view mode, margins, column width,
  default text size, the reading font's family and face paths, line and paragraph spacing, alignment, hyphenation,
  page turns (page_turns), language,
  Alt shortcut bindings, publisher CSS preference and at most 20 recent absolute paths. A file without the appearance
  takes it from the theme. Earlier
  schema 1 files without the view fields use defaults. An unrecoverable or newer file disables
  writes. Forgetting a path also replaces the recovery copy on the next settings commit.
- statistics.json schema 1 holds reading statistics: seconds read on each local calendar day
  (the latest 400 days, at most a day's worth each) and, for at most 2000 books by the
  lowercase SHA-256 of the EPUB, the seconds read, the last day read and the day the book was
  first finished. Time counts between two reading actions (a page turn or a scroll) in one
  book up to ten minutes apart; a longer pause counts nothing. A book is finished when its last
  page is shown after a minute of reading it. It is written once a minute while it changes and
  on quitting, the file before it kept as .bak; a damaged file is set aside as .broken- and the
  backup taken. One that cannot be read disables writing it. Books does not send it anywhere.
- vocabulary.json schema 1 holds the words looked up with K, oldest first: at most 2000, each
  with an ID, the word (128 bytes at most), the book's language, its sentence (600 bytes at most),
  the book's title and path, an EPUB CFI of the place, the time of the latest lookup and how many
  times it was looked up; a word again (the same language, ASCII case aside) moves to the end.
  It is written as statistics.json is, merged with what another Books wrote meanwhile (a word
  removed on either side stays removed, lookups counted from both), with the same .bak and
  .broken- handling. Books does not send it anywhere.
- dictionaries/ is read, never written: StarDict dictionaries (.ifo with .idx or .idx.gz,
  .dict or .dict.dz, and an optional .syn) put there, in it or one folder down, are used for looking words up, as are
  those in ~/.stardict/dic and /usr/share/stardict/dic. Of a lookup Books keeps only the word,
  in vocabulary.json.
  Only Enter in the lookup box sends the word, to en.wiktionary.org and then to the book
  language's wikipedia.org, over HTTPS through httpclient.
- The lowercase SHA-256 of the entire EPUB names a schema 1 JSON file. Its contents include
  the digest, last location, text preferences, the book's own reading speed (reading_speed,
  words a minute, only from 50 to 2,000) and at most 256 annotations. UUID-style IDs
  use 16 random bytes. Each mark has timestamps, color, a bookmark flag, two anchors,
  up to 4096 bytes of note text and up to 512 bytes of quoted text. The JSON limit is 4 MiB.
- Anchors include a spine occurrence, member path, node identity, scalar and byte offsets,
  affinity and nearby text. The text offset and the nearby text are in the book's own text,
  without generated content, so a style change that adds or removes ::before and ::after
  text leaves them in place; an anchor saved without a text offset resolves against the
  drawn text as before. Context repair requires an unambiguous match. Each anchor also
  keeps its EPUB CFI in its chapter (the path after "!"), which exports give in full; it
  is filled in for an anchor saved without one when its chapter is read. Where an anchor's
  context no longer fits at its offset, its CFI is tried first and taken where the context
  fits there; this tells apart places where the context occurs more than once. A changed digest selects independent state.
- A book of several renditions keeps one state for all of them. The last location and each
  mark name the package of the rendition they were kept in ("rendition"). Marks of another
  rendition than the one read are kept as they are, set aside, and written back unchanged;
  they come back when their rendition is read again, and exports list them, without a CFI.
  A last location kept in another rendition is not looked for; the book opens where that
  rendition starts. State saved before renditions were named belongs to the rendition read.
- Position changes wait one second. Annotation changes commit promptly. A dedicated Ada task serializes
  writes, syncs private temporary files beside the target, renames and requests directory
  sync. A last valid snapshot goes to .bak. A reset updates both copies. Recovery can move
  damaged JSON to a .broken- file. Undoing a reset from that file is unsupported.
- Exports are separate JSON or Markdown files. Treat them and backups as private. Resetting
  state does not erase existing exports, quarantined files or filesystem snapshots.

A failed write can leave unsaved changes in memory. A save warning is displayed and retries
are possible while the tab remains open. A revision check prevents a stale
acknowledgement from clearing a newer edit. Opening, closing and shutdown drain the writer.
If a tab still has unsaved state, Enter retries, Escape cancels the close and Ctrl+D discards.
There is no durable pending-edit journal. If settings are missing or malformed, a valid backup is restored automatically.
A malformed primary is quarantined before replacement. Future schemas disable writing.
