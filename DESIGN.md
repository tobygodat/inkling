# Design system: Inkling

The chosen direction is F2, "Tick or cross each change", on the Claude Design canvas
(https://claude.ai/artifact/U9EJjJmsZMn77dCjgEZya2), boards `Version-Inline` and `Version-Inline-iPhone`.

## Overview
A light page for writing. Asking the AI makes a new version of the draft. The version shows over the
draft as inline changes, and the writer accepts or rejects each one, or all the rest at once.

- The draft is never changed until a change is accepted.
- A version bar names the version, its source, the size of the change and how many are accepted.

## Colors
The writer picks Light, Dark, Custom or a paper tone (Paper, Sepia, Sage, Dusk, Night) on the
Appearance panel, once for writing and once for reading, or one look for both while "Same look for
reading and writing" is on. Every colour a view draws comes
from `inkling_core::Appearance::tokens`. Light and Dark follow the system's appearance until the
writer picks one.

| Token | Light | Dark | Use |
| --- | --- | --- | --- |
| Ground | `#FBFBF9` | `#15171A` | Window and page |
| Surface | `#FFFFFF` | `#1E2125` | Bars, fields, sheets, the panel |
| Ink | `#1F2328` | `#E8E6E1` | Text, primary buttons, icons |
| Muted | `#5C6168` | `#A3A7AD` | Secondary text |
| Hairline | `#DEDFDA` | `#34383E` | Borders |
| Segment | `#EEEFEB` | `#25282D` | Switch tracks, hovered and chosen rows |
| Added text / fill / line | `#116329` / `#DAFBE1` / `#8DD6A0` | `#7EE2A0` / `#12361F` / `#2EA043` | Insertions, accepted marks |
| Added count | `#1A7F37` | `#56D364` | "+n" in the version bar |
| Removed text / fill / line | `#82071E` / `#FFEBE9` / `#CF222E` | `#FFA198` / `#3D1418` / `#F85149` | Deletions, reject |
| Link (accent) | `#0969DA` | `#58A6FF` | Links, the panel's sliders |
| Selection | `#B6D4FE` | `#264F78` | Selected text |
| Highlight | `#DCE9FD` | `#1F3550` | A highlighted passage in a book |

- Custom takes four colours: Background (ground), Foreground (surface: bars, fields, chips, the
  panel), Text (ink) and Accent (link). Selection, highlight, muted, hairline and segment are mixed from them,
  and muted is pulled toward the text until it reads at 4.5:1. Changes use Light's or Dark's
  greens and reds, whichever suits the background.
- Changing one colour while Light or Dark is on switches to Custom, starting from the colours on
  screen. The custom colours are kept while another mode is on.
- Green and red appear only on changes and their controls.
- A removal is also struck through and an accepted change is also underlined, so neither depends on colour.

## Typography
- Body: Source Serif 4, 21 pt on Mac and 19 pt on iPhone, line height 1.75 and 1.65.
- On the Mac the writer can change the body: Source Serif 4 or a face the Mac has (Charter,
  Georgia, Iowan Old Style, Palatino, Avenir Next), 15 to 32 pt, line height 1.20 to 2.20. Titles
  follow the body face.
- Title: Source Serif 4 semibold, 36 pt on Mac and 28 pt on iPhone.
- UI: Inter, 13 pt on Mac and 14 to 15 pt on iPhone.

- Body text is never set in the UI face.

## Layout
- One centred column, at most 700 pt wide by default, 480 to 960 pt on the Appearance panel. No
  sidebar and no toolbar. The page's one control of its own is "‹ Documents" at the top, after the
  corner, as "‹ Library" sits on a book. On iPhone it gives its place to Done while the keyboard is up.
- Mac, top to bottom: version bar (only during review), the page, then the Ask bar.
- iPhone: the version bar at the top, the page, then a sheet for the change that was tapped.

- Nothing sits beside the text column (or a book's), except the Appearance panel. It is 300 pt wide on the left
  while it is open, because a look is judged on the page: the writer sees each change on the real
  draft as they make it, and closes the panel with Done.
- Mac corners: the cog and the Write and Read toggle at the top left, and the round feedback button
  at the bottom right, on every screen except the feedback screen, which drops the button. The cog's menu opens below the cog and never reaches the
  column at 1280 by 800. Bars along the top start after the corner. On iPhone a 44 pt cog and the
  toggle sit at the top left on the page, the library and a book, outside a review. The cog there
  opens Appearance directly, as a sheet over the lower 60% of the screen with 44 pt rows, so the
  page above it shows each change. The iPhone draws the same choices a little smaller (19 pt at
  1.65 by default, scaled from the Mac's 21 at 1.75) across the full width, so its sheet has no
  page width.

## Components
- **Version bar.** Version name, source, added and removed counts, accepted count, "Back to draft",
  "Accept the rest".
- **Change.** A removal, an insertion, or a pair. On Mac it carries inline accept and reject buttons,
  and "n more" when there are other wordings. On iPhone a tap selects it and a sheet offers Keep and Use.
- **Tabs (native app).** On iPhone an icon-only tab row floats over the foot of the page in its
  paper, with no labels, and only the chosen tab sits in a Liquid Glass pill. The tabs are Inbox,
  Library, Writing, up to two shortcuts pinned from Profile, and Profile itself, a four-block icon
  at the trailing end. Each tab keeps its own stack, and tapping the chosen tab again goes back to
  its root. What a pinned shortcut or Profile opens stays on that tab. The Inbox
  holds every article still to read with a filter, All · Saved · Newsletters · Feeds; the Library
  holds books. Search is a field at the top of both. Each row in Inbox and Library is a tight
  two-line card by default (Compact): title on line one, website/blog/author next to reading length
  and progress on line two, and a cover on the right (lead image or site icon for articles, book
  cover for books, with a quiet serif monogram tile when none is stored). A List density setting in
  Profile's Appearance settings (Compact or Comfortable, kept with the appearance settings)
  switches Inbox and Library to roomier cards with a larger cover and a one-line excerpt. A row is
  archived with a swipe, or with "Done", centred in the UI face after an item's last chapter.
  Profile is a grid of tiles in two columns: Highlights, Archive, Appearance and AI Provider, and,
  once signed in, Account & Feeds and Newsletters, whose tap copies the address. Pressing and
  holding a tile pins it to the tab bar; Customize Tab Bar at the top left does the same for every
  tile, and the gear at the top right opens Account. Above the tiles, signed out, one card:
  "Sign in with Google". Signed in, nothing shows while sync works; a stopped sync shows "Sync
  stopped" with Try again. On the Mac the sidebar is Inbox, Library and Writing, and Profile is the
  first tab of Settings (Cmd-,).
- **Ask bar (native app).** One bar at the foot of every screen: + and the words "Ask about" what
  is on screen ("Ask about Walden", "Ask about this draft", "Ask" on a list). On iPhone it is a
  Liquid Glass pill docked just above the tab row, or beside it in a reader so the page keeps one
  row of chrome at its foot, hiding with it in the immersive reader, in a review and while the
  keyboard is up; on the Mac a glass pill at the foot of the page, which folds
  to a short pill while the page scrolls on and opens out on a scroll back. The pill opens the
  composer: the conversation above, then a Surface card with a Hairline border holding what goes
  with the question as Segment chips (the screen, the selection, attached books), the field, +,
  the provider on a Segment capsule and a 32 pt round Send in Ink. On iPhone the composer is a card
  sitting on the keyboard, never a sheet, and it dims nothing: the field opens as one line and grows
  with the question up to five, with +, the provider and Send in one row under it. Its chips show
  once a selection or a book goes with the question, since the field's words name the screen.
  Putting the keyboard away before anything is asked returns to the pill. + opens "Add to question": the
  suggestions for the screen as large Segment tiles (Fix grammar, Find a word and Next line in
  Writing; Explain and Summarize in the reader), then the selection and "A book or article". Each
  turn shows where it was asked in muted Inter, the question in Inter semibold, the answer in the
  body face with each citation number raised in Link, and the cited passages under it on Segment,
  each opening its book at the passage. An edit asked in Writing goes to the inline review, and
  its turn says so. The conversation is one, across tabs and launches.
- **Settings.** Profile, Account and Feeds, the provider, and the Mac's Settings window are grouped
  forms on Ground, each group a Segment card with Hairline separators and its buttons in Ink. On
  iPhone every card, Profile's tiles included, has a crisp 1 pt outline of Muted at 36% (42% on a
  dark paper), so it reads on every paper. Headers, footers and secondary words are in Muted. Red stays for changes, so
  Sign out, Disconnect and Unfollow are in Ink too.
- **Key screen.** Provider choice, masked key field, model field.
- **Cog.** A 32 pt button with the cog icon. Hover opens its menu and leaving closes it; a click pins
  it open until a second click, Escape or a choice. Rows: Library with the book icon (Writing with
  the pen while the books are open), Keep reading with the book icon once a book has been opened
  (not while one is open), Appearance with the artboard icon, Provider with the chosen
  provider's logo, its name unwritten, and Account with the circle-user icon. The menu is as wide
  as its rows. While sync has stopped, the cog carries a 6 pt ink dot at its top right, on the Mac
  and on iPhone; it is ink, not red, because red is for changes.
- **Account.** Reached from the cog's menu on the Mac and from a last row, Account, at the end of
  the Appearance sheet on iPhone. Signed out, one primary "Sign in with Google" in the middle of the
  screen: the system browser on the Mac, the system sign-in sheet on iPhone. Signed in, rows in a
  480 pt column, each a label and a button with a Hairline under it: Readwise with Connect (which
  opens a masked field for the access token; Disconnect once connected), Agents with Copy address
  (Copied once pressed), Google with Sign out. While sync has stopped, a first row, "Sync stopped",
  with a primary Try again. Nothing shows while sync works.
- **Documents.** The list of the writer's pieces, each a row with its title (the first line, in the
  body face, semibold) and the day it last changed in muted ink ("Today", "Yesterday", "3 Nov"),
  newest first, with the open one on Segment. New at the top right; it and Cmd-N open an empty
  page with the caret in it. On the Mac a click chooses a row, the arrows move it, and a double click
  or Enter opens it; Delete removes the chosen row and Cmd-Z brings it back. On iPhone a tap opens a
  row and a swipe left removes it, and an Undo button sits at the bottom until the next action.
- **Library.** The title, Find books and Add at the top, then the books as 150 pt tiles, newest
  first: the cover or the title in the body face on a Segment tile, a progress line once started,
  then the title and the author or format and how far through. Find books lists what it found with
  a tick each and one Add button. On the Mac a click chooses a tile, on Segment, the arrows move
  it, and a double click or Enter opens it; Delete deletes the chosen book and Cmd-Z brings it
  back. On iPhone a tap opens a tile, and pressing and holding it shows Delete in a Surface
  popover over it; an Undo button sits at the bottom until the next action. A deleted book takes
  everything kept under it (its text, cover, original file and highlights), and Undo brings all
  of it back, at its place.
- **Find.** Cmd-F opens one field in the top bar, after the corner, on the page, in a book, in the
  library and in the document list; on iPhone the magnifier at the top right opens it across the
  top, with Done beside it, and the keyboard's Search key goes to the next match. On the page and in
  a book every match is tinted (Selection at 40%) and the current one is in Selection, and the
  field ends with the count in muted ink ("2 / 9"). Return goes to the next match and Shift-Return
  to the one before, round from the last to the first. In a book Find covers every chapter and
  turns to the chapter of the match. Escape or Done closes it, leaving the caret, or the reader's
  place, on the current match. In the library the field filters the books by title and author,
  and in the document list by title. Matching ignores case. Leaving the screen closes it.
- **Reading.** "‹ Library", the book's title and Contents at the top, one chapter in reading's
  column, face, size and line spacing, and the chapter, how far through the book and, in pages, the
  page, in muted ink at the bottom. Scroll, or Paged: a page fills the area between the bars and
  ends on a whole line; Right, Space, Page Down and a click on the right third turn forward, Left,
  Shift-Space, Page Up and the left third turn back, Home and End go to the chapter's ends. Past
  either end of a chapter is the next or the one before. Contents opens under its button with two
  tabs on Segment, Chapters and Highlights: the chapters, the current one on Segment, or the
  highlights in reading order, each in the body face; choosing one goes to it.
  In the native app (ADR 0007) a book reads as one scroll, chapter after chapter. Contents is a
  menu: the chapters, the current one ticked, and Previous Chapter and Next Chapter (Cmd-[ and
  Cmd-] on the Mac, in the Go menu), on the side nearest the button. Each chapter ends with
  "Next: " and the next chapter's title, centred in the UI face, the title in ink and the rest
  muted; it goes to that chapter.
  The chapter is set as the book set it: italics and bold, headings, bulleted and numbered lists
  with the marker in muted ink, quotes behind a Hairline rule, scene breaks as three muted
  asterisks, and each picture centred in the column, no wider than its file and at most 60% of a
  page tall, with its caption under it in muted italic. A footnote marker is raised, in Link
  (accent); a tap shows the note in a Surface popover with a Hairline border just under the
  marker, and any other tap or Escape closes it. At the chapter's end each note hangs from its
  label in Link, a size down, in muted ink. A link inside the book is in Link (accent),
  underlined, and goes to its target; a link out of the book looks the same and never opens.
- **Passage.** On the Mac a drag across a book's text selects it, a double click selects a word,
  and Cmd-C copies it; on iPhone pressing and holding a paragraph selects it, and a tap still turns
  the page. A selection is drawn on Selection and shows a pill on Surface with a Hairline border:
  Lucide's highlighter and its quotation marks in ink, "Highlight" and "Quote", 28 pt just after
  the selection on the Mac (with tooltips) and 44 pt at the bottom of the screen on iPhone. It shows
  once a drag ends. Highlight tints the passage on Highlight; inside a highlight the highlighter
  sits on Segment as chosen, and pressing it removes the highlight. Quote puts the passage into
  the open document as a block quote with its italics, and "— Author, *Title*" under it, after the
  caret's paragraph (or list, quote or code block) or at the end, and the book stays on screen. A click elsewhere or Escape clears the
  selection.
- **Write and Read toggle.** One pill on Segment holding two square halves, pen then book, 28 pt on
  the Mac and 44 pt on iPhone. The view on screen sits on a lighter square (the surface on a light
  ground, the hairline tone on a dark one) with its icon in ink; the other is muted. Write goes to the
  document open last; Read goes back to where reading was left: the library, or the last book at its place (the
  library before any reading since launch). Keep reading in the cog's menu always opens the last book.
  Cmd-1 and Cmd-2 do the same; each half has a tooltip and a label, "Writing" and "Reading".
- **Feedback button.** 40 pt round, an ink outline and the message icon. Shown once a feedback link
  is saved. On iPhone it is the message icon alone, a 44 pt target in the header row before the
  provider, which leaves room for Find's magnifier; the provider's name truncates when the row is
  still too narrow.
- **Appearance panel.** Beside the page, the library or a book, editing that view's look. Header
  ("Appearance" and Done, after the corner, whose toggle names the view), "Same look for reading and writing" with the link
  icon and a switch, Light / Dark / Custom, the paper tones as "Aa" swatches in their own colours,
  Font, Text size, Line spacing, Page width, then Drawing (a Markdown switch and a Maths switch) for
  writing or Pages (Scroll / Paged) for reading, Colours, Reset. Every change shows at once and is
  saved. A switch hands the caret back to the page.
- **Colour picker.** Under the colour row it belongs to: ten swatches that suit that colour, then
  Custom, which adds a wheel (angle is hue, distance from the centre is strength), a lightness
  slider and a hex field.
- **Icons.** One colour, the ink. Lucide for the cog, message, artboard, robot, book, pen, link,
  highlighter, quote and search; Simple Icons for
  Claude and Gemini. ChatGPT shows the robot. Sources are in `ui/icons/SOURCES.md`.

- Inline buttons are 28 pt on Mac. No control on iPhone is under 44 pt.

## The live page
The page draws its Markdown and maths while the writer types, on the Mac and on iPhone. The draft
on disk stays plain Markdown. Every block is drawn except the one that holds the caret, which
shows its source.

- **Headings.** Semibold in the body face, larger than body text by level. A heading keeps its size
  while the caret is in it, so the line doesn't jump.
- **Lists.** A bullet or a number in muted ink, then the item indented.
- **Emphasis.** Bold, italic and struck-through text draw as they say.
- **Code.** In a monospaced face on a Segment fill. A block has a Hairline border and its language
  at the top right. Inline code takes the same fill.
- **Tables.** Hairline rules between rows and columns, and the header row on Segment. Cells follow
  the alignment row.
- **Links.** In Link (accent), underlined. A click puts the caret there. Links never open from the
  page.
- **Images.** A local file draws at its size, inside the column. A path is read relative to the
  document's folder. A remote image draws as its alt text in brackets, muted, and is never fetched.
- **Maths.** `$…$` draws inline, sitting on the text's baseline. `$$…$$` draws centred, as its own block.
  Both are in Ink, at the body size. A formula that doesn't parse, and a price such as `$5`, stay text.
- **The caret's block.** Its source, with the Markdown syntax (`#`, `**`, `-`, `$`, the backticks)
  in muted ink and the words in Ink. A heading's source keeps the heading's size and code keeps
  its fill.
- **Markdown off.** Every block shows its source, in Ink, at the body size. Maths is off too,
  because `$` is Markdown here, so the Maths switch is disabled and keeps its value.
- **Maths off.** Formulas show their source. The rest still draws.
- **During review.** The review draws the source, syntax included, so every change sits on the
  bytes it replaces.
- **On iPhone.** Until the page is tapped it has no caret, so every block is drawn, and an empty
  page says "Start writing" in muted ink. A tap puts the caret on the tapped character and brings
  the keyboard up. The caret, the selection, its two handles and the edit menu (Cut, Copy, Paste,
  Select All) are iOS's own. Done draws every block again.

## Motion
- The native app's motion lives in `InklingMotion`, a handful of curves, each for one kind of
  change:
  - **Press**, a 160 ms spring, presses buttons, pills and tabs in on touch-down, so a tap
    answers in its first frame.
  - **Snappy**, a 220 ms spring, moves tabs, the segmented thumb, the dock folding and opening,
    and the Ask composer.
  - **Bars**, a 200 ms spring, puts the reader's bars away and brings them back.
  - **Quick**, 180 ms on the quick ease-out (quint), changes badges, notices and counts.
  - **Wash**, 260 ms on `cubic-bezier(0.36, 0.08, 0.78, 0.42)`, spreads a new paper out from the
    tone swatches in a radial front. It starts already open and gathers speed as it crosses the
    page.
- Springs take over from where a change stands, so a tap mid-motion turns it rather than
  restarting it.
- Reduce Motion swaps each of these for a short crossfade (150 ms ease-out, 160 ms for the wash).
  Nothing slides, scales or spreads.
- The cog's menu fades in while dropping 6 pt into place, and fades out the same way. It is short
  because the menu is reached for mid-sentence: it should feel instant and still show where it
  came from.
- The panel's switches slide their thumb with GPUI Kit's own spring.
- Nothing on the page itself moves.
- Going to a chapter moves by how it was asked for. Cmd-[ and Cmd-] jump, with no motion, because
  they are pressed often. "Next: …" glides the next chapter up, because it is just below. A
  chapter chosen in Contents dips out in 120 ms and comes back in 260 ms on the quick ease-out,
  rising 14 pt from the side it lies on, because scrolling through the pages between would only
  blur. A new chapter asked for mid-motion takes over at once, from where the page stands.
  Reduce Motion keeps the dip's fade and drops the glide and the rise.
