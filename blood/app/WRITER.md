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

Actions 400–406 are documents, 410–499 review (430–453 are the format tools and
455–458 the page's own choices) and 500–523 Ask. Only matching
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
names, so the writer's code styles it and answers the Format menu. Actions
843 to 848 are the quick note's.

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
