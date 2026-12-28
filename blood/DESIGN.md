# How Inkling looks and moves

What is true of every screen today, on the iPhone first and then on the Mac. Change it when you find something better, and change it everywhere.

**The idea.** You open the app where you stopped reading. The first thing on a list is your page: its title and the lines you left, set exactly as the reader sets them. Opening it leaves those lines where they are and brings the page in around them; going back does the reverse. Everything else stays quiet so that this can be noticed.

**The name** is inkling, all lowercase, wherever a person sees or hears it, at the start of a sentence too. The test app on the Mac is inkling blood; on the iPhone the same build is the app, so it is inkling. If a sentence reads badly that way, reword it. The capital stays only in names a machine reads: bundle and file names, folders, settings and code. `build.sh` gives each app its shown name in `InfoPlist.strings`.

**The icon** is an open book in one shape, and the space down its middle is a pencil, point down. Indigo `#233E66` on white, pale blue `#9DBBE8` on near-black in the dark. Both sides mirror each other exactly and nothing hangs below the book or is drawn on it. inkling and inkling blood share it. The drawing, the wordmark and how the files are made are in `icon/`.

| | |
|---|---|
| Your words and theirs | Source Serif 4: titles, excerpts, pages. A page follows the chosen face |
| The app's words | Inter: bars, labels, times, settings |
| Accent | One, violet by default (`native.navigation`); a theme brings its own. It marks what is yours or chosen: the tab you are on, time left, progress, links, Done, and the one button a screen is for (`native.act`) |
| Wash | The accent thinned into the paper (`native.wash`): behind the chosen tab, the profile photo's plate, a pressed row |
| Edges | 24 pt on both sides (`ROW_SIDE`), the reader's own margin |
| Rows | No lines between them; room does that. One hairline, under the passage |

**Bar** (`app/bars.blood`). A 44 pt button on the left edge, the title beside it from 64 pt in Inter SemiBold 17, and actions on the right. No glass behind single buttons. The photo becomes Back when a page opens and the rest keeps its place. Build every bar with `bar_button`, `bar_title` and `bar_room`.

**Rows** (`app/phone_rows.blood`, measured in `list_metrics.blood`). Title in serif 19, one small line in Inter 13, the picture on the right. An article shows its picture if it brought one, 76 by 60. A book always shows a cover, 48 by 72; without one of its own its title is set on cloth, in a color that stays the same for that title. A PDF named by the program that printed it is shown without the program and the file ending (`document_title`). A note shows an excerpt and its day. A folder is the app's own, so it looks it: an accent symbol on the margin, its name in Inter 17 set in 40 pt, then its count and a chevron. A note changed in two places says so in the accent on its second line, and a tap there opens the other version. A note that holds others keeps its look, with their count and a chevron where its day was: that end of the row opens the list of them, the rest opens its words. Open, one line in the accent over its words names its pages. While there is no folder, a "New Folder" row offers the first, until it is used once. Use `row_plan` and `row_draw` for any list.

**Passage** (`app/passage.blood`). The last thing opened that is neither new nor finished, on an unfiltered Inbox or Library. The end of the sentence before yours stays on its line, muted. A picture or a table near your place is passed over for the prose after it, and a passage of fewer lines takes less room and does not fade.

**Browse and Discover** (`app/browse.blood`, `app/discovery_view.blood`). Browse shows one unread article to a screen, set exactly as its page sets it and fading at the foot, so an article not yet started opens around the words that are up. Discover lists what it found in the usual rows, with a few lines of each and a bookmark that saves it unopened. What a page is for is one accent button at its lower left; its other actions are symbols at the lower right; anything rarer is in the bar's menu, in words. Discover is off until it is turned on, and ranks on the phone.

**Search** (`app/search.blood`). The bar's title turns into the field, in the same place and size, and the photo into Back. The list stands still until something is typed. The letters that matched take the accent, and a row found only by its author shows the author where its site was. One found only in its first lines shows the words around the match. When this list has nothing and the other reading list does, a button goes there with the same words.

**Themes** (`app/themes.blood`). A theme is three colors, and the whole app is drawn from them: take colors from `home_palette`, `list_palette` or `surfaces`, never straight from `native.LIGHT` or `native.DARK`. An accent too faint for its page becomes the nearest shade of the same hue that reads at 4.5:1 (`control_color`), and the color he picked is kept as he picked it. A theme kept for daytime can be dark, so ask `native.dark` of the page and not the clock. The notice with Undo and a swiped row's button are ink, which leaves the accent to what is chosen.

**Settings** (`app/profile.blood`, `app/reader_panels.blood`, `app/form_flow.blood`). Rows of 48 pt in Inter 15 on the lists' margin, with room between groups and no lines. What a row holds decides its control: a few words open a menu, a number has minus and plus, on or off is a switch in the accent, and more than that is a page of its own, which slides in and swipes back. A paper shows itself in its own colors, and a theme is a small page: its name as a title and a time left in its accent. Forms measure from 20 pt, and `form_edge` moves the whole page in to 24.

**Nothing here, and something wrong** (`app/empty.blood`, `issue` and `unsaved` in `app/services.blood`). An empty page begins where a page begins: a serif title on the margin, a line or two in Inter under it, and at most one accent button at the left. No picture, and nothing centred. A list that could not be read says so there, and never looks like an empty one. Every failure says three things in this order: what happened, what is still safe, what he can do. An alert's title is the first of them, taken from the message's first sentence. `unsaved` adds the last: it looks at the free space and says the phone is out of it when it is. Say why a site or a server refused in words, not in its error number.

**The words you are on.** Read aloud or asked about, words take the same mark: a wash and a fine line under each (`mark_lines`). While Ask is open the page lifts only as far as it must to keep them above the answer, and closing puts it back, unless you have read on. The selection's handles are the accent.

**Pages.** The title comes into the bar, over the small line, once it has scrolled under it. This holds for reading and writing alike. A page you read folds its bars away as you go down; the writing page keeps them, for Back, the save state and Done.

**Movement.** Things already on screen stay where they are, or travel to their new place. A page that is not the passage slides in from the right with the list a third behind it, and so do a folder of notes, Browse and Discover. A swipe to the right goes back from any of them. A pressed row dips and takes the wash; the passage takes only the wash. Under Reduce Motion all of it becomes a short crossfade. The springs are the `INKLINGMOTION_` constants in `native/design.blood`.

**Touch** (`Feel` in `app/phone_actions.blood`). Six taps, each with one meaning. A choice that moved one step ticks: a day, a size, a font, a theme, a tab under the finger. A page opening is a light knock, another tab a firmer one, and a swiped row knocks where letting go will act. Something kept or put away is a soft press, once it has really happened: a highlight, a saved link, an archived piece, a finished review. A failure is a warning, with the message that explains it. Everything else is silent: going back, scrolling, typing, a choice that was already chosen, and whatever happens by itself. Switches, menus and text selection have the system's own.

**Large text.** Above 25 pt body text, pictures leave the rows, titles wrap freely and the small line breaks in two.

## The Mac

The Mac shares the colors, the accent, the faces and what a row says. What follows is its own. The Writing page has not been redrawn yet.

**Window** (`app/sidebar.blood`). The list is the same paper as the page beside it, from the top of the window to the foot, with one hairline between them. The theme of that page colors both, and Ask over it. Writing brings its own when its look is kept apart from reading. The list has a shadow only while it lies over a draft. The open row is on the wash while the window is in front; in a window behind others it turns gray.

**Sidebar** (`app/sidebar.blood`, widths in `app/layout.blood`). A rail of 44 pt and the list of the open section, 276 together, and they hide together. On the rail, under the window's buttons, are the three sections: symbols of 15 pt, 30 apart, the open one filled, in the accent on the wash. Their names are in tooltips and for VoiceOver. The row beside the window's buttons has the open section's name and three buttons of 28; the name gives way when the list is too narrow for it. What narrows the list has a line of its own under that row, and only while it is in use: the search field, the filter, the collection.

Its edge drags from 234 to 440 pt and always leaves the page 440. The list takes the change and the rail never does. Two clicks bring back 276, VoiceOver steps it by 20, and the width is kept on this Mac. Under 674 pt of window the sidebar fills it. While it slides, nothing in it is drawn over the window's buttons.

**Writing's folder** (`app/note_tree.blood`, `app/note_tree_edit.blood`). Rows of 26 pt in Inter 13, folders a little heavier, with a thin line down from each folder a row is in. Names are without `.md`. One click opens a note or folds a folder. The chosen row is on the wash while the tree has the keyboard, and gray otherwise. New Note and New Folder are symbols in the top row. Rename, New Page Inside, Move and Move to Trash are in the right-click menu and the File menu, and each asks at the foot of the tree. The folder is named once, at the foot, and its name opens what is about all of it: another folder, Drafts, Agents, sync. While a note is being moved that name stands for the top level, and so does the room under the rows when one is dropped there. The settings for agents stand over the foot. In a short window they scroll under a line, their last two buttons stay in view, and the tree keeps three rows. New Note and New Folder are dimmed while a question or those settings are open. With sample notes at 234 pt: [light](compare/app/images/mac-sidebar-light.png) with Agents open, [dark](compare/app/images/mac-sidebar-dark.png) in a short window with a search as well.

**The page you left** (`app/mac_page.blood`). With no page open, the big page shows the last one you began and have not finished: its title, seven lines from where you stopped, and Continue reading in the accent. They are set in the reader's own column, so opening it leaves those lines where they are and brings the rest in around them. Without one, a single line says what to do, where a page would begin.

**Reader** (`app/reader_mac.blood`). Its buttons lie on the paper with no plate under them. The title and the place come into the bar once the page's own title has gone under it; a book has none on its page, so its name is always there. The line under the bar is how far you are, in the accent.

**Ask** (`app/ask_mac.blood`). One line at the foot of the page, on the page's own paper inside a hairline, and as wide as the page's column so an answer lines up with what it is about. Above the line is a quiet row: what Ask can do with this page, or what has been added to the question, and at the far end whether it is about the selection. + opens the library to choose from. The answer comes in above that and fades out where it runs past the panel. The words you asked about take the mark they have on the iPhone and stay above the panel; the selection comes back when Ask closes. Right-click over a selection offers what the iPhone's menu does, and ⌘J opens Ask. What goes wrong is one line, with the button that puts it right beside it.

**Rows** (`app/mac_rows.blood`). What the iPhone's rows say, in the same places, on a margin of 12 pt: title in serif 14, up to two lines, the small line in Inter 11.5, the picture on the right, 44 by 36 for an article and 28 by 42 for a cover. A row is 62 pt, 96 with its first lines shown, and a draft 66. Every row of a list has one height, so a long list measures only what it shows. When the small line doesn't fit, the time stays and where it came from goes. Pointing at a row lays a gray plate behind it.

**Filters.** Behind one button beside Search, and under Show in the View menu. The filter in use has a line over the list, in the accent, and a click on it brings the whole list back.

**Collections.** Behind the same button, on both devices. An open one is the list itself, with everything in it wherever each piece lives, so search, swipes and menus work as they do elsewhere. Adding several puts a mark at the end of each row. Deleting or merging one never asks first, as it can be put back. They fill by themselves, quietly: a piece sorting added says which words it went by, in the menu that takes it out again.

**Settings** (`app/mac_settings.blood`, rows in `app/mac_form.blood`). One window of one size, with its pages down the side on the paper of the main window. It stays light or dark, and the accent says which page is open. A page is a serif title and plain rows: the name on the left, the control on the right margin, no cards and no lines. Two or three choices stand side by side, more drop from a menu. Reading and Writing open on a sample of the page itself, set as the rows below it say. A page has at most one accent button, for what it is there to do.

To add a row, call one of the `Form.mac_…` functions in the page's own function: each takes the height it starts at and returns the height it ends at. To add a page, put a line in `settings_pages` and its function under the same key in `render_form`.

**Search.** The field opens under the top row and its button becomes Close. ⌥⌘F brings it up from anywhere with the words already in it, and shows the sidebar first if it is hidden; only Close and Escape clear it. The drafts and Writing's folder each keep their own words, and the field is open over a list whenever words narrow it.

**Nothing here.** As on the iPhone: a serif title on the rows' margin, a line or two, and at most one accent button. Say Right-click where the phone says Swipe.
