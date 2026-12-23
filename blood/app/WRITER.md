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
by id and serialize sync writes with saves. A changed or missing base forks
the local draft. The disk comparison and atomic rename are separate operations.

Actions 400–406 are documents, 410–499 review and 500–523 Ask. Only matching
worker replies reach the UI. Review edits remain separate until confirmed.
`ask.passage` holds a core citation in chapter-local Markdown bytes. The
shell's editor selection is UTF-16, converted to bytes in `ask_selection`.
Use the full reader's source map at both ends when integrating. Settings owns
provider configuration.

Run `compare/app/writer.sh` from blood for the portable Swift replay. On the
hosted writer lane run `timeout 820 blood/compare/app/writer-run.sh quick`
from the root for Mac snapshots, native replay, exits and a hard kill.
`timeout 3400 blood/compare/app/writer-bench.sh verify` runs the paired
three-round benchmark and the Mac and iPhone proofs with demo data.
