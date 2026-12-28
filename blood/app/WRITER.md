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

Actions 400–406 are documents, 410–499 review and 500–523 Ask. Only matching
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
