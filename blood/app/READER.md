# Reader handoff

The reader owns tags 200–251 and 260–280, the `reader.` keys and the shell's
existing `reader`, `loaded`, `content`, `read` and `place` slots while reading.
Keep the same TextKit view mounted across tab switches. The Writing preview
can be replaced independently. Set `reader.opening` while calling `open_row`
directly from another surface, or use dispatch. The phone skips hidden pages.

- Profile can call `reader_activity(root,260)` and
  `reader_open_passage(root,id,highlight)` after dismissing its navigation.
  The latter resolves the saved source passage after rendering. Source notes
  are read from the local catalog and stay separate from editable highlights.
- Selection actions set `reader.selection` and `reader.explain` before tag 4.
  Ask should consume and clear them. The current chapter Markdown is in
  `content`. Use the rendered prose spans for chapter summaries and recap.
- `Library` supplies registration, typesetting, edits and metadata changes.
  Keep `ReaderEvents` in Services. Worker jobs carry an identity ticket.
  TextKit offsets are UTF-16, persisted highlight offsets are Markdown bytes.
  Resolve moved chapters before matching. A paper change edits only colors.
- Run `compare/app/reader-compare.sh` from blood for the Swift comparison.
  On the disposable reader lane run `blood/compare/app/reader-mac.sh` for
  offscreen smoke tests or `blood/compare/app/reader.sh PhoneSnapshots/testChaptersAndFootnotes`
  from the repo root for the paired harness. Use demo fixtures only.

Highlight edits parse and verify their source on a worker, then repaint just
the marks. Profile and Ask need their callers wired. The native sheet layout
and motion still differ. The Mac harness uses silent speech.
