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
`timeout 3400 blood/compare/app/writer-bench.sh verify` runs the paired
benchmark with five Mac rounds and three iPhone rounds. Both platforms
alternate the order and use fresh demo data.
Use `writer-mac-bench.sh verify` for five alternating Mac rounds before
booting the Simulator.

## What leads to a note

Under a note's last line are the notes that link to it, in *Linked from*, and
those that only say its name, in *Mentioned in*. Each shows its line, last
changed first, and opens at that place. Four of each are shown, and *Show
more* adds up to 40. A draft outside the notes folder has none.

Both come from the notes index on a worker, and only for this page: no agent
tool reads them. A mention is the note's file name in any case, as whole
words. Names in links, code and web addresses don't count, nor do names under
three letters (unless they aren't Latin) or all digits. A note that links here
isn't listed as a mention too. For a common name, the 200 notes that said it
last are looked through.

*Link* makes the name a link and keeps his words, as `[[Low tide|low tide]]`.
On the Mac, ⌘Z takes it back and ⇧⌘Z makes it again, along with his typing. On
the iPhone a notice offers Undo for six seconds, or twenty with VoiceOver.
There the foot hides while the keyboard is up, and opening a row leaves the
keyboard down. A tap between the last line and the foot goes on writing.

*Link* returns a `NoteMade`: the link as written, his words, the place and a
sum of the text. While the sum holds, Undo goes to that place. Otherwise the
words around it must be found once in the note, and the link there must be
the one written, or what `link_rewrite` makes of it for a note that moved. A
new heading, label or form is his, and is left with a message. So is the link
when another place since may be the one that was made and this a copy: one on
the same words or to the same note, with the nearest words on one side as they
were or the link written otherwise. Each such place that was there when the link
was made accounts for one there now, written the same. *Link* and Redo ask the
same of the name. Neither writes over a file that differs from what
was just read.

`python3 compare/app/note_leads.py` proves it on the Mac, `note_leads_speed.py`
times it among 20,000 notes, and `testNoteLeads` is the iPhone's journey.
