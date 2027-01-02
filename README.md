# Books

[![ci](https://github.com/bracke/books/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/bracke/books/actions/workflows/ci.yml)

Books is an Ada 2022 EPUB reader in development. It opens local books, reflowable and fixed-layout, in place,
and comics (.cbz, .cbr, .cb7 and .cbt): each picture a page, in the order of their names.
The Linux desktop uses Guikit, GLFW and Vulkan. Live presentation still needs verification.

## Build and run

Use Alire with GNAT Native 15.2.1. Place this project next to archive, cryptolib, zlib, i18n and
messages, textrender, shaping, guikit, a11ykit, humanize, hostkit, imagelib, giflib, jpeglib, jsonlib and tomllib. Install GLFW and Vulkan
development libraries. The tools also need project_tools, at fd59b48 or later for the macOS packages. The test crate uses
AUnit 26. Alire needs writable build directories for its dependencies.

Books needs Archive at 9fe1a19 or later, Zlib at c6cee13 or later, Shaping at 400097f or later, Textrender at 3f6ccd7 or later, Guikit at 775fd03 or later and Imagelib at 2593e25 or later.

```
alr -n update
alr -n build
bin/books tests/fixtures/basic.epub
bin/books 'tests/fixtures/basic.epub#epubcfi(/6/2[c]!/4/2[one]/1:1)'
bin/books --headless-gui tests/fixtures/basic.epub
bin/books --check tests/fixtures/basic.epub
bin/books --check /path/to/first.epub /path/to/second.epub
alr -n test
(cd tools && alr -n update && alr -n build)
tools/bin/check_all
tools/bin/check_coverage
```

The check prints one result per input in argument order, continues after an error and exits
with status 1 if any input failed. Use `--help` for usage and `--headless-smoke` to check the
bundled catalogues in the 16 languages Files speaks: English, German, Danish, Swedish, Norwegian Bokmål, Finnish, Dutch, French, Spanish, Italian, European Portuguese, Arabic, Persian, Hebrew, Urdu and Yiddish. A book's path may carry an EPUB CFI after `#` to open it
there instead of where it was left, unless a file has that whole name. No book is copied, modified or
registered. There is no library.

The check covers the ZIP index, EPUB mimetype, container.xml, package metadata, manifest
references, fallback chains and reading order. Chapter contents are read lazily. Passing
does not certify every resource or EPUB conformance.

See [task status](docs/TASK_STATUS.md), [supported formats](docs/FORMAT_SUPPORT.md),
[dependencies](docs/DEPENDENCIES.md), [security](docs/SECURITY.md) and
[testing](docs/TESTING.md). The original [implementation plan](books_implementation_plan.md)
defines the V1 acceptance criteria.

Licensed under MIT OR Apache-2.0 WITH LLVM-exception. Font terms are in
[DejaVu-NOTICE](share/fonts/DejaVu-NOTICE) and [Noto-NOTICE](share/fonts/Noto-NOTICE).

## Reading controls

Launch without arguments for the start screen or supply local paths to open separate tabs.
Drop files on the window or press Ctrl+O to browse folders. Click a row or use Up, Down and Enter.
You can also type or paste a path relative to the displayed folder or an absolute path.
Ctrl+Tab switches tabs, Ctrl+W closes
one and Ctrl+Q quits. The toolbar, tab bar and sidebar entries accept clicks.
The tab bar looks like Files': across the top, over the toolbar or a prompt, each tab with its
book's title, shortened in the middle when long, and, shown or under the pointer, a close button;
the shown tab opens onto the toolbar. Rest the pointer on a tab for its path. Drag a tab along the
bar to move it; + opens a book in a new tab. Tabs too many for the bar scroll with the buttons at
either end. Right-click a tab for its menu: close it, the others or those to its right, move it to a
new window, or reopen the tab closed last (also Ctrl+Shift+T), at the place it had, with its
Back and Forward history and what was selected; one whose book is gone is passed over. As in Files, each window has its own tabs and keeps the
last 25 closed; a window's close button closes it alone, handing its tabs to the window used
last to reopen, and Ctrl+Q closes them all, asking first in any with notes that could not be
saved. Drag a tab along the bar to move it there, or off the bar, onto the page or out of the
window, to give it a window of its own as large as the one it left; let go over another
window's tab bar or toolbar, it joins that window where the bar marks it, and a window left
with no tab closes. Held over a scroll button, a dragged tab scrolls the bar. Started with no
book named, Books opens the windows and tabs open when it last ended, each tab with its
history and selection. A setting changed in one window, such as the language or theme, is in
force in all of them. Several Books may run at once, sharing their saved state: each save takes
in what the others saved, and settings are saved as they change (a held change once it rests).
The toolbar looks like Files': icon buttons in groups, the menu at its right end. A button
lights up under the pointer, shows as on while its panel or full screen is, and dims while it
can do nothing. Rest the pointer on one for its name and key.

| Action | Controls |
|---|---|
| Command palette | Ctrl+P, F1 or Menu opens Files' command palette: type to filter the commands, arrows and Enter or a click to run one. Alt+1–9 assigns Alt+digit to the highlighted command, Alt+Backspace removes it |
| Language | Ctrl+L cycles the system's language and the 16 languages Books speaks. In Arabic, Persian, Hebrew, Urdu and Yiddish the window is mirrored as Files' is: toolbar, panels, menus and bars reflected, the arrows turned, the sidebar on the right; the page moves beside it but keeps the book's direction, as do text fields. Labels are drawn right to left, Arabic letters joined, Urdu's with the bundled Noto Sans Arabic UI |
| Go to a page | Ctrl+G counts pages in linear chapters for the current layout. Type a page number and press Enter |
| Turn pages | Arrows, wheel, Page Up, Page Down or Space |
| Move between linear chapters | Ctrl+Page Up or Ctrl+Page Down |
| First or last page in this chapter | Home or End |
| Browse navigation | T, then Tab to change section, Up or Down to select, Enter to follow, Esc to close |
| Publication information | I to open, Esc to close. Drag the sidebar edge or press F9 or Shift+F9 to resize |
| Follow a link or return | Click the text, then Alt+Left or Alt+Right for history |
| Web link | Click to review the address, then Ctrl+Enter to open it in the default browser or Esc to cancel |
| Search | Ctrl+F or a click in the toolbar's search box, type, Enter or Shift+Enter, then F3 or Shift+F3; Ctrl+Enter lists every match. While typing, F4 toggles case, F5 accents, F6 whole words and F7 a regular expression (Regexp's syntax, in UTF-8, accents as written; a match may span line breaks through \s or [^…], while a dot stays on its line and ^ and $ match at each line's start and end); the box's four chips toggle the same. F8 or its fifth chip opens Files' regexp helper, which builds an expression from blocks (text, digits, letters, separators, dates, one of several words, anything) and tries it on the chapter's lines; Apply puts it in the box as a regular expression. Every match on the page is painted until Escape |
| List matches | Ctrl+Enter in Find, then arrows and Enter. Results stop at 100 and indicate truncation |
| Select and copy | Drag over text; hold the pointer above or below the text, or turn the wheel while holding the button, to cross pages or chapters. Shift+Left or Shift+Right to extend, Ctrl+A for the chapter. A double click selects a word, a triple click its paragraph. Ctrl+C copies plain text; Ctrl+Shift+C copies formatted text (HTML with headings, bold, italic, underline, strike and web links) beside it, on Windows and macOS; On Linux Books holds the X clipboard itself, offering both, which a Wayland desktop bridges through XWayland; with no X display it copies plain text and says so. Ctrl+Alt+C copies the passage as a quote: in the quotation marks of the book's language (“ ”, „ “, « », » «, 「 」 and others), followed by "— Author, Title", and as HTML with a blockquote and a cite beside it where the clipboard takes it. A right click, Shift+F10 or the Menu key opens the text's menu: copy, copy formatted, select all, highlight, note, look up, read aloud |
| Extend across chapters | Shift+Page Down or Shift+Page Up for a chapter at a time. Shift+arrows extend by cluster |
| Bookmarks | B toggles the page bookmark, Shift+B jumps to the next |
| Highlights and notes | Select text, then H or Ctrl+N. Shift+H cycles the color. With the notes panel (M) open, Ctrl+F filters it by note, quote or "bookmark" as you type (case and accents aside); Enter keeps the filter, an empty one shows all |
| Browse annotations | M, arrows, Enter to jump, F2 to edit or Delete to remove |
| Export | Ctrl+E for JSON or Ctrl+Shift+E for Markdown, enter a path, confirm before replacing. The path's extension picks other readers' formats: `.calibre_highlights` for Calibre's viewer (highlights within a chapter, with notes and colours), `.lua` for KOReader's sidecar (save it as `<book>.sdr/metadata.epub.lua` next to the book; the folder is made), `.csv` for Readwise and note apps (highlight, title, author, note) |
| Import marks | Ctrl+Shift+M, then a path: Calibre's exported highlights (and its web viewer's annotation collections), KOReader's sidecar (the current `annotations` list and the older `bookmarks` one), or a JSON export of Books. Each mark goes where its position points if the text there is its quote; otherwise where its quote is, nearest that place, white space aside; a mark whose text is not in the chapter is left out. Marks already there are not added twice; at most 256 a book |
| Quote card | Select a passage, press Ctrl+Alt+K and enter a path: the passage is drawn as a picture (1080 pixels wide, at most 3240 tall, a PNG) in the book's own fonts, in its language's quotation marks, with the author and title below. It is put on the clipboard too: as a bitmap and PNG on Windows, as PNG on macOS, and on Linux through wl-copy (Wayland) or xclip (X11) where one is installed |
| Words looked up | Each word looked up with K is kept with its sentence, book and place, in every book (at most 2000; a word again moves up and counts). W lists them, newest first: Enter opens the book where it was looked up, Delete removes it. Ctrl+E there writes them for study: `.tsv` or `.txt` for Anki (word, sentence with the word in bold, book), `.csv`, or Markdown |
| Print | Ctrl+Shift+P, or Print in the command palette, opens the print panel: the printer, the whole book, this chapter or this page, copies, one or both sides, paper and orientation; Enter or Print sends it; on the row of buttons Left and Right move between Print and Cancel, and Enter or Space presses the one ringed. Pages are laid out at the paper's size at 200 dpi in the reading settings, in light colours, and go to lp on Linux and macOS and to the system's spooler on Windows. Where drawing pages without a window would end Books, as MoltenVK does on Macs whose Metal lacks argument buffers, or where no Vulkan device can be made at all, the pages are painted on the CPU instead; on such a Mac the window, which needs the same renderer, is not opened either: Books says it cannot open its window and ends, and the windowless smoke skips. The progress shows at the foot of the window, which goes on answering |
| Reset position and marks | Ctrl+Shift+Delete, then Enter to confirm |
| Recent paths | Ctrl+R, arrows and Enter. Delete forgets one, Shift+Delete clears the list |
| Bottom bar | Drawn like Files': the book and its tab, the time left, where you are, and the book's size in KB and in pages once counted. The zoom slider at its right end sets the text size from 8 to 72 px (44–400 %): click or drag along it, or turn the mouse wheel over it. It is hidden for fixed-layout pages and in focus mode |
| Text and styles | Ctrl+= or Ctrl+-, P toggles publisher CSS, Ctrl+S saves these defaults, Ctrl+0 reapplies them. The text settings' font, spacing, alignment, hyphenation and theme are kept for every book |
| Layout | F6 cycles single, spread and continuous. F8 adjusts the column width, Shift+F8 narrows it. The margin is set in the settings |
| Settings | Ctrl+, or Y opens Files' settings panel over the page, in sections: reading (font, size, line and paragraph spacing, alignment, hyphenation, page layout, margin, column width, page turns), appearance (theme), read aloud (voice speed, narration speed and volume, and which parts of a narration to skip), language, and the Alt+1–9 shortcuts. Up and Down or Tab move between fields, Ctrl+Tab between sections, Left and Right change a field, Enter opens its list, or click. A change applies at once and is saved. Ctrl+S saves the book's text size as the default |
| Page turns | A turn slides for a quarter of a second: the next page in over the last one, or the last page away from over the one before, mirrored for books read right to left; into the next chapter, to a chapter jumped to (a link, the contents, a search, the history) and between spreads of fixed pages too. In continuous mode the text glides to where a key or the wheel moved it. "As the system" leaves it out when the system asks for reduced motion; "Slide" and "At once" choose for it |
| Look up | Select a word and press K: Books looks it up in the StarDict dictionaries installed, their synonyms too, and shows the entries over the page. Word lists are read where they are, so large dictionaries cost little memory, and dictionaries added or removed are noticed at the next lookup; Up and Down scroll a long one. Enter then asks Wiktionary, and Wikipedia when Wiktionary has no entry; Escape, another key or a click closes it |
| Online catalogues | Press O, or choose Online catalogues in the command palette: Books lists Project Gutenberg, Unglue.it and the OPDS catalogues you added (A adds one by its address, Delete removes it). Enter opens a catalogue, a section or a book; Backspace goes back; Page Down and Page Up go to the next or previous page of a long list; S searches the catalogue where it offers a search. OPDS 1 (Atom) and OPDS 2 (JSON) are read; of a book's formats Books takes EPUB, else a comic, and says so when it offers none of them. A book is downloaded into your Downloads folder, under its title and never over another file, then opened in a tab of its own; Escape stops a page loading. A catalogue that asks for a login (HTTP Basic over https, or Digest, as a Calibre content server does; an OPDS authentication document names the catalogue) is asked for a user name and a password, shown as asterisks; the login is sent only to that server, kept in the system's keyring (GNOME Keyring or KWallet, the macOS Keychain, the Windows Credential Manager) once it works, and removed with the catalogue. A password over plain http is never sent in the clear. OPDS OAuth logins work too: for a user name and password Books asks the catalogue for a token and keeps the token, not the password; for a sign-in in the web browser, Enter opens the catalogue's sign-in page, and the browser's opds: link brings the token back (Books is registered for opds: links). Buying and borrowing are not supported. Nothing is kept as a library: the file is yours where it was saved |
| Read aloud | Press R: a chapter with its own narration (EPUB Media Overlays) plays it, each element highlighted and its page shown while it is heard, its MP3 or other audio decoded by Audiolib, in the colours and styles the book gives its narration classes; page numbers, notes, sidebars or tables can be skipped, and E leaves the table, list or figure being read; otherwise the system's voice reads the book a sentence at a time from the selection, or else the page shown, each sentence highlighted and its page turned to, on into the next chapter, in a voice of the book's language where the system has one (Speech Dispatcher on Linux, say on macOS, SAPI on Windows). The text settings panel (Y) sets the voice's speed, and a narration's speed and volume. A page or chapter turned to by hand is read on from its start; a full stop after an initial or a common abbreviation ends no sentence. R again stops it, as do another tab or closing the book; where no speech service answers, Books says so |
| Videos and sounds | A chapter's video elements, and audio elements with controls, play in place with their sound: videos through Videolib (WebM, MP4, Matroska, Ogg, AVI and its other formats; not HEVC or AV1), sounds through Audiolib. Each file is copied out of the book a piece at a time and played from the copy, whatever its size. A video shows its poster, else its first picture, else a dark box, with a play badge. Click it or press V to play, again to pause; Esc stops it. While it plays, a strip over its foot has play and pause, a seek bar you click to move and the time. Its default subtitles, or those in the book's language, are drawn over it; C turns them off and on. Its chapters are marked on the seek bar, and D has its descriptions spoken as they come. A chapter's hidden sound that plays itself is heard while the chapter is shown. A looping video starts again at its end, a muted one plays without sound, and one that plays itself (autoplay) starts once when its page is shown. Its fallback content is shown only when none of its sources plays. |
| Footnotes | Click a note reference to read the note over the page. Enter goes to it, Escape or a click closes it |
| Theme, focus mode and fullscreen | F7 cycles the system's, light, sepia, dark and high-contrast themes. F10 and F11 |

Escape dismisses prompts and panels or cancels pending search. Keep share alongside bin.
The normal desktop stores preferences, up to 20 recent paths and reading state under the
Hostkit user configuration directory in books. Marks and position follow identical file bytes
across a rename. Exports contain book metadata, quotes and notes. See [storage](docs/STORAGE.md).

Local illustrations have alt-text fallback. Clicking a picture that is not a link, or
pressing Z for the page's first one, opens it over the window: fitted at first and sharper
once decoded again at up to 2048 pixels, zoomed with the wheel, + and -, moved by dragging or
the arrow keys, fitted again with 0 and closed with Esc or a click. Beside the page number,
Books shows how long the rest of the chapter takes to read, and the rest of the book once it
has counted the book's words in the background, at a speed learned from the reader's own page
turns (250 words a minute until then, kept in settings.toml), and then each book's own. The information panel (I)
also shows reading statistics: time read in the book, today, in the last 7 and 30 days, this year
and in all, the days read in a row and the books finished, the last 30 days as bars and the time
by month, kept in statistics.json. MathML formulas are typeset in
the text with DejaVu Math TeX Gyre, whose OpenType MATH table gives the larger operators, the
fences and radicals built of parts, and the spacing of scripts, limits, fractions and accents:
fractions, scripts and prescripts, roots, limits, tables with their alignment, spacing and lines,
stretched fences, enclosures, stacked arithmetic in columns with carries, long division in each
of MathML's styles and pictures (mglyph), in their own colours and sizes, broken into lines where
wider than the page, with their tokens' text searchable and copyable and a spoken form for screen readers. The renderer uses DejaVu Sans with pair kerning,
and the host's fonts for characters it lacks. Indic scripts, Arabic, Khmer, Myanmar, Tibetan
and the other complex scripts are shaped and positioned in whichever font draws them, a
book's own fonts included, Korean among them. Japanese, Chinese and other books set in
vertical text (writing-mode vertical-rl or vertical-lr) are read in columns down the page,
ideographs and kana upright, Latin words on their side, digits set across where the book asks,
the fonts' vertical forms of punctuation, brackets and small kana, boxes and column rules
turned with the text, and blocks in the other writing mode laid out in their own; ruby readings
stand over or under their base (beside it in vertical text), spread and paired as CSS Ruby says. A screen reader reads each page as a document
of headings, paragraphs, links and images, by word, sentence or the lines on the page, is shown
where each run is drawn, and hears page turns and search results: through AT-SPI on Linux,
UI Automation's TextPattern on Windows and the NSAccessibility text attributes on macOS.
See [release checks](docs/RELEASE.md) for staging and known blockers.
