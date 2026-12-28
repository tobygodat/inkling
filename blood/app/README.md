# Inkling shell

Run from `blood/` with Blood on PATH. `blood pkg fetch` prepares a
new checkout. `./build.sh mac`, `./build.sh sim` and `./build.sh device`
produce unsigned bundles under `out/`. Normal launches use `core.store.mac()`, the same
Application Support location as Swift. Headless launches require an
explicit temporary `INKLING_DATA_DIR` and never fall back to that folder.
Run tests with `INKLING_SNAPSHOTS=YES` and `INKLING_FAKE_AI=1`.

## Add a screen

Put one screen's state accessors, retained view and action handler together
in a file under `app/`. For example, `list.blood` owns the visible index,
the row pool and `open_row`. Register the screen in `registry.refresh` at its
desired stacking position and route its tags in `main.dispatch`. Use a
screen-specific prefix for dictionary keys. Keep the control and its value
under separate keys. The dictionary is local to one window.

```blood
namespace app

pub fn example(root: native.Obj, mount: bool, l: Layout, p: native.Palette) needs { native.Apple } {
    let db = store(root)
    if mount { let _ = button(root,root,"example.toggle","Details",200) }
    let v = node(db,"example.toggle")
    tint(v,p,value(db,"example.expanded") == 1.0)
    place(v,20.0,l.top,120.0,44.0)
}
pub fn example_action(db: native.Obj) needs { native.Apple } {
    save(db,"example.expanded",1.0-value(db,"example.expanded"))
}
```

Tags 600–899 belong to Profile, Settings, Sources and Account. Tags 1000 and above open catalog
rows. `place` uses a top-left origin on both platforms. Use `baseline` for
label/value pairs. `Layout` includes Dynamic Type, safe areas, keyboard and
dock. Mount once, update on state changes and hide inactive views. A
scrolling list owns its document's coordinates. Its cells are reused by
visible index modulo pool capacity, with three extra slots. Invalidate
`dirty` when membership changes. Reset every displayed field when rebinding.
The catalog index, rather than the cell number, identifies a row within
one reload. Use its stable `id` across reloads. On iPhone each reading
list keeps a prefix of measured row bottoms through the visible range.
The width, font size, base height or visible index changing invalidates
those measurements. Archive uses the same title wrapping and vertical
spacing. On iPhone, Inbox and Library share a checked Filter menu. Tap
the active filter under the title to return to All. More Filters opens
the Inbox’s extra controls. The live tab bar and its preview share an icon pill and
optional captions. Hold the active tab for Ask, or choose Ask from selected
text or a reading list row. Reading progress is independent of tab selection.

| File | Owner |
| --- | --- |
| main.blood | AppKit entry point, common root, native callbacks and dispatch |
| ios/phone.blood | UIKit scenes and the system navigation controller |
| registry.blood, sidebar.blood | Screen order, phone dock, and the Mac's sidebar: its rail, top row and the edge that is dragged. Its width is `inkling.sidebarWidth` in the preferences, which a snapshot build never reads or writes |
| note_tree.blood, note_tree_edit.blood, agent_panel.blood | Writing's folder in the Mac sidebar, what it asks before a change, and what agents may do in it |
| state.blood, layout.blood | Page transition, scroll intent and geometry |
| header.blood, narrowing.blood | Root navigation item, search, filters and removable chips |
| shortcuts.blood, profile.blood, customize.blood | Pinned destinations, tab state and native pushes |
| collections.blood, collection_proof.blood | His collections of articles and books: menus, the list while one is open, and the Mac's proof. Kept by `books/collections.blood` in `library/collections.json` |
| voice_piece.blood, voice_queue.blood, listen_proof.blood | What is playing, apart from the page on screen: its text, the kept listening place, the sleep timer, Up Next, the strip that shows it elsewhere, and the Mac's proof. Kept by `books/listening.blood` in `library/listening.json` |
| voice_draft.blood | A draft read back word for word: the copy that plays, the marks in the editor, the pause when he types and the sentence it goes on from |
| voice_remote.blood, voice_session.blood | Listening from outside the app: how far a skip goes, the time and picture the lock screen and Control Center show, and shorter silences. `INKLING_SILENT_SPEECH=muted` plays in full at no volume, for a proof of these |
| sorting.blood | Sorts new pieces into collections in the background, by the rules in `books/sorting.blood`. What it read is kept in `library/sorted.json`, which can be lost. Collections go to his other devices by `sync/collections.blood` |
| collection.blood, scrub.blood, archive.blood | UIKit collection document, list transitions and row actions |
| account.blood, account_form.blood, oauth.blood | Serialized account operations, sync and system sign-in |
| source_jobs.blood, source_import.blood, source_settings.blood, source_store.blood | Worker, pagination, concurrent settings, native library adapter and fixture transport |
| source_form.blood, source_items.blood, source_actions.blood | Sources and setup, a source's items made as the page scrolls, and their commands |
| preferences.blood, mac_settings.blood, mac_form.blood, portrait.blood | Settings screens and device-local profile portrait |
| article_page.blood, shared_inbox.blood, ../share | Page downloads, article repair, App Group queue and extension |
| list.blood, list_metrics.blood, catalog.blood | Visible rows, filtering and on-disk metadata |
| detail.blood, writer.blood, writer_model.blood | Chapter preview, native editor and document storage |
| note_mentions.blood, writer_foot.blood, writer_foot_proof.blood | What leads to a note, at the foot of its page. See [WRITER.md](WRITER.md#what-leads-to-a-note) |
| overlays.blood, jobs.blood, ask.blood, ask_model.blood | Save Link, Ask and request completion |
| settings.blood, demo.blood | Lossless settings edits and opt-in demo imports |

Use `go(root,1.0)` to open a page and `go(root,0.0)` to return. `travel`
uses the same position for the title, bodies and line. Keep defaults reads,
font construction, file I/O and list indexing out of display ticks.
Profile and Sources use UIKit's interactive pop on a separate stack above
the shell. Keep those pushes out of the custom page pan.

## Services

`services.blood` owns the `Services` bundle. Library projects
`books.library` and `core.documents` into window-owned metadata arrays.
`Documents.read/write` propagate file errors. Settings uses `core.store`
and patches only the changed JSON fields on a fresh read. API keys and
source tokens use `native.Keychain`. Source tokens use a separate service
and stay on the device. A temporary data directory, snapshots, fake AI or
memory keys select isolated credentials and fake transports.

`account_job` serializes operations on a dispatch worker. `SyncClient.fetch`
prepares a delivery there. `landed` takes ownership on the main queue,
reopens the latest library under the index lock and calls `apply`. Only
successful applies can add receipts to `account.settled`. The next fetch
offers them to the server. Unacknowledged receipts survive for retry.
While signed out, the account worker only accepts a sign-in request.
A rejected session clears the connection and feeds. A background sync
error sets the Ink stopped indicator in the sidebar or Profile. Feed
and Readwise actions have separate error messages.

The editor and sync share the index lock. `Shelf.writer` holds it across
the disk comparison and atomic rename, then schedules sync after a save,
creation, deletion or restore. Before applying, the main queue reads the
current editor ID and open page, dirty flag, marked text, review state
and active Ask request. A dock drag or pin change runs the same checkpoint
as a tap. While a shortcut covers Writing, the saved Writing page still
protects its open draft from deletion. Unsaved or busy drafts defer
replacement. The next sync reconciles edits and
preserves both bodies in a conflict. A remote change to the clean open
draft sets `writer.reload`. Applied IDs are also in `account.touched`.

Ask's provider and missing-key controls go directly to AI Provider in
Settings. Save appears only after entering a key. Model edits are written
after 300 ms or at the end of editing. Switching providers flushes the
pending model to the provider that owned the field. The offscreen account
proof checks this with fake keys and delivers a remote edit before the
native editor's checkpoint.

`request_import` runs one import at a time. Connect and Disconnect show
an inline message if an import is under way, and wait behind a shared page
or a file. A setup form closes once its source is connected, and the
import goes on behind it. `ImportEvents` carries its status to Sources and
the source's own page, and new items to the shelf at each checkpoint. A
bookmarks file is parsed on a worker when chosen. Where saves go and source configuration
take effect immediately. Under the index lock, `edit_source` updates
the saved catalog and `ImportPass.persist` reads back those settings
before writing each page’s cursor and missing Readwise IDs. Items after
a checkpoint use its updated route. A manual refresh
also retries skipped IDs. The fixture transport reads only SourceFixtures
in the temporary folder. Source imports and sync reopen the library under
the same lock before modifying its index. Automatic live source updates
require sign-in. A user can still request imports or refreshes directly.
Local fixture reads can resume interrupted imports without a live account.
If a source has no per-item retry list, a skipped document holds back
its import timestamp. The open book is excluded from progress uploads.

Save Link and the App Group consumer both use `NetworkPages`. A worker
checks the HTTP status, type, 25 MiB size limit and final web address,
then uses Foundation's IANA charset conversion and Latin-1 fallback.
The page's final URL determines its library ID. Headless downloads
validate every hop against the loopback fixture before following it.

On launch and foreground entry, signed-in sessions schedule at most
one article repair pass. It asks the library for unfinished articles,
visits sites serially, stops on an offline error and reopens the index
under the lock before applying a change. Sign-out cancels the pass.
Isolated runs require `INKLING_FINISH_ARTICLES=1` to exercise it.

A long press on a web article also offers Restore images and notes.
That explicit operation uses its saved HTML when available and preserves
the original article ID even across redirects. It restores both the lead
picture and the icon while retaining the existing archive and reading
state. The reader uses the same loader with a 6 MiB limit for previews.
Search is a shared field. Each list stores its own query and restores
it on tab return, including when the first view back is the reader.

What is typed there is looked for in every article, book, note, draft and
highlight. `find_index.blood` keeps their words in `Search/index.sqlite` in
the data folder, an SQLite FTS5 index with nothing in it that isn't
elsewhere: a damaged one, or one of another `FIND_VERSION`, is deleted and
made again. `find_work.blood` brings it up to date on a worker after the
library, a note or a draft changes, reading only what changed.
`find_show.blood` puts the results in the list and opens one at its words,
which leaves the saved reading place alone until he scrolls on.
`find_open.blood` opens anything that isn't in the reader: `find_open_place`
takes a `FindPlace` and brings its words into view in a draft, a note or
imported highlights, or gives back false if the piece is gone. Back is to
the same results as far down as they were, in the list the piece is in; a
note's stay over the Mac's folder until the search is closed. A passage of
the index holds many short highlights, so `find_mark` works out which
highlight or comment a match is in from the notebook as it is now. The Mac
proof is `INKLING_FIND_PROOF=1`, the iPhone's is
`FoundationJourney/testSearchOpensAtTheWords`, and `INKLING_FIND_BENCH=<folder of notes>`
writes timings to `timings.txt`.

The iPhone build embeds InklingShare. Both bundles use the app's
`InklingAppGroup` value. The build renders a shared
entitlement file beside the unsigned products and embeds the group in
both Simulator executables. The device app and its extension require
the same group when provisioned.
The extension queues one validated web URL. A bare domain detected in
plain text defaults to HTTPS. An explicit HTTP scheme is preserved.
The foreground app removes the receipt only after saving the article
and its routing. It checks cancellation between links and rescans for
new arrivals. Failed links stay queued for retry. Details offers Copy
link without discarding the receipt. Temporary runs only consume the
isolated proof bundle's group with `INKLING_TEST_SHARE=1`.

Ask adds a request-local `core.ai.Events` sink on the worker.
Opening the composer does not send anything. Live submission uses the
selected provider, native Keychain and URLSession. Headless submission
uses a fake answer. Headless link fetches accept only loopback fixtures.

`ask_library.blood` picks the passages from the search index, at most
`ASK_MOST` in all and `ASK_EACH` from one piece. The index can be behind,
so each passage is looked for word for word in the live book, draft, note
or highlight, and one that isn't there is left out. Comments on imported
highlights are never sent. `ask_writing` in `settings.json` lets notes and
drafts in; it is off at first and doesn't sync. `Turn.sent` keeps what went
without being cited, whole, as `Turn.citations` does for the rest: at most
200 turns, in `conversation.json` alone, which Clear empties. The words
that went from the page itself (`reader_ask_body`, cut at the end of its
chapter) are not kept there. A card carries its own question (`AskCard`),
so the same passage under two questions opens at the words of each.
`find_cited` opens notes, drafts and highlights through `find_open_place`.
`Citation.mark` is the id of the imported highlight, and only that one is
opened, wherever it stands in its notebook now. A conversation from before
`mark` goes by the words. When what a card cites is gone, or his writing
can't be saved, Ask stays open. A note or draft whose passage has changed
opens and says so. A cited book opens like a search result: his place stays
until he scrolls on. Earlier turns are never part of a request. The Mac proof is `INKLING_ASK_PROOF=1` with `INKLING_FAKE_AI=1`: it writes each
request to `asked.json` in the data folder instead of sending it, and
rebuilds the whole body from the kept turn, which has to match byte for
byte apart from the page's own words, which it hands back to be checked.

Native UI handles stay on the main thread. `submit` copies immutable input,
retains a job for the dispatch queue, and passes the root as an opaque
return address. `complete` consumes the retain from `native.post` on the
main queue. Never inspect the root or window store from a worker.
A mutable dictionary has one thread at a time. `reader_submit` gives the
worker its own copy of a page's job, and `reader_landed` puts the results
in the original on the main thread. Anything pages share, such as a
picture's record, stays as it was made.

## Proof

- `blood check && blood test app --release && blood lint app` works on Linux.
  The default Linux development linker can fail on Blood runtime TLS.
- `compare/app/races.sh APP` opens pages while their jobs are being filled
  and fails if two threads use one at once. It takes a Mac snapshot build,
  or a simulator build with `RACES_UDID`.
- `compare/app/film.sh MOVE` films the Mac app off screen, following
  `moves.txt`. A step can also drag or double-click the sidebar's edge, press
  a command in the menu bar or a right-click menu, drop one row of Writing on
  another, and show the window as it looks in front. The verbs are in `film.m`.
- `compare/app/notes.py`, `note_pages.py` and `agents.py` prove Writing's
  folder, with the `com.tobygodat.inkling.noteproof` bundle ID and made-up
  notes under `/private/tmp`.
- `compare/app/side.py` proves the Mac's sidebar at 234 pt and in windows down
  to 420 by 420, with Agents and a new note open, a search, the strip of
  what is playing, and sync stopped, for which it only sets what a stopped
  account leaves. It walks the settings for agents both ways with Tab, through
  `access.m`, then proves Search Sidebar and the width kept between launches.
  The width goes in a preferences domain the script makes and deletes. Its
  pictures land in `out/notes/side`.
- `compare/app/compare.sh` runs Swift/Blood travel, dock and folding
  comparisons, checks the demo against Swift and exercises missing artwork
  offline. The portable driver uses a test hash. The app uses CommonCrypto.
- On a hosted Mac, `compare/app/pages.sh` compiles the Swift loader from
  the checkout and compares each response, resolved URL or error to Blood
  against the same ephemeral loopback server.
- `INKLING_PROVE_ACCOUNT=1 app/snap.sh mac` also stages two demo feeds, a
  newsletter and a saved link. It exercises sign-in, settlement, feeds,
  Readwise and sign-out against the temporary fake server.
- `app/snap.sh mac` also draws the lists, the reader, a draft, a quick note and Settings in several themes, light and
  dark, and fails if the ground of any part isn't the theme's (`app/theme_proof.blood`). On the iPhone
  `FoundationJourney/testOneTheme` does the same, starting from what an earlier build saved.
- `app/snap.sh mac stress` renders Light, Dark, Settings and a compact resize,
  then runs 1,000 cycles with zombies and leaks on macOS.
- With `../books/fetch-fixtures.sh` complete, `app/snap.sh iphone` runs
  FoundationJourney on a disposable simulator. It selects the latest
  installed iOS runtime unless `INKLING_RUNTIME` is set. The unchanged
  journeys also need the generated InklingCore framework and bindings.
- `compare/app/runner.sh` batches the native Swift reference build, Mac
  captures and Simulator comparisons on a disposable hosted Mac. The
  runner supplies `OUT`. `app/snap.sh` copies PNGs, attachments and result
  bundles there on exit, including after a test failure. Only demo data
  belongs in these public results.

For the Mac list comparison, run with `INKLING_MAC_LISTS=1` and compare
the resulting directory with
`uv run --no-project --with pillow python compare/app/pixels.py --mac-lists out/mac-run/RUN_ID --pairs out/mac-pairs`.
This reports the left 578 pt, where the Swift app has its sidebar and list,
separately from each full frame and checks the settings window sizes.

After collecting a paired run, use
`uv run --no-project --with pillow python compare/app/pixels.py --run out/mac-run/RUN_ID --pairs out/pairs`.
Swift is on the left. The script reads Xcode's attachment manifests and
compares every RGB pixel in sRGB without scaling or cropping. It fails for
missing captures or differing sizes. For partial runs pass individual
Swift and Blood PNG paths in pairs instead of `--run`.

For paired Mac captures, set `INKLING_MAC_LISTS=1` on
`blood/compare/app/runner.sh` at the repository root. It builds just the
Mac slice and runs Swift's screen and account methods plus the Blood
offscreen harness. On phone runs, `INKLING_STILLS=1` keeps the attachment
manifest and PNGs without transferring recordings or result bundles.

Set `INKLING_PHONE_SETTINGS=1` on the same runner to run ShellPictures
and SettingsPictures against both executables. This covers Profile,
tab editing, Sources, Provider, Archive, Highlights, density, Library
and Inbox before opening a reader. Supply additional unmodified
PhoneSnapshots methods as arguments for the Blood half. The standalone
captures are separate from the main every-screen journey.
Compare the 20 corresponding phone captures with
`uv run --no-project --with pillow python compare/app/pixels.py --phone-settings out/mac-run/RUN_ID --pairs out/phone-pairs`.
The script fails if either run lacks a requested screen.

Set `INKLING_LARGE_SETTINGS=1` to use XXXL for both halves of the
comparison. With `INKLING_LARGE_SETTINGS=both`, a single run records
both default and XXXL. Add `--xxxl` to the comparison command to select
the larger set and use a separate pairs folder. Set `INKLING_EXTRA_SETTINGS=1` to add Where saves go and
Readwise setup in each tone. For those 24 pairs add `--extra-settings`
to the comparison command. The flags only affect the paired harness.
