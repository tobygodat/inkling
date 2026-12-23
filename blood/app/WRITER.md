# Writing and Ask

Keep the native writer attached to the window. TextKit owns the live string and undo.
The root handles editor notifications, keyboard and window close. Styling changes
attributes only. Marked text stays local until commit. Each committed edit checks
the last saved base and atomically replaces the Markdown file. Failed writes keep
the editor dirty and block navigation and Mac quit. A changed or removed base
forks the local edits. Serialize sync applies with writer saves in the sync
integration, since the disk comparison and rename are separate operations.

Keep `draft_items` in catalog reloads and call `writer_flush` before leaving the
writer. The selected draft is keyed by id. Preserve `writer.item` until a reload
succeeds or the unreadable state is shown. `Library.writer` is the filesystem
boundary. Review decisions use core.review and the live editor stays separate
until the writer finishes. Actions 400–405 are documents, 410–499 are review,
and 500–523 are Ask. The worker sees an immutable request and a cancellation
token. Only matching replies can touch the UI.

The reader handoff is `ask.passage` on the destination item, encoded as
`core.conversation.Citation` with chapter-local Markdown byte offsets.
The shell scrolls a single chapter. Replace that jump with the full reader's
source map when merging. Settings owns provider configuration.

Run `compare/app/writer.sh` from blood for portable replay. On the writer
hosted lane use `timeout 3400 blood/compare/app/writer-run.sh` at the repo root.
The quick argument runs the Mac checks with Walking instead of Walden.
Use verify for a rerun against already captured Swift references.
