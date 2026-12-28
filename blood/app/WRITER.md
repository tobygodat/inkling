# Writing and Ask

Keep the editor attached. TextKit owns the live text and undo. The storage
notification records UTF-16 edits. Only the affected lines and the previous
and current caret lines cross into LiveMarkdown, except when a fence or the
appearance changes. Leave marked input unstyled until the IME finishes.

A change shows Editing and restarts the 450 ms count and 500 ms save timers.
Use `writer_leave` before navigation, review or Ask. Use `writer_flush` on
lifecycle notifications to save visible marked input without ending composition.
Failed writes retain the live draft and block navigation and Mac quit. A hard
kill can lose the unsaved burst. Keep `draft_items` in catalog reloads, select
by id and save through Shelf.writer. It holds the same lock as sync from
comparison through rename. A changed or missing base forks the local draft.
An external editor outside Inkling does not share this lock.

`writer_focus.blood` is the page while it is written on. Fading changes how a
paragraph is drawn (`draw_lit`), never its attributes, so undo and saves don't
see it. `writer_steady` holds the caret's line at its height. It runs once per
edit, on the change callback, from the height `writer_mark_line` took before it.
Hidden marks stay in the text at a size that takes no room, and come back for
the phrase the caret is in.

`writer_fold.blood` is the outline and folding. `writer.folds` is a set of
folded letters that moves with edits. TextKit asks `fold_shown` about each
paragraph and leaves the folded ones out. They stay in the text, so undo and
saves have them. A caret, edit, find or jump that reaches folded words opens
them. A delete that would take a folded letter opens the section and takes
nothing (`fold_allows`); the next one deletes. `fold_moved` runs while the
storage is still being edited, so it only moves the set and notes what the edit
reached. `fold_typed` opens that once the edit is over, or `fold_undone` after an undo,
which AppKit doesn't call an edit. Folds are forgotten when
the draft is closed. The arrows are only drawn: VoiceOver has Fold or Open This
Section on the iPhone, and the Mac has it in the View menu.
On the Mac one `mouseDown:`, `writer_mouse`, takes every press on the page: an arrow
first, then a second click on a box, and only then the text view's own click.
A draft read aloud says folded words too. They stay folded and have no mark until
the section is opened or Follow is pressed.

`writer_mac_tools` places everything over the Mac's draft that isn't the title.
`listen_proof.blood` checks that nothing there overlaps, down to 420 points.

`note_history.blood` is the versions of a note, on both platforms. A version is
compared with the text now or with the one before it through `core.review`.
Restoring one keeps the text it replaces as a version.
A version that can’t be read is said so, and the page stays as it is. The one shown is held by its number in the history,
not its place, because another app can add one meanwhile. `version_proof.blood` checks that and the narrow windows. Restore
puts back the words shown, even if that version has gone from the list since, and `own_proof.blood` checks it.

Read and save a note through `note_own`, never by its path alone. A file can
be renamed and another take its name before the folder is listed. `note_own`
follows the note's own file by its identity, and takes a new file for the note
only if its own is no longer in the folder.

A save trades the note's file for a staged one, and the index learns of it only
afterwards. `note_swap` first writes the new file's identity beside the staged
one, in `<stage>.id`. If the app stops, or the note is renamed or listed before
the index is told, `note_settle` reads it and gives the note its new file.

A row can be old by the time it is used: a save may have finished since. Only
`note_renew` gives a note another file, and it checks in the same transaction
that the index still has the one that is gone. `note_update` never does.
A scan that meets a row changed since it was read takes in the others and reads
that one again. If it is still changing, another scan follows. Only a folder or
index that can't be read makes the folder unavailable.

Actions 400–406 are documents, 410–499 review (430–453 are the format tools,
455–458 the page's own choices, 459–463 the outline and 464–468 versions) and 500–523 Ask. Only matching
worker replies reach the UI. Review edits remain separate until confirmed.
`ask.passage` holds a core citation in chapter-local Markdown bytes. The
reader captures a UTF-16 range in its rendered snapshot, maps the exact
occurrence into Markdown and maps the citation back when tapped. Freeform
questions use 1200 UTF-16 units starting at the visible line. Settings owns
provider configuration.

Run `compare/app/writer.sh` from blood for the portable Swift replay. On the
hosted writer lane run `timeout 820 blood/compare/app/writer-run.sh quick`
from the root for Mac snapshots, native replay, exits, a hard kill and sync during typing.
`compare/app/mac-build.sh` builds the app these launch, under a proof's own bundle ID, and
`compare/app/mac_proof.py` refuses to launch any other. `python3 compare/app/mac_proof_test.py` checks that
with dummy apps.
`timeout 3400 blood/compare/app/writer-bench.sh verify` runs the paired
benchmark with five Mac rounds and three iPhone rounds. Both platforms
alternate the order and use fresh demo data.
Use `writer-mac-bench.sh verify` for five alternating Mac rounds before
booting the Simulator.

## The quick note and opened files

`loose.blood` is a page in a window of its own. It keeps the writer's store
names, so the writer's code styles it and answers the Format menu. It has no
outline, folds or versions. Actions 843 to 848 are the quick note's.

- `quick.blood` is a panel that takes the keyboard without bringing inkling
  forward. Each note has a gate, a dictionary read and changed only under
  `lock_index`, so a background save can't undo a later one. A draft goes
  through `checkpoint` and a note through `note_put`, as the writer's do.
- `quick_keys.blood` chooses the shortcut and `quick_key.c` registers it.
  It asks for exclusive use, so of two inklings only one answers.
- `open_file.blood` opens a Markdown file as an `NSDocument`, which saves in
  place and refuses to write over another app's change. A file that is
  already a note or a draft opens as that.

`python3 compare/app/quick.py` from blood drives both with made-up notes, on
drafts and on a writing folder. No window reaches the screen.
